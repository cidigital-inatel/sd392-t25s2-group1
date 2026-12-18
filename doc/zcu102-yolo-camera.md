# V1 na ZCU102 com OV7670, GEMM16 e YOLO11n

A primeira meta na placa é obter `PASS PCB npu` com a imagem conhecida. Depois,
teste a captura e a detecção no navegador. O modelo identifica cinco **tipos
de componente**. Para identificar defeitos de montagem será necessário treinar
ou comparar a posição e o tipo de cada peça com uma placa de referência.

O [XSA da V1 com câmera e GEMM16](../dev/hw/v1/releases/camera_gemm/zcu102_npu_v1_camera_gemm.xsa)
inclui o bitstream. A versão `0x00010001` mantém o tile 4 × 4 e acrescenta o
motor 16 × 16 e o segundo DMA. A versão `0x00010000`, já testada em bancada,
aceita apenas o comando original. A V0 e a V0.1 usam outros projetos e drivers.
Reserve outro diretório de build e outro cartão SD para preservar as imagens
que já iniciam na placa.

## Qual arquivo entregar à equipe

| Arquivo | Destino |
| --- | --- |
| `zcu102_npu_v1_camera_gemm.xsa` | Entrada do PetaLinux. Inclui a descrição do hardware e o bitstream da PL. |
| `yolo11n_pcb_personalizado_5classes_best.onnx` | Fonte FP32 do conversor local. O modelo existente já tem opset 17 e as cinco classes esperadas. |
| `pcb.npz` | Plano do grafo e constantes usados pelo executor da V1. O Linux lê o arquivo em `/usr/share/pcb-detector/`. |
| `zcu102-v1-gemm16-ov7670-petalinux.tar.gz` e `.sha256` | Kit para o PC que compilará o Linux. O script gera os dois em `dev/hw/v1/build/`, fora do Git. |
| `petalinux-sdimage.wic` | Imagem a gravar no SD após concluir o build. |

Se a equipe receber apenas o repositório, siga a opção **Com o repositório**
abaixo. Quem receber o kit poderá começar pela verificação do arquivo. O
kit contém os insumos de software e a entrega de hardware. Use o repositório
completo para recompilar o RTL ou reproduzir os testes de desenvolvimento.

## 1. Preparar a imagem no PC

**Com o kit**, coloque o tar.gz e o arquivo .sha256 no mesmo diretório.
O kit inclui o plano já convertido e dispensa instalar ONNX no PC de build.

```bash
kit=zcu102-v1-gemm16-ov7670-petalinux.tar.gz
sha256sum -c "$kit.sha256" &&
mkdir v1-kit && tar -xzf "$kit" -C v1-kit && cd v1-kit
python3 dev/hw/v1/scripts/release_gemm.py
```

**Com o repositório**, na raiz, gere o plano e o kit em um ambiente Python
separado, antes de carregar o PetaLinux. Use o [guia do modelo](../dev/sw/v1/yolo/README.md)
para reproduzir os ensaios no PC. Esta etapa já foi feita para o kit acima.

```bash
python3 -m venv "$HOME/venv-pcb"
source "$HOME/venv-pcb/bin/activate"
python3 -m pip install -r dev/sw/v1/yolo/requirements.txt
bash dev/sw/v1/package_camera.sh
deactivate
```

**Nos dois casos**, em Linux com PetaLinux 2024.2 instalado, ajuste o caminho
do `settings.sh`. Execute como usuário normal. Use um nome de projeto novo.
O script recusa um diretório existente com outro XSA.

```bash
source /caminho/para/petalinux/2024.2/settings.sh
bash dev/sw/camera/build_image.sh "$HOME/zcu102_v1_camera_gemm"
```

O script importa o hardware, seleciona EXT4, instala os drivers, o device
tree, o modelo e a aplicação. Depois compila, empacota o bitstream no boot e
confere o conteúdo do rootfs e do DTB. Guarde o log do build e os hashes.
Se terminar sem erro, grave `$HOME/zcu102_v1_camera_gemm/images/linux/petalinux-sdimage.wic`
como imagem de disco no **cartão reservado para esta variante**. Confirme o
destino antes de gravar, pois o processo apaga o conteúdo do cartão. O XSA
e o tar.gz são entradas de build. Nenhum deles dá boot diretamente.
`--install-only` instala as receitas sem compilar ou produzir o cartão.

## 2. Primeiro boot e detector sem câmera

Inicie em modo SD. Para executar os testes de cálculo e comparar as duas
resoluções com a imagem conhecida, rode **`sudo pcb-bench`**. O comando exige
hardware real. Ele para na primeira falha e registra os dados em um diretório
novo `/tmp/pcb-bench.*`. Guarde a pasta antes de reiniciar. Cada execução bem
sucedida inclui os resultados do tile e da NPU, as imagens anotadas, p50/p95
de cinco inferências por resolução e o perfil dos 320 operadores em VGA.
O perfil vem de uma chamada separada. O teste com `--camera` mede a captura
de 20 quadros e repete as inferências na mesma imagem final. Use a captura
contínua na web para medir a taxa de quadros de ponta a ponta.

Se precisar isolar uma falha, rode os testes manualmente.

```bash
sudo modprobe npu_tile_dma
sudo modprobe ov7670_frame
ls -l /dev/npu_tile /dev/ov7670-frame
sudo cat /proc/iomem | grep -Ei 'a00[0-4]0000'
sudo npu-v1-test --device /dev/npu_tile --repeat 20
sudo npu-gemm-test --device /dev/npu_tile
sudo pcb-self-test
```

| Teste | Critério |
| --- | --- |
| Tile original | 20 transferências com PASS para cada K igual a 1, 13 e 4096 |
| GEMM16 | Seis casos com PASS, incluindo K máximo e o maior pacote |
| YOLO11n | `PASS PCB npu`, 449 chamadas, 2.400.158.400 MACs na PL, três resistores, um capacitor e um circuito integrado |

O [autoteste](../dev/sw/v1/yolo/self_test.py) usa a [imagem incluída](../dev/sw/v1/yolo/fixtures/pcb-vga.png)
e a [referência RTL](../dev/sw/v1/yolo/fixtures/expected-vga.json). Confere o hash do
modelo declarado pelo plano, o volume de dados, classes, caixas (até 5 px)
e confiança (até 0,06). A referência simulada registra `pl_macs=0`.
Na placa exija `backend=npu` e `pl_macs=mapped_macs`. O comando falha se o
hardware estiver ausente ou se o driver recusar a operação. Em caso de erro,
guarde o JSON e execute `sudo dmesg | grep -Ei 'npu|ov7670|dma|a00[0-4]0000'`.
Para `ENOTTY` ou `EOPNOTSUPP` confira o [driver e a versão da PL](../dev/hw/v1/docs/gemm16.md).
É possível testar upload no navegador mesmo sem sensor, omitindo `--camera-device`.

## Captura e aplicação embarcada

Desligue a placa para montar ou alterar o chicote. Confira a
[pinagem, níveis elétricos e pull-ups](../dev/hw/camera/README.md#pinagem).
Use a [folha de bancada da V0.1](../dev/sw/v0/cnn_mnist/docs/pinagem-zcu102-v0.1.pdf)
para a fiação. **PCLK entra em J87.1 e XCLK sai por J87.7**. A imagem de boot
e os comandos desta variante são próprios da V1. Religue e use
**`sudo pcb-bench --camera`**. O teste exige o autoteste com a imagem conhecida,
captura 20 quadros e usa o último para comparar as resoluções. O tempo de leitura e conversão para
RGB é registrado separadamente em `capture.json`. Examine os arquivos
`frame.png`, `result-640x480.png`, `profile-vga.json` e `kernel.log`.
O PASS confirma que as operações terminaram. Confira visualmente a imagem
e as caixas, pois o programa desconhece a cena física.

Para repetir a captura manualmente e iniciar o servidor, use os comandos
abaixo. Se já tiver concluído o teste automático, comece em `ip -4 addr`.

```bash
sudo python3 /usr/share/ov7670/capture.py --repeat 5 --output /tmp/pcb.png
sudo pcb-detect /tmp/pcb.png --size 640x480 --repeat 5 --output /tmp/result.png
sudo npu-gemm-test --device /dev/npu_tile
ip -4 addr
sudo pcb-web --size 640x480 --camera-device /dev/ov7670-frame --host 0.0.0.0
```

Em rede isolada de bancada, abra `http://IP_DA_ZCU102:8081`. O serviço não tem
autenticação. Selecione **Capturar quadro** e confira cores, foco, caixas e
confiança. **Iniciar câmera** repete captura e inferência sequencialmente.
**Parar câmera** aguarda terminar o quadro atual. A alternativa é carregar
JPEG ou PNG e selecionar **Detectar**. O servidor termina com Ctrl+C.

![Exemplo do navegador com quadro da simulação e emulação INT8 no PC](img/v1-web-emulacao.png)

Na placa o cabeçalho deve indicar **NPU · GEMM16 INT8**. A captura acima é
da emulação no PC. Faça um ensaio de 20 quadros, verifique o incremento de
interrupções, repita o teste da NPU e registre p50/p95 da captura e da
inferência, FPS no navegador e eventuais erros. Para priorizar taxa de quadros,
repita com `--size 320x256`. Compare a perda de peças pequenas na mesma cena.

## O que roda na PL

| Etapa | Execução |
| --- | --- |
| OV7670 | SCCB e DVP na PL, DMA de câmera para DDR, RGB565 640 × 480 |
| 81 convoluções densas e dois MatMul da atenção | GEMM16 com entradas INT8, 256 MACs por ciclo de cálculo, acumuladores INT32 |
| Preparação e demais operadores | ARM com NumPy e Pillow. Conversão RGB, janelas, quantização, sete convoluções por canal, bias, ativações, pooling, Softmax, manipulação de tensores, caixas, NMS e web |

Use `sudo pcb-detect /tmp/pcb.png --size 640x480 --profile > perfil.json`
para obter o mapeamento de cada operador. Em VGA, a primeira convolução sozinha
envia e recebe 6.997.236 bytes em 19 chamadas. Os 83 operadores mapeados
incluem preparo no ARM e o produto matricial na PL. Os demais 237 operadores
do grafo são locais ao processador.

Em 640 × 480, o mapeamento cobre 2.400.158.400 dos 2.409.878.400 MACs
de Conv e MatMul (99,60%). Essa fração mede operações aritméticas. A CPU
e a DDR ainda podem dominar a latência. A aplicação usa um subconjunto de
ONNX. Consulte os [limites e testes](../dev/sw/v1/yolo/README.md) antes de
trocar de modelo.

### Próximas otimizações a avaliar

O ONNX contém 77 ativações SiLU na forma `x × Sigmoid(x)` logo após uma
convolução. Destas, 71 seguem convoluções densas. Pelo perfil de VGA, as
respostas desses 71 operadores somam 44.799.628 bytes, incluindo as palavras
de estado. É o tráfego atual desses operadores, antes de qualquer otimização.

Uma próxima versão pode aplicar escala, bias, SiLU e requantização no caminho
de saída, reter blocos intermediários em memória local e reduzir as idas à
DDR. A alteração exige definir a escala entre camadas e comparar a precisão
com o modelo FP32. Para ampliar a cobertura, avaliar convoluções por canal e
pooling conforme os tempos medidos. O XSA atual ainda executa essas etapas no
ARM.

## Evidências e limites

O XSim reproduziu os 614.400 bytes do quadro RGB565. O Verilator executou
o RTL do GEMM16 para cada pacote da inferência, com comparação exata de todos
os acumuladores contra INT32. Os demais operadores foram executados no PC.
Os números abaixo usam a mesma imagem, confiança 0,25 e IoU 0,70.

| Entrada da rede | Pacotes | TX + RX da NPU | Ciclos RTL sem pausas | Mínimo a 100 MHz | Caixas INT8 / FP32 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 640 × 640 | 579 | 141,43 MB | 30.692.614 | 306,93 ms | 4 / 4 |
| 640 × 480 | 449 | 106,49 MB | 23.053.682 | 230,54 ms | 5 / 5 |
| 320 × 256 | 155 | 29,04 MB | 6.207.490 | 62,07 ms | 3 / 3 |

Os tempos representam somente os ciclos do núcleo com AXI sempre disponível.
No fluxo atual, o teto ideal para VGA é 4,34 quadros/s. DMA real, chamadas ao
kernel, ARM e navegador ainda acrescentam latência. A contagem em uma imagem
não mede precisão. Compare mAP no conjunto rotulado antes de escolher a
resolução final. O tempo `compute.gemm_ms` já está incluído em `ms.inference`.
A diferença ajuda a estimar quanto tempo o software gasta fora das chamadas
ao acelerador.

O [manifesto do Vivado](../dev/hw/v1/releases/camera_gemm/manifest.json) e
os [relatórios pós-roteamento](../dev/hw/v1/releases/camera_gemm/reports/)
pertencem ao novo XSA. A integração das receitas foi ensaiada em um projeto
mínimo no PC. Permanecem pendentes o build PetaLinux completo, o boot,
os dois DMAs físicos, a recuperação após timeout da FIFO e a captura real.
Consulte os [avisos do Vivado e o teste de recuperação](../dev/hw/camera/README.md#verificações-do-primeiro-boot).

## Registro do ensaio

Registre a revisão do repositório, os hashes do XSA, do ONNX e da imagem
WIC e a versão do kernel. Guarde os arquivos do diretório exibido por
`pcb-bench` antes de reiniciar o Linux.

| Evidência | O que observar |
| --- | --- |
| `tile.log`, `gemm.log` e `gemm-after.log` | Todos os casos passam, inclusive após o uso do detector. |
| `self-test.log` | Resultado `PASS PCB npu` e cinco caixas na imagem de referência. |
| `capture.json` e `frame.png`, com câmera | Quadro completo, cores, orientação e tempos de captura. |
| `result-*.json` e `result-*.png` | Resolução, p50/p95 da detecção e caixas sobre a mesma cena. |
| `profile-vga.json` | Chamadas por operador, bytes nas duas direções e tempo acumulado no GEMM16. |
| `interrupts-before.log`, `interrupts-after.log` e `kernel.log` | Interrupções dos DMAs e eventuais erros de captura, transferência ou recuperação. |

Se o script parar, registre também a saída do terminal. O primeiro comando
que falhar indica a etapa a investigar. A validação da câmera exige inspecionar
o quadro e testar nova captura após uma interrupção controlada do fluxo.
