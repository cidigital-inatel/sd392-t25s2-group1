# Plano de trabalho e cronograma

O TCC do Grupo 1 desenvolve uma plataforma de aceleração Edge-AI na ZCU102. A v0 usa a classificação de dígitos MNIST para validar o fluxo entre modelo, RTL e Linux embarcado. A V1 original validou a multiplicação matricial na placa. A variante com GEMM16 e OV7670 está em preparação para o ensaio do YOLO11n na ZCU102.

Atualização de **18/12/2026**. As semanas previstas seguem o Plano de Trabalho do TCC, de setembro de 2026 a fevereiro de 2027. As datas registradas nas evidências indicam a execução das respectivas etapas.

## Metas e prazos

| Meta | Semanas previstas | Entrega | Situação e evidência |
| --- | --- | --- | --- |
| M1.1 | 1–24 | Reuniões e backlog | Acompanhamento semanal da equipe. |
| M1.2 | 1–4 | Escopo e cronograma | Plano de trabalho consolidado e acompanhamento técnico nesta página. |
| M1.3 | 1–4 | Responsabilidades e interfaces | As frentes estão definidas no plano. Os responsáveis pelos blocos acompanham os respectivos PRs da v1. |
| M1.4 | 1–24 | Revisão de riscos | Medir o custo do tráfego de DDR e conferir captura, níveis elétricos e recuperação da FIFO da câmera na placa. |
| M1.5 | 1–24 | Relatórios individuais | Acompanhamento pelos registros de atividades da equipe. |
| M2.1.1 | 2 | Inventário do PS, MIO e periféricos | O projeto Vivado da v0 está versionado. Falta confirmar o inventário previsto para a baseline. |
| M2.1.2 | 2–3 | Controle AXI4-Lite | A v0 tem endereços de DMA e GPIO no manifesto. Falta registrar a verificação do banco de registradores de teste. |
| M2.1.3 | 3–4 | Loopback de DMA e FIFO | O caminho DMA e FIFO está integrado na v0. Falta confirmar a evidência do teste de loopback da baseline. |
| M2.1.4 | 4 | Block Design e XSA inicial | A v0 tem XSA com bitstream gerado em 17/11/2026. Conferir o registro da baseline e do mapa de endereços previstos na meta. |
| M2.2 | 5–6 | Especificação da NPU | [Controle AXI4-Lite](../dev/hw/v1/docs/npu-control.md) e [contrato GEMM16](../dev/hw/v1/docs/gemm16.md) documentados. |
| M2.3 | 7–10 | Elementos de processamento e matriz de MACs | Tile original 4 × 4 com 16 PEs. A variante acrescenta um motor de 256 MACs INT8 com acumuladores INT32. Testes dirigidos, aleatórios e de convolução passaram no XSim. |
| M2.4 | 9–13 | Controle, transporte de dados e buffers | Busca, decodificação, despacho, buffers e cálculo validados no XSim. A FPGA executa uma instrução por chamada. O ARM agenda os operadores do grafo. |
| M2.5 | 13–16 | NPU integrada e relatórios | [XSA da V1 original](../dev/hw/v1/releases/zcu102_npu_v1.xsa) e [XSA da câmera com GEMM16](../dev/hw/v1/releases/camera_gemm/manifest.json) gerados separadamente. Ambos fecharam setup e hold a 100 MHz nos caminhos analisados. |
| M3.1 | 2–4 | Ambiente e teste em QEMU | [Boot da V0 em QEMU](../dev/sw/v0/cnn_mnist/docs/petalinux-build.md) verificado. O ensaio do DMA na PL exige a placa. |
| M3.2 | 4–6 | Imagem Linux e boot | V0 e V1 original deram boot na ZCU102. Falta compilar e iniciar a imagem da V1 com GEMM16 e câmera. |
| M3.3 | 5–16 | Device tree | DMA, GPIO e NPU da V1 original reconhecidos na placa. Fragmentos da câmera verificados com dtc em uma árvore mínima. Pendente validar o DTB gerado pelo PetaLinux. |
| M3.4 | 10–16 | Driver e API | [60 transferências da V1 original](../dev/sw/v1/README.md#resultado-na-bancada) validadas na placa. Objetos dos novos drivers compilados para ARM64 com linux-xlnx 6.6.40. Falta testar os novos comandos e a captura no cartão. |
| M3.5 | 17–20 | Aplicação embarcada | Web MNIST da V0 testada na placa. [Web da V1](zcu102-yolo-camera.md#captura-e-aplicação-embarcada) testada no PC com upload e quadro RGB565 simulado. |
| M3.6 | 21–24 | Validação em placa | V0 validada em 10/12/2026. A V0.1 e a V1 com OV7670 aguardam captura física. Na V1 com GEMM16, executar `pcb-bench` com e sem a câmera. |
| M4.1 | 1–4 | Modelo de referência | Notebook registra 9.614 acertos em 10.000 imagens em software. Os 796 parâmetros foram exportados em 16 arquivos `.mem`. |
| M4.2 | 5–7 | Referência em ponto fixo | A V0 tem referência em ponto fixo. A V1 usa quantização INT8 por janela e por filtro, somas INT32 e tensores FP32 entre operadores. |
| M4.3 | 8–16 | Vetores de verificação | Os dígitos 1 e 3 passaram no segundo grafo da V1. Para o detector, a simulação comparou acumuladores de todas as chamadas em três resoluções. [Procedimento](../dev/sw/v1/yolo/README.md) |
| M4.4 | 17–22 | Demonstração técnica na ZCU102 | MNIST da V0 demonstrado na ZCU102. Detecção de componentes com YOLO11n e OV7670 pendente na placa. Medir latência, FPS e precisão em dados rotulados. |
| M5.1 | 1–4 | Documentação inicial | Plano de trabalho e guias de aplicação, hardware e software embarcado disponíveis. |
| M5.2 | 5–16 | Revisões da documentação | Guias de hardware, software, exportação ONNX, kit PetaLinux e procedimento de bancada atualizados. |
| M5.3 | 17–22 | Dossiê de evidências | Manifestos e relatórios de implementação disponíveis. Arquivar os logs da nova imagem, o perfil por operador e os resultados da câmera. |
| M5.4 | 21–23 | Revisão final da documentação | Revisar o TCC, os guias e as referências com os resultados de integração. |
| M5.5 | 22–24 | Apresentação e demonstração | Consolidar os resultados e ensaiar a demonstração após os testes em placa. |

## Validação da v0

A equipe validou em 10/12/2026 o boot com rootfs EXT4 no SD, o dispositivo
`/dev/cnn_mnist`, o autoteste com classes 1, 3, 1, 3 e o desenho no navegador.
A [evidência da V0](../dev/sw/v0/cnn_mnist/README.md#estado-da-entrega) serve
como referência para repetir o teste. A [V0.1](../dev/sw/v0/cnn_mnist/docs/v0.1-ov7670.md)
preserva o desenho e usa um XSA próprio para testar a câmera com MNIST.

## Integração da v1

Para novos testes, use o **[XSA oficial da V1 com GEMM16 e OV7670](../dev/hw/v1/releases/camera_gemm/zcu102_npu_v1_camera_gemm.xsa)**
(`0x00010001`) inclusive no ensaio sem sensor. O [manifesto](../dev/hw/v1/releases/camera_gemm/manifest.json)
identifica o bitstream e a revisão. O arquivo anterior, `zcu102_npu_v1.xsa`,
fica apenas como referência do teste de DMA. O registro de 60 transferências
na placa corresponde a essa revisão anterior.

| Etapa | Evidência | Próxima verificação |
| --- | --- | --- |
| Referência DMA, `0x00010000` | [Teste DMA na ZCU102](../dev/sw/v1/README.md#resultado-na-bancada) com K igual a 1, 13 e 4096 | Usar como referência para a regressão do tile original. |
| V1 oficial, `0x00010001` | [Vivado e simulações](../dev/hw/v1/README.md#câmera-e-gemm16), [grade de resultados por resolução](zcu102-yolo-camera.md#evidências-e-limites) | Compilar o PetaLinux 2024.2, gerar a imagem WIC e iniciar em SD separado. |
| Cálculo e captura | [Autoteste de PCB](../dev/sw/v1/yolo/self_test.py) e [teste de bancada](../dev/sw/v1/petalinux/pcb-bench) preparados | Confirmar a execução na NPU com a referência VGA, verificar 20 capturas e comparar as duas resoluções na web. |

Para cada ensaio, registre a revisão do Git, os hashes do XSA, ONNX e cartão,
o log serial, as imagens e a pasta `/tmp/pcb-bench.*` antes de desligar.
A [revisão dos primeiros PRs](../dev/hw/v1/revisao-branches.md) preserva o
histórico das decisões de integração.

## Experimentos da V1

### Resultados disponíveis em 18/12/2026

| Ensaio | Ambiente | Resultado e interpretação |
| --- | --- | --- |
| E01 · DMA de referência | ZCU102, versão `0x00010000` | 20 transferências por valor de K. Para K = 1, 13 e 4096, as medianas do ioctl foram 0,053, 0,053 e 0,100 ms. Esses tempos medem o tile 4 × 4. |
| E02 · Controle e aritmética | XSim 2024.2 | Passaram os testes dos PEs, da interface AXI, do tile e do GEMM16, incluindo limites de K, pacotes inválidos, bloqueio de saída e recuperação. |
| E03 · OV7670 | XSim com estímulos DVP | 73 escritas SCCB e quadro VGA de 614.400 bytes RGB565 com um TLAST. O teste cobre a saída AXI-Stream da captura. |
| E04 · Detector de PCB | Verilator e referência NumPy | Cada pacote do GEMM16 foi comparado com a referência INT32. O PC executou os demais operadores do grafo. Resultados por resolução abaixo. |
| E05 · Classificação | Mesmo GEMM16 em simulação | Os dígitos 1 e 3 foram classificados corretamente em um segundo grafo com pesos do MNIST. Três pacotes e 58.080 MACs por amostra. |
| E06 · Implementação | Vivado 2024.2, ZCU102, 100 MHz | WNS +3,777 ns, WHS +0,011 ns, 274 DSPs e 64 BRAMs. Sem erros de DRC. Os [avisos de reset e de E/S](../dev/hw/camera/README.md#verificações-do-primeiro-boot) exigem conferência na placa. |
| E07 · Aplicação web | Navegador no PC, emulação INT8 | Upload, captura única e contínua e parada verificados com um arquivo RGB565. [Tela da aplicação](img/v1-web-emulacao.png). |

### E04 · Efeito da resolução

A entrada foi o mesmo [quadro de referência](../dev/sw/v1/yolo/fixtures/pcb-vga.png),
com confiança 0,25 e IoU de NMS 0,70. O tempo ideal resulta da contagem de ciclos
do núcleo a 100 MHz com fluxo AXI sem pausas. A medição na placa ainda precisa
incluir o DMA real, o ARM e a captura.

| Rede | Pacotes | TX + RX por quadro | Tempo ideal do núcleo | Caixas INT8 / FP32 |
| --- | ---: | ---: | ---: | ---: |
| 640 × 640 | 579 | 141,43 MB | 306,93 ms | 4 / 4 |
| 640 × 480 | 449 | 106,49 MB | 230,54 ms | 5 / 5 |
| 320 × 256 | 155 | 29,04 MB | 62,07 ms | 3 / 3 |

A resolução inicial de bancada será 640 × 480. Nela, 81 convoluções densas e
dois MatMul representam 99,60% dos MACs de Conv e MatMul. O percentual mede
cobertura aritmética. Para avaliar a economia de tempo, compare o perfil por
operador e o tráfego de DDR. Para avaliar precisão, use mAP em imagens rotuladas.

### Ensaios pendentes no XSA oficial

| Ensaio | Execução | Critério e evidência |
| --- | --- | --- |
| E08 · Boot e NPU | Gerar o cartão no PetaLinux 2024.2 e executar `sudo pcb-bench` | Confirmar boot, acesso aos dispositivos, seis casos GEMM16 e `PASS PCB npu` com 449 chamadas e cinco caixas na referência. Guardar log serial e resultados. |
| E09 · Sensor e recuperação | Executar `sudo pcb-bench --camera` e testar recuperação após interrupção controlada do fluxo | Conferir 20 capturas, cores e orientação, interrupções, erros e nova captura válida. O GEMM16 deve continuar passando. |
| E10 · Desempenho e qualidade | Comparar 640 × 480 e 320 × 256 na mesma cena e no conjunto rotulado | Registrar p50/p95 de captura e inferência, FPS sustentado no navegador, falhas e mAP por classe. Anexar imagens e JSON com a resolução e os limiares. |

O [roteiro da bancada](zcu102-yolo-camera.md) descreve o preparo do cartão,
a execução e os arquivos a guardar. Atualize cada ensaio quando houver
evidência física, preservando a identificação do XSA usado.
