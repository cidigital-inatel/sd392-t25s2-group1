# ISSUE-001: QEMU em modo `--kernel` fica sem saída após o PMU

| Campo | Valor |
|---|---|
| **Status** | Contornado (workaround validado). Causa raiz **não determinada** |
| **Severidade** | Média: bloqueia o boot por SD virtual no QEMU; não afeta a imagem para a placa |
| **Componente** | `petalinux-boot qemu --kernel` (QEMU 8.1.0 do PetaLinux 2024.2) |
| **Data** | 2026-11-30 |
| **Ambiente** | Windows + WSL2 (Ubuntu 22.04), PetaLinux 2024.2, projeto `zcu102_cnn` |

## 1. Sintoma

Ao rodar `petalinux-boot qemu --kernel`, a saída para logo após as mensagens do firmware do PMU e
nada mais aparece (nem o banner do U-Boot):

```
(qemu) PMU Firmware 2024.2      Nov  5 2024   07:20:48
PMU_ROM Version: xpbr-v8.1.0-0
```

O comando `qemu-system-aarch64` não encerra e o terminal fica preso até `Ctrl+A X` ou `pkill`.

## 2. Evidências coletadas

1. A saída parou sempre no mesmo ponto, em **pelo menos 3 execuções**, inclusive após `pkill -f qemu-system`
   e reabrir o terminal.
2. O processo `qemu-system-aarch64` ficou entre **100% e 113% de CPU**, com o tempo de CPU subindo
   (de 0:50 para 3:20 em cerca de 3 minutos), mas com memória residente **constante** (583600 KB).
   Isso indica que ele está executando algo, sem avançar no boot.
3. O modo `--u-boot`, com o **mesmo** PMU, ATF e U-Boot, funciona e mostra o banner do U-Boot imediatamente.
   Logo, o XSA, o device tree, o PMU firmware e o U-Boot não são a causa direta.
4. A imagem `.wic` foi verificada (`scripts/05_verify_wic.sh`): partições corretas e arquivos presentes
   (`BOOT.BIN`, `boot.scr`, `Image`, `system.dtb` na partição 1; rootfs completo na partição 2).
   Não é um problema de imagem corrompida ou incompleta.
5. Diferenças entre os dois comandos do QEMU (conferidas nas linhas `[INFO] qemu-system-aarch64 ...`):

   | Parâmetro | `--kernel` | `--u-boot` |
   |---|---|---|
   | `-boot mode=5` (SD) | sim | não |
   | `-drive if=sd,index=1,file=...wic` | sim | não |
   | loader do `Image` em `0x200000` | sim | não |
   | loader do `boot.scr` em `0x20000000` | sim | não |

   Antes de iniciar, o PetaLinux também redimensiona o `.wic` (`Image resized`), de 6 GB para uma
   potência de 2 (8 GB).

## 3. Causa

**Não determinada.** Hipóteses ainda **não testadas**:

- **H1:** o modo de boot SD (`-boot mode=5`) altera o fluxo de inicialização no QEMU e impede o U-Boot de imprimir.
- **H2:** o cartão virtual grande (`.wic` redimensionado para 8 GB) deixa o QEMU muito lento ou preso em alguma operação.
- **H3:** interação entre o `boot.scr` carregado na memória e o U-Boot nesse modo.

## 4. Solução (workaround validado)

Subir até o U-Boot e carregar o kernel, o device tree e o rootfs por TFTP. O rootfs roda na RAM
(initramfs), sem usar o cartão SD.

**Preparação (terminal do WSL):**

```bash
cd ~/zcu102_cnn
sudo mkdir -p /tftpboot && sudo chown $USER /tftpboot
cp images/linux/{Image,system.dtb,rootfs.cpio.gz.u-boot} /tftpboot/
pkill -f qemu-system
petalinux-boot qemu --u-boot
```

O comando precisa ser executado **dentro da pasta do projeto** (senão: `You are not inside a PetaLinux project`).
Ao ver `Hit any key to stop autoboot`, pressione uma tecla para evitar a longa sequência de tentativas de TFTP.

**No prompt `ZynqMP>` (console do QEMU, não o terminal do WSL):**

```
setenv ipaddr 10.0.2.15
tftpboot 0x200000 Image
tftpboot 0x100000 system.dtb
tftpboot 0x10000000 rootfs.cpio.gz.u-boot
setenv bootargs "earlycon console=ttyPS0,115200 clk_ignore_unused"
booti 0x200000 0x10000000 0x100000
```

O Linux sobe até o `login:` (usuário `petalinux`). Os três arquivos devem ser carregados **antes** do `booti`.

Atalho: `make tftp && make qemu`.

## 5. Verificação

- Aparece o prompt `login:` e o login funciona.
- `ls /proc/device-tree/pl-bus/` mostra `dma@a0000000` e `gpio@a0010000`.
- `ls /sys/bus/platform/drivers/xilinx-vdma/` mostra `a0000000.dma`.

## 6. Limitações do workaround

- O rootfs roda em RAM (initramfs). O **caminho de boot por SD não é validado** no QEMU.
  Esse caminho só será confirmado gravando o `.wic` e testando na ZCU102.
- O QEMU não emula a PL: o DMA e o GPIO do design aparecem no device tree, mas não respondem.

## 7. Próximos passos (opcionais, para encontrar a causa)

1. Gerar um `.wic` menor (`petalinux-package wic --size 512M,2G`) e repetir `--kernel` (testa H2).
2. Comparar a linha de comando completa do QEMU entre os dois modos, alterando um parâmetro por vez (testa H1 e H3).

## 8. Erros secundários observados na mesma sessão

| Mensagem | Causa | Correção |
|---|---|---|
| `[ERROR] You are not inside a PetaLinux project` | Comando rodado fora da pasta do projeto | `cd ~/zcu102_cnn` antes de `petalinux-boot` |
| `Wrong Ramdisk Image Format` / `Ramdisk image is corrupt or invalid` | Só o `Image` foi carregado; o rootfs não estava em `0x10000000` | Carregar `Image`, `system.dtb` e `rootfs.cpio.gz.u-boot` antes do `booti` |
| `Unknown command 'tpboot'` | Erro de digitação no U-Boot | Digitar `tftpboot` |
| `TFTP error: 'File not found'` repetido no autoboot | `/tftpboot` inexistente ou vazio | Criar a pasta e copiar os arquivos |
| `Command 'setenv' not found` no WSL | Comando do U-Boot digitado no terminal do WSL | Digitar no console do QEMU (`ZynqMP>`) |
| `dtc ... No such file or directory` dentro do QEMU | Comando do WSL digitado no Linux emulado (os arquivos do build não existem lá) | Rodar no terminal do WSL |
