# Aplicação v1

O primeiro caso de uso da NPU na ZCU102 é detectar objetos a partir de uma
câmera. A equipe de aplicação escolhe e treina o modelo. A placa será
avaliada com um detector YOLO leve exportado para ONNX e com a execução CPU
como referência. Segmentação e classificação podem usar o mesmo fluxo de
conversão e os operadores que a v1 implementar.

## Acordo para a primeira entrega de um modelo

- Modelo de detecção com batch 1 e resolução fixa. Comece com uma variante
  leve e compare 320 × 320 e 640 × 640 se a perda de qualidade justificar.
- Registre a versão do exportador, opset, pesos usados, formato de entrada,
  política de redimensionamento e normalização, conjunto de calibração
  INT8 e formato das saídas. Preserve um quadro de teste com o resultado de
  referência antes do teste com câmera.
- Inventarie os operadores presentes no ONNX exportado. Identifique
  convoluções e multiplicações candidatas à PL e mantenha o pré-processamento,
  a decodificação das caixas e o pós-processamento na CPU no primeiro teste.
- Compare o modelo em ponto flutuante na CPU, o modelo quantizado na CPU
  e o fluxo CPU + FPGA com o mesmo conjunto de imagens. Registre a qualidade
  de detecção, FPS sustentado, latência p50/p95 da captura às caixas e quadros
  descartados. Para segmentação, inclua a métrica de máscara escolhida.

O [software da v1](../../sw/v1/README.md) começa pelo teste matricial e
pela verificação da captura V4L2. Modelos ONNX entram no fluxo quando
suas operações puderem ser mapeadas ao conjunto suportado ou mantidas na
CPU. A câmera é a primeira fonte de dados. Áudio fica para uma etapa posterior.

- [Exportação ONNX no Ultralytics](https://docs.ultralytics.com/integrations/onnx)
- [Operadores ONNX](https://onnx.ai/onnx/operators/)
- [Particionamento e fallback no ONNX Runtime](https://onnxruntime.ai/docs/reference/high-level-design.html)
