/* Teste de bancada da OV7670 (Vitis, standalone, Cortex-A53). Mostra na UART a imagem 28x28 que a
 * CNN recebeu e a classe. Nao use junto com o Linux: ele controla o DMA diretamente. */
#include <stdint.h>
#include "sleep.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "xil_printf.h"

#define DMA        0xA0000000U
#define RESET_GPIO 0xA0010000U
#define CAM_CTRL   0xA0020000U
#define CAM_STATUS 0xA0020008U

#define S2MM_DMACR  (DMA + 0x30U)
#define S2MM_DMASR  (DMA + 0x34U)
#define S2MM_DA     (DMA + 0x48U)
#define S2MM_DA_MSB (DMA + 0x4CU)
#define S2MM_LENGTH (DMA + 0x58U)

#define CTRL_CAMERA  0x00000001U
#define CTRL_TRIGGER 0x00000002U
#define CTRL_DEFAULT 0x00280704U /* tinta escura, piso 7/16, contraste minimo 40 */
#define PACKET 785U

static uint8_t packet[832] __attribute__((aligned(64)));

static int wait_bits(uint32_t address, uint32_t mask, uint32_t milliseconds)
{
    while (milliseconds--) {
        if ((Xil_In32(address) & mask) == mask)
            return 1;
        usleep(1000);
    }
    return 0;
}

/* Limpa CNN, FIFOs e DMA; a configuracao da camera e preservada. */
static int recover(void)
{
    Xil_Out32(CAM_CTRL, CTRL_DEFAULT);
    Xil_Out32(RESET_GPIO, 0);
    Xil_Out32(S2MM_DMACR, 4);
    usleep(1000);
    Xil_Out32(RESET_GPIO, 1);
    if (Xil_In32(S2MM_DMACR) & 4U)
        return 0;
    Xil_Out32(S2MM_DMACR, 1);
    Xil_Out32(CAM_CTRL, CTRL_DEFAULT | CTRL_CAMERA);
    return 1;
}

static int capture(void)
{
    uintptr_t address = (uintptr_t)packet;

    if (address > 0x7FFFFFFFU - (PACKET - 1U))
        return 0;
    Xil_DCacheFlushRange((INTPTR)packet, sizeof(packet));
    Xil_Out32(S2MM_DMASR, 0x7000);
    Xil_Out32(S2MM_DA, (uint32_t)address);
    Xil_Out32(S2MM_DA_MSB, (uint32_t)((uint64_t)address >> 32));
    Xil_Out32(S2MM_LENGTH, PACKET);            /* arma a recepcao antes do disparo */
    Xil_Out32(CAM_CTRL, CTRL_DEFAULT | CTRL_CAMERA | CTRL_TRIGGER);
    Xil_Out32(CAM_CTRL, CTRL_DEFAULT | CTRL_CAMERA);
    if (!wait_bits(S2MM_DMASR, 0x1000, 1000))  /* IOC */
        return 0;
    Xil_DCacheInvalidateRange((INTPTR)packet, sizeof(packet));
    return Xil_In32(S2MM_LENGTH) == PACKET;
}

int main(void)
{
    static const char shade[] = " .:-=+*#%@";
    uint32_t status, frames;
    unsigned int i;

    if (!wait_bits(CAM_STATUS, 1, 2000))
        xil_printf("Configuracao nao terminou: confira o bitstream\r\n");
    status = Xil_In32(CAM_STATUS);
    xil_printf("PID da camera: %s\r\n", (status & 2) ? "OK (0x76)" : "SEM RESPOSTA (SIOC/SIOD/VCC/pull-up)");
    frames = (status >> 8) & 0xFF;
    usleep(1000000);
    frames = (((Xil_In32(CAM_STATUS) >> 8) & 0xFF) - frames) & 0xFF;
    xil_printf("Quadros por segundo: %d (esperado: cerca de 15)\r\n", (int)frames);

    while (1) {
        if (!recover()) {
            xil_printf("DMA nao saiu do reset\r\n");
            return 1;
        }
        if (!capture()) {
            xil_printf("Sem quadro. status=0x%08x dmasr=0x%08x\r\n",
                       (unsigned int)Xil_In32(CAM_STATUS), (unsigned int)Xil_In32(S2MM_DMASR));
        } else {
            for (i = 0; i < 784; i++)
                xil_printf("%c%c%s", shade[packet[i] * 9U / 255U], shade[packet[i] * 9U / 255U],
                           (i % 28 == 27) ? "\r\n" : "");
            status = Xil_In32(CAM_STATUS);
            xil_printf("classe=%d%s  Y min=%d max=%d\r\n\r\n", packet[784] & 0x0F,
                       (packet[784] & 0x80) ? " (ignorar: pouco contraste)" : "",
                       (int)((status >> 16) & 0xFF), (int)(status >> 24));
        }
        usleep(500000);
    }
}
