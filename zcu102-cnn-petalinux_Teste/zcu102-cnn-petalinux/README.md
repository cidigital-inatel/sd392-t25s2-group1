# zcu102-cnn-petalinux

Fluxo reproduzível para gerar uma imagem **PetaLinux 2024.2** para a **ZCU102** a partir de um XSA
do Vivado 2024.2 com um acelerador de CNN (MNIST) conectado por AXI DMA, e validá-la no QEMU.

> Status: imagem gerada e validada no QEMU. O teste do acelerador na placa real está pendente
> (o QEMU não emula a lógica programável).

## Estrutura

```
.
├── config.env                 # variáveis centrais (caminhos, tamanhos)
├── Makefile                   # atalhos: make build, make package, ...
├── hw/                        # descrição do hardware (XSA, mapa de endereços)
├── app/                       # compilação cruzada ARM64 e mapa de hardware (cnn_hw.h)
├── scripts/
│   ├── lib.sh                 # funções comuns
│   ├── 00_check_env.sh        # pré-requisitos (WSL2, Ubuntu, disco, ferramentas)
│   ├── 01_create_project.sh   # cria o projeto e importa o XSA
│   ├── 02_configure.sh        # menu do petalinux-config (ajustes manuais)
│   ├── 03_build.sh            # petalinux-build
│   ├── 04_package.sh          # bitstream + BOOT.BIN + .wic
│   ├── 05_verify_wic.sh       # confere partições e arquivos do .wic
│   ├── 06_tftp_setup.sh       # pasta /tftpboot para o QEMU
│   ├── 07_qemu.sh             # QEMU (kernel | uboot)
│   ├── 08_dump_dts.sh         # converte e inspeciona o device tree
│   ├── 09_build_app.sh        # compila app/ (cross) e publica no TFTP
│   └── target/qemu_inspect.sh # roda DENTRO do Linux do QEMU/placa
└── docs/
    ├── relatorio_build_zcu102.md
    ├── qemu_uboot_comandos.md
    └── issues/                # registro de problemas (ISSUE-001...)
```

## Requisitos

- Windows com WSL2 e Ubuntu 22.04 (ou 20.04). O 2024.2 não suporta oficialmente o 24.04.
- PetaLinux 2024.2 instalado (padrão: `~/tools/Xilinx/PetaLinux`).
- ~100 GB livres e 16 GB de RAM recomendados.
- O projeto PetaLinux fica **fora** deste repositório e **nunca** em `/mnt/c`.
- Pacotes: `sudo apt install -y unzip fdisk mtools e2fsprogs device-tree-compiler gcc-aarch64-linux-gnu`.

## Uso rápido

```bash
# 1. ajuste config.env (ou crie config.local.env) e coloque o XSA em XSA_FILE
make check
make project       # cria o projeto e importa o XSA
make config        # ajustes manuais: MACHINE_NAME=zcu102-rev1.0 e rootfs EXT4
make build         # compila (1 a 3 horas na primeira vez)
make package       # BOOT.BIN + petalinux-sdimage.wic
make verify        # confere o conteúdo do .wic
make app           # compila os programas de app/ (requer gcc-aarch64-linux-gnu)
make tftp && make qemu         # método validado: U-Boot + TFTP (comandos em docs/qemu_uboot_comandos.md)
# make qemu-sd                 # SD virtual: fica sem saída (docs/issues/ISSUE-001...)
```

Gravação do cartão: copie o `.wic` para o Windows e use balenaEtcher ou Rufus
(cartão de pelo menos 8 GB; use `WIC_SIZE` para reduzir a imagem).

## Estado

- Validado no QEMU: build, device tree e drivers da PL.
- Pendente: regenerar `BOOT.BIN`/`.wic` (`make package`) e testar o DMA e a CNN na placa.
- Histórico: `CHANGELOG.md`.

## Limitações conhecidas

- O QEMU emula só o PS. O DMA e o GPIO da PL aparecem no device tree, mas não respondem.
- A imagem não inclui `python3` nem `gcc`: a aplicação deve ser compilada de forma cruzada.
- `petalinux-boot qemu --kernel` (SD virtual) ficou sem saída: ver `docs/issues/ISSUE-001-qemu-kernel-sem-saida.md`.
- Os detalhes de problemas e soluções estão em `docs/relatorio_build_zcu102.md`.
