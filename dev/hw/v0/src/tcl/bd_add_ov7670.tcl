# Insere a OV7670 no mpsoc_preset. Chamado por finalize_zcu102_cnn_mnist.tcl com o BD aberto e
# cnn_reset_gpio/cnn_stream_reset ja criados. Usa a variavel hw_dir do script chamador.
foreach f [glob -directory [file join $hw_dir src rtl ov7670] *.v] {
    if {![llength [get_files -quiet -all *[file tail $f]]]} { add_files -norecurse $f }
}
if {![llength [get_files -quiet -all *zcu102_ov7670.xdc]]} {
    add_files -fileset constrs_1 -norecurse [file join $hw_dir src xdc zcu102_ov7670.xdc]
}
update_compile_order -fileset sources_1

if {![llength [get_bd_cells -quiet ov7670_0]]} {
    create_bd_cell -type module -reference ov7670_mnist_axis ov7670_0

    # FIFO1 -> CNN -> FIFO2 passa a ser FIFO1 -> ov7670_0 -> CNN -> ov7670_0 -> FIFO2.
    delete_bd_objs [get_bd_intf_nets -of_objects [get_bd_intf_pins zcu102_cnn_mnist_axis_0/S_AXIS]]
    delete_bd_objs [get_bd_intf_nets -of_objects [get_bd_intf_pins zcu102_cnn_mnist_axis_0/M_AXIS]]
    connect_bd_intf_net [get_bd_intf_pins axis_data_fifo_0/M_AXIS] [get_bd_intf_pins ov7670_0/S_AXIS]
    connect_bd_intf_net [get_bd_intf_pins ov7670_0/M_CNN] [get_bd_intf_pins zcu102_cnn_mnist_axis_0/S_AXIS]
    connect_bd_intf_net [get_bd_intf_pins zcu102_cnn_mnist_axis_0/M_AXIS] [get_bd_intf_pins ov7670_0/S_RES]
    connect_bd_intf_net [get_bd_intf_pins ov7670_0/M_AXIS] [get_bd_intf_pins axis_data_fifo_1/S_AXIS]
    # FIFO em modo pacote: precisa comportar os 785 bytes do pacote da camera.
    set_property CONFIG.FIFO_DEPTH {2048} [get_bd_cells axis_data_fifo_1]

    # Canal 1 = controle (valor inicial: modo DMA); canal 2 = estado.
    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 cam_gpio
    set_property -dict [list CONFIG.C_GPIO_WIDTH {32} CONFIG.C_ALL_OUTPUTS {1} \
        CONFIG.C_DOUT_DEFAULT {0x00280704} CONFIG.C_IS_DUAL {1} \
        CONFIG.C_GPIO2_WIDTH {32} CONFIG.C_ALL_INPUTS_2 {1}] [get_bd_cells cam_gpio]
    set_property CONFIG.NUM_MI 3 [get_bd_cells smartconnect_0]
    connect_bd_intf_net [get_bd_intf_pins smartconnect_0/M02_AXI] [get_bd_intf_pins cam_gpio/S_AXI]
    connect_bd_net [get_bd_pins cam_gpio/gpio_io_o] [get_bd_pins ov7670_0/ctrl]
    connect_bd_net [get_bd_pins ov7670_0/status] [get_bd_pins cam_gpio/gpio2_io_i]

    connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0] \
        [get_bd_pins cam_gpio/s_axi_aclk] [get_bd_pins ov7670_0/aclk]
    connect_bd_net [get_bd_pins rst_ps8_0_99M/peripheral_aresetn] \
        [get_bd_pins cam_gpio/s_axi_aresetn] [get_bd_pins ov7670_0/cam_aresetn]
    connect_bd_net [get_bd_pins cnn_stream_reset/Res] [get_bd_pins ov7670_0/aresetn]

    foreach {port dir} {cam_xclk O cam_reset_n O cam_pwdn O cam_pclk I cam_href I cam_vsync I} {
        create_bd_port -dir $dir $port
        connect_bd_net [get_bd_ports $port] [get_bd_pins ov7670_0/$port]
    }
    create_bd_port -dir I -from 7 -to 0 cam_d
    connect_bd_net [get_bd_ports cam_d] [get_bd_pins ov7670_0/cam_d]
    create_bd_intf_port -mode Master -vlnv xilinx.com:interface:iic_rtl:1.0 cam_sccb
    connect_bd_intf_net [get_bd_intf_ports cam_sccb] [get_bd_intf_pins ov7670_0/SCCB]

    assign_bd_address -offset 0xA0020000 -range 64K \
        -target_address_space [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] \
        [get_bd_addr_segs cam_gpio/S_AXI/Reg]
}
