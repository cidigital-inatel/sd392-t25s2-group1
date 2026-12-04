// SPDX-License-Identifier: GPL-2.0-only
#include <linux/compat.h>
#include <linux/completion.h>
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/dmaengine.h>
#include <linux/fs.h>
#include <linux/gpio/consumer.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/jiffies.h>
#include <linux/kref.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/uaccess.h>

#include "npu_tile_ioctl.h"

#define NPU_REG_ID		0x000
#define NPU_REG_VERSION		0x004
#define NPU_REG_INSTR_COUNT	0x008
#define NPU_REG_CMD		0x00c
#define NPU_REG_STATUS		0x010
#define NPU_REG_ERROR		0x014
#define NPU_REG_INSTR_0		0x400

#define NPU_ID			0x4e505531
#define NPU_VERSION		0x00010000
#define NPU_CMD_START		BIT(0)
#define NPU_CMD_CLEAR		(BIT(1) | BIT(2))
#define NPU_STATUS_BUSY		BIT(0)
#define NPU_STATUS_DONE		BIT(1)
#define NPU_ERR_TILE		0x0c
#define NPU_INSTR_TILE		0x4100
#define NPU_TIMEOUT_MS		1000

struct tile_dma {
	struct dma_chan *channel;
	struct completion done;
	dma_cookie_t cookie;
	void *buffer;
	dma_addr_t address;
	size_t capacity;
};

struct npu_tile {
	struct miscdevice misc;
	struct kref refs;
	struct mutex lock;
	struct gpio_desc *reset;
	void __iomem *control;
	struct tile_dma tx;
	struct tile_dma rx;
	bool online;
	bool faulted;
};

static void free_tile(struct kref *refs)
{
	kfree(container_of(refs, struct npu_tile, refs));
}

static void put_tile(void *data)
{
	struct npu_tile *tile = data;

	kref_put(&tile->refs, free_tile);
}

static void free_channel(void *data)
{
	struct tile_dma *dma = data;

	if (dma->buffer)
		dma_free_coherent(dmaengine_get_dma_device(dma->channel), dma->capacity,
				  dma->buffer, dma->address);
	dma_release_channel(dma->channel);
}

static int init_channel(struct device *dev, struct tile_dma *dma,
			const char *name, size_t capacity)
{
	struct device *controller;
	int ret;

	dma->channel = dma_request_chan(dev, name);
	if (IS_ERR(dma->channel))
		return PTR_ERR(dma->channel);

	ret = devm_add_action_or_reset(dev, free_channel, dma);
	if (ret)
		return ret;

	controller = dmaengine_get_dma_device(dma->channel);
	dma->capacity = capacity;
	dma->buffer = dma_alloc_coherent(controller, capacity, &dma->address, GFP_KERNEL);
	if (!dma->buffer)
		return -ENOMEM;

	init_completion(&dma->done);
	return 0;
}

static void channel_done(void *data)
{
	struct tile_dma *dma = data;

	complete(&dma->done);
}

static int start_channel(struct tile_dma *dma, size_t bytes,
			 enum dma_transfer_direction direction)
{
	struct dma_async_tx_descriptor *descriptor;
	int ret;

	reinit_completion(&dma->done);
	descriptor = dmaengine_prep_slave_single(dma->channel, dma->address, bytes,
						  direction, DMA_PREP_INTERRUPT | DMA_CTRL_ACK);
	if (!descriptor)
		return -EIO;
	descriptor->callback = channel_done;
	descriptor->callback_param = dma;
	dma->cookie = dmaengine_submit(descriptor);
	ret = dma_submit_error(dma->cookie);
	if (!ret)
		dma_async_issue_pending(dma->channel);
	return ret;
}

static int wait_channel(struct tile_dma *dma, unsigned long deadline)
{
	unsigned long now = jiffies;
	unsigned long remaining = time_after(deadline, now) ? deadline - now : 0;

	if (!wait_for_completion_timeout(&dma->done, remaining))
		return -ETIMEDOUT;
	if (dma_async_is_tx_complete(dma->channel, dma->cookie, NULL, NULL) != DMA_COMPLETE)
		return -EIO;
	return 0;
}

static bool tile_finished(struct npu_tile *tile, u32 *error)
{
	u32 status = readl(tile->control + NPU_REG_STATUS);

	*error = readl(tile->control + NPU_REG_ERROR);
	return *error || (status & NPU_STATUS_DONE);
}

static void recover_tile(struct npu_tile *tile)
{
	int tx_ret, rx_ret;

	tx_ret = dmaengine_terminate_sync(tile->tx.channel);
	rx_ret = dmaengine_terminate_sync(tile->rx.channel);
	gpiod_set_value_cansleep(tile->reset, 1);
	if (tx_ret || rx_ret) {
		tile->faulted = true;
		dev_err(tile->misc.parent, "DMA recovery failed (tx %d, rx %d)\n",
			tx_ret, rx_ret);
		return;
	}
	udelay(1);
	gpiod_set_value_cansleep(tile->reset, 0);
	udelay(1);
}

static int run_tile(struct npu_tile *tile, const struct npu_tile_job *job)
{
	size_t bytes = job->k * NPU_TILE_BEAT_BYTES;
	unsigned long deadline;
	bool finished;
	u32 error;
	int ret;

	if (copy_from_user(tile->tx.buffer, u64_to_user_ptr(job->input), bytes))
		return -EFAULT;
	memset(tile->rx.buffer, 0xff, NPU_TILE_REPLY_BYTES);
	dma_wmb();

	if (readl(tile->control + NPU_REG_STATUS) & NPU_STATUS_BUSY) {
		ret = -EBUSY;
		goto recover;
	}

	writel(NPU_CMD_CLEAR, tile->control + NPU_REG_CMD);
	writel(NPU_INSTR_TILE, tile->control + NPU_REG_INSTR_0);
	writel(1, tile->control + NPU_REG_INSTR_COUNT);
	if (readl(tile->control + NPU_REG_ERROR) ||
	    readl(tile->control + NPU_REG_INSTR_COUNT) != 1) {
		ret = -EIO;
		goto recover;
	}

	/* The wrapper gates MM2S until COMPUTE. Arm both channels before START. */
	ret = start_channel(&tile->rx, NPU_TILE_REPLY_BYTES, DMA_DEV_TO_MEM);
	if (!ret)
		ret = start_channel(&tile->tx, bytes, DMA_MEM_TO_DEV);
	if (ret)
		goto recover;

	deadline = jiffies + msecs_to_jiffies(NPU_TIMEOUT_MS);
	writel(NPU_CMD_START, tile->control + NPU_REG_CMD);
	ret = read_poll_timeout(tile_finished, finished, finished, 10,
				NPU_TIMEOUT_MS * USEC_PER_MSEC, false, tile, &error);
	if (ret)
		goto recover;
	/* A tile fault includes a complete DMA reply with its own status word. */
	if (error && error != NPU_ERR_TILE) {
		ret = -EIO;
		goto recover;
	}
	ret = wait_channel(&tile->tx, deadline);
	if (!ret)
		ret = wait_channel(&tile->rx, deadline);
	if (ret)
		goto recover;

	dma_rmb();
	if (copy_to_user(u64_to_user_ptr(job->output), tile->rx.buffer, NPU_TILE_REPLY_BYTES))
		return -EFAULT;
	return 0;

recover:
	dev_err_ratelimited(tile->misc.parent, "Job failed (%d), status %#x, error %#x\n",
			    ret, readl(tile->control + NPU_REG_STATUS),
			    readl(tile->control + NPU_REG_ERROR));
	recover_tile(tile);
	return ret;
}

static long tile_ioctl(struct file *file, unsigned int command, unsigned long arg)
{
	struct npu_tile *tile = file->private_data;
	struct npu_tile_job job;
	int ret;

	if (command != NPU_TILE_RUN)
		return -ENOTTY;
	if (copy_from_user(&job, (void __user *)arg, sizeof(job)))
		return -EFAULT;
	if (!job.k || job.k > NPU_TILE_MAX_K || job.reserved)
		return -EINVAL;

	if (mutex_lock_interruptible(&tile->lock))
		return -ERESTARTSYS;
	if (!tile->online)
		ret = -ENODEV;
	else if (tile->faulted)
		ret = -EIO;
	else
		ret = run_tile(tile, &job);
	mutex_unlock(&tile->lock);
	return ret;
}

static int tile_open(struct inode *inode, struct file *file)
{
	struct npu_tile *tile = container_of(file->private_data, struct npu_tile, misc);

	kref_get(&tile->refs);
	file->private_data = tile;
	return 0;
}

static int tile_file_release(struct inode *inode, struct file *file)
{
	put_tile(file->private_data);
	return 0;
}

static const struct file_operations tile_operations = {
	.owner = THIS_MODULE,
	.open = tile_open,
	.release = tile_file_release,
	.unlocked_ioctl = tile_ioctl,
#ifdef CONFIG_COMPAT
	.compat_ioctl = compat_ptr_ioctl,
#endif
	.llseek = no_llseek,
};

static int tile_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct npu_tile *tile;
	int ret;

	tile = kzalloc(sizeof(*tile), GFP_KERNEL);
	if (!tile)
		return -ENOMEM;
	kref_init(&tile->refs);
	ret = devm_add_action_or_reset(dev, put_tile, tile);
	if (ret)
		return ret;
	mutex_init(&tile->lock);

	tile->control = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(tile->control))
		return dev_err_probe(dev, PTR_ERR(tile->control), "Missing NPU control registers\n");
	tile->reset = devm_gpiod_get(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(tile->reset))
		return dev_err_probe(dev, PTR_ERR(tile->reset), "Missing tile reset GPIO\n");
	ret = init_channel(dev, &tile->tx, "tx", NPU_TILE_MAX_K * NPU_TILE_BEAT_BYTES);
	if (ret)
		return dev_err_probe(dev, ret, "Cannot initialize MM2S\n");
	ret = init_channel(dev, &tile->rx, "rx", NPU_TILE_REPLY_BYTES);
	if (ret)
		return dev_err_probe(dev, ret, "Cannot initialize S2MM\n");
	udelay(1);
	gpiod_set_value_cansleep(tile->reset, 0);
	udelay(1);
	if (readl(tile->control + NPU_REG_ID) != NPU_ID ||
	    readl(tile->control + NPU_REG_VERSION) != NPU_VERSION) {
		gpiod_set_value_cansleep(tile->reset, 1);
		return dev_err_probe(dev, -ENODEV, "Unexpected NPU control ID or version\n");
	}

	tile->misc.minor = MISC_DYNAMIC_MINOR;
	tile->misc.name = "npu_tile";
	tile->misc.fops = &tile_operations;
	tile->misc.parent = dev;
	tile->misc.mode = 0600;
	tile->online = true;
	platform_set_drvdata(pdev, tile);
	return misc_register(&tile->misc);
}

static void tile_remove(struct platform_device *pdev)
{
	struct npu_tile *tile = platform_get_drvdata(pdev);

	misc_deregister(&tile->misc);
	mutex_lock(&tile->lock);
	tile->online = false;
	gpiod_set_value_cansleep(tile->reset, 1);
	mutex_unlock(&tile->lock);
}

static const struct of_device_id tile_of_match[] = {
	{ .compatible = "cidigital,npu-tile-v1" },
	{ }
};
MODULE_DEVICE_TABLE(of, tile_of_match);

static struct platform_driver tile_driver = {
	.probe = tile_probe,
	.remove_new = tile_remove,
	.driver = {
		.name = "npu-tile-dma",
		.of_match_table = tile_of_match,
	},
};
module_platform_driver(tile_driver);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("CI Digital ZCU102 NPU tile DMA client");
