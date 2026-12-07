# Plano de trabalho e cronograma

O TCC do Grupo 1 desenvolve uma plataforma de aceleração Edge-AI na ZCU102. A v0 usa a classificação de dígitos MNIST para validar o fluxo entre modelo, RTL e Linux embarcado. A v1 desenvolve uma NPU programável e prevê uma demonstração de detecção por câmera após o teste do acelerador na placa.

Atualização de **06/12/2026**. As semanas previstas seguem o Plano de Trabalho do TCC, de setembro de 2026 a fevereiro de 2027. As datas registradas nas evidências indicam a execução das respectivas etapas.

## Metas e prazos

| Meta | Semanas previstas | Entrega | Situação e evidência |
| --- | --- | --- | --- |
| M1.1 | 1–24 | Reuniões e backlog | Acompanhamento semanal da equipe. |
| M1.2 | 1–4 | Escopo e cronograma | Plano de trabalho consolidado e acompanhamento técnico nesta página. |
| M1.3 | 1–4 | Responsabilidades e interfaces | As frentes estão definidas no plano. Os responsáveis pelos blocos acompanham os respectivos PRs da v1. |
| M1.4 | 1–24 | Revisão de riscos | Acompanhar o build e o acesso à placa para a v0, e o alinhamento das interfaces e a síntese para a v1. |
| M1.5 | 1–24 | Relatórios individuais | Acompanhamento pelos registros de atividades da equipe. |
| M2.1.1 | 2 | Inventário do PS, MIO e periféricos | O projeto Vivado da v0 está versionado. Falta confirmar o inventário previsto para a baseline. |
| M2.1.2 | 2–3 | Controle AXI4-Lite | A v0 tem endereços de DMA e GPIO no manifesto. Falta registrar a verificação do banco de registradores de teste. |
| M2.1.3 | 3–4 | Loopback de DMA e FIFO | O caminho DMA e FIFO está integrado na v0. Falta confirmar a evidência do teste de loopback da baseline. |
| M2.1.4 | 4 | Block Design e XSA inicial | A v0 tem XSA com bitstream gerado em 17/11/2026. Conferir o registro da baseline e do mapa de endereços previstos na meta. |
| M2.2 | 5–6 | Especificação da NPU | Contrato inicial da instrução matricial, registradores e interfaces AXI documentado. O suporte a novos operadores evolui após o teste em placa. |
| M2.3 | 7–10 | Elementos de processamento e matriz de MACs | Tile 4 × 4 com operandos INT8 e acumuladores INT32 verificado em simulação local em 29/11/2026. A parametrização faz parte da próxima integração. |
| M2.4 | 9–13 | Controle, transporte de dados e buffers | Quatro PRs integrados. Controle, busca, despacho, buffers e tile passaram na simulação funcional do caminho PS/PL. |
| M2.5 | 13–16 | NPU integrada e relatórios | XSA integrado com 16 PEs, bitstream e relatórios pós-roteamento gerados em 06/12/2026. Setup e hold passaram a 100 MHz. [Registro do build](../dev/hw/v1/README.md#estado-verificado-em-06122026) |
| M3.1 | 2–4 | Ambiente e teste em QEMU | Fluxo Vivado e PetaLinux 2024.2 documentado. Teste em QEMU sem evidência registrada. |
| M3.2 | 4–6 | Imagem Linux e boot | Integração v0 preparada. Build da imagem e testes de boot pendentes. |
| M3.3 | 5–16 | Device tree | Ajustes da v0 preparados. Falta verificar o DTB compilado e o reconhecimento dos dispositivos na placa. |
| M3.4 | 10–16 | Driver e API | Driver integrado da v1 compilado com headers Linux 6.8 x86-64. Falta compilar a imagem PetaLinux e executar os testes no Linux ARM64 da ZCU102. |
| M3.5 | 17–20 | Aplicação embarcada | Interface web da v0 com classe e tempo de execução na CPU e na FPGA. Os testes HTTP usaram o dispositivo simulado. |
| M3.6 | 21–24 | Validação em placa | Procedimento disponível no guia da v0. Falta registrar boot, autoteste e interface web na ZCU102. |
| M4.1 | 1–4 | Modelo de referência | Notebook registra 9.614 acertos em 10.000 imagens em software. Os 796 parâmetros foram exportados em 16 arquivos `.mem`. |
| M4.2 | 5–7 | Referência em ponto fixo | A v0 tem referência em ponto fixo usada na comparação CPU e FPGA. Formatos e requantização da v1 em definição. |
| M4.3 | 8–16 | Vetores de verificação | Dois exemplos da v0 produziram as classes esperadas na simulação RTL. Ampliar a cobertura de vetores e de saídas por camada. |
| M4.4 | 17–22 | Demonstração técnica na ZCU102 | Demonstração do MNIST pendente em placa. A avaliação de detecção por câmera sucede o primeiro teste da NPU v1. |
| M5.1 | 1–4 | Documentação inicial | Plano de trabalho e guias de aplicação, hardware e software embarcado disponíveis. |
| M5.2 | 5–16 | Revisões da documentação | Guias da v0 atualizados. Documentar as interfaces da v1 quando os blocos forem integrados. |
| M5.3 | 17–22 | Dossiê de evidências | Manifesto e relatórios de implementação da v0 disponíveis. Consolidar resultados de software, simulação, boot e bancada. |
| M5.4 | 21–23 | Revisão final da documentação | Revisar o TCC, os guias e as referências com os resultados de integração. |
| M5.5 | 22–24 | Apresentação e demonstração | Consolidar os resultados e ensaiar a demonstração após os testes em placa. |

## Validação da v0

O XSA da v0 inclui o bitstream da PL, gerado no Vivado 2024.2 (build 5239630). Importe esse XSA no PetaLinux 2024.2, gere a imagem e grave o SD. O encontro de bancada está previsto para **04/12/2026**. [Manifesto do XSA](../dev/hw/v0/releases/manifest.json), [relatório de timing](../dev/hw/v0/releases/reports/timing_routed.rpt) e [guia de build, gravação e boot](../dev/sw/v0/cnn_mnist/README.md)

1. Dê boot pelo SD e registre pela serial a chegada ao login.
2. Confirme a presença de `/dev/cnn_mnist` e execute `cnn-mnist-test --self-test`. O esperado é `PASS` com as classes `1, 3, 1, 3`.
3. Desenhe um dígito no navegador e compare a classe e o tempo na CPU e na FPGA.
4. Registre o commit, o SHA-256 do XSA, as versões das ferramentas, o log serial e o resultado do autoteste e da aplicação.

## Integração da v1

1. Os PRs de transporte, busca e decodificação, escalonamento e controle entraram na `main`. [Revisão dos PRs](../dev/hw/v1/revisao-branches.md)
2. O programa matricial com controle AXI-Lite e buffers AXI-Stream passou no XSim. O Vivado exportou o XSA com bitstream após síntese e implementação. [Guia da integração](../dev/hw/v1/README.md)
3. Gerar a imagem Linux da v1. Na ZCU102, comparar as 16 saídas de uma multiplicação matricial com a referência em software e medir o tempo da operação via DMA.
4. Validar a captura de câmera, começando por USB UVC com V4L2. Definir um detector YOLO leve, resolução, opset e calibração INT8. Mapear operadores suportados para a NPU e medir FPS, latências p50/p95 e mAP com a mesma entrada usada na referência em CPU. [Exportação de modelos ONNX](https://docs.ultralytics.com/integrations/onnx/)
