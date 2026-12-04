# Build PetaLinux 2024.2 para ZCU102 com acelerador CNN (MNIST)

> Os passos descritos aqui estão automatizados em `scripts/` (veja o `README.md` da raiz).

Relatório do fluxo de build e da validação em QEMU de uma imagem PetaLinux para a **ZCU102**, a partir de um XSA do Vivado 2024.2 que contém um acelerador de CNN (MNIST) conectado por AXI DMA.

- **Data:** novembro de 2026
- **Host:** Windows + WSL2 (Ubuntu)
- **Alvo:** Xilinx ZCU102 (Zynq UltraScale+ `xczu9eg`)
- **Status:** imagem gerada e validada no QEMU; **teste do acelerador na placa real pendente**

---

## 1. Hardware (XSA)

Arquivo: `zcu102_cnn_mnist.xsa` (gerado no Vivado 2024.2, board preset `xilinx.com:zcu102:3.4`, bitstream incluído).

| IP | Endereço | Função |
|---|---|---|
| `axi_dma_0` | `0xA0000000` (64 KB) | AXI DMA: leva dados à CNN (MM2S) e recebe o resultado (S2MM) |
| `cnn_reset_gpio` | `0xA0010000` | AXI GPIO de 1 bit que controla o reset da CNN |
| `zcu102_cnn_mnist_axis_0` | sem registradores | CNN, interface somente AXI-Stream (entra/sai por dois `axis_data_fifo`) |

**Reset da CNN.** O bit do GPIO passa por uma porta AND (`cnn_stream_reset`) com o reset de sistema do PS. O reset é **ativo em nível baixo**:

- GPIO = `1` (padrão após carregar o bitstream): CNN liberada.
- GPIO = `0`: CNN e FIFOs em reset.

Como a CNN não tem interface de registradores, ela não aparece no device tree. Todo o acesso é feito pelo DMA e pelo GPIO.

---

## 2. Ambiente

| Item | Valor |
|---|---|
| PetaLinux | 2024.2 (deve coincidir com a versão do Vivado) |
| Instalador | `petalinux-v2024.2-11062026-installer.run` |
| Instalação | `~/tools/Xilinx/PetaLinux` |
| Projeto | `~/zcu102_cnn` (template `zynqMP`) |
| QEMU | 8.1.0 (fork Xilinx, incluso no PetaLinux) |

Observações do ambiente:

- O PetaLinux exibiu `[WARNING] This is not a supported OS`. Mesmo assim o build concluiu. O 2024.2 tem suporte oficial a Ubuntu 20.04/22.04.
- **O projeto precisa ficar no sistema de arquivos do Linux (`~/`), nunca em `/mnt/c/...`.**
- Carregar o ambiente: `source ~/tools/Xilinx/PetaLinux/settings.sh`.

---

## 3. Build

### 3.1 Criar o projeto e importar o hardware

```bash
mkdir -p ~/xsa
cp /mnt/c/Users/<usuario>/Downloads/zcu102_cnn_mnist.xsa ~/xsa/

source ~/tools/Xilinx/PetaLinux/settings.sh
cd ~
petalinux-create project --template zynqMP --name zcu102_cnn
cd zcu102_cnn
petalinux-config --get-hw-description=$HOME/xsa
```

O argumento de `--get-hw-description` é o **diretório** que contém o XSA.

### 3.2 Configuração (menu do `petalinux-config`)

- **DTG Settings → MACHINE_NAME:** `zcu102-rev1.0`
- **Image Packaging Configuration → Root filesystem type:** EXT4 (SD/eMMC/SATA/USB)

### 3.3 Compilar

```bash
petalinux-build
```

Artefatos gerados em `images/linux/`: `Image`, `image.ub`, `system.dtb`, `u-boot.elf`, `zynqmp_fsbl.elf`, `pmufw.elf`, `bl31.elf`, `boot.scr`, `rootfs.ext4`, `rootfs.tar.gz`, `rootfs.cpio.gz.u-boot`, entre outros.

### 3.4 Gerar o BOOT.BIN (passo manual)

Na 2024.2 o `petalinux-build` **não** gerou o `BOOT.BIN` nem copiou o bitstream para `images/linux`. O bitstream foi extraído do XSA:

```bash
cd ~/zcu102_cnn
unzip -o ~/xsa/zcu102_cnn_mnist.xsa zcu102_cnn_mnist.bit -d images/linux/
cp images/linux/zcu102_cnn_mnist.bit images/linux/system.bit

petalinux-package boot --u-boot --fpga images/linux/system.bit --force
```

### 3.5 Gerar a imagem de cartão SD (.wic)

```bash
petalinux-package wic --bootfiles "BOOT.BIN Image boot.scr system.dtb"
```

Resultado: `images/linux/petalinux-sdimage.wic` (cerca de 6 GB).

**Conferência do conteúdo da imagem** (feita no WSL):

```bash
fdisk -l petalinux-sdimage.wic
mdir -i petalinux-sdimage.wic@@4096
debugfs -R "ls /" "petalinux-sdimage.wic?offset=2147487744"
```

| Partição | Tamanho | Conteúdo verificado |
|---|---|---|
| 1 (FAT32, boot) | 2 GB | `BOOT.BIN` (~28 MB), `boot.scr`, `Image`, `system.dtb` |
| 2 (ext4, root) | 4 GB | rootfs completo (`bin`, `etc`, `lib`, `usr`, `home`, `var`...) |

Gravação em cartão: balenaEtcher ou Rufus no Windows. O cartão precisa ter pelo menos 8 GB.

---

## 4. Simulação no QEMU

### 4.1 Boot pelo U-Boot com TFTP (método validado)

```bash
sudo mkdir -p /tftpboot && sudo chown $USER /tftpboot
cp ~/zcu102_cnn/images/linux/{Image,system.dtb,rootfs.cpio.gz.u-boot} /tftpboot/

cd ~/zcu102_cnn
petalinux-boot qemu --u-boot
```

No prompt `ZynqMP>` (console do QEMU, **não** o terminal do WSL):

```
setenv ipaddr 10.0.2.15
tftpboot 0x200000 Image
tftpboot 0x100000 system.dtb
tftpboot 0x10000000 rootfs.cpio.gz.u-boot
setenv bootargs "earlycon console=ttyPS0,115200 clk_ignore_unused"
booti 0x200000 0x10000000 0x100000
```

O sistema sobe até o login (`petalinux`, senha definida no primeiro acesso). Sair do QEMU: `Ctrl+A` e depois `X`.
O servidor TFTP é embutido no QEMU (`10.0.2.2`) e serve a pasta `/tftpboot` do WSL.
O rootfs roda na RAM (initramfs): o **boot por cartão SD não é exercitado** nesse modo.

### 4.2 Boot por SD virtual (`--kernel`): sem saída

`petalinux-boot qemu --kernel` ficou sem saída logo após `PMU_ROM Version`, em todas as tentativas.
A causa não foi determinada. Detalhes, evidências, hipóteses e workaround em
[ISSUE-001](issues/ISSUE-001-qemu-kernel-sem-saida.md).

Outros pontos:

- O QEMU redimensiona o `petalinux-sdimage.wic` em `images/linux` para uma potência de 2 ("Image resized").
  Não grave no cartão o `.wic` usado no QEMU; regenere com `petalinux-package wic`.
- Antes de repetir um teste, limpar processos antigos: `pkill -f qemu-system`.
- A emulação do ARM no WSL2 é lenta (sem KVM).

### 4.3 Limitação importante

O QEMU emula apenas o **PS**. **A lógica programável (PL) não existe na simulação.** O DMA e o GPIO aparecem no
device tree e têm driver associado, mas seus registradores não respondem. O QEMU valida kernel, device tree,
rootfs e software de aplicação; **o funcionamento da CNN só pode ser testado na placa**.

---

## 5. Resultados da inspeção (dentro do Linux emulado, iniciado pelo método 4.1)

### 5.1 PL: device tree e drivers

Nó da PL no device tree: `/proc/device-tree/pl-bus/` (contém somente `dma@a0000000` e `gpio@a0010000`).

| Nó | `compatible` | Driver (via `/sys`) | Observação |
|---|---|---|---|
| `dma@a0000000` | `xlnx,axi-dma-7.1` | `xilinx-vdma` | `dmesg`: *Xilinx AXI DMA Engine Driver Probed!!* |
| `gpio@a0010000` | `xlnx,axi-gpio-2.0` | `gpio-xilinx` | 1 bit, saída, `dout-default = 1` |

Parâmetros do AXI DMA (do device tree):

| Parâmetro | Valor | Implicação |
|---|---|---|
| `reg` | `0xA0000000`, tamanho `0x10000` | 64 KB de registradores |
| Interrupções | SPI 89 (MM2S) e SPI 90 (S2MM) | |
| `xlnx,addrwidth` | 32 bits | buffers abaixo de 4 GB |
| `xlnx,sg-length-width` | 14 bits | no máximo 16383 bytes por transferência |
| Canal MM2S | `datawidth = 32` | entrada da CNN |
| Canal S2MM | `datawidth = 8` | saída da CNN |

O nó não tem a propriedade `xlnx,include-sg`, o que sugere modo **Direct Register** (sem scatter-gather). Isso é uma inferência ainda não confirmada no hardware do XSA.

O canal de DMA da PL aparece em `/sys/class/dma/` como `dma0chan0` (MM2S) e `dma0chan1` (S2MM).

### 5.2 Periféricos do PS

Endereços base obtidos de `/proc/iomem` (os intervalos aparecem zerados para usuário comum) e drivers vistos em `/sys/bus/platform/drivers/`.

| Periférico | Endereço base | Driver |
|---|---|---|
| I2C0 / I2C1 | `0xFF020000` / `0xFF030000` | `cdns-i2c` (verificado) |
| CAN | `0xFF070000` | `xilinx_can` |
| GPIO do PS | `0xFF0A0000` | `zynq-gpio` |
| Ethernet (GEM) | `0xFF0E0000` | `macb` |
| SPI | `0xFF0F0000` | `cdns-spi` |
| SD/MMC | `0xFF170000` | `sdhci-arasan` |
| USB | `0xFE200000` / `0xFF9D0000` | `dwc3` |
| SATA | `0xFD0C0000` | `ahci-ceva` |
| DisplayPort | `0xFD4A0000` | `zynqmp-display` |

Verificado para o I2C0: `compatible = "cdns,i2c-r1p14"` (fabricante Cadence), link `driver -> cdns-i2c`, 400 kHz, com um expansor `ti,tca6416` no endereço I2C `0x20`. Os demais drivers da tabela foram associados pelo nome do dispositivo e pelos drivers carregados; para confirmar cada um, usar o link `driver` em `/sys/bus/platform/devices/<dispositivo>/`.

### 5.3 Memória e kernel

| Item | Resultado |
|---|---|
| CMA | 256 MiB em `0x65200000` (abaixo de 4 GB) |
| Zona DMA32 | `0x0 – 0xFFFFFFFF` |
| IOMMU/SMMU | ativo (`strict mode` no `dmesg`): ponto a verificar se houver erros de DMA na placa |
| `CONFIG_XILINX_DMA` | `y` |
| `CONFIG_UIO` | `y` |
| `CONFIG_DMABUF_HEAPS_CMA` | `y` |
| `CONFIG_UDMABUF` | **não definido** |
| `/dev/dma_heap/` | `system` e `reserved` (somente root) |
| UIO existentes | 4 × `axi-pmon` do PS; **nenhum UIO** para o DMA ou o GPIO da PL |

O heap `reserved` devolve um descritor de arquivo (dma-buf) **sem o endereço físico**, que o DMA em modo Direct Register exige. Por isso ele não resolve sozinho.

### 5.4 Ferramentas e rede

| Item | Estado |
|---|---|
| `devmem`, `busybox`, `dtc`, `sshd` | presentes |
| `python3`, `gcc` | **ausentes** (aplicação deve ser compilada cruzada no WSL) |
| `/dev/mem` | presente |
| Interface Ethernet | `end0` (não `eth0`), IP `10.0.2.15` por DHCP (rede virtual do QEMU) |

O `dtc` no próprio Linux emulado gera o device tree em uso: `dtc -I fs -O dts /proc/device-tree` (2624 linhas, contra 2621 do `system.dtb` do build; o U-Boot acrescenta nós em tempo de boot).

---

## 6. Problemas encontrados e soluções

| Problema | Causa | Solução |
|---|---|---|
| Caminho de instalação inexistente (`~/petalinux/2024.2/settings.sh`) | PetaLinux foi instalado em `~/tools/Xilinx/PetaLinux` | Localizar com `find ~ -name settings.sh` e criar alias no `~/.bashrc` |
| `petalinux-package wic` não aceita `--disk-name` | Opção de versões antigas | Usar `-h`; na 2024.2 o comando é `petalinux-package wic --bootfiles "..."` |
| `BOOT.BIN was not found` ao gerar o wic | Build da 2024.2 não gera o `BOOT.BIN` | `petalinux-package boot --u-boot --fpga ... --force` |
| Bitstream ausente em `images/linux` | Não é copiado automaticamente | Extrair o `.bit` do XSA com `unzip` |
| Autoboot do U-Boot em `File not found` (TFTP) | Pasta `/tftpboot` inexistente no WSL | Criar a pasta e copiar `Image`, `system.dtb` e rootfs |
| Comandos do U-Boot ou do `dtc` "não encontrados" | Digitados no terminal do WSL em vez do console do QEMU (ou o inverso) | Separar os dois terminais: WSL (`mathe@...`) e Linux emulado (`zcu102cnn:~$`) |
| Boot por SD virtual (`--kernel`) sem saída após `PMU_ROM Version` | Não determinada (ver [ISSUE-001](issues/ISSUE-001-qemu-kernel-sem-saida.md)) | Boot pelo U-Boot com TFTP (seção 4.1) |
| `Wrong Ramdisk Image Format` no `booti` | Só o `Image` foi carregado | Carregar `Image`, `system.dtb` e o rootfs antes do `booti` |
| `You are not inside a PetaLinux project` | `petalinux-boot` fora da pasta do projeto | `cd ~/zcu102_cnn` |
| `Device "eth0" does not exist` | Nome da interface é `end0` no systemd mais novo | Usar `ip link` para descobrir o nome |

---

## 7. Pendências e próximos passos

1. **Regenerar o `BOOT.BIN` e o `.wic`** com o device tree atualizado (`make package`) antes de gravar o cartão.
2. **Escrever a aplicação da CNN** (compilação cruzada, `app/`) que programa o AXI DMA (Direct Register), controla o
   reset da CNN pelo GPIO e lê o resultado, respeitando o limite de 16383 bytes por transferência.
3. **Gravar o cartão SD e testar na ZCU102** (SW6 em modo SD, console serial a 115200 8N1). Esse também será o
   primeiro teste do boot por SD, que não foi validado no QEMU.
4. Confirmar no XSA se o DMA está sem scatter-gather.
5. Na placa, verificar erros de IOMMU/SMMU no `dmesg` caso as transferências de DMA falhem.
6. Testar SSH/`scp` pela interface `end0` para enviar a aplicação e as imagens de teste.
7. Investigar a causa do modo `--kernel` sem saída (ISSUE-001), se o boot por SD no QEMU for necessário.

---

## 8. Referências rápidas

```bash
# ambiente
source ~/tools/Xilinx/PetaLinux/settings.sh

# build
cd ~/zcu102_cnn && petalinux-build

# imagem de SD
petalinux-package boot --u-boot --fpga images/linux/system.bit --force
petalinux-package wic --bootfiles "BOOT.BIN Image boot.scr system.dtb"

# QEMU
petalinux-boot qemu --kernel      # SD virtual (sem saída: ver ISSUE-001)
petalinux-boot qemu --u-boot      # método validado (TFTP manual)
pkill -f qemu-system              # limpar processos antigos
```
