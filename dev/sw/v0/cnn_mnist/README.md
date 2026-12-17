# Aplicação CNN MNIST na ZCU102

A aplicação permite desenhar um dígito no navegador e comparar a classe e o
tempo de inferência na CPU e na FPGA da ZCU102. O Linux executa a CNN em
Python na CPU e envia os mesmos pixels à CNN em RTL pelo AXI DMA. O
desenvolvimento da aplicação e da integração
para a ZCU102 é conduzido por Hyago Vieira Lemes Barbosa Silva, no G1-CIDigital.

## Estado da entrega

| Verificação | Resultado |
| --- | --- |
| Simulação RTL com duas imagens, pausas de entrada e bloqueio de saída | Passou; classes 1 e 3 |
| Síntese, implementação, roteamento e bitstream no Vivado 2024.2 | Concluídos em 17/11/2026 |
| Timing após roteamento a 100 MHz | WNS +3,350 ns; WHS +0,011 ns |
| DRC após roteamento | Sem erros ou black boxes; avisos preservados nos relatórios |
| Testes locais de protocolo, imagens, comparação CPU/FPGA e instalador | Quatorze testes passaram, com a interface do hardware simulada nos testes HTTP |
| Compilação do módulo para verificar a API Linux | Passou com headers Linux 6.8 em x86_64 |
| Compilação desta integração no PetaLinux 2024.2 | Pendente na máquina da equipe |
| Boot, DMA e classificação na ZCU102 física | Pendentes; placa indisponível durante a preparação |

A entrega está preparada para integração. O build PetaLinux vai verificar o
módulo para o kernel ARM64. A simulação cobre duas imagens conhecidas.

## Como foi construída

```text
Navegador no PC → HTTP → preparo da imagem no Linux da ZCU102
    ├─ CPU → CNN em Python → classe e tempo
    └─ FPGA → /dev/cnn_mnist → AXI DMA → CNN em RTL → classe e tempo
```

- `app/index.html` mostra a área de desenho, a classe e o tempo de cada execução.
- `app/web.py`: servidor HTTP da biblioteca padrão do Python. Pillow converte
  o desenho para escala de cinza, recorta, redimensiona para caber em 20 × 20 e
  centraliza numa imagem de 28 × 28. O fundo é preto e o traço é claro.
- `app/cpu_cnn.py` executa a CNN em Python com a aritmética de ponto fixo e os
  mesmos 16 arquivos de pesos e vieses `.mem` da CNN em RTL. Os pesos são
  carregados uma vez ao iniciar o servidor.
- `app/infer.py` envia 784 bytes ao dispositivo usando `ioctl` e recebe a
  classe de 0 a 9.
- `driver/cnn_mnist_dma.c`: módulo Linux que cria `/dev/cnn_mnist`, aloca
  buffers com a API DMA do kernel, controla o DMA, serializa as requisições e
  trata timeout. Arma a recepção de um byte antes de enviar os 784 pixels.
- `petalinux/`: receitas Yocto, configuração do kernel, ajuste do device tree
  e inicialização do servidor por systemd ou SysV.

Na placa, a aplicação usa Python e Pillow. O treinamento em PyTorch continua
no notebook. O Vivado incorpora os pesos `.mem` ao bitstream, e o instalador
copia esses mesmos arquivos para a aplicação no Linux.

## O que foi acrescentado ao hardware

O fluxo principal permanece `DDR → DMA → FIFO → CNN → FIFO → DMA → DDR`, com
AXI4-Stream de 8 bits, entrada de 784 bytes e saída de um byte por imagem.

O script `dev/hw/v0/src/tcl/finalize_zcu102_cnn_mnist.tcl` executa quatro etapas.

1. Cria uma cópia do projeto e força a validação e a regeneração dos IPs. Isso
   corrigiu os três SmartConnect que haviam sido gerados com estruturas vazias.
2. Adiciona `cnn_reset_gpio` e `cnn_stream_reset`. O GPIO permite ao driver
   reiniciar a CNN e os dois FIFOs antes de uma transferência e após timeout.
   O acesso aos registradores do DMA permanece disponível durante esse reset.
3. Executa síntese e implementação com uma execução por vez e duas threads por
   processo, para reduzir o consumo de memória.
4. Verifica black boxes, DRC e slack de setup/hold após roteamento. Só então
   gera o bitstream e exporta o XSA com o bitstream correspondente.

| Interface | Contrato |
| --- | --- |
| AXI DMA | Modo simples, sem scatter/gather; registradores em `0xA0000000` |
| Reset da CNN/FIFOs | GPIO em `0xA0010000`, bit 0: `0` reinicia, `1` libera |
| Entrada | 784 bytes `uint8`, imagem 28 × 28, em ordem de linhas |
| Saída | Um byte com classe de 0 a 9 |
| Memória DMA | Buffers abaixo de 2 GiB, conforme o mapa de DDR acessível pela PL |

O device tree associa o DMA ao driver desta aplicação. Mantenha este driver
como o único controlador do DMA.

## Câmera OV7670 (opcional)

A mesma aplicação classifica um dígito escrito em papel. A câmera exige um XSA próprio. Com o XSA
original, a seção da câmera não aparece na página e o restante funciona como antes.

```text
OV7670 → PL: recorte, média 16 × 16, contraste → 28 × 28 → CNN na PL → classe direta
                                                     └→ DMA → Linux → centraliza → CPU e FPGA
```

O hardware não centraliza o dígito, e a CNN foi treinada com dígitos centralizados. Por isso a
aplicação repete a inferência com a imagem centralizada. Em 2.000 cenas simuladas a partir do
MNIST, com tamanho e posição variáveis, o acerto foi de cerca de 47% na classe direta e 89% após
centralizar. São cenas sintéticas; falta medir com a câmera real.

1. Faça as [ligações nos conectores J55 e J87](../../../hw/v0/src/rtl/ov7670/README.md#ligações).
2. Gere e confira o XSA na raiz do repositório:

   ```bash
   vivado -mode batch -source dev/hw/v0/src/tcl/finalize_zcu102_cnn_ov7670.tcl \
     -log dev/hw/v0/build/ov7670_release.log -journal dev/hw/v0/build/ov7670_release.jou &&
     python3 dev/sw/v0/cnn_mnist/release_hardware.py --ov7670 --from-build
   ```

3. Siga a [geração da imagem](#1-gerar-a-imagem-no-pc-com-petalinux-20242) com estas trocas:

   ```bash
   XSA="$HW/releases/ov7670/zcu102_cnn_ov7670.xsa"
   bash "$SW/install_in_petalinux.sh" --ov7670 "$PLNX"
   BIT="$PLNX/images/linux/zcu102_cnn_ov7670.bit"
   unzip -p "$XSA" zcu102_cnn_ov7670.bit > "$BIT"
   ```

4. Na placa, execute `cnn-mnist-test --self-test` e depois `cnn-mnist-test --camera`. O segundo
   mostra a imagem no terminal ou indica quais fios conferir.
5. Abra a página, marque **Imagem ao vivo**, enquadre o papel e clique em **Capturar e comparar**.

Para voltar ao XSA sem câmera, execute o instalador sem `--ov7670`.

| ioctl | Função |
| --- | --- |
| `CNN_MNIST_INFER` | Inalterado: 784 pixels → classe |
| `CNN_MNIST_CAPTURE` | Captura um quadro e devolve 784 pixels, classe direta e status |
| `CNN_MNIST_CAMERA_STATUS` | Lê o status da câmera |

| Verificação da câmera | Resultado |
| --- | --- |
| RTL da câmera com a CNN e os pesos reais | Passou em simulação (Verilator) |
| Código do driver comandando esse RTL, com modelo do AXI DMA | Passou em simulação |
| Compilação do módulo com headers Linux 6.8 em x86_64 | Passou |
| Síntese e timing no Vivado, build PetaLinux, câmera física | Pendentes |

## O que fica no GitHub

- [Aplicação de IA](../../../application/v0/README.md) com notebook, modelo, pesos e imagens de exemplo.
- [Fontes do hardware](../../../hw/v0/README.md) com RTL, pesos usados no bitstream, testbench, Tcl e projeto Vivado.
- [XSA do piloto](../../../hw/v0/releases/zcu102_cnn_mnist.xsa), gerado em
  17/11/2026 com o Vivado 2024.2 para a ZCU102 (`xczu9eg-ffvb1156-2-e`).
  O arquivo contém o bitstream e os metadados de hardware. Os
  [checksums](../../../hw/v0/releases/SHA256SUMS), o
  [manifesto](../../../hw/v0/releases/manifest.json) e os
  [relatórios de roteamento](../../../hw/v0/releases/reports/) acompanham o XSA.
- Este diretório, com a aplicação web, o módulo Linux, as receitas Yocto, o
  instalador e os testes. Os arquivos `COPYING` acompanham os respectivos fontes.

O clone já traz os arquivos necessários para integrar a CNN ao PetaLinux.
O ZIP era uma cópia de distribuição. O `.bit` e o `.hwh` já estão no XSA.
Mantenha localmente os resultados regeneráveis, como caches, checkpoints, logs,
`.synth/`, `dev/hw/v0/build/` e o projeto PetaLinux com seus arquivos em
`images/linux/`. O `BOOT.BIN` e a imagem do SD são gerados no passo 1.

## 1. Gerar a imagem no PC com PetaLinux 2024.2

Use o projeto ZCU102 2024.2 da equipe. Em um ambiente novo, use o BSP
**ZCU102 2024.2** da AMD e crie o projeto em um diretório de trabalho no Linux
com `petalinux-create project --source /caminho/zcu102-2024.2.bsp --name zcu102-v0`
após carregar `settings.sh`. Use o fluxo XSA/XSCT do PetaLinux 2024.2.

Na raiz do clone, verifique o XSA:

```bash
REPO="$(pwd)"
HW="$REPO/dev/hw/v0"
SW="$REPO/dev/sw/v0/cnn_mnist"
XSA="$HW/releases/zcu102_cnn_mnist.xsa"

(cd "$HW/releases" && sha256sum -c SHA256SUMS)
python3 "$SW/release_hardware.py"
```

O primeiro comando deve mostrar `OK` para todos os arquivos. O segundo
confere o XSA, o mapa de endereços, o bitstream, os pesos e os relatórios.
O SHA-256 do XSA desta entrega é
`486fca0be0c6b9a42fba7b30ac4b7e2bcbbb5f973a92db6b1268543353da28ba`.

Ajuste os dois caminhos locais e importe **esse arquivo XSA** no projeto:

```bash
source "$HOME/petalinux/2024.2/settings.sh"
PLNX="$HOME/projetos/zcu102-v0"
cd "$PLNX"
petalinux-config --get-hw-description="$XSA"
```

No menu, mantenha **FPGA Manager** e a geração de **device tree overlay**
desativados. Em **Image Packaging Configuration → Root File System Type**,
selecione **EXT4 (SD/eMMC/SATA/USB)**. Confira que a opção de dispositivo
do rootfs aponta para a segunda partição do SD, tipicamente
`/dev/mmcblk0p2` na ZCU102. Use o índice do controlador SD do BSP da equipe.
Salve e saia. Nesse fluxo, o `BOOT.BIN` programa a PL antes de o Linux
acessar o DMA. [Configuração de rootfs EXT4 no PetaLinux 2024.2](https://docs.amd.com/r/2024.2-English/ug1144-petalinux-tools-reference-guide/PetaLinux-Configuration-and-Build-System-Image?contentId=GQLM~euDx9CZo7MpZdZnbw).

```bash
bash "$SW/install_in_petalinux.sh" "$PLNX" &&
  petalinux-build
```

O instalador acrescenta o módulo, a aplicação e o ajuste do device tree.
Ele pode ser executado novamente e configura uma tarefa por vez no BitBake e
no Make. Se a equipe usa os scripts da branch `embedded-sw`, importe o mesmo
XSA e execute esse instalador no projeto gerado antes de compilar.

Após o build terminar com sucesso, gere o `BOOT.BIN` e a imagem de SD a partir
desse mesmo projeto. O comando `unzip -p` copia somente o bitstream de dentro
do XSA para a pasta local de resultados.

```bash
BIT="$PLNX/images/linux/zcu102_cnn_mnist.bit"
unzip -p "$XSA" zcu102_cnn_mnist.bit > "$BIT" &&
  test -s "$BIT" &&
  petalinux-package boot --u-boot --fpga "$BIT" --force
```

```bash
boot_files="BOOT.BIN boot.scr Image system.dtb"
if [ -s images/linux/image.ub ]; then
  boot_files="$boot_files image.ub"
fi
petalinux-package wic --bootfiles "$boot_files"
ls -lh images/linux/BOOT.BIN images/linux/rootfs.tar.gz images/linux/petalinux-sdimage.wic
```

Avance depois que os comandos terminarem com sucesso e os arquivos estiverem
presentes. Guarde o caminho do `petalinux-sdimage.wic`. Ele contém a partição
de boot FAT e o rootfs EXT4. [Opções do empacotador WIC no PetaLinux 2024.2](https://docs.amd.com/r/2024.2-English/ug1144-petalinux-tools-reference-guide/petalinux-package-wic-Command-Options?contentId=FNsPncuyAhC8vYzv1uLDzA).

## 2. Gravar o cartão SD

Use um computador que tenha acesso ao leitor de cartão. Se a compilação
foi no WSL e o cartão estiver acessível apenas pelo Windows, copie o
`.wic` para o Windows e grave-o como imagem com BalenaEtcher, selecionando
o cartão como destino. [Gravação de SD no Windows e no Linux pela AMD](https://docs.amd.com/r/2024.2-English/ug1144-petalinux-tools-reference-guide/Booting-a-PetaLinux-Image-on-Hardware-with-SD-Card).

No Linux que enxerga o leitor:

1. Rode `lsblk -p -o NAME,SIZE,MODEL,TRAN,TYPE,MOUNTPOINTS` antes e depois
   de inserir o SD. Identifique o dispositivo que apareceu pelo tamanho e
   modelo. Faça backup do cartão, pois a gravação apaga seu conteúdo.
2. Desmonte cada partição montada do cartão com `sudo umount /dev/sdX1`,
   `sudo umount /dev/sdX2` ou os nomes efetivamente mostrados pelo `lsblk`.
3. Ajuste `WIC` e `SD` no bloco abaixo. Use o **dispositivo inteiro**,
   como `/dev/sdb` ou `/dev/mmcblk0`, conforme o leitor. Confira o destino
   antes de executar o `dd`.

   ```bash
   WIC="/caminho/do/projeto/images/linux/petalinux-sdimage.wic"
   SD="/dev/sdX"
   ls -lh "$WIC"
   lsblk -p -o NAME,SIZE,MODEL,TRAN,TYPE,MOUNTPOINTS "$SD"
   sudo dd if="$WIC" of="$SD" bs=4M status=progress conv=fsync
   sync
   lsblk -p -o NAME,SIZE,FSTYPE,MOUNTPOINTS "$SD"
   ```

4. Confirme que aparecem as partições FAT e EXT4. Ejete o cartão pelo
   sistema antes de retirá-lo.

## 3. Dar boot na ZCU102

1. Com a ZCU102 desligada, coloque `SW6` em modo SD. Pela numeração do
   seletor, posição **1 ON, 2 OFF, 3 OFF, 4 OFF**.
2. Insira o SD no slot **J100**. Conecte o micro-USB da porta **J83
   (USB UART)** ao PC. Conecte a fonte da placa e ligue o cabo Ethernet
   à mesma rede do PC.
3. No PC, abra o terminal serial da **UART0 / Interface 0**
   (por exemplo, `/dev/ttyUSB0` ou a COM correspondente) em
   **115200, 8N1**, com controle de fluxo desativado.
4. Ligue a placa em **SW1** e aguarde as mensagens do U-Boot, do kernel
   e o prompt de login do Linux. Entre com a conta configurada na imagem.

[Conectores, UART e modo de boot da ZCU102 no guia AMD](https://docs.amd.com/r/2024.2-English/ug1209-embedded-design-tutorial/Running-the-Image-on-the-ZCU102-Board).

## 4. Testar a CNN e a aplicação web

Agora os comandos são **no Linux da placa**, por serial ou SSH, como root:

```bash
modprobe cnn_mnist_dma
ls -l /dev/cnn_mnist
cnn-mnist-test --self-test
```

O teste deve imprimir `PASS`, com classes `1, 3, 1, 3` para as duas imagens
conhecidas repetidas. Divergência, timeout ou dispositivo ausente fazem o
comando falhar. Só depois do `PASS`, inicie a interface web:

```bash
python3 /usr/share/cnn-mnist/web.py --port 8080
```

No navegador do PC, abra `http://IP_DA_PLACA:8080`, desenhe um dígito e clique em
**Comparar inferências**. Descubra o IP com `ip -4 addr show` na placa. A tela
mostra a classe e o tempo em milissegundos para cada execução e indica se as
classes coincidem. Pare o servidor em primeiro plano com `Ctrl+C`.

Os tempos começam depois que a imagem foi preparada em 28 × 28. O tempo da
CPU mede a execução da CNN em Python no Linux da ZCU102. O tempo da FPGA
mede a chamada pelo dispositivo Linux até receber a classe e inclui o driver,
o DMA e o processamento em RTL. Ambos são tempos por desenho medidos no
servidor. Se o dispositivo da FPGA estiver indisponível, a página exibe o
diagnóstico junto com o resultado da CPU.

Para iniciar como serviço, use uma das opções abaixo, conforme a imagem:

```bash
# systemd, após parar o servidor em primeiro plano:
systemctl enable --now cnn-mnist-web.service

# Ou SysV:
/etc/init.d/cnn-mnist-web start
```

O serviço não é ativado automaticamente pelo pacote, para permitir testar a
inferência antes da web. Use apenas uma forma de iniciar o servidor por vez.

## Diagnóstico rápido

| Sintoma | Verificação |
| --- | --- |
| `/dev/cnn_mnist` ausente | Confira módulo, device tree e bitstream da mesma entrega; consulte `dmesg` na placa |
| Erro de device tree citando `cnn_reset_gpio` | Confira o XSA novo e a configuração estática da PL |
| Timeout | Confira clock/reset, bitstream carregado e status do DMA em `dmesg` |
| Acesso negado ao dispositivo | Execute como root; o dispositivo usa permissões `0660` |
| Página indisponível | Confira servidor ativo, endereço Ethernet e porta 8080 |
| A página só mostra o resultado da CPU | Confira a mensagem da FPGA e execute `cnn-mnist-test --self-test` |

O endpoint `/health` informa a presença do dispositivo, mas não substitui uma
inferência. QEMU pode testar o Linux, mas não executa esta CNN na PL.

## Reproduzir e editar o piloto

Para mudar a página ou o Python, edite `dev/sw/v0/cnn_mnist/`, execute novamente
o instalador e recompile o PetaLinux. Mudanças na página ou no Python reaproveitam
o mesmo XSA. Mudanças no RTL, nos pesos ou nas interfaces da PL exigem novo XSA.

Para experimentar a tela e a inferência da CPU no PC, execute na raiz do
repositório com Python e Pillow disponíveis:

```bash
python3 dev/sw/v0/cnn_mnist/app/web.py --host 127.0.0.1 \
  --weights dev/hw/v0/src/rtl/cnn_mnist
```

Abra `http://127.0.0.1:8080`. Essa prévia mede a CPU do PC. O comparativo na
ZCU102 requer a aplicação atualizada na imagem PetaLinux e a FPGA disponível.

Para simular a CNN no Vivado, execute na raiz do repositório:

```bash
vivado -mode batch -source dev/hw/v0/src/tcl/sim_zcu102_cnn_mnist_axis.tcl \
  -log dev/hw/v0/build/cnn_sim.log -journal dev/hw/v0/build/cnn_sim.jou
```

O teste deve imprimir `PASS` e prever as classes 1 e 3. Para regenerar o XSA
após uma alteração, use o Vivado 2024.2 com licença para o dispositivo da ZCU102:

```bash
vivado -mode batch -source dev/hw/v0/src/tcl/finalize_zcu102_cnn_mnist.tcl \
  -log dev/hw/v0/build/cnn_release.log -journal dev/hw/v0/build/cnn_release.jou &&
  python3 dev/sw/v0/cnn_mnist/release_hardware.py --from-build
```

O Tcl grava seu resultado em `dev/hw/v0/build/cnn_mnist_delivery/`. Depois
que a compilação terminar com sucesso, `--from-build` confere o XSA, o
bitstream, o HWH e os relatórios da mesma compilação antes de atualizar a
entrega em `dev/hw/v0/releases/`. Execute o script sem a opção para só
verificar a entrega existente.

Testes locais do software, sem placa:

```bash
python3 -m venv /tmp/cnn-tests
/tmp/cnn-tests/bin/python -m pip install Pillow
/tmp/cnn-tests/bin/python -m unittest discover -s dev/sw/v0/cnn_mnist/tests -v
```

## O que registrar para concluir a validação

| Etapa | Resultado a guardar |
| --- | --- |
| Verificar hardware | SHA-256 do XSA, Vivado 2024.2 e saída `PASS` da simulação RTL |
| Gerar Linux | Versão do PetaLinux, log do build e SHA-256 da imagem WIC usada |
| Dar boot | Revisão da ZCU102, trecho da serial até o login e saída de `uname -r` |
| Testar DMA e CNN | Saída de `ls -l /dev/cnn_mnist` e `cnn-mnist-test --self-test` com `PASS` e classes `1, 3, 1, 3` |
| Testar a web | Imagem desenhada, classes e tempos da CPU e da FPGA após **Comparar inferências** |

A validação na placa fica concluída após registrar esses resultados. Para
medir acurácia, use uma avaliação maior com imagens rotuladas.

## Documentação das ferramentas

- [Importação do hardware no PetaLinux 2024.2](https://docs.amd.com/r/2024.2-English/ug1144-petalinux-tools-reference-guide/Importing-a-Hardware-Configuration).
- [Empacotamento do boot no PetaLinux 2024.2](https://docs.amd.com/r/2024.2-English/ug1144-petalinux-tools-reference-guide/petalinux-package-boot-Command-Options).
- [AXI DMA em modo simples](https://docs.amd.com/r/en-US/pg021_axi_dma/Direct-Register-Mode-Simple-DMA).
