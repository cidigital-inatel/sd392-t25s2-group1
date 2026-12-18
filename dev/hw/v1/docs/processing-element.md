# Processing element v1

O elemento de processamento (PE) é um acumulador de produtos com sinal.
O [tile 4 × 4](../rtl/npu_tile_axis.v) instancia 16 PEs e o
[GEMM16](../rtl/npu_gemm16.v) instancia 256. Na variante que contém ambos,
o [sistema AXI](../rtl/npu_system_axi.v) seleciona um motor por pacote. Os
dois arranjos compartilham o mesmo módulo Verilog. Cada motor controla a
limpeza dos acumuladores e o instante de leitura da soma final.

## Arquivos na v1

- [RTL do PE](../rtl/processing_element.v).
- [Teste dirigido](../tb/tb_processing_element.sv),
  [teste aleatório](../tb/tb_processing_element_random.sv) e
  [teste de convolução](../tb/tb_processing_element_conv.sv).
- [Restrição de clock do ensaio](../constraints/pe.xdc) e
  [projeto Vivado](../vivado/PElements/PElements.xpr).
- [Scripts de simulação e síntese](../scripts/pe/).

## Contrato

- `DATA_WIDTH`, `WEIGHT_WIDTH` e `ACC_WIDTH` são larguras positivas, por padrão
  8, 8 e 32 bits. Dados, pesos, produto e acumulador são assinados em complemento
  de dois.
- `rst` e `clear` são ativos em nível alto e síncronos. Na borda de subida,
  qualquer um deles zera `acc_out` e `out_valid`; ambos têm prioridade sobre
  uma entrada válida. Enquanto estiverem ativos, `in_ready` é zero.
- Uma entrada é aceita na borda de subida quando `in_valid && in_ready`.
  Nessa borda o produto é somado ao acumulador. A saída registrada `acc_out`
  contém a soma parcial atualizada, e `out_valid` indica essa atualização.
  Em ciclos sem entrada aceita, o acumulador mantém seu valor e `out_valid`
  fica em zero. Entradas consecutivas podem ser aceitas em ciclos consecutivos.
- `clear` precisa de um ciclo separado antes de uma nova acumulação. Não há
  entrada de bias, sinal de último elemento ou espera na saída. Uma unidade
  consumidora deve identificar o último termo e capturar o resultado no ciclo
  válido; se ela puder parar, é necessário um controlador ou buffer externo.
- O produto é estendido com sinal até `ACC_WIDTH`, ou truncado se o acumulador
  for menor. A soma é módulo `2**ACC_WIDTH`, sem saturação ou indicação de
  overflow. Bias, escala, arredondamento e requantização são responsabilidade
  de outros blocos. Escolha as larguras de acordo com os limites do modelo.

O atributo `use_dsp` solicita ao Vivado que use DSP na soma do MAC. O resultado
depende do dispositivo, parâmetros e opções de síntese; confira os relatórios
antes de estimar utilização ou frequência de um conjunto de PEs.

## Simulação

Com Vivado 2024.2 e suas ferramentas no `PATH` (por exemplo, após carregar
`settings64.sh`), Python 3 e o compilador C de sistema necessários ao XSim,
execute a partir da raiz do repositório:

```sh
bash dev/hw/v1/scripts/pe/run_xsim.sh
```

O script executa o teste dirigido, um scoreboard aleatório com larguras e
overflow diferentes e oito reduções de uma convolução INT8 pequena comparadas
com uma referência Python. Esse teste cobre a aritmética do PE; não executa um
modelo YOLO completo. Por padrão, os arquivos de simulação são temporários;
defina `PE_SIM_DIR` para preservá-los.

Os mesmos testes também podem ser executados com Icarus Verilog 11 ou superior
e Python 3, sem Vivado. O script verifica o RTL em modo Verilog-2005; os
testbenches permanecem em SystemVerilog:

```sh
bash dev/hw/v1/scripts/pe/run_iverilog.sh
```

Para comparar a netlist funcional gerada após a síntese com os mesmos testes
dirigido e de convolução, usando os modelos de primitivas do Vivado:

```sh
bash dev/hw/v1/scripts/pe/run_post_synth.sh
```

Esse teste usa apenas os parâmetros padrão do PE; não inclui atrasos de rota.
Os resultados ficam em `dev/hw/v1/build/pe/netlist/`, ou no caminho
definido por `PE_NETLIST_DIR`.

O projeto `dev/hw/v1/vivado/PElements/PElements.xpr` usa os arquivos de `rtl/`,
`tb/` e `constraints/` da v1, sem cópias importadas. O dispositivo alvo é
`xczu9eg-ffvb1156-2-e`, como no projeto v0 da ZCU102.

## Síntese e timing de um PE isolado

```sh
vivado -mode batch -source dev/hw/v1/scripts/pe/run_vivado.tcl
```

O script sintetiza e roteia `pe_timing_wrapper` para o dispositivo da ZCU102 e
gera relatórios em `dev/hw/v1/build/pe/timing/`; `PE_REPORT_DIR`
pode substituir esse diretório. O wrapper acrescenta registradores de entrada e
saída para examinar caminhos internos do PE. O XDC define clock de 10 ns para
esse ensaio, mas não fornece localização, padrão elétrico ou atrasos de I/O de
placa. Por isso, os DRCs `UCIO-1` e `NSTD-1` são esperados no benchmark, que
não deve ser usado para gerar um bitstream de placa.

Para avaliar a frequência da NPU, consulte os [relatórios do sistema
com câmera e GEMM16](../releases/camera_gemm/reports/). A implementação
roteada usa 274 DSPs, incluindo o tile original e o motor adicional. A
100 MHz, o pior slack de setup é +3,777 ns e o de hold é +0,011 ns.
Os avisos DPOP-4 indicam a ausência de registro no multiplicador do DSP.
Se um novo estágio for acrescentado, ajuste o alinhamento de valid, o
esvaziamento do pipeline e o tratamento de clear nos dois motores. Repita os
testes do PE e do sistema antes de avaliar uma frequência mais alta.
