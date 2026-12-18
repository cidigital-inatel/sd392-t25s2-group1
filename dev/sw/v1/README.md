# Software embarcado da NPU v1

**Para YOLO11n com câmera**, siga o [roteiro da V1 GEMM16](../../../doc/zcu102-yolo-camera.md).
Ele instala os dois drivers, o plano do modelo e a interface web em um projeto
PetaLinux separado.

| O que testar | Versão da PL | Comando no Linux da placa |
| --- | --- | --- |
| Multiplicação do tile 4 × 4 | `0x00010000` ou `0x00010001` | `sudo npu-v1-test --device /dev/npu_tile --repeat 20` |
| GEMM16 com dados conhecidos | `0x00010001` | `sudo npu-gemm-test --device /dev/npu_tile` |
| YOLO11n sem câmera | `0x00010001` | `sudo pcb-self-test` |
| Comparar resoluções e colher logs | `0x00010001` | `sudo pcb-bench` ou `sudo pcb-bench --camera` |
| Interface web com OV7670 | `0x00010001` | `sudo pcb-web --size 640x480 --camera-device /dev/ov7670-frame --host 0.0.0.0` |

O [instalador completo](../camera/build_image.sh) da variante GEMM16 inclui
esses comandos. A interface web serve a porta 8081 e deve ficar na rede
isolada da bancada. O [guia do detector](yolo/README.md) descreve o plano NPZ
e a execução de um segundo grafo.

## V1 original

As instruções até o registro da bancada reproduzem o teste do tile 4 × 4.

O primeiro teste compara `C = A × B` na CPU com a resposta do tile INT8 da
PL. A ferramenta em Python usa o mesmo formato de entrada descrito no
[contrato de hardware](../../hw/v1/README.md#contrato-do-tile). O módulo
`npu_tile_dma` expõe `/dev/npu_tile`, usa os canais MM2S e S2MM do driver
AXI DMA do Linux, e aciona o GPIO de reset em caso de timeout.
O driver mapeia o controle da NPU em `0xA0020000`, escreve o programa
de uma instrução, prepara S2MM antes de MM2S e solicita `START`. A
interface de usuário `/dev/npu_tile` mantém o formato do teste matricial.

A referência Python, o empacotamento dos dados e o instalador foram
verificados localmente. O módulo compilou com headers Linux 6.8 x86-64.
A equipe compilou a imagem PetaLinux 2024.2 e executou o teste na ZCU102.
O resultado está registrado abaixo.

## No PC, sem placa

Na raiz do repositório, execute:

```bash
python3 dev/sw/v1/npu_tile.py
python3 -m unittest discover -s dev/sw/v1/tests -v
```

A ferramenta gera entradas INT8 determinísticas para `K=1`, `K=13` e
`K=4096`. Os testes verificam o formato do pacote, a referência, os erros e o
formato do ioctl com um dispositivo simulado; não exercitam o driver Linux
nem a placa. A referência usa a biblioteca padrão do Python.

## Montar a imagem PetaLinux

Use um projeto ZCU102 do BSP PetaLinux 2024.2 para a v1. O projeto v0 usa
um driver e uma descrição de hardware diferentes para o mesmo DMA. Importe
o [XSA da entrega com bitstream](../../hw/v1/releases/zcu102_npu_v1.xsa).
O [fluxo completo do Vivado](../../hw/v1/README.md#simular-e-gerar-o-xsa)
pode recriar esse hardware em `dev/hw/v1/build/integration/`.

Na raiz do repositório, ajuste os caminhos da instalação e do projeto:

```bash
REPO="$(pwd)"
XSA="$REPO/dev/hw/v1/releases/zcu102_npu_v1.xsa"
(cd "$REPO/dev/hw/v1/releases" && sha256sum -c SHA256SUMS)
source "$HOME/petalinux/2024.2/settings.sh"
PLNX="$HOME/projetos/zcu102-npu-v1"
cd "$PLNX"
petalinux-config --get-hw-description="$XSA"
```

No menu, use programação estática da PL, deixe FPGA Manager e overlays
desativados e configure o rootfs EXT4 para o SD. A importação precisa gerar
os rótulos `axi_dma_0` e `npu_reset_gpio` no device tree da PL. O fragmento
da equipe cria o nó do driver com o endereço de controle da NPU.

```bash
bash "$REPO/dev/sw/v1/install_in_petalinux.sh" "$PLNX" &&
  petalinux-build
```

Extraia o bitstream do mesmo XSA e empacote o boot e o SD:

```bash
BIT_MEMBER="$(unzip -Z1 "$XSA" | awk '/\.bit$/')"
BIT="$PLNX/images/linux/npu_v1.bit"
test -n "$BIT_MEMBER" &&
  unzip -p "$XSA" "$BIT_MEMBER" > "$BIT" &&
  test -s "$BIT" &&
  petalinux-package boot --u-boot --fpga "$BIT" --force

boot_files="BOOT.BIN boot.scr Image system.dtb"
if [ -s images/linux/image.ub ]; then
  boot_files="$boot_files image.ub"
fi
petalinux-package wic --bootfiles "$boot_files"
```

Grave o `petalinux-sdimage.wic` da v1 e ligue a placa em modo SD. O
[procedimento de gravação e serial da ZCU102](../v0/cnn_mnist/README.md#2-gravar-o-cartão-sd)
vale para esta imagem também. [Importação de XSA no PetaLinux 2024.2](https://docs.amd.com/r/2024.2-English/ug1144-petalinux-tools-reference-guide/Importing-a-Hardware-Configuration).

## Teste na ZCU102

Entre no Linux da placa como root:

```bash
modprobe npu_tile_dma
ls -l /dev/npu_tile
npu-v1-test --device /dev/npu_tile --repeat 20
```

O esperado é `PASS` para os três valores de K. O teste verifica as 16
saídas a cada transferência e imprime p50 e p95 do `ioctl`. Essa medida
inclui cópias do driver, DMA e cálculo na PL. Para a bancada, registre
o SHA-256 do XSA, a versão do kernel, as três linhas de resultado e eventuais
erros de DMA em `dmesg`.

## Resultado na bancada

A equipe registrou o ID `0x4E505531`, a versão `0x00010000` e 20
transferências bem-sucedidas para cada valor de K no XSA base da v1.

| K | p50 do ioctl | p95 do ioctl |
| ---: | ---: | ---: |
| 1 | 0,053 ms | 0,067 ms |
| 13 | 0,053 ms | 0,058 ms |
| 4096 | 0,100 ms | 0,108 ms |

A execução sem `--device` calcula apenas a referência na CPU. A validação
do modelo está documentada no [guia YOLO e câmera](../../../doc/zcu102-yolo-camera.md).

## OV7670 na PL

A variante com câmera tem XSA e projeto de build próprios. Veja a
[pinagem e o build](../../hw/camera/README.md) e a
[instalação da captura no PetaLinux](../../../doc/zcu102-yolo-camera.md#captura-e-aplicação-embarcada).
Para executar o detector com a NPU em uma foto ou quadro da câmera, use o
[demo web](yolo/README.md).

## Alternativa de câmera USB UVC

Parta de uma câmera USB UVC e habilite o driver UVC e `v4l-utils` na imagem
quando o modelo de câmera estiver definido. Na ZCU102, identifique o nó de
captura e os modos que a câmera realmente oferece:

```bash
v4l2-ctl --list-devices
v4l2-ctl -d /dev/video0 --list-formats-ext
v4l2-ctl -d /dev/video0 --stream-mmap=4 --stream-count=120
```

Selecione no lugar de `/dev/video0` o nó de captura listado para a câmera.
Este ensaio UVC mede apenas a captura. O comando `pcb-web --camera-device`
espera os bytes RGB565 da OV7670 ou um arquivo do mesmo formato. Uma câmera
UVC exige um adaptador de captura e conversão para esse fluxo. [Critérios para o modelo](../../application/v1/README.md).

- [Linux DMAEngine, API do cliente](https://docs.kernel.org/driver-api/dmaengine/client.html)
- [Linux V4L2, captura por buffers mapeados](https://www.kernel.org/doc/html/latest/userspace-api/media/v4l/mmap.html)
