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
#define NPU_VERSION_TILE	0x00010000
#define NPU_VERSION_GEMM	0x00010001
#define NPU_CMD_START		BIT(0)
#define NPU_CMD_CLEAR		(BIT(1) | BIT(2))
#define NPU_STATUS_BUSY		BIT(0)
#define NPU_STATUS_DONE		BIT(1)
#define NPU_ERR_TILE		0x0c
#define NPU_INSTR_TILE		0x4100
#define NPU_INSTR_GEMM		0x4101
#define NPU_GEMM_MAGIC		0x474d
#define NPU_GEMM_TX_MAX		(sizeof(__le64) + 2 * NPU_GEMM_LANES * NPU_GEMM_BANK_ROWS)
#define NPU_GEMM_RX_MAX		(sizeof(__le32) + NPU_GEMM_MAX_BLOCKS * NPU_GEMM_BLOCK_BYTES)
#define NPU_DDR_LAST_ADDR	0x7fffffffULL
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
	bool has_gemm;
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
	dma->buffer = NULL;
	dma->channel = NULL;
}

static int init_channel(struct device *dev, struct tile_dma *dma,
			const char *name, size_t capacity)
{
	struct device *controller;
	u32 length_width;
	int ret;

	dma->channel = dma_request_chan(dev, name);
	if (IS_ERR(dma->channel))
		return PTR_ERR(dma->channel);

	ret = devm_add_action_or_reset(dev, free_channel, dma);
	if (ret)
		return ret;

	controller = dmaengine_get_dma_device(dma->channel);
	/* Simple mode executes one descriptor, so never allow a split transfer. */
	if (!of_property_read_u32(controller->of_node, "xlnx,sg-length-width",
				  &length_width) &&
	    (length_width < 8 || length_width > 26 || capacity >= BIT(length_width)))
		return -EINVAL;

	dma->capacity = capacity;
	dma->buffer = dma_alloc_coherent(controller, capacity, &dma->address, GFP_KERNEL);
	if (!dma->buffer)
		return -ENOMEM;

	/* HP0 exposes only DDR_LOW in the 32-bit DMA aperture. */
	if (dma->address > NPU_DDR_LAST_ADDR - (capacity - 1))
		return -ERANGE;

	init_completion(&dma->done);
	return 0;
}

static int init_channels(struct device *dev, struct npu_tile *tile)
{
	int ret;

	ret = init_channel(dev, &tile->tx, "tx", tile->has_gemm ? NPU_GEMM_TX_MAX :
			   NPU_TILE_MAX_K * NPU_TILE_BEAT_BYTES);
	if (!ret)
		ret = init_channel(dev, &tile->rx, "rx", tile->has_gemm ? NPU_GEMM_RX_MAX :
				   NPU_TILE_REPLY_BYTES);
	return ret;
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
	struct device *dev = tile->misc.parent;
	int tx_ret, rx_ret, ret;

	tx_ret = dmaengine_terminate_sync(tile->tx.channel);
	rx_ret = dmaengine_terminate_sync(tile->rx.channel);
	gpiod_set_value_cansleep(tile->reset, 1);
	if (tx_ret || rx_ret) {
		tile->faulted = true;
		dev_err(tile->misc.parent, "DMA recovery failed (tx %d, rx %d)\n",
			tx_ret, rx_ret);
		return;
	}
	/*
	 * On AXI DMA, terminating either channel resets both. Reacquiring
	 * them restores the IRQ enables on both sides via DMAEngine.
	 */
	devm_release_action(dev, free_channel, &tile->rx);
	devm_release_action(dev, free_channel, &tile->tx);
	ret = init_channels(dev, tile);
	if (ret) {
		tile->faulted = true;
		dev_err(dev, "Cannot rearm DMA channels after reset (%d)\n", ret);
		return;
	}
	udelay(1);
	gpiod_set_value_cansleep(tile->reset, 0);
	udelay(1);
}

static int run_dma(struct npu_tile *tile, u32 instruction, size_t tx_bytes, size_t rx_bytes)
{
	unsigned long deadline;
	bool finished;
	u32 error;
	int ret;

	/* No RX residue reporting in AXI DMA simple mode. Never expose older results. */
	memset(tile->rx.buffer, 0xff, rx_bytes);
	dma_wmb();

	if (readl(tile->control + NPU_REG_STATUS) & NPU_STATUS_BUSY) {
		ret = -EBUSY;
		goto recover;
	}

	writel(NPU_CMD_CLEAR, tile->control + NPU_REG_CMD);
	writel(instruction, tile->control + NPU_REG_INSTR_0);
	writel(1, tile->control + NPU_REG_INSTR_COUNT);
	if (readl(tile->control + NPU_REG_ERROR) ||
	    readl(tile->control + NPU_REG_INSTR_COUNT) != 1) {
		ret = -EIO;
		goto recover;
	}

	/* The wrapper gates MM2S until COMPUTE. Arm both channels before START. */
	ret = start_channel(&tile->rx, rx_bytes, DMA_DEV_TO_MEM);
	if (!ret)
		ret = start_channel(&tile->tx, tx_bytes, DMA_MEM_TO_DEV);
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
	/* Legacy callers expect the status word. GEMM callers expect only data. */
	if (instruction == NPU_INSTR_GEMM && (error || *(__le32 *)tile->rx.buffer)) {
		ret = -EIO;
		goto recover;
	}
	return 0;

recover:
	dev_err_ratelimited(tile->misc.parent, "Job failed (%d), status %#x, error %#x\n",
			    ret, readl(tile->control + NPU_REG_STATUS),
			    readl(tile->control + NPU_REG_ERROR));
	recover_tile(tile);
	return ret;
}

static int run_tile(struct npu_tile *tile, void __user *arg)
{
	struct npu_tile_job job;
	size_t bytes;
	int ret;

	if (copy_from_user(&job, arg, sizeof(job)))
		return -EFAULT;
	if (!job.k || job.k > NPU_TILE_MAX_K || job.reserved)
		return -EINVAL;
	bytes = job.k * NPU_TILE_BEAT_BYTES;
	if (copy_from_user(tile->tx.buffer, u64_to_user_ptr(job.input), bytes))
		return -EFAULT;
	ret = run_dma(tile, NPU_INSTR_TILE, bytes, NPU_TILE_REPLY_BYTES);
	if (ret)
		return ret;
	if (copy_to_user(u64_to_user_ptr(job.output), tile->rx.buffer, NPU_TILE_REPLY_BYTES))
		return -EFAULT;
	return 0;
}

static int run_gemm(struct npu_tile *tile, void __user *arg)
{
	struct npu_gemm_job job;
	__le64 *header = tile->tx.buffer;
	__le32 *reply = tile->rx.buffer;
	size_t input_bytes, output_bytes;
	int ret;

	if (!tile->has_gemm)
		return -EOPNOTSUPP;
	if (copy_from_user(&job, arg, sizeof(job)))
		return -EFAULT;
	if (!npu_gemm_valid(&job))
		return -EINVAL;

	input_bytes = npu_gemm_input_bytes(&job);
	output_bytes = npu_gemm_output_bytes(&job);
	*header = cpu_to_le64((u64)NPU_GEMM_MAGIC << 48 | (u64)job.n_blocks << 32 |
			      (u64)job.m_blocks << 16 | job.k);
	if (copy_from_user(header + 1, u64_to_user_ptr(job.input), input_bytes))
		return -EFAULT;
	ret = run_dma(tile, NPU_INSTR_GEMM, sizeof(*header) + input_bytes,
		      sizeof(*reply) + output_bytes);
	if (ret)
		return ret;
	if (copy_to_user(u64_to_user_ptr(job.output), reply + 1, output_bytes))
		return -EFAULT;
	return 0;
}

static long tile_ioctl(struct file *file, unsigned int command, unsigned long arg)
{
	struct npu_tile *tile = file->private_data;
	int ret;

	if (command != NPU_TILE_RUN && command != NPU_GEMM_RUN)
		return -ENOTTY;
	if (mutex_lock_interruptible(&tile->lock))
		return -ERESTARTSYS;
	if (!tile->online)
		ret = -ENODEV;
	else if (tile->faulted)
		ret = -EIO;
	else if (command == NPU_GEMM_RUN)
		ret = run_gemm(tile, (void __user *)arg);
	else
		ret = run_tile(tile, (void __user *)arg);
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
	u32 version;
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
	udelay(1);
	gpiod_set_value_cansleep(tile->reset, 0);
	udelay(1);
	version = readl(tile->control + NPU_REG_VERSION);
	tile->has_gemm = version == NPU_VERSION_GEMM;
	if (readl(tile->control + NPU_REG_ID) != NPU_ID ||
	    (!tile->has_gemm && version != NPU_VERSION_TILE)) {
		gpiod_set_value_cansleep(tile->reset, 1);
		return dev_err_probe(dev, -ENODEV, "Unexpected NPU control ID or version\n");
	}

	ret = init_channels(dev, tile);
	if (ret) {
		gpiod_set_value_cansleep(tile->reset, 1);
		return dev_err_probe(dev, ret, "Cannot initialize NPU DMA channels\n");
	}
	dev_info(dev, "NPU version %#x, tile 4x4%s\n", version,
		 tile->has_gemm ? " + GEMM16" : "");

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
