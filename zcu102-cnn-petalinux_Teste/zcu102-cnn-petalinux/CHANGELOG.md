# Changelog

## [Não lançado]

### Adicionado
- Fluxo de build PetaLinux 2024.2 para ZCU102 em scripts numerados (`scripts/00` a `09`) e `Makefile`.
- `app/cnn_hw.h` (mapa de hardware) e infraestrutura de compilação cruzada em `app/`.
- Documentação: relatório de build, boot por TFTP no QEMU e registro de problemas (`docs/issues/`).

### Validado
- Build completo e imagem de SD (`.wic`) com partições e arquivos conferidos.
- Boot no QEMU pelo U-Boot com TFTP; drivers do DMA e do GPIO da PL ligados aos nós do device tree.

### Removido
- Reserva de memória para os buffers do DMA (`system-user.dtsi` em `project-spec/`, `apply_overlay` no build,
  `app/mem_test` e `docs/teste_memoria_reservada.md`): abordagem descartada.

### Pendente
- Regenerar `BOOT.BIN` e `.wic` com o device tree atualizado (`make package`).
- Teste do DMA e da CNN na ZCU102 (a PL não é emulada no QEMU).
- Boot por cartão SD (o modo `--kernel` do QEMU ficou sem saída: ISSUE-001).
