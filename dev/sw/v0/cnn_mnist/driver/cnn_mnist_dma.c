// SPDX-License-Identifier: GPL-2.0-only
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/gpio/consumer.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/kref.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/uaccess.h>
#include "cnn_mnist_ioctl.h"

#define TX_CR 0x00
#define TX_SR 0x04
#define TX_ADDR 0x18
#define TX_ADDR_HIGH 0x1c
#define TX_LEN 0x28
#define RX_CR 0x30
#define RX_SR 0x34
#define RX_ADDR 0x48
#define RX_ADDR_HIGH 0x4c
#define RX_LEN 0x58
#define DMA_RUN BIT(0)
#define DMA_RESET BIT(2)
#define DMA_IOC BIT(12)
#define DMA_ERRORS (BIT(4) | BIT(5) | BIT(6))
#define CNN_DDR_LAST_ADDR DMA_BIT_MASK(31)

/* AXI GPIO da camera: canal 1 = controle, canal 2 = status. */
#define CAM_CTRL 0x00
#define CAM_STATUS 0x08
#define CAM_ENABLE BIT(0)
#define CAM_TRIGGER BIT(1)
#define CAM_DARK_INK BIT(2)
#define CAM_SWAP_BYTES BIT(3)
#define CAM_MIRROR BIT(4)
#define CAM_FLIP BIT(5)
#define CAM_REINIT BIT(6)
/* 784 pixels seguidos da classe. */
#define CAM_PACKET (CNN_MNIST_PIXELS + 1)

struct cnn_device {
    void __iomem *regs;
    void __iomem *camera;   /* NULL quando o XSA nao tem a OV7670 */
    u32 camera_orientation;
    struct device *dev;
    struct gpio_desc *reset;
    struct clk_bulk_data *clocks;
    int num_clocks;
    struct miscdevice misc;
    struct mutex lock;
    struct kref refs;
    bool online;
    void *tx;
    void *rx;
    dma_addr_t tx_dma;
    dma_addr_t rx_dma;
};

static void cnn_release_ref(struct kref *ref)
{
    kfree(container_of(ref, struct cnn_device, refs));
}

static int cnn_quiesce(struct cnn_device *cnn)
{
    u32 value;
    int ret;

    /* Clear the CNN and both stream FIFOs before accepting a new frame. */
    gpiod_set_value_cansleep(cnn->reset, 1);
    usleep_range(20, 40);
    writel(DMA_RESET, cnn->regs + TX_CR);
    ret = readl_poll_timeout(cnn->regs + TX_CR, value,
                             !(value & DMA_RESET), 10, 100000);
    if (ret)
        return ret;
    ret = readl_poll_timeout(cnn->regs + RX_CR, value,
                             !(value & DMA_RESET), 10, 100000);
    if (ret)
        return ret;
    return 0;
}

static int cnn_reset(struct cnn_device *cnn)
{
    int ret = cnn_quiesce(cnn);

    if (!ret) {
        gpiod_set_value_cansleep(cnn->reset, 0);
        usleep_range(20, 40);
    }
    return ret;
}

static int cnn_transfer(struct cnn_device *cnn, struct cnn_mnist_request *req)
{
    u32 rx_status, tx_status;
    unsigned int timeout = (req->timeout_ms ? req->timeout_ms : 1000) * 1000;
    int ret;

    ret = cnn_reset(cnn);
    if (ret)
        return ret;
    memcpy(cnn->tx, req->pixels, CNN_MNIST_PIXELS);
    memset(cnn->rx, 0xff, 1);
    dma_wmb();

    /* Poll status; the interrupt-enable bits deliberately remain clear. */
    writel(DMA_RUN, cnn->regs + RX_CR);
    writel(DMA_RUN, cnn->regs + TX_CR);
    writel(lower_32_bits(cnn->rx_dma), cnn->regs + RX_ADDR);
    writel(upper_32_bits(cnn->rx_dma), cnn->regs + RX_ADDR_HIGH);
    writel(lower_32_bits(cnn->tx_dma), cnn->regs + TX_ADDR);
    writel(upper_32_bits(cnn->tx_dma), cnn->regs + TX_ADDR_HIGH);
    /* Arm reception first: one class byte, followed by 784 input bytes. */
    writel(1, cnn->regs + RX_LEN);
    writel(CNN_MNIST_PIXELS, cnn->regs + TX_LEN);
    ret = readl_poll_timeout(cnn->regs + RX_SR, rx_status,
                             (rx_status & (DMA_IOC | DMA_ERRORS)) ||
                             (readl(cnn->regs + TX_SR) & DMA_ERRORS), 100, timeout);
    tx_status = readl(cnn->regs + TX_SR);
    if (ret || ((rx_status | tx_status) & DMA_ERRORS)) {
        dev_err(cnn->dev, "transfer failed: tx=%#x rx=%#x timeout=%d\n",
                tx_status, rx_status, ret);
        cnn_reset(cnn);
        return ret ? ret : -EIO;
    }
    ret = readl_poll_timeout(cnn->regs + TX_SR, tx_status,
                             tx_status & (DMA_IOC | DMA_ERRORS), 100, timeout);
    if (ret || (tx_status & DMA_ERRORS) || readl(cnn->regs + RX_LEN) != 1) {
        cnn_reset(cnn);
        return ret ? ret : -EIO;
    }
    dma_rmb();
    req->prediction = *(u8 *)cnn->rx;
    if (req->prediction > 9) {
        cnn_reset(cnn);
        return -EPROTO;
    }
    return 0;
}

static int cnn_capture(struct cnn_device *cnn, struct cnn_mnist_capture *req)
{
    unsigned int timeout = (req->timeout_ms ? req->timeout_ms : 1000) * 1000;
    u32 orientation = 0, control, status;
    int ret;

    if (req->flags & CNN_CAMERA_MIRROR)
        orientation |= CAM_MIRROR;
    if (req->flags & CNN_CAMERA_FLIP)
        orientation |= CAM_FLIP;
    control = orientation | req->floor << 8 | req->min_contrast << 16;
    if (!(req->flags & CNN_CAMERA_BRIGHT_INK))
        control |= CAM_DARK_INK;
    if (req->flags & CNN_CAMERA_SWAP_BYTES)
        control |= CAM_SWAP_BYTES;

    /* A orientacao fica em um registrador do sensor: exige nova configuracao. */
    if (orientation != cnn->camera_orientation) {
        writel(control | CAM_REINIT, cnn->camera + CAM_CTRL);
        usleep_range(20, 40);
        cnn->camera_orientation = orientation;
    }
    writel(control, cnn->camera + CAM_CTRL);
    usleep_range(20, 40);
    ret = readl_poll_timeout(cnn->camera + CAM_STATUS, status,
                             status & CNN_CAMERA_READY, 1000, 2000000);
    if (ret)
        return ret;
    /* READY marks the end of the sequence, even with the sensor unplugged. */
    if (!(status & CNN_CAMERA_ID_OK))
        return -ENXIO;

    ret = cnn_reset(cnn);
    if (ret)
        return ret;
    memset(cnn->rx, 0xff, CAM_PACKET);
    dma_wmb();
    writel(DMA_RUN, cnn->regs + RX_CR);
    writel(lower_32_bits(cnn->rx_dma), cnn->regs + RX_ADDR);
    writel(upper_32_bits(cnn->rx_dma), cnn->regs + RX_ADDR_HIGH);
    writel(CAM_PACKET, cnn->regs + RX_LEN);
    /* O disparo e a subida do bit; a recepcao ja esta armada. */
    writel(control | CAM_ENABLE, cnn->camera + CAM_CTRL);
    writel(control | CAM_ENABLE | CAM_TRIGGER, cnn->camera + CAM_CTRL);
    ret = readl_poll_timeout(cnn->regs + RX_SR, status,
                             status & (DMA_IOC | DMA_ERRORS), 500, timeout);
    if (!ret && ((status & DMA_ERRORS) || readl(cnn->regs + RX_LEN) != CAM_PACKET))
        ret = -EIO;
    req->status = readl(cnn->camera + CAM_STATUS);
    /* Volta ao caminho do DMA, usado por CNN_MNIST_INFER. */
    writel(control, cnn->camera + CAM_CTRL);
    if (ret) {
        dev_err_ratelimited(cnn->dev, "camera capture failed: status=%#x rx=%#x ret=%d\n",
                            req->status, status, ret);
        cnn_reset(cnn);
        return ret;
    }
    dma_rmb();
    memcpy(req->pixels, cnn->rx, CNN_MNIST_PIXELS);
    /* O bit 7 repete o aviso de baixo contraste, que tambem esta no status. */
    req->prediction = ((u8 *)cnn->rx)[CNN_MNIST_PIXELS] & 0x7f;
    return req->prediction > 9 ? -EPROTO : 0;
}

static int cnn_open(struct inode *inode, struct file *file)
{
    struct cnn_device *cnn = container_of(file->private_data,
                                          struct cnn_device, misc);
    kref_get(&cnn->refs);
    file->private_data = cnn;
    return nonseekable_open(inode, file);
}

static int cnn_close(struct inode *inode, struct file *file)
{
    struct cnn_device *cnn = file->private_data;
    kref_put(&cnn->refs, cnn_release_ref);
    return 0;
}

static long cnn_camera_ioctl(struct cnn_device *cnn, unsigned int command, void __user *arg)
{
    struct cnn_mnist_capture *request;
    u32 status = 0;
    long ret;

    if (!cnn->camera)
        return -EOPNOTSUPP;
    if (command == CNN_MNIST_CAMERA_STATUS) {
        if (mutex_lock_interruptible(&cnn->lock))
            return -ERESTARTSYS;
        ret = cnn->online ? 0 : -ENODEV;
        if (!ret)
            status = readl(cnn->camera + CAM_STATUS);
        mutex_unlock(&cnn->lock);
        return ret ? ret : put_user(status, (u32 __user *)arg);
    }

    request = memdup_user(arg, sizeof(*request));
    if (IS_ERR(request))
        return PTR_ERR(request);
    if (request->timeout_ms > 5000 || request->floor > 10 ||
        (request->flags & ~CNN_CAMERA_FLAGS)) {
        ret = -EINVAL;
        goto free_request;
    }
    if (mutex_lock_interruptible(&cnn->lock)) {
        ret = -ERESTARTSYS;
        goto free_request;
    }
    ret = cnn->online ? cnn_capture(cnn, request) : -ENODEV;
    mutex_unlock(&cnn->lock);
    if (!ret && copy_to_user(arg, request, sizeof(*request)))
        ret = -EFAULT;
free_request:
    kfree(request);
    return ret;
}

static long cnn_ioctl(struct file *file, unsigned int command, unsigned long arg)
{
    struct cnn_device *cnn = file->private_data;
    struct cnn_mnist_request request;
    int ret;

    if (command == CNN_MNIST_CAPTURE || command == CNN_MNIST_CAMERA_STATUS)
        return cnn_camera_ioctl(cnn, command, (void __user *)arg);
    if (command != CNN_MNIST_INFER)
        return -ENOTTY;
    if (copy_from_user(&request, (void __user *)arg, sizeof(request)))
        return -EFAULT;
    if (request.timeout_ms > 5000 || request.reserved[0] ||
        request.reserved[1] || request.reserved[2])
        return -EINVAL;
    if (mutex_lock_interruptible(&cnn->lock))
        return -ERESTARTSYS;
    ret = cnn->online ? cnn_transfer(cnn, &request) : -ENODEV;
    mutex_unlock(&cnn->lock);
    if (ret)
        return ret;
    if (copy_to_user((void __user *)arg, &request, sizeof(request)))
        return -EFAULT;
    return 0;
}

static const struct file_operations cnn_fops = {
    .owner = THIS_MODULE,
    .open = cnn_open,
    .release = cnn_close,
    .unlocked_ioctl = cnn_ioctl,
#ifdef CONFIG_COMPAT
    .compat_ioctl = cnn_ioctl,
#endif
    .llseek = no_llseek,
};

/* A propriedade so existe no device tree do XSA com camera. */
static int cnn_map_camera(struct cnn_device *cnn)
{
    struct device_node *node = of_parse_phandle(cnn->dev->of_node, "cidigital,camera", 0);
    struct resource res;
    int ret;

    if (!node)
        return 0;
    ret = of_address_to_resource(node, 0, &res);
    of_node_put(node);
    if (ret)
        return ret;
    cnn->camera = devm_ioremap_resource(cnn->dev, &res);
    if (IS_ERR(cnn->camera)) {
        ret = PTR_ERR(cnn->camera);
        cnn->camera = NULL;
        return ret;
    }
    return 0;
}

static int cnn_probe(struct platform_device *pdev)
{
    struct cnn_device *cnn;
    int ret;

    BUILD_BUG_ON(sizeof(struct cnn_mnist_request) != 792);
    BUILD_BUG_ON(sizeof(struct cnn_mnist_capture) != 796);
    cnn = kzalloc(sizeof(*cnn), GFP_KERNEL);
    if (!cnn)
        return -ENOMEM;
    cnn->dev = &pdev->dev;
    kref_init(&cnn->refs);
    mutex_init(&cnn->lock);
    cnn->regs = devm_platform_ioremap_resource(pdev, 0);
    if (IS_ERR(cnn->regs)) {
        ret = PTR_ERR(cnn->regs);
        goto free_context;
    }
    ret = cnn_map_camera(cnn);
    if (ret) {
        dev_err(&pdev->dev, "camera registers unavailable: %d\n", ret);
        goto free_context;
    }
    cnn->reset = devm_gpiod_get(&pdev->dev, "reset", GPIOD_OUT_HIGH);
    if (IS_ERR(cnn->reset)) {
        ret = dev_err_probe(&pdev->dev, PTR_ERR(cnn->reset), "reset GPIO unavailable\n");
        goto free_context;
    }
    cnn->num_clocks = devm_clk_bulk_get_all(&pdev->dev, &cnn->clocks);
    if (cnn->num_clocks < 0) {
        ret = cnn->num_clocks;
        goto free_context;
    }
    ret = clk_bulk_prepare_enable(cnn->num_clocks, cnn->clocks);
    if (ret)
        goto free_context;
    /*
     * The PL master address map exposes DDR only below 2 GiB. The PetaLinux
     * kernel is built without ZONE_DMA, so a mask narrower than 32 bits is
     * rejected with -EIO. Use DMA32 for allocation and check that both
     * buffers are still within the low DDR window in the released XSA.
     */
    ret = dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(32));
    if (ret)
        goto disable_clocks;
    cnn->tx = dma_alloc_coherent(&pdev->dev, CNN_MNIST_PIXELS,
                                 &cnn->tx_dma, GFP_KERNEL);
    cnn->rx = dma_alloc_coherent(&pdev->dev, CAM_PACKET, &cnn->rx_dma, GFP_KERNEL);
    if (!cnn->tx || !cnn->rx) {
        ret = -ENOMEM;
        goto free_buffers;
    }
    if (cnn->tx_dma > CNN_DDR_LAST_ADDR - (CNN_MNIST_PIXELS - 1) ||
        cnn->rx_dma > CNN_DDR_LAST_ADDR - (CAM_PACKET - 1)) {
        ret = dev_err_probe(&pdev->dev, -ERANGE, "DMA buffers outside low DDR\n");
        goto free_buffers;
    }
    ret = cnn_reset(cnn);
    if (ret)
        goto free_buffers;
    cnn->misc.minor = MISC_DYNAMIC_MINOR;
    cnn->misc.name = "cnn_mnist";
    cnn->misc.fops = &cnn_fops;
    cnn->misc.parent = &pdev->dev;
    cnn->misc.mode = 0660;
    cnn->online = true;
    platform_set_drvdata(pdev, cnn);
    ret = misc_register(&cnn->misc);
    if (ret)
        goto free_buffers;
    dev_info(&pdev->dev, "ready: /dev/cnn_mnist, input=784 bytes, output=1 byte%s\n",
             cnn->camera ? ", OV7670 camera" : "");
    return 0;

free_buffers:
    gpiod_set_value_cansleep(cnn->reset, 1);
    if (cnn->rx)
        dma_free_coherent(&pdev->dev, CAM_PACKET, cnn->rx, cnn->rx_dma);
    if (cnn->tx)
        dma_free_coherent(&pdev->dev, CNN_MNIST_PIXELS, cnn->tx, cnn->tx_dma);
disable_clocks:
    clk_bulk_disable_unprepare(cnn->num_clocks, cnn->clocks);
free_context:
    kref_put(&cnn->refs, cnn_release_ref);
    return ret;
}

static void cnn_remove(struct platform_device *pdev)
{
    struct cnn_device *cnn = platform_get_drvdata(pdev);

    misc_deregister(&cnn->misc);
    mutex_lock(&cnn->lock);
    cnn->online = false;
    if (!cnn_quiesce(cnn)) {
        dma_free_coherent(&pdev->dev, CAM_PACKET, cnn->rx, cnn->rx_dma);
        dma_free_coherent(&pdev->dev, CNN_MNIST_PIXELS, cnn->tx, cnn->tx_dma);
    } else {
        /* Keep DMA memory pinned if hardware cannot be stopped safely. */
        dev_err(&pdev->dev, "DMA reset failed during removal; retaining buffers until reboot\n");
    }
    clk_bulk_disable_unprepare(cnn->num_clocks, cnn->clocks);
    mutex_unlock(&cnn->lock);
    kref_put(&cnn->refs, cnn_release_ref);
}

static const struct of_device_id cnn_match[] = {
    { .compatible = "cidigital,cnn-mnist-dma-1.0" },
    { }
};
MODULE_DEVICE_TABLE(of, cnn_match);
static struct platform_driver cnn_driver = {
    .probe = cnn_probe,
    .remove_new = cnn_remove,
    .driver = { .name = "cnn_mnist_dma", .of_match_table = cnn_match },
};
module_platform_driver(cnn_driver);
MODULE_LICENSE("GPL");
MODULE_AUTHOR("Hyago Vieira Lemes Barbosa Silva");
MODULE_DESCRIPTION("ZCU102 CNN MNIST simple DMA interface");
