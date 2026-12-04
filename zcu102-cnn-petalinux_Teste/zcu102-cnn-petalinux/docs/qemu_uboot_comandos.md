# Boot por TFTP no U-Boot (QEMU)

Use depois de `make tftp` e `make qemu`. Os comandos são digitados no **console do QEMU**
(prompt `ZynqMP>`), não no terminal do WSL. O servidor TFTP é o do próprio QEMU (`10.0.2.2`).

```
setenv ipaddr 10.0.2.15
tftpboot 0x200000 Image
tftpboot 0x100000 system.dtb
tftpboot 0x10000000 rootfs.cpio.gz.u-boot
setenv bootargs "earlycon console=ttyPS0,115200 clk_ignore_unused"
booti 0x200000 0x10000000 0x100000
```

Login: usuário `petalinux` (a senha é definida no primeiro acesso). Sair do QEMU: `Ctrl+A` e depois `X`.

## Erros comuns

- `Wrong Ramdisk Image Format`: os três arquivos precisam ser carregados **antes** do `booti`.
- `TFTP error: 'File not found'`: a pasta `/tftpboot` não existe ou está vazia (`make tftp`).
- `You are not inside a PetaLinux project`: rode `petalinux-boot` dentro de `~/zcu102_cnn`.
- Mais detalhes: `docs/issues/ISSUE-001-qemu-kernel-sem-saida.md`.

## Autoboot automático (observado)

Depois de um build com a cópia para o tftpboot ativa, a pasta `/tftpboot` passou a conter também o diretório
`pxelinux.cfg` e o `boot.scr`, e o sistema subiu **sem que os comandos acima fossem digitados**
(basta aguardar o autoboot do U-Boot). A causa provável é o boot por PXE, mas isso é uma inferência
que não foi confirmada nos logs. Se o autoboot não funcionar, use os comandos manuais.
