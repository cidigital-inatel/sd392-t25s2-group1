#!/bin/sh
# Executar DENTRO do Linux do QEMU ou da placa (prompt zcu102cnn:~$), não no WSL.
# Resume drivers, DMA, UIO, CMA e opções do kernel relevantes para a CNN.

echo "== Dispositivos da PL (pl-bus) =="
ls /proc/device-tree/pl-bus/ 2>/dev/null

echo; echo "== Drivers ligados ao DMA e ao GPIO da PL =="
ls /sys/bus/platform/drivers/gpio-xilinx/ /sys/bus/platform/drivers/xilinx-vdma/ 2>/dev/null

echo; echo "== Canais de DMA =="
ls /sys/class/dma/

echo; echo "== UIO =="
for u in /sys/class/uio/uio*; do
  [ -e "$u" ] && echo "$(basename "$u"): $(cat "$u/name") @ $(cat "$u/maps/map0/addr" 2>/dev/null)"
done

echo; echo "== CMA =="
grep -i cma /proc/meminfo

echo; echo "== dma_heap =="
ls -l /dev/dma_heap/ 2>/dev/null

echo; echo "== Opções do kernel =="
zcat /proc/config.gz 2>/dev/null | grep -E "CONFIG_UDMABUF|CONFIG_DMABUF_HEAPS|CONFIG_UIO=|CONFIG_XILINX_DMA="

echo; echo "== dmesg (DMA/GPIO) =="
dmesg | grep -i -E "xilinx-vdma|a0000000|a0010000|gpio-xilinx"

echo; echo "== Ferramentas =="
which devmem busybox python3 gcc dtc sshd 2>&1

echo; echo "== Rede =="
ip -br addr 2>/dev/null || ip addr
