# UG1182 v1.7 Fig. 3-29 and Table 3-31. See ../README.md before wiring.
set_property PACKAGE_PIN A20 [get_ports {cam_d[0]}]
set_property PACKAGE_PIN B20 [get_ports {cam_d[1]}]
set_property PACKAGE_PIN A22 [get_ports {cam_d[2]}]
set_property PACKAGE_PIN A21 [get_ports {cam_d[3]}]
set_property PACKAGE_PIN B21 [get_ports {cam_d[4]}]
set_property PACKAGE_PIN C21 [get_ports {cam_d[5]}]
set_property PACKAGE_PIN C22 [get_ports {cam_d[6]}]
set_property PACKAGE_PIN D21 [get_ports {cam_d[7]}]
set_property PACKAGE_PIN D20 [get_ports cam_pclk]
set_property PACKAGE_PIN E20 [get_ports cam_href]
set_property PACKAGE_PIN D22 [get_ports cam_vsync]
set_property PACKAGE_PIN E22 [get_ports cam_xclk]
set_property PACKAGE_PIN F20 [get_ports cam_sioc]
set_property PACKAGE_PIN G20 [get_ports cam_siod]
set_property PACKAGE_PIN J20 [get_ports cam_reset]
set_property PACKAGE_PIN J19 [get_ports cam_pwdn]
set_property IOSTANDARD LVCMOS33 [get_ports {cam_*}]
set_property DRIVE 8 [get_ports {cam_xclk cam_sioc cam_siod cam_reset cam_pwdn}]
set_property SLEW SLOW [get_ports {cam_sioc cam_siod cam_reset cam_pwdn}]

# DVP is oversampled. First-stage input FFs are ASYNC_REG synchronizers.
# XCLK is free-running to the sensor, SCCB has multi-us active phases,
# and RESET/PWDN are static or held for ms. No external setup/hold relationship
# is assumed to the internal AXI clock on these pins.
set_false_path -from [get_ports {cam_pclk cam_href cam_vsync cam_d[*]}]
set_false_path -to [get_ports {cam_xclk cam_sioc cam_siod cam_reset cam_pwdn}]
