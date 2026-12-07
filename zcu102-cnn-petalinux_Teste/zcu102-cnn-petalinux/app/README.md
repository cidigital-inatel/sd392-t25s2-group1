# Programas ARM64

Infraestrutura de compilação cruzada (`Makefile`, `scripts/09_build_app.sh`) e mapa de hardware
(`cnn_hw.h`: endereços do DMA e do GPIO de reset e limites do DMA e dos FIFOs).

Não há programas em `app/` no momento. Para adicionar um: crie `nome.c`, acrescente `nome` em `APPS` no
`app/Makefile` e rode `make app`. O executável vai para a pasta TFTP. No Linux do QEMU:

```bash
cd /tmp && tftp -g -r nome 10.0.2.2 && chmod +x nome
```

O IP `10.0.2.2` é o servidor TFTP do QEMU; na placa real use o IP do seu PC.
