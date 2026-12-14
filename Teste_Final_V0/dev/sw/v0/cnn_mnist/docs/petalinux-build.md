# Build PetaLinux 2024.2 e validação no QEMU da CNN MNIST (ZCU102)

Registro das adaptações feitas para compilar a imagem Linux do piloto `v0`
(CNN MNIST com AXI DMA) a partir do XSA entregue no repositório, dos testes no
QEMU e das correções encontradas (inclusive um bug no driver).

- Projeto PetaLinux de referência: `~/zcu102_teste` (criado só a partir do XSA, sem BSP)
- Repositório: `sd392-t25s2-group1-main` (copiado para `~/repo_teste`)
- Os caminhos `~/zcu102_teste` e `~/repo_teste` abaixo são os do ambiente em que o fluxo foi validado (Windows com WSL2).
- XSA: `dev/hw/v0/releases/zcu102_cnn_mnist.xsa`
  - SHA-256: `486fca0be0c6b9a42fba7b30ac4b7e2bcbbb5f973a92db6b1268543353da28ba`
  - Vivado 2024.2, `xczu9eg-ffvb1156-2-e`, bitstream embutido

## Resumo

| Item | Estado |
| --- | --- |
| Build PetaLinux do projeto a partir do XSA | Concluída |
| Integração (módulo, app, device tree, kernel cfg) na imagem | Conferida no host e no QEMU |
| Bug no instalador (`IMAGE_INSTALL`) | Corrigido no repositório |
| Bug no driver (máscara de DMA de 31 bits, sem `ZONE_DMA` no kernel) | Achado no QEMU e corrigido no repositório; confirmado por experimento |
| Boot no QEMU, device tree, drivers, pesos e CNN em Python | Conferidos |
| Transferência real pelo DMA, CNN em RTL, `--self-test` com `PASS` | **Validado na ZCU102** (seção 7.7) |
| `BOOT.BIN` e `.wic` com o driver corrigido | Gerados e gravados no SD (seção 7.7) |

## Scripts

Os passos desta página estão automatizados em `dev/sw/v0/cnn_mnist/scripts/`
(rodar no Ubuntu/WSL; todos aceitam `--help`):

| Script | Para que serve |
| --- | --- |
| `build_petalinux.sh` | Cria o projeto a partir do XSA (se não existir), importa e confere o XSA, ajusta o rootfs para EXT4, instala a integração, compila e gera `BOOT.BIN` e `.wic`. Aceita `--sstate`, `--copy-wic`, `--no-build`, `--no-package` e `--dry-run`. Atenção: `--no-build` também pula o `BOOT.BIN` e o `.wic`; para só reempacotar, use os comandos da seção 7.7. |
| `verify_image.sh` | Confere no host, sem boot: configuração do projeto, driver (`DMA_BIT_MASK(32)`), conteúdo do rootfs, pesos contra os do RTL e device tree. Sai com código 1 se algo falhar. |
| `qemu_boot.sh` | Sobe o QEMU (`petalinux-boot qemu --u-boot`) e recusa rodar se a imagem de `/tftpboot` for diferente da do projeto ou se houver `bitbake` em execução. |
| `qemu_guest_checks.sh` | Roda **dentro** do Linux emulado ou da placa (`sh qemu_guest_checks.sh --qemu` ou `--board`, como root): probe do driver, device tree, drivers, kernel, app, CNN em Python, self-test e servidor web. |

Exemplo de uso completo:

```bash
cd sd392-t25s2-group1-main/dev/sw/v0/cnn_mnist/scripts
./build_petalinux.sh --project ~/zcu102_cnn_mnist --sstate ~/outro_projeto/build/sstate-cache \
                     --copy-wic /mnt/c/Users/<usuario>/Downloads
./verify_image.sh    --project ~/zcu102_cnn_mnist
./qemu_boot.sh       --project ~/zcu102_cnn_mnist      # depois, no Linux emulado: sudo -i
```

No Linux emulado, cole o conteúdo de `qemu_guest_checks.sh` no terminal serial (ou
copie o arquivo pela rede) e rode `sh qemu_guest_checks.sh --qemu`. Na ZCU102, use
`--board`: aí o self-test deve dar `PASS` e o servidor web deve classificar pela FPGA.

Os scripts foram verificados com `shellcheck` e exercitados com comandos
`petalinux-*` simulados, mas **não** foram executados de ponta a ponta pelos próprios
scripts numa instalação real do PetaLinux; o fluxo real foi feito manualmente, com
os mesmos comandos.

## 1. Ambiente

| Item | Valor |
| --- | --- |
| Sistema | Windows com WSL2, Ubuntu 22.04.5 LTS |
| Ferramenta | PetaLinux 2024.2 (instalado em `~/tools/Xilinx/PetaLinux`) |
| Memória do WSL | ~15 GB de RAM, 4 GB de swap |
| Pré-requisito extra | `gcc-multilib` (`sudo apt install -y gcc-multilib`) |
| Kernel da imagem | `6.6.40-xilinx-g2b7f6f70a62a` |

O PetaLinux avisa `This is not a supported OS` no Ubuntu 22.04. O aviso não
impediu a build.

## 2. Requisitos do projeto e como foram atendidos

| Requisito (README `dev/sw/v0/cnn_mnist`) | O que foi feito |
| --- | --- |
| Importar o XSA do piloto, que já contém o bitstream | `petalinux-config --silentconfig --get-hw-description=<XSA>` |
| FPGA Manager e device tree overlay desativados | Conferido em `project-spec/configs/config` (`# ... is not set`) |
| Rootfs EXT4 para cartão SD | Trocado de `INITRD` para `EXT4` (3.2) |
| Rootfs na 2ª partição do SD | `CONFIG_SUBSYSTEM_SDROOT_DEV="/dev/mmcblk0p2"` |
| Módulo de kernel `cnn_mnist_dma` na imagem | Recipe `cnn-mnist-dma` instalado e compilado (kernel 6.6.40) |
| Aplicação web e teste (`cnn-mnist-app`, `cnn-mnist-test`) | Recipe `cnn-mnist-app` instalado e compilado |
| Device tree ligando `axi_dma_0` ao driver e usando `cnn_reset_gpio` | `cnn-mnist.dtsi` incluído no `system-user.dtsi`; conferido no DTB e no QEMU (9.3) |
| Opções de kernel (`GPIOLIB`, `GPIO_XILINX`, `DEVTMPFS`) | Fragmento `cnn-mnist.cfg` via `linux-xlnx_%.bbappend`; conferido em `/proc/config.gz` (9.4) |
| Build com o mesmo orçamento de memória do hardware | `BB_NUMBER_THREADS = "1"` e `PARALLEL_MAKE = "-j 1"` |
| Driver funcional no kernel da imagem | Exigiu a correção da máscara de DMA (3.6) |

## 3. Adaptações

### 3.1 Projeto criado só pelo XSA (sem BSP)

O README sugere o BSP da ZCU102, mas o BSP não estava disponível. O projeto
foi criado com o template genérico, que gera a máquina
`zynqmp_generic_xczu9eg` a partir do XSA:

```bash
source ~/tools/Xilinx/PetaLinux/settings.sh
petalinux-create project --template zynqMP --name zcu102_teste
cd ~/zcu102_teste
petalinux-config --silentconfig --get-hw-description=<caminho do XSA>
```

### 3.2 Rootfs: INITRD para EXT4

O template vem com `CONFIG_SUBSYSTEM_ROOTFS_INITRD=y`. Para gravar a imagem
no SD foi preciso trocar para EXT4:

```bash
F=project-spec/configs/config
sed -i 's/^CONFIG_SUBSYSTEM_ROOTFS_INITRD=y/# CONFIG_SUBSYSTEM_ROOTFS_INITRD is not set/; s/^# CONFIG_SUBSYSTEM_ROOTFS_EXT4 is not set/CONFIG_SUBSYSTEM_ROOTFS_EXT4=y/' "$F"
petalinux-config --silentconfig
```

O `silentconfig` preencheu `CONFIG_SUBSYSTEM_SDROOT_DEV="/dev/mmcblk0p2"`.

### 3.3 Correção do instalador (`install_in_petalinux.sh`)

**Problema.** O instalador escrevia no `petalinuxbsp.conf`:

```
IMAGE_INSTALL:append = " kernel-module-cnn-mnist-dma cnn-mnist-app"
```

O BitBake só conhece o nome `kernel-module-*` depois de compilar o `.ko`.
Assim, o recipe do módulo nunca era construído e o `do_rootfs` falhava com:

```
Error: Unable to find a match: kernel-module-cnn-mnist-dma
```

**Correção.** Usar o nome do recipe, que força a compilação do módulo:

```
IMAGE_INSTALL:append = " cnn-mnist-dma cnn-mnist-app"
```

Aplicada no instalador antes de executá-lo:

```bash
sed -i 's/ kernel-module-cnn-mnist-dma cnn-mnist-app"/ cnn-mnist-dma cnn-mnist-app"/' \
    dev/sw/v0/cnn_mnist/install_in_petalinux.sh
```

### 3.4 Dependência de build no recipe do app

O app tem `RDEPENDS` em `kernel-module-cnn-mnist-dma`, mas não tinha
`DEPENDS`, o que gerava o QA warning
`rdepends on kernel-module-cnn-mnist-dma, but it isn't a build dependency`.
Foi adicionado em `cnn-mnist-app_1.0.bb`:

```
DEPENDS = "cnn-mnist-dma"
```

### 3.5 Cache de sstate local

A primeira build de um projeto novo consulta milhares de objetos no servidor
da AMD e fica muito tempo sem escrever no log (10 a 20 minutos). Para reduzir
o tempo, foi apontado o cache do projeto anterior (`~/zcu102_cnn`, 2,6 GB):

```bash
sed -i 's|^CONFIG_YOCTO_LOCAL_SSTATE_FEEDS_URL=.*|CONFIG_YOCTO_LOCAL_SSTATE_FEEDS_URL="/home/mathe/zcu102_cnn/build/sstate-cache"|' \
    project-spec/configs/config
petalinux-config --silentconfig
```

O cache de rede da AMD continuou ativo para o que faltasse.

### 3.6 Correção do driver: máscara de DMA de 32 bits

**Sintoma (no QEMU).** O módulo carregava no boot, casava com o nó
`a0000000.dma`, mas o probe falhava e o `/dev/cnn_mnist` não era criado:

```
cnn_mnist_dma: probe of a0000000.dma failed with error -5
```

**Causa.** O `probe` chamava:

```c
ret = dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(31));
```

O kernel da imagem foi compilado **sem `ZONE_DMA`** (`# CONFIG_ZONE_DMA is not set`,
só `ZONE_DMA32`; o `/proc/zoneinfo` só tem as zonas `DMA32`, `Normal` e
`Movable`). Sem `ZONE_DMA`, o kernel só aceita máscaras de DMA de 32 bits ou
mais para alocação direta e devolve `-EIO` (`-5`) para uma máscara de 31 bits.

**Evidências que levaram a essa causa:**
- O `gpio-xilinx` usa o mesmo clock (`zynqmp_clk 71`) e fez probe sem problema;
  se o GPIO tivesse falhado, o driver imprimiria `reset GPIO unavailable`, e a
  mensagem não apareceu.
- O `-5` (`-EIO`) não é o `-110` (`-ETIMEDOUT`) dos polls dos registradores do
  DMA, então a falha ocorre antes de qualquer acesso a eles.

**Correção.** Em `driver/cnn_mnist_dma.c`, linha 215:

```c
ret = dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(32));
```

Com 32 bits, o `dma_alloc_coherent` usa a zona `DMA32` (endereços abaixo de
4 GB). Na ZCU102, a DDR abaixo de 4 GB é só a região baixa (`0` a
`0x7fffffff`, 2 GB), que é a faixa que a PL enxerga. Então a restrição de
2 GB do projeto continua valendo na prática.

**Experimento que confirmou.**

```bash
F=project-spec/meta-user/recipes-modules/cnn-mnist-dma/files/cnn_mnist_dma.c
cp "$F" "$F.orig"
sed -i 's/DMA_BIT_MASK(31)/DMA_BIT_MASK(32)/' "$F"
petalinux-build
```

| | Máscara de 31 bits | Máscara de 32 bits |
| --- | --- | --- |
| `dmesg` | `probe of a0000000.dma failed with error -5` | `ready: /dev/cnn_mnist, input=784 bytes, output=1 byte` |
| `/dev/cnn_mnist` | não existe | existe (`crw-rw---- root root`, minor 124) |

Como o kernel e o mapa de memória da imagem são os mesmos, o driver original
**provavelmente falharia do mesmo jeito na ZCU102**. A correção ainda precisa
ser confirmada na placa.

## 4. Fluxo executado

O `scripts/build_petalinux.sh` faz tudo isto; os comandos abaixo mostram o que ele executa.

```bash
# 1. repositório no disco do WSL (mais rápido que /mnt/c)
cp -r /mnt/c/Users/mathe/Downloads/sd392-t25s2-group1-main ~/repo_teste
(cd ~/repo_teste/sd392-t25s2-group1-main/dev/hw/v0/releases && sha256sum -c SHA256SUMS)

# 2. projeto novo e XSA
source ~/tools/Xilinx/PetaLinux/settings.sh
petalinux-create project --template zynqMP --name zcu102_teste
cd ~/zcu102_teste
petalinux-config --silentconfig --get-hw-description=~/repo_teste/sd392-t25s2-group1-main/dev/hw/v0/releases/zcu102_cnn_mnist.xsa
sha256sum project-spec/hw-description/system.xsa     # deve ser 486fca0b...da28ba

# 3. rootfs EXT4 (3.2) e sstate local (3.5)

# 4. instalador corrigido (3.3 e 3.4)
bash ~/repo_teste/sd392-t25s2-group1-main/dev/sw/v0/cnn_mnist/install_in_petalinux.sh ~/zcu102_teste

# 5. build
petalinux-build 2>&1 | tee ~/build_teste.log | tail -25

# 6. BOOT.BIN com o bitstream do XSA e imagem do SD
unzip -p <XSA> zcu102_cnn_mnist.bit > images/linux/zcu102_cnn_mnist.bit
petalinux-package boot --u-boot --fpga images/linux/zcu102_cnn_mnist.bit --force
petalinux-package wic --bootfiles "BOOT.BIN boot.scr Image system.dtb"

# 7. correção do driver (3.6) e nova build
petalinux-build
```

## 5. Resultado da build

- Primeira build: `Attempted 7116 tasks of which 6419 didn't need to be rerun and all succeeded`,
  `[INFO] Successfully built project`.
- Build depois da correção do driver: terminou com `Successfully built project`
  e copiou as imagens para `/tftpboot`.
- Único warning: `XSCT has been deprecated` (inofensivo no fluxo XSA do 2024.2).
- Pacotes em `build/tmp/deploy/rpm/`: `cnn-mnist-app`, `cnn-mnist-dma` e
  `kernel-module-cnn-mnist-dma-6.6.40-xilinx-...`.
- Artefatos em `images/linux/`: `BOOT.BIN`, `Image`, `system.dtb`, `rootfs.ext4`,
  `rootfs.cpio.gz.u-boot`, `petalinux-sdimage.wic` (6,1 GB).

## 6. Problemas encontrados e soluções

| Sintoma | Causa | Solução |
| --- | --- | --- |
| `Unable to find a match: kernel-module-cnn-mnist-dma` | `IMAGE_INSTALL` com nome de pacote em vez de recipe | Seção 3.3 |
| `Unable to get ...xsa: No Such File or Directory` | Zip extraído com pasta dentro de pasta | Usar `find` para achar o XSA |
| `ROOTFS_EXT4 is not set` após o menu | Template usa INITRD | Seção 3.2 |
| Build parada em `Checking sstate mirror object availability` | Consulta lenta ao servidor da AMD na 1ª build | Aguardar até ~20 min; usar sstate local (3.5) |
| `Unable to connect to bitbake server` | `pkill -f bitbake` deixou socket/lock antigo | `pkill -9 -f bitbake` e `rm -f build/bitbake.lock build/bitbake.sock` |
| `[ERROR] missing ... gcc-multilib` | Dependência do host ausente | `sudo apt install -y gcc-multilib` |
| `You are not inside a PetaLinux project` | Comando rodado fora do projeto | `cd ~/zcu102_teste` antes de `petalinux-boot` |
| Imagem do QEMU não mudou depois da edição do driver | A build tinha morrido (terminal fechado) e o QEMU lê `/tftpboot` | Refazer o `petalinux-build` e conferir a hora de `/tftpboot/rootfs.cpio.gz.u-boot` |
| `Permission denied: '/dev/cnn_mnist'` | Usuário `petalinux` sem acesso (dispositivo `0660`, root) | Rodar como root (`sudo -i`) |
| `TypeError: unsupported operand type(s) for /` | O script de teste passou `str` ao `CpuCnn`, que espera `Path` | Usar `CpuCnn(Path(...))` (o `web.py` já faz isso) |

Para cancelar uma build, usar `Ctrl+C` na janela dela e esperar encerrar, em vez
de `pkill`. Não subir o QEMU enquanto a build roda, porque ele lê o `/tftpboot`.

## 7. Validação no QEMU

### 7.1 Limites

O QEMU do PetaLinux **não emula a PL**: bitstream, AXI DMA, GPIO de reset e a
CNN em RTL não existem nele. Ele valida o software e a integração (boot, módulo,
device tree, pesos, app), mas não a classificação pela FPGA.

### 7.2 Verificações no host (sem boot)

```bash
cd ~/zcu102_teste
tar tzf images/linux/rootfs.tar.gz | grep -E "cnn_mnist_dma.ko|cnn-mnist|99-cnn|modules-load"
mkdir -p ~/rootfs_check
tar xzf images/linux/rootfs.tar.gz -C ~/rootfs_check --wildcards '*usr/share/cnn-mnist/*'
R=~/repo_teste/sd392-t25s2-group1-main
diff <(cd ~/rootfs_check/usr/share/cnn-mnist/weights && sha256sum *.mem) \
     <(cd $R/dev/hw/v0/src/rtl/cnn_mnist && sha256sum *.mem) && echo "PESOS IGUAIS"
dtc -I dtb -O dts images/linux/system.dtb -o ~/system_dump.dts 2>/dev/null
```

Resultado:
- `.ko` em `/usr/lib/modules/6.6.40-xilinx-.../updates/cnn_mnist_dma.ko`.
- Autoload em `/usr/lib/modules-load.d/cnn_mnist_dma.conf`.
- App em `/usr/bin/cnn-mnist-test` e `/usr/share/cnn-mnist/` (scripts, 16 arquivos
  `.mem` e vetores `1_0.bin`, `3_0.bin`).
- Service `cnn-mnist-web.service`, regra udev `99-cnn-mnist.rules` e preset
  `98-cnn-mnist-app.preset`.
- `PESOS IGUAIS`: os `.mem` da imagem são idênticos aos do RTL e do bitstream.

### 7.3 Como subir o QEMU

```bash
source ~/tools/Xilinx/PetaLinux/settings.sh
cd ~/zcu102_teste
petalinux-boot qemu --u-boot 2>&1 | tee ~/qemu_boot.log
```

- `petalinux-boot --qemu --kernel` (com o `.wic` anexado como SD) ficou mais de
  20 minutos sem saída depois do `PMU Firmware`, com o `qemu-system-aarch64` em
  ~100% de CPU e memória residente constante. A causa não foi identificada e o
  caminho não foi usado.
- `petalinux-boot qemu --u-boot` funcionou: o U-Boot não achou o `boot.scr`
  (`Wrong image format for "source"`) e caiu no boot por rede (TFTP em
  `/tftpboot`), carregando `Image`, `rootfs.cpio.gz.u-boot` (initramfs) e
  `system.dtb`.
- Consequência: o rootfs que rodou no QEMU foi o **initramfs**, com o mesmo
  conteúdo da imagem, e não o EXT4 do SD. O `.wic`, o `BOOT.BIN` e o `boot.scr`
  **não foram exercitados** no QEMU.
- Para sair do QEMU: `Ctrl+A` e depois `X`. O usuário padrão é `petalinux`
  (pede senha no primeiro login); para acessar o dispositivo, usar `sudo -i`.

### 7.4 Device tree

O XSA gera o `pl.dtsi` (XSCT, 07/12/2026) com o DMA e o GPIO. O projeto
sobrescreve o DMA com o `cnn-mnist.dtsi`:

```dts
&axi_dma_0 {
    compatible = "cidigital,cnn-mnist-dma-1.0";
    reset-gpios = <&cnn_reset_gpio 0 1>; /* GPIO_ACTIVE_LOW */
    /delete-property/ dma-coherent;
    status = "okay";
};
&cnn_reset_gpio { gpio-controller; #gpio-cells = <2>; status = "okay"; };
```

| Propriedade | `pl.dtsi` (XSA) | DTB final |
| --- | --- | --- |
| `dma@a0000000` `compatible` | `xlnx,axi-dma-7.1`, `xlnx,axi-dma-1.00.a` | `cidigital,cnn-mnist-dma-1.0` |
| `dma@a0000000` `reg` | `0xa0000000`, tamanho `0x10000` | igual |
| `dma@a0000000` `interrupts` | `0 89 4 0 90 4` | igual (`0x59`, `0x5a`) |
| `reset-gpios` | ausente | `<0x1c 0 1>` (ativo em baixo, `phandle 0x1c` = GPIO) |
| `gpio@a0010000` | `xlnx,axi-gpio-2.0`, `gpio-width = 1`, `dout-default = 1` | igual, com `gpio-controller` |
| Aliases | n/a | `axi_dma_0 = /pl-bus/dma@a0000000`, `cnn_reset_gpio = /pl-bus/gpio@a0010000` |

Observações:
- O contrato de endereços e reset bate com o `manifest.json` (DMA em
  `0xA0000000`; reset em `0xA0010000`, bit 0, ativo em baixo, valor `1` libera).
- O `/delete-property/ dma-coherent` não tem efeito: o `pl.dtsi` gerado não tem
  essa propriedade. É inofensivo.
- Os nós filhos `dma-channel@a0000000` e `dma-channel@a0000030` continuam no
  DTB; vêm do XSA e não atrapalham o driver do projeto.

No Linux emulado:
- `/proc/device-tree/pl-bus/dma@a0000000/compatible` = `cidigital,cnn-mnist-dma-1.0`.
- `reg` = `0xa0000000`, tamanho `0x10000`.
- `uevent` do `a0000000.dma`: `OF_COMPATIBLE_0=cidigital,cnn-mnist-dma-1.0`.

### 7.5 Drivers e configuração do kernel

| Item | Resultado |
| --- | --- |
| `modinfo cnn_mnist_dma` | `alias: of:N*T*Ccidigital,cnn-mnist-dma-1.0`, `vermagic: 6.6.40-xilinx-... SMP mod_unload aarch64` |
| `/sys/bus/platform/drivers/cnn_mnist_dma` | registrado |
| `a0010000.gpio/driver` | `gpio-xilinx` (bind feito) |
| `a0000000.dma/driver` | com a máscara de 31 bits: sem link (probe falhou); com 32 bits: `cnn_mnist_dma` |
| `CONFIG_GPIOLIB`, `CONFIG_GPIO_XILINX`, `CONFIG_DEVTMPFS` | `=y` (fragmento `cnn-mnist.cfg`) |
| `CONFIG_XILINX_DMA` | `=y`; não assume o DMA porque o `compatible` foi trocado |
| `CONFIG_ZONE_DMA` | **not set** (só `ZONE_DMA32=y`); origem do bug da seção 3.6 |

Ordem do `probe` do driver (`cnn_mnist_dma.c`):
1. `ioremap` dos registradores.
2. Pega o GPIO `reset` e o deixa em nível alto (CNN em reset).
3. Pega e liga os clocks do nó.
4. `dma_set_mask_and_coherent` e alocação dos buffers (784 e 1 byte).
5. Reset da CNN e dos dois FIFOs, esperando o fim do reset do DMA.
6. Registra o `misc` `/dev/cnn_mnist` e imprime `ready: ...`.

### 7.6 Resultados no QEMU

| Teste | Resultado |
| --- | --- |
| Boot até o login, kernel 6.6.40 | OK |
| Módulo autocarregado e casado com o nó do DMA | OK |
| Probe com a máscara de 31 bits | Falha `-5` (bug) |
| Probe com a máscara de 32 bits | OK: `ready: /dev/cnn_mnist, input=784 bytes, output=1 byte` |
| `cnn-mnist-test --self-test` como usuário comum | `Permission denied` (dispositivo `0660` root) |
| `cnn-mnist-test --self-test` como root | Timeout limpo: `transfer failed: tx=0x0 rx=0x0 timeout=-110` e `[Errno 110] Connection timed out` (esperado sem a PL) |
| `systemctl is-enabled cnn-mnist-web` | `disabled` (como o recipe define) |
| Pillow | 10.3.0 |
| CNN em Python da imagem | `1_0.bin` → 1 e `3_0.bin` → 3 (mesmas classes da simulação RTL) |
| `web.py --port 8080`, `GET /health` (driver com a máscara de 31 bits, sem `/dev/cnn_mnist`) | `200`, `{"device_present": false, "backend": "RTL"}` |
| `/health` com o driver corrigido | Na placa: `device_present: true` (seção 7.7) |

Mensagens de outros periféricos no `dmesg` (`xilinx-ams ETIMEDOUT`, `zynqmp-display`,
`ahci-ceva`, flash SPI, PHY Marvell) vêm do modelo do QEMU e não têm relação com o
projeto.

### 7.7 Validação na placa (ZCU102)

Em 2026-12-10 o `.wic` com o driver corrigido foi gerado, gravado no SD (BalenaEtcher, cartão de 8 GB ou mais, pois a imagem tem 6 GiB) e testado na ZCU102 (`SW6` em modo SD, serial a 115200).

Para só reempacotar sem recompilar (projeto já compilado), dentro do projeto e com o ambiente do PetaLinux carregado:

```bash
unzip -p dev/hw/v0/releases/zcu102_cnn_mnist.xsa zcu102_cnn_mnist.bit > images/linux/zcu102_cnn_mnist.bit
petalinux-package boot --u-boot --fpga images/linux/zcu102_cnn_mnist.bit --force
petalinux-package wic --bootfiles "BOOT.BIN boot.scr Image system.dtb"
```

Resultados, como root:

| Verificação | Resultado |
| --- | --- |
| `dmesg \| grep cnn_mnist` | `cnn_mnist_dma a0000000.dma: ready: /dev/cnn_mnist, input=784 bytes, output=1 byte` (sem erro -5) |
| `systemctl list-units \| grep cnn` | `a0000000.dma ... cnn_mnist.device loaded active plugged` |
| `mount \| grep " / "` | `/dev/mmcblk0p2 on / type ext4` |
| `cnn-mnist-test --self-test` | `PASS`: classes esperadas e obtidas 1, 3, 1, 3, sem timeout |
| `systemctl enable --now cnn-mnist-web.service` e `GET :8080/health` | `{"device_present": true, "backend": "RTL"}` |

Device tree efetiva na placa (`dtc -I fs -O dts /proc/device-tree`):

| Nó | Propriedade | Valor na placa | Confere com |
| --- | --- | --- | --- |
| `/pl-bus/dma@a0000000` | `compatible` | `cidigital,cnn-mnist-dma-1.0` | `cnn-mnist.dtsi` |
| | `reg` | `0xa0000000`, tamanho `0x10000` | `register_base` do manifesto |
| | `xlnx,addrwidth` | `0x20` (32 bits) | `address_bits` e máscara de DMA de 32 bits |
| | `reset-gpios` | `<0x1c 0x00 0x01>` (bit 0, ativo em nível baixo) | `cnn-mnist.dtsi` |
| | `status` | `okay` | |
| `dma-channel@a0000030` | `xlnx,datawidth` | `0x08` (S2MM de 8 bits) | saída de 1 byte |
| `/pl-bus/gpio@a0010000` | `phandle` | `0x1c` (alvo do `reset-gpios` do DMA) | |
| | `compatible` | `xlnx,axi-gpio-2.0`, `xlnx,xps-gpio-1.00.a` | XSA |
| | `reg` | `0xa0010000`, tamanho `0x10000` | `stream_reset.register_base` |
| | `gpio-controller`, `#gpio-cells` | presente, `<2>` | `cnn-mnist.dtsi` |
| | `xlnx,gpio-width`, `xlnx,all-outputs` | `1`, `1` (um bit de saída) | `gpio_bit: 0` |
| | `xlnx,dout-default` | `0x01` (reset desasserido no início, por ser ativo em nível baixo) | `active_low: true` |
| `/aliases` | `cnn_reset_gpio` | `/pl-bus/gpio@a0010000` | rótulo usado pelo `cnn-mnist.dtsi` |

O driver aparece ligado ao dispositivo: `/sys/bus/platform/devices/a0000000.dma/driver` aponta para `cnn_mnist_dma`.

Observação: na imagem da placa, o `find` não segue o link `/proc/device-tree`; use `/proc/device-tree/` (com a barra final), `/sys/firmware/devicetree/base` ou o `dtc`.

Observações:
- Sem `sudo`, o self-test falha com `Permission denied` em `/dev/cnn_mnist` (o nó é `0660 root`).
- O serviço leva alguns segundos para escutar; um teste imediato após o `enable --now` dá `Connection refused`.
- A imagem não inclui `curl`; use `python3 -c "import urllib.request; ..."`.
- A hora da placa é a do último build, pois não há RTC com bateria.
- A interface web foi aberta no Chrome do PC, com a placa e o PC no mesmo roteador (IP `192.168.60.144`, porta 8080), como mostra a captura abaixo.

#### Interface web na placa

![Interface web da CNN MNIST na ZCU102: dígito 7 desenhado, classe 7 na CPU e na FPGA, e o terminal da placa com o `ifconfig`](img/web-zcu102.png)

Medida única, com um dígito 7 desenhado na página e **Comparar inferências**:

| Execução | Classe | Tempo |
| --- | --- | --- |
| CPU (CNN em Python no Linux da ZCU102) | 7 | 90,391 ms |
| FPGA (RTL, inclui driver e DMA) | 7 | 0,417 ms |

As classes coincidem. A FPGA foi cerca de 217 vezes mais rápida nesta medida (90,391 / 0,417). É uma amostra de um único desenho; os tempos variam entre execuções e não substituem uma medição com vários dígitos. O terminal à direita mostra o `ifconfig` com `end0` em `192.168.60.144` e o link Ethernet de 1 Gbps (`macb ff0e0000.ethernet end0: Link is Up - 1Gbps/Full`); as mensagens `unable to generate target frequency: 125000000 Hz` do `macb` aparecem a cada subida do link e não impediram o funcionamento.

## 8. Próximos passos

Os itens 1, 3, 4 e 7 já foram executados (seção 7.7); ficam como roteiro para repetir em outra imagem.

1. **Regenerar a imagem com o driver corrigido** (o `.wic` gerado antes da correção
   ainda tem o módulo com a máscara de 31 bits):
   ```bash
   cd dev/sw/v0/cnn_mnist/scripts
   ./build_petalinux.sh --project ~/zcu102_teste --copy-wic /mnt/c/Users/<usuario>/Downloads
   ./verify_image.sh    --project ~/zcu102_teste     # todos os itens devem dar PASS
   ```
2. (Opcional) Repetir o QEMU: `./qemu_boot.sh -p ~/zcu102_teste` e, no Linux emulado,
   `sh qemu_guest_checks.sh --qemu`.
3. Gravar o `petalinux-sdimage.wic` no SD (BalenaEtcher) e dar boot na ZCU102
   (`SW6` em modo SD).
4. **Teste na placa**, como root:
   ```bash
   sh qemu_guest_checks.sh --board      # ou, à mão:
   dmesg | grep -iE "cnn|a0000000|gpio|clk"     # esperado: ready: /dev/cnn_mnist
   cnn-mnist-test --self-test                   # esperado: PASS, classes 1, 3, 1, 3
   systemctl enable --now cnn-mnist-web.service
   ```
   No navegador: `http://IP_DA_PLACA:8080`; o `/health` deve mostrar `"device_present": true`.
5. Se o probe falhar na placa, coletar `dmesg | grep -iE "cnn|a0000000|gpio|clk"`.
6. O boot automático pelo `boot.scr` do SD só será exercitado na placa; no QEMU o
   caminho com o `.wic` não foi concluído (7.3).
7. Feito: `petalinux_image_build` e `physical_board_test` do `manifest.json` (e do
   `release_hardware.py`) registram a build e o teste na placa.

## 9. Alterações incluídas neste conjunto de commits

| Commit | O que muda |
| --- | --- |
| `chore: fixa fim de linha LF ...` | `.gitattributes`: scripts, fontes e receitas com LF (evita `bad interpreter` quando o repositório é clonado no Windows) |
| `fix(driver): usa máscara de DMA de 32 bits ...` | `driver/cnn_mnist_dma.c` e a linha de memória DMA do README (seção 3.6) |
| `chore(release): atualiza allocation_mask_bits ...` | `manifest.json`, `release_hardware.py` e `SHA256SUMS`; o XSA e os relatórios não mudam |
| `fix(petalinux): instala o recipe cnn-mnist-dma ...` | `install_in_petalinux.sh` (com migração da linha antiga), `cnn-mnist-app_1.0.bb` (`DEPENDS`) e testes |
| `feat(scripts): automatiza build, verificação e teste no QEMU ...` | `scripts/*.sh` |
| `docs: documenta a build PetaLinux, a validação no QEMU e os scripts` | Esta página e as linhas de estado do README |

Pendências que **não** foram alteradas: o README principal ainda cita o BSP da ZCU102
(o fluxo por XSA com `--template zynqMP` está nesta página) e a causa da trava do
`petalinux-boot --kernel` com o `.wic` anexado ficou sem explicação.
