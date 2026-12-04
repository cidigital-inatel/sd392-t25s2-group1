# Revisão das branches para a NPU v1

Esta página registra o parecer anterior aos merges. Os quatro PRs entraram
na `main` nos commits `d048171`, `c79a018`, `2136463` e `4f8f320`.
A topologia, o programa executável e os comandos atuais estão no
[guia da integração ZCU102](README.md).

## Parecer inicial

| Branch e revisão | Evidência | Parecer para o PR |
| --- | --- | --- |
| `feature/dpu-data-mover-axi-stream` · `85db3c1` | O testbench passou e verificou 20 beats de 32 bits, ordem, `TLAST` e backpressure. O RTL é um buffer de um beat. | **Aprovar com mudanças como bloco de fluxo.** Definir a largura por porta, propagar `TKEEP` e testar dois pacotes consecutivos. A unidade LOAD/STORE precisa ligar esse fluxo à DDR via DMA. |
| `instruction-fetch-decoder` · `5e5f182` | O fetch lê 5 palavras de 8 bits de uma ROM fixa. O decoder compara 4 bits de opcode e expõe argumento de 4 bits. No XSim, o testbench terminou com `-timescale 1ns/1ps`, após falhar na elaboração padrão. O teste aplica estímulos e termina por `$finish`. | **Pedir mudanças.** Alinhar o formato com o scheduler, habilitar programa carregável, acrescentar handshake de saída e tornar o testbench autoverificável. |
| `scheduler-dispatcher` · `51085ae` | O testbench isolado passou com fetch e unidades simulados. O sequenciador usa palavras de 16 bits e despacha uma operação em ordem. | **Aprovar com mudanças após fixar a interface.** Corrigir a aceitação de comandos com backpressure, dimensionar timeouts e testar com fetch e unidades reais. |
| `ronan/feat/npu-control` · `2c3238f` | O testbench passou para pulso de start, busy, done e limpeza de done. A interface atual é de leitura e escrita simplificada. | **Pedir mudanças antes da integração.** Adicionar a interface AXI4-Lite, definir aceitação de start durante busy e expor o tamanho do programa, versão da interface e códigos de erro. |

## Alterações por PR

### Fluxo de dados

- Manter o buffer como bloco AXI4-Stream reutilizável. Documentar os campos
  que ele preserva e quando aceita um beat. Testar estabilidade de
  `TDATA`, `TKEEP` e `TLAST` enquanto `TVALID=1` e `TREADY=0`.
- O tile desta bancada recebe 64 bits e transmite 32 bits. O responsável
  pelo transporte deve definir largura parametrizável ou a conversão entre
  portas. Verificar divisões de pacote, último beat, reset durante bloqueio
  e limites de comprimento.
- Para LOAD e STORE, delimitar a responsabilidade da interface DMA pelo
  endereço, direção, comprimento, conclusão e erro. Em S2MM, preparar a
  recepção antes de iniciar MM2S no teste da placa.

### Busca e decodificação

- Adotar uma única definição para a palavra de instrução em RTL e no
  software. Como ponto de partida para os PRs, a proposta é manter os
  16 bits do scheduler com `[15:14]` para unidade, `[13:12]` reservados,
  `[11:8]` para opcode e `[7:0]` para índice de um descritor.
- Colocar endereços de tensores, dimensões M/N/K, strides e parâmetros de
  quantização em descritores separados. A primeira tabela pode ficar em
  BRAM escrita pelo PS. Versionar o formato antes de gerar programas
  automaticamente a partir do ONNX.
- Manter instrução e `valid` estáveis enquanto `ready=0` e consumir uma
  entrada por handshake. Exercitar fim do programa, instrução inválida,
  pausa entre palavras, reset e duas execuções seguidas. Harmonizar as
  unidades de tempo do RTL e do testbench.

### Escalonamento e despacho

- Revalidar `u_ready` quando a unidade aceitar o comando. O código atual
  consulta `ready` no estado `S_CHECK` e emite `u_start` no ciclo seguinte
  em `S_ISSUE`. Uma unidade que deixa de estar pronta nesse intervalo
  pode perder o comando. O teste direcionado reproduziu `u_start=1` com
  `u_ready=0` na borda de aceitação.
- Definir a menor latência de `done`, a associação entre comando e
  conclusão e a recuperação após erro. O timeout padrão de 1.000 ciclos
  equivale a 10 µs a 100 MHz. Um tile com K máximo precisa de pelo menos
  4.096 ciclos só para receber seus termos, mesmo sem pausas.
- Começar com execução em ordem. Testar LOAD → GEMM → STORE, resposta
  atrasada, erro de unidade e reexecução. Só medir oportunidades de
  sobreposição após confirmar as dependências e os resultados.

### Controle no PS

- Incluir os canais AXI4-Lite de endereço, dados e resposta de forma
  independente e testar backpressure de leitura e de escrita.
- Definir quando um start é aceito e como reportar tentativas em busy.
  Atualmente, uma escrita em `CMD[0]` gera start mesmo durante busy. O
  teste direcionado confirmou o pulso com `npu_busy=1`. O status final
  deve persistir até a confirmação pelo software.
- Começar com identificação e versão, start, busy, done, erro e número
  de instruções. Definir o mapa de registradores em conjunto com o
  scheduler antes de ligar interrupções ou múltiplas filas.

## Ordem de integração sugerida

1. Fixar os contratos de transporte e instrução. O tile e o teste no Linux
   permitem validar o caminho de dados sem depender do formato do programa.
2. Abrir PRs de transporte e busca a partir da `main`, com fontes,
   testbenches e documentação em `dev/hw/v1/`. Preservar a autoria dos
   colaboradores na revisão dos commits.
3. Revisar scheduler e controle com os contratos do passo anterior. Testar
   a ligação de instrução → despacho → conclusão com as unidades conectadas.
4. Exportar um XSA integrado, validar no Linux com resultados conhecidos e
   então fazer a primeira medição com câmera.

As branches originais `instruction-fetch-decoder`, `scheduler-dispatcher`
e `ronan/feat/npu-control` têm históricos independentes da `main`. A branch
de transporte tem um ancestral em comum com a `main`. A revisão de
fetch/decoder segue na `feat/v1-instruction-fetch-decoder`, criada a
partir da `main` com os fontes e testbenches selecionados. Use o mesmo
procedimento para preparar os PRs de scheduler e controle. Os projetos
de bancada, caches, checkpoints e ondas podem ser recriados para a revisão.
