# OV7670 nos conectores PMOD da ZCU102 (banco 47, 3,3 V). Fonte: UG1182 v1.6, tabela 3-31.
# J20 e J19 sao pinos do FPGA: PMOD1_6 (J87.6) e PMOD1_7 (J87.8), usados aqui pelo SCCB.

# PMOD0 = conector J55: dados
set_property PACKAGE_PIN A20 [get_ports {cam_d[0]}]        ;# J55.1
set_property PACKAGE_PIN B20 [get_ports {cam_d[1]}]        ;# J55.3
set_property PACKAGE_PIN A22 [get_ports {cam_d[2]}]        ;# J55.5
set_property PACKAGE_PIN A21 [get_ports {cam_d[3]}]        ;# J55.7
set_property PACKAGE_PIN B21 [get_ports {cam_d[4]}]        ;# J55.2
set_property PACKAGE_PIN C21 [get_ports {cam_d[5]}]        ;# J55.4
set_property PACKAGE_PIN C22 [get_ports {cam_d[6]}]        ;# J55.6
set_property PACKAGE_PIN D21 [get_ports {cam_d[7]}]        ;# J55.8

# PMOD1 = conector J87: clock, sincronismo e controle
set_property PACKAGE_PIN D20 [get_ports cam_xclk]          ;# J87.1
set_property PACKAGE_PIN E20 [get_ports cam_vsync]         ;# J87.3
set_property PACKAGE_PIN D22 [get_ports cam_href]          ;# J87.5
set_property PACKAGE_PIN E22 [get_ports cam_pclk]          ;# J87.7
set_property PACKAGE_PIN F20 [get_ports cam_reset_n]       ;# J87.2
set_property PACKAGE_PIN G20 [get_ports cam_pwdn]          ;# J87.4
set_property PACKAGE_PIN J20 [get_ports cam_sccb_scl_io]   ;# J87.6
set_property PACKAGE_PIN J19 [get_ports cam_sccb_sda_io]   ;# J87.8

set_property IOSTANDARD LVCMOS33 [get_ports {cam_d[*] cam_xclk cam_vsync cam_href cam_pclk cam_reset_n cam_pwdn cam_sccb_scl_io cam_sccb_sda_io}]
set_property SLEW SLOW [get_ports {cam_xclk cam_reset_n cam_pwdn cam_sccb_scl_io cam_sccb_sda_io}]
set_property PULLUP true [get_ports {cam_sccb_scl_io cam_sccb_sda_io}]

# Entradas assincronas: passam por dois registradores e sao amostradas a 100 MHz, oito vezes
# por periodo de PCLK. PCLK nao e clock do projeto, portanto nao leva create_clock.
set_false_path -from [get_ports {cam_d[*] cam_vsync cam_href cam_pclk cam_sccb_sda_io}]
set_false_path -to [get_ports {cam_xclk cam_reset_n cam_pwdn cam_sccb_scl_io cam_sccb_sda_io}]
