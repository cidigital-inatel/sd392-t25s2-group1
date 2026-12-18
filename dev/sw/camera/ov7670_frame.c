// SPDX-License-Identifier: GPL-2.0-only
#include <linux/completion.h>
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/dmaengine.h>
#include <linux/fs.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/kref.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/uaccess.h>

#define FRAME_BYTES (640 * 480 * 2)
#define CAPTURE_TIMEOUT_MS 1000
/* Camera S2MM is mapped to the 2 GiB DDR_LOW range of HP0. */
#define CAMERA_DDR_LIMIT BIT_ULL(31)

#define GPIO_CONTROL 0x0
#define GPIO_CONTROL_TRI 0x4
#define GPIO_STATUS 0x8
#define GPIO_STATUS_TRI 0xc
#define CAPTURE_ARM BIT(0)
#define CAPTURE_CANCEL BIT(1)
#define CONFIG_DONE BIT(0)
#define CAPTURE_BUSY BIT(1)
#define CAPTURE_ERROR BIT(2)
#define CAPTURE_DONE BIT(3)

struct ov7670_frame {
	struct miscdevice misc;
	struct kref refs;
	struct mutex lock;
	struct completion copied;
	struct dma_chan *rx;
	void __iomem *gpio;
	void *buffer;
	dma_addr_t address;
	bool online;
	bool faulted;
};

static void free_frame(struct kref *ref)
{
	kfree(container_of(ref, struct ov7670_frame, refs));
}

static void put_frame(void *data)
{
	struct ov7670_frame *frame = data;

	kref_put(&frame->refs, free_frame);
}

static void release_dma(void *data)
{
	struct ov7670_frame *frame = data;

	if (frame->buffer)
		dma_free_coherent(dmaengine_get_dma_device(frame->rx), FRAME_BYTES,
				  frame->buffer, frame->address);
	dma_release_channel(frame->rx);
}

static void dma_done(void *data)
{
	struct ov7670_frame *frame = data;

	complete(&frame->copied);
}

static void pulse(struct ov7670_frame *frame, u32 mask)
{
	writel(mask, frame->gpio + GPIO_CONTROL);
	udelay(2);
	writel(0, frame->gpio + GPIO_CONTROL);
}

static int capture(struct ov7670_frame *frame)
{
	struct dma_async_tx_descriptor *desc;
	dma_cookie_t cookie;
	u32 status;
	int ret;

	status = readl(frame->gpio + GPIO_STATUS);
	if (!(status & CONFIG_DONE))
		return -EAGAIN;
	if (status & CAPTURE_BUSY)
		return -EBUSY;

	reinit_completion(&frame->copied);
	desc = dmaengine_prep_slave_single(frame->rx, frame->address, FRAME_BYTES,
					  DMA_DEV_TO_MEM, DMA_PREP_INTERRUPT | DMA_CTRL_ACK);
	if (!desc)
		return -EIO;
	desc->callback = dma_done;
	desc->callback_param = frame;
	cookie = dmaengine_submit(desc);
	ret = dma_submit_error(cookie);
	if (ret)
		goto recover;
	dma_async_issue_pending(frame->rx);
	pulse(frame, CAPTURE_ARM);

	if (!wait_for_completion_timeout(&frame->copied, msecs_to_jiffies(CAPTURE_TIMEOUT_MS))) {
		ret = -ETIMEDOUT;
		goto recover;
	}
	if (dma_async_is_tx_complete(frame->rx, cookie, NULL, NULL) != DMA_COMPLETE) {
		ret = -EIO;
		goto recover;
	}
	ret = readl_poll_timeout(frame->gpio + GPIO_STATUS, status,
				 status & (CAPTURE_DONE | CAPTURE_ERROR), 10, 10000);
	if (ret || (status & CAPTURE_ERROR)) {
		ret = -EIO;
		goto recover;
	}
	dma_rmb();
	return 0;

recover:
	dev_err_ratelimited(frame->misc.parent, "Capture failed (%d), GPIO status %#x\n",
			    ret, readl(frame->gpio + GPIO_STATUS));
	if (dmaengine_terminate_sync(frame->rx))
		frame->faulted = true;
	pulse(frame, CAPTURE_CANCEL);
	return ret;
}

static ssize_t read_frame(struct file *file, char __user *dst, size_t count, loff_t *pos)
{
	struct ov7670_frame *frame = file->private_data;
	int ret;

	if (!count)
		return 0;
	if (count < FRAME_BYTES)
		return -EMSGSIZE;
	if (mutex_lock_interruptible(&frame->lock))
		return -ERESTARTSYS;
	if (!frame->online)
		ret = -ENODEV;
	else if (frame->faulted)
		ret = -EIO;
	else {
		ret = capture(frame);
		if (!ret)
			ret = copy_to_user(dst, frame->buffer, FRAME_BYTES) ? -EFAULT : FRAME_BYTES;
	}
	mutex_unlock(&frame->lock);
	return ret;
}

static int open_frame(struct inode *inode, struct file *file)
{
	struct ov7670_frame *frame = container_of(file->private_data, struct ov7670_frame, misc);

	kref_get(&frame->refs);
	file->private_data = frame;
	return nonseekable_open(inode, file);
}

static int close_frame(struct inode *inode, struct file *file)
{
	put_frame(file->private_data);
	return 0;
}

static const struct file_operations frame_operations = {
	.owner = THIS_MODULE,
	.open = open_frame,
	.release = close_frame,
	.read = read_frame,
	.llseek = no_llseek,
};

static int frame_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device *controller;
	u32 length_width;
	struct ov7670_frame *frame;
	int ret;

	frame = kzalloc(sizeof(*frame), GFP_KERNEL);
	if (!frame)
		return -ENOMEM;
	kref_init(&frame->refs);
	ret = devm_add_action_or_reset(dev, put_frame, frame);
	if (ret)
		return ret;

	frame->gpio = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(frame->gpio))
		return PTR_ERR(frame->gpio);
	frame->rx = dma_request_chan(dev, "rx");
	if (IS_ERR(frame->rx))
		return dev_err_probe(dev, PTR_ERR(frame->rx), "Cannot request S2MM\n");
	ret = devm_add_action_or_reset(dev, release_dma, frame);
	if (ret)
		return ret;
	controller = dmaengine_get_dma_device(frame->rx);
	/* Simple S2MM must accept the entire frame in one descriptor. */
	if (!of_property_read_u32(controller->of_node, "xlnx,sg-length-width", &length_width) &&
	    (length_width < 20 || length_width > 26))
		return dev_err_probe(dev, -EINVAL, "Invalid DMA length width for VGA burst\n");
	frame->buffer = dma_alloc_coherent(controller,
					   FRAME_BYTES, &frame->address, GFP_KERNEL);
	if (!frame->buffer)
		return -ENOMEM;
	if (frame->address > CAMERA_DDR_LIMIT - FRAME_BYTES)
		return dev_err_probe(dev, -ERANGE, "Frame buffer is outside DDR_LOW\n");

	writel(0, frame->gpio + GPIO_CONTROL);
	writel(0, frame->gpio + GPIO_CONTROL_TRI);
	writel(0xf, frame->gpio + GPIO_STATUS_TRI);
	/* Flush any in-flight fragment left by a previous Linux boot. */
	pulse(frame, CAPTURE_CANCEL);
	init_completion(&frame->copied);
	mutex_init(&frame->lock);
	frame->misc.minor = MISC_DYNAMIC_MINOR;
	frame->misc.name = "ov7670-frame";
	frame->misc.fops = &frame_operations;
	frame->misc.parent = dev;
	frame->misc.mode = 0600;
	frame->online = true;
	platform_set_drvdata(pdev, frame);
	return misc_register(&frame->misc);
}

static void frame_remove(struct platform_device *pdev)
{
	struct ov7670_frame *frame = platform_get_drvdata(pdev);

	misc_deregister(&frame->misc);
	mutex_lock(&frame->lock);
	frame->online = false;
	pulse(frame, CAPTURE_CANCEL);
	mutex_unlock(&frame->lock);
}

static const struct of_device_id frame_matches[] = {
	{ .compatible = "cidigital,ov7670-frame" },
	{ }
};
MODULE_DEVICE_TABLE(of, frame_matches);

static struct platform_driver frame_driver = {
	.probe = frame_probe,
	.remove_new = frame_remove,
	.driver = {
		.name = "ov7670-frame",
		.of_match_table = frame_matches,
	},
};
module_platform_driver(frame_driver);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("ZCU102 OV7670 one-frame DMA capture");
