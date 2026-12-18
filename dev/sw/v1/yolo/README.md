# Detector de componentes de PCB com GEMM16

Use o [roteiro de bancada](../../../../doc/zcu102-yolo-camera.md) para gerar
a imagem PetaLinux, iniciar o detector na NPU e usar a câmera. O modelo
YOLO11n do projeto classifica resistores, capacitores, diodos, transistores e
circuitos integrados. Os ensaios a seguir partem da raiz do repositório.

## Modelo e execução

O [ONNX](../../../application/v1/model/yolo11n_pcb_personalizado_5classes_best.onnx)
original possui entrada FP32 `1 × 3 × 640 × 640` e saída `1 × 9 × 8400`.
O exportador local salva o grafo em JSON e os tensores numéricos em NPZ.
A placa lê o arquivo sem pickle, com NumPy e Pillow. O runtime converte os
pesos densos uma vez por sessão e usa quantização simétrica INT8 por canal
de saída e por janela de entrada. O processamento de cada camada reconstrói
FP32 a partir dos acumuladores INT32 antes de bias e ativação.

| Backend | Modelo | Cálculo matricial |
| --- | --- | --- |
| `npu` (padrão) | NPZ ou ONNX | `NPU_GEMM_RUN` em `/dev/npu_tile`. Qualquer erro é propagado ao cliente. |
| `emulate` | NPZ ou ONNX | NumPy no PC com os mesmos painéis INT8 e `pl_macs=0` |
| `cpu` | ONNX | ONNX Runtime FP32 para comparação |

```bash
python3 -m venv "$HOME/venv-pcb"
source "$HOME/venv-pcb/bin/activate"
python3 -m pip install -r dev/sw/v1/yolo/requirements.txt
sw=dev/sw/v1/yolo
model=dev/application/v1/model/yolo11n_pcb_personalizado_5classes_best.onnx
plan=dev/hw/v1/build/pcb.npz
mkdir -p dev/hw/v1/build
python3 "$sw/gemm_runtime.py" "$model" "$plan"
python3 "$sw/check_plan.py" "$model" "$plan"
python3 "$sw/self_test.py" --model "$plan" --backend emulate
python3 "$sw/pcb_yolo.py" "$sw/fixtures/pcb-vga.png" --size 640x480 \
  --model "$model" --backend cpu --output /tmp/referencia.png
python3 "$sw/pcb_yolo.py" "$sw/fixtures/pcb-vga.png" --size 640x480 \
  --model "$plan" --backend emulate --output /tmp/int8.png
python3 -m unittest discover -s "$sw" -v
```

`--repeat 20` aquece uma vez e mede p50/p95 do pré-processamento, inferência e
pós-processamento somados, sem carregar ou salvar a imagem. `compute.gemm_ms`
mede o tempo acumulado das chamadas ao dispositivo ou da emulação. As cópias
do driver e a espera pelo DMA entram no tempo das chamadas reais.
Com `--profile`, o JSON da última inferência inclui `compute.layers`. Cada
linha fornece operador, tensor de saída, destino do cálculo matricial, MACs,
bytes, número de chamadas e tempos. `operator_ms` já inclui `gemm_ms`.
O grafo e o
detector contabilizam MACs úteis, sem o preenchimento com zeros nas bordas.

## Simulação RTL e web no PC

Mantenha o Python acima e carregue Vivado 2024.2 no PATH. A simulação
do detector completo também requer Verilator, Make e compilador C++.

```bash
bash dev/hw/v1/scripts/run_regression.sh
bash dev/hw/v1/scripts/simulate_gemm.sh
python3 dev/hw/camera/sim/simulate_frame.py \
  --input dev/application/v1/test/00001__1024__1648___3296.png \
  --output dev/hw/v1/build/frame.rgb565
bash dev/hw/v1/scripts/build_gemm_sim.sh
for size in 640x640 640x480 320x256; do
  python3 dev/hw/v1/tb/simulate_detector.py --size "$size" \
    --frame dev/hw/v1/build/frame.rgb565 --model "$plan" || break
done
python3 "$sw/web.py" --backend emulate --model "$plan" --size 640x480 \
  --camera-device dev/hw/v1/build/frame.rgb565
```

O XSim exercita o sistema AXI com pacotes válidos, inválidos e uma requisição
do detector. A bancada DVP simula o sensor e salva o quadro. O Verilator testa
o núcleo [GEMM16](../../../hw/v1/docs/gemm16.md) com todas as chamadas da
inferência e compara cada valor INT32 com a referência. Confira `result.json`
e `detections.png` em `dev/hw/v1/build/detector-sim/<largura>x<altura>/`.
O tempo do simulador no PC depende do host. Use a contagem de ciclos AXI para
comparar o custo ideal dos modos.

Em [localhost:8081](http://127.0.0.1:8081), **Capturar quadro** lê a imagem
RGB565 simulada. **Iniciar câmera** repete a mesma imagem até parar.
O servidor também recebe JPEG ou PNG de até 8 MiB e 16 megapixels.
`GET /api/status` informa o backend e a origem da imagem. Para simular somente
o upload, omita `--camera-device`.

## Limites para outro modelo

O motor aceita painéis INT8 com K de 1 a 4096. A
[implementação do grafo](gemm_runtime.py) aceita um subconjunto de ONNX
opset 17, com uma entrada e uma saída FP32 estáticas. Conv densa usa pesos
OIHW constantes, dilatação unitária e padding explícito. A modalidade
depthwise com multiplicador 1 roda no ARM. MatMul exige as mesmas dimensões
de lote. Os outros operadores admitidos estão em `_OPS` e têm restrições
de atributos. Um modelo com outras operações requer suporte e uma nova
comparação com a referência.

O detector exige a ordem das cinco classes e o formato de saída de PCB.
A [adaptação em memória](pcb_shape.py) para 640 × 480 ou 320 × 256 ajusta
as formas da atenção, DFL e grade de detecção exclusivamente para o SHA-256
`696fde9fd13ff301214ac0983e04a9cfecbe868608808b0829b8e9b9cc03cd63`.
A resolução padrão é 640 × 640. O ONNX original é preservado. Para outro
modelo, verifique operadores, dimensões, pré-processamento, decodificação e
qualidade com imagens rotuladas antes de selecionar a PL.

Os utilitários `model_probe.py`, `conv_bench.py` e `finish_conv_bench.py` são
diagnósticos do tile 4 × 4 original. O último executa a cauda do grafo em
FP32 no PC. O aplicativo `pcb-web` do kit usa o fluxo GEMM16.

## Outro grafo na mesma NPU

O executável [run_graph.py](run_graph.py) recebe um tensor FP32 pré-processado
em NPY e produz outro NPY. Ele independe da entrada RGB e das classes da PCB.
Além das convoluções e de MatMul, o runtime mapeia o produto da camada
`Gemm` no GEMM16 e realiza transposição, escala e bias no processador.
Também reconhece Relu, Flatten e GlobalAveragePool.

O [teste de classificação](test_classifier.py) monta um grafo com os pesos
MNIST da V0 reescalados para FP32, sem o truncamento de ponto fixo da V0.
Para cada dígito, os dois Conv e a camada densa somam 58.080 MACs em três
pacotes. As duas amostras servem para verificar portabilidade entre redes.
A equivalência bit a bit com a V0 está fora desse ensaio.

No PC, após compilar o Verilator como acima, execute na raiz do repositório.

```bash
dir=dev/hw/v1/build/classifier
python3 dev/sw/v1/yolo/test_classifier.py --export "$dir"
python3 dev/hw/v1/tb/simulate_detector.py --model "$dir/mnist.npz" --tensor "$dir/digit-1.npy"
python3 dev/hw/v1/tb/simulate_detector.py --model "$dir/mnist.npz" --tensor "$dir/digit-3.npy"
```

O kit também leva o plano e os dois tensores para a imagem Linux. Na ZCU102,
teste com a mesma API da NPU. Espere `1` e `3` nas saídas, respectivamente.

```bash
app=/usr/share/pcb-detector
dir="$app/fixtures"
out=$(mktemp -d)
for digit in 1 3; do
    sudo python3 "$app/run_graph.py" "$dir/mnist.npz" "$dir/digit-$digit.npy" \
        "$out/scores-$digit.npy" --profile || break
    sudo python3 -c 'import numpy as np, sys; print(np.load(sys.argv[1]).argmax())' "$out/scores-$digit.npy"
done
```

Para um grafo compatível diferente, exporte o NPZ com `gemm_runtime.py`
no PC e substitua o plano e o tensor de entrada no exemplo. Compare a saída
com ONNX Runtime antes de associar rótulos ou medir desempenho.
