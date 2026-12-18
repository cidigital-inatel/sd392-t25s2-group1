# Source after creating the original PS, control and memory interconnects.
set camera_rtl_dir [file dirname [file normalize [info script]]]

proc add_ov7670_camera {ps pl_reset ctrl mem} {
    global camera_rtl_dir
    foreach src {sccb_master.v ov7670_config.v ov7670_frame_dma.v} {
        add_files -norecurse [file join $camera_rtl_dir rtl $src]
    }
    add_files -fileset constrs_1 -norecurse [file join $camera_rtl_dir constraints ov7670_j55_j87.xdc]
    update_compile_order -fileset sources_1

    set_property CONFIG.PSU__USE__IRQ1 {1} [get_bd_cells $ps]
    set num_mi [get_property CONFIG.NUM_MI [get_bd_cells $ctrl]]
    set num_si [get_property CONFIG.NUM_SI [get_bd_cells $mem]]
    set_property CONFIG.NUM_MI [expr {$num_mi + 2}] [get_bd_cells $ctrl]
    set_property CONFIG.NUM_SI [expr {$num_si + 1}] [get_bd_cells $mem]

    create_bd_cell -type module -reference ov7670_frame_dma ov7670_camera
    set fifo [create_bd_cell -type ip -vlnv xilinx.com:ip:axis_data_fifo:2.0 camera_fifo]
    set_property -dict [list CONFIG.TDATA_NUM_BYTES {4} CONFIG.FIFO_DEPTH {512} \
        CONFIG.HAS_TLAST {1} CONFIG.HAS_TKEEP {1}] $fifo
    set dma [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dma:7.1 camera_dma]
    set_property -dict [list CONFIG.c_include_mm2s {0} CONFIG.c_include_sg {0} \
        CONFIG.c_sg_length_width {23} CONFIG.c_addr_width {32} \
        CONFIG.c_m_axi_s2mm_data_width {64} CONFIG.c_s_axis_s2mm_tdata_width {32}] $dma
    set gpio [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 camera_gpio]
    set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO_WIDTH {2} \
        CONFIG.C_ALL_OUTPUTS {1} CONFIG.C_DOUT_DEFAULT {0x00000000} \
        CONFIG.C_GPIO2_WIDTH {4} CONFIG.C_ALL_INPUTS_2 {1}] $gpio
    set concat [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 camera_irq]
    set_property -dict [list CONFIG.NUM_PORTS {2} CONFIG.IN1_WIDTH {7}] $concat
    set padding [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 camera_irq_padding]
    set_property -dict [list CONFIG.CONST_WIDTH {7} CONFIG.CONST_VAL {0}] $padding

    foreach {source sink} [list \
        [format "%s/M%02d_AXI" $ctrl $num_mi] camera_dma/S_AXI_LITE \
        [format "%s/M%02d_AXI" $ctrl [expr {$num_mi + 1}]] camera_gpio/S_AXI \
        camera_dma/M_AXI_S2MM [format "%s/S%02d_AXI" $mem $num_si] \
        ov7670_camera/M_AXIS camera_fifo/S_AXIS \
        camera_fifo/M_AXIS camera_dma/S_AXIS_S2MM] {
        connect_bd_intf_net [get_bd_intf_pins $source] [get_bd_intf_pins $sink]
    }

    connect_bd_net [get_bd_pins $ps/pl_clk0] [get_bd_pins ov7670_camera/aclk] \
        [get_bd_pins camera_fifo/s_axis_aclk] [get_bd_pins camera_dma/s_axi_lite_aclk] \
        [get_bd_pins camera_dma/m_axi_s2mm_aclk] [get_bd_pins camera_gpio/s_axi_aclk]
    connect_bd_net [get_bd_pins $pl_reset] [get_bd_pins ov7670_camera/aresetn] \
        [get_bd_pins camera_dma/axi_resetn] [get_bd_pins camera_gpio/s_axi_aresetn]
    connect_bd_net [get_bd_pins ov7670_camera/fifo_aresetn] [get_bd_pins camera_fifo/s_axis_aresetn]
    connect_bd_net [get_bd_pins camera_gpio/gpio_io_o] [get_bd_pins ov7670_camera/control]
    connect_bd_net [get_bd_pins ov7670_camera/status] [get_bd_pins camera_gpio/gpio2_io_i]
    connect_bd_net [get_bd_pins camera_dma/s2mm_introut] [get_bd_pins camera_irq/In0]
    connect_bd_net [get_bd_pins camera_irq_padding/dout] [get_bd_pins camera_irq/In1]
    connect_bd_net [get_bd_pins camera_irq/dout] [get_bd_pins $ps/pl_ps_irq1]

    foreach {direction ports} {I {cam_pclk cam_href cam_vsync} O {cam_xclk cam_reset cam_pwdn} IO {cam_sioc cam_siod}} {
        foreach port $ports {
            create_bd_port -dir $direction $port
            connect_bd_net [get_bd_ports $port] [get_bd_pins ov7670_camera/$port]
        }
    }
    create_bd_port -dir I -from 7 -to 0 cam_d
    connect_bd_net [get_bd_ports cam_d] [get_bd_pins ov7670_camera/cam_d]

    set ps_data [get_bd_addr_spaces $ps/Data]
    assign_bd_address -target_address_space $ps_data -offset 0xA0030000 -range 64K \
        [get_bd_addr_segs camera_dma/S_AXI_LITE/Reg]
    assign_bd_address -target_address_space $ps_data -offset 0xA0040000 -range 64K \
        [get_bd_addr_segs camera_gpio/S_AXI/Reg]
}
