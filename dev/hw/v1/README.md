# NPU Control v1 — Interface AXI4-Lite

## 1. Objetivo

O módulo `npu_ctrl` implementa uma interface escrava AXI4-Lite para acessar registradores de controle e status da NPU. Ele recebe comandos por meio do barramento e disponibiliza informações de identificação, versão, quantidade de instruções, estado de execução e erro.

Esta documentação descreve o comportamento presente no RTL desta versão (`rtl/npu_ctrl.v`). Ela não representa funcionalidades futuras ainda não implementadas.

## 2. Arquivos

- `rtl/npu_ctrl.v`: implementação RTL do controlador.
- `tb/tb_npu_ctrl.v`: testbench usado para verificar a implementação.

## 3. Interface AXI4-Lite

O módulo utiliza os canais AXI4-Lite de escrita e leitura:

- Escrita: `AW` (endereço), `W` (dados e strobe) e `B` (resposta).
- Leitura: `AR` (endereço) e `R` (dados e resposta).

Os canais de endereço de escrita (`AW`) e dados de escrita (`W`) são capturados independentemente. A escrita é processada depois que ambos foram recebidos. As respostas de escrita e leitura permanecem válidas até que o respectivo sinal `READY` do mestre seja recebido.

Parâmetros de configuração:

| Parâmetro | Valor padrão | Descrição |
|---|---:|---|
| `NPU_ID` | `32'h4E50_5531` | Valor do registrador de identificação (`"NPU1"` em ASCII). |
| `NPU_VERSION` | `32'h0001_0000` | Valor do registrador de versão. |
| `INSTR_COUNT` | `32'd0` | Valor disponibilizado no registrador de quantidade de instruções. |
| `C_S_AXI_ADDR_WIDTH` | `8` | Largura dos sinais de endereço AXI. |

O reset é ativo em nível baixo por meio de `s_axi_aresetn`.

## 4. Mapa de registradores

Os endereços abaixo são offsets em bytes.

| Endereço | Registrador | Acesso implementado | Descrição |
|---|---|---|---|
| `0x00` | `ID` | Leitura | Retorna `NPU_ID`. |
| `0x04` | `VERSION` | Leitura | Retorna `NPU_VERSION`. |
| `0x08` | `INSTR_COUNT` | Leitura | Retorna `INSTR_COUNT`. |
| `0x0C` | `CMD` | Escrita | Recebe os comandos `START`, limpeza de `DONE` e limpeza de `ERROR`. A leitura retorna zero. |
| `0x10` | `STATUS` | Leitura | Bit 0 reflete `npu_busy`; bit 1 informa o status latched de `DONE`. |
| `0x14` | `ERROR` | Leitura | Bits [7:0] retornam o código de erro armazenado. |

### 4.1 Registrador CMD — `0x0C`

Somente os comandos descritos abaixo são utilizados. O processamento dos comandos considera `WSTRB[0]`, ou seja, o byte menos significativo precisa estar habilitado.

| Bit escrito | Nome | Comportamento |
|---:|---|---|
| 0 | `START` | Se `npu_busy` estiver em zero, gera um pulso de um ciclo na saída `start`. Se `npu_busy` estiver em um, não gera o pulso e grava `ERR_START_BUSY` no status de erro. |
| 1 | `DONE_CLEAR` | Escrever 1 limpa o status latched de `DONE` (comportamento write-one-to-clear, W1C). |
| 2 | `ERROR_CLEAR` | Escrever 1 limpa o código de erro armazenado (W1C). |

Os demais bits de `CMD` não possuem ação implementada nesta versão.

### 4.2 Registrador STATUS — `0x10`

| Bit | Nome | Origem / significado |
|---:|---|---|
| 0 | `BUSY` | Reflete diretamente a entrada `npu_busy`. |
| 1 | `DONE` | Status armazenado internamente; é ativado por `npu_done` e permanece ativo até a escrita de 1 no bit 1 de `CMD`. |

Os bits [31:2] são retornados como zero.

### 4.3 Registrador ERROR — `0x14`

Os bits [7:0] armazenam o código de erro. Nesta versão:

- `0x01` (`ERR_START_BUSY`): tentativa de iniciar a NPU enquanto `npu_busy` está ativo.
- Quando `npu_error_valid` está ativo, o valor de `npu_error` é armazenado.
- A escrita de 1 no bit 2 de `CMD` limpa o código de erro.

Quando um evento de hardware (`npu_error_valid`) e uma limpeza por software ocorrem no mesmo ciclo, o evento de hardware tem prioridade no RTL.

## 5. Respostas e limites atuais

Nesta versão do RTL, `BRESP` e `RRESP` são configurados como `2'b00` (`OKAY`) para as transações aceitas. A lógica atual não implementa respostas `SLVERR` para endereços não mapeados, endereços desalinhados ou tentativas de escrita em registradores somente de leitura. Leituras de endereços não mapeados retornam zero com resposta `OKAY`; escritas fora de `CMD` não alteram os registradores de controle, mas também recebem `OKAY`.

Portanto, proteção explícita de acesso e sinalização de erros de barramento permanecem como melhorias futuras, caso sejam exigidas pela especificação do projeto.

## 6. Testes presentes no testbench

O testbench `tb/tb_npu_ctrl.v` contém verificações para:

1. Leitura dos valores de `ID`, `VERSION` e `INSTR_COUNT`.
2. Recepção dos canais `AW` e `W` em ciclos separados, nas duas ordens.
3. Resposta de escrita mantida enquanto `BREADY` está baixo.
4. Resposta de leitura mantida enquanto `RREADY` está baixo.
5. Geração de um pulso de um ciclo para `START`.
6. Rejeição de `START` enquanto `npu_busy` está ativo e registro do código `0x01`.
7. Registro e limpeza de `DONE`.
8. Captura e limpeza de erro externo recebido por `npu_error` / `npu_error_valid`.

A mensagem `PASS: AXI4-Lite NPU Control tests completed.` é exibida pelo testbench quando essas verificações terminam sem disparar `$fatal`. O resultado de simulação deve ser registrado como evidência junto ao relatório da entrega.

## 7. Próximas melhorias

Itens que não devem ser considerados concluídos apenas com esta versão:

- Definir e implementar a política de acesso para cada endereço.
- Retornar respostas de erro AXI apropriadas para acessos inválidos, se exigido pela especificação.
- Ampliar os testes para cobrir esses casos e outros cenários de protocolo.
- Confirmar a documentação final contra os requisitos completos do PR e a especificação do sistema.
- Realizar validação adicional do RTL e, posteriormente, integração com os demais módulos.

---
Documento referente ao comportamento observado no RTL `npu_ctrl.v` e no testbench `tb_npu_ctrl.v` desta etapa.
