# Vivado 2024.2. --integrated builds the v1 system. --prepare exports its handoff.
set_param general.maxThreads 2
set root [file normalize [file join [file dirname [info script]] ..]]
foreach arg $argv {
    if {$arg ni {--prepare --integrated --camera --gemm}} {
        error "Usage: build_zcu102.tcl ?--integrated? ?--prepare? ?--camera? ?--gemm?"
    }
}
set integrated [expr {"--integrated" in $argv}]
set prepare [expr {"--prepare" in $argv}]
set camera [expr {"--camera" in $argv}]
if {$camera && !$integrated} { error "--camera requires --integrated" }
set gemm [expr {"--gemm" in $argv}]
if {$gemm && !$integrated} { error "--gemm requires --integrated" }
set output [file join $root build]
set project npu_tile
set artifact zcu102_npu_tile
set top_module npu_tile_axis
set core npu_tile_0
set control_ports 2
set rtl_files {processing_element.v npu_tile_axis.v}
if {$integrated} {
    set output [file join $output integration]
    set project npu_v1
    set artifact zcu102_npu_v1
    set top_module npu_system_axi
    set core npu_system_0
    set control_ports 3
    set rtl_files {
        dispatch.v sched_disp.v instruction_fetch.v instruction_decoder.v
        fetch_decoder_top.v npu_ctrl.v dpu_data_mover.v processing_element.v npu_tile_axis.v npu_system_axi.v
    }
}
if {$camera} {
    set output [file join $root build integration_camera]
    set project npu_v1_camera
    set artifact zcu102_npu_v1_camera
}
if {$gemm} {
    lappend rtl_files npu_gemm16.v
    append output _gemm
    append project _gemm
    append artifact _gemm
}
set reports [file join $output reports]
set xsa [file join $output ${artifact}.xsa]
set part xczu9eg-ffvb1156-2-e

set board [get_board_parts -quiet xilinx.com:zcu102:part0:3.4]
if {[llength $board] != 1} {
    error "Install ZCU102 board files (xilinx.com:zcu102:part0:3.4) in Vivado."
}
file mkdir $output
create_project -force $project [file join $output vivado] -part $part
set_property board_part $board [current_project]
foreach source $rtl_files {
    add_files -norecurse [file join $root rtl $source]
}
update_compile_order -fileset sources_1
create_bd_design npu_system

set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 zynq_ultra_ps_e_0]
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} $ps
set_property -dict [list CONFIG.PSU__USE__M_AXI_GP0 {1} CONFIG.PSU__USE__M_AXI_GP1 {0} \
    CONFIG.PSU__USE__M_AXI_GP2 {0} CONFIG.PSU__USE__S_AXI_GP2 {1} CONFIG.PSU__USE__S_AXI_GP4 {0} \
    CONFIG.PSU__FPGA_PL0_ENABLE {1} CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {100} \
    CONFIG.PSU__USE__IRQ0 {1}] $ps

set dma [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dma:7.1 axi_dma_0]
set_property -dict [list CONFIG.c_include_sg {0} CONFIG.c_sg_length_width {16} \
    CONFIG.c_sg_include_stscntrl_strm {0} CONFIG.c_addr_width {32} \
    CONFIG.c_m_axi_mm2s_data_width {64} CONFIG.c_m_axi_s2mm_data_width {64} \
    CONFIG.c_m_axis_mm2s_tdata_width {64} CONFIG.c_s_axis_s2mm_tdata_width {32}] $dma
if {$gemm} { set_property CONFIG.c_sg_length_width {20} $dma }
set lite [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 control_interconnect]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI $control_ports] $lite
set data [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 memory_interconnect]
set_property -dict [list CONFIG.NUM_SI {2} CONFIG.NUM_MI {1}] $data
set gpio [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 npu_reset_gpio]
set_property -dict [list CONFIG.C_GPIO_WIDTH {1} CONFIG.C_ALL_OUTPUTS {1} \
    CONFIG.C_DOUT_DEFAULT {0x00000001}] $gpio
set tile_reset [create_bd_cell -type ip -vlnv xilinx.com:ip:util_vector_logic:2.0 tile_reset]
set_property -dict [list CONFIG.C_SIZE {1} CONFIG.C_OPERATION {and}] $tile_reset
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset_pl
create_bd_cell -type module -reference $top_module $core
if {$gemm} { set_property CONFIG.ENABLE_GEMM {1} [get_bd_cells $core] }

set locked [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 clock_locked]
set_property CONFIG.CONST_VAL {1} $locked
set irq_padding [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 irq_padding]
set_property -dict [list CONFIG.CONST_WIDTH {6} CONFIG.CONST_VAL {0}] $irq_padding
set irq [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 dma_irq]
set_property -dict [list CONFIG.NUM_PORTS {3} CONFIG.IN2_WIDTH {6}] $irq

foreach {source sink} [list \
    zynq_ultra_ps_e_0/M_AXI_HPM0_FPD control_interconnect/S00_AXI \
    control_interconnect/M00_AXI axi_dma_0/S_AXI_LITE \
    control_interconnect/M01_AXI npu_reset_gpio/S_AXI \
    axi_dma_0/M_AXI_MM2S memory_interconnect/S00_AXI \
    axi_dma_0/M_AXI_S2MM memory_interconnect/S01_AXI \
    memory_interconnect/M00_AXI zynq_ultra_ps_e_0/S_AXI_HP0_FPD \
    axi_dma_0/M_AXIS_MM2S $core/S_AXIS \
    $core/M_AXIS axi_dma_0/S_AXIS_S2MM] {
    connect_bd_intf_net [get_bd_intf_pins $source] [get_bd_intf_pins $sink]
}
if {$integrated} {
    connect_bd_intf_net [get_bd_intf_pins control_interconnect/M02_AXI] [get_bd_intf_pins $core/S_AXI]
}

connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0] \
    [get_bd_pins zynq_ultra_ps_e_0/maxihpm0_fpd_aclk] [get_bd_pins zynq_ultra_ps_e_0/saxihp0_fpd_aclk] \
    [get_bd_pins control_interconnect/aclk] [get_bd_pins memory_interconnect/aclk] \
    [get_bd_pins axi_dma_0/s_axi_lite_aclk] [get_bd_pins axi_dma_0/m_axi_mm2s_aclk] \
    [get_bd_pins axi_dma_0/m_axi_s2mm_aclk] [get_bd_pins npu_reset_gpio/s_axi_aclk] \
    [get_bd_pins reset_pl/slowest_sync_clk] [get_bd_pins $core/aclk]
connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_resetn0] [get_bd_pins reset_pl/ext_reset_in]
connect_bd_net [get_bd_pins clock_locked/dout] [get_bd_pins reset_pl/dcm_locked]
connect_bd_net [get_bd_pins reset_pl/peripheral_aresetn] \
    [get_bd_pins control_interconnect/aresetn] [get_bd_pins memory_interconnect/aresetn] \
    [get_bd_pins axi_dma_0/axi_resetn] [get_bd_pins npu_reset_gpio/s_axi_aresetn] [get_bd_pins tile_reset/Op1]
connect_bd_net [get_bd_pins npu_reset_gpio/gpio_io_o] [get_bd_pins tile_reset/Op2]
connect_bd_net [get_bd_pins tile_reset/Res] [get_bd_pins $core/aresetn]
connect_bd_net [get_bd_pins axi_dma_0/mm2s_introut] [get_bd_pins dma_irq/In0]
connect_bd_net [get_bd_pins axi_dma_0/s2mm_introut] [get_bd_pins dma_irq/In1]
connect_bd_net [get_bd_pins irq_padding/dout] [get_bd_pins dma_irq/In2]
connect_bd_net [get_bd_pins dma_irq/dout] [get_bd_pins zynq_ultra_ps_e_0/pl_ps_irq0]

set ps_data [get_bd_addr_spaces zynq_ultra_ps_e_0/Data]
assign_bd_address -target_address_space $ps_data -offset 0xA0000000 -range 64K [get_bd_addr_segs axi_dma_0/S_AXI_LITE/Reg]
assign_bd_address -target_address_space $ps_data -offset 0xA0010000 -range 64K [get_bd_addr_segs npu_reset_gpio/S_AXI/Reg]
if {$integrated} {
    set npu_regs [get_bd_addr_segs -of_objects [get_bd_intf_pins $core/S_AXI]]
    if {[llength $npu_regs] != 1} { error "Expected one AXI-Lite address segment on $core/S_AXI" }
    assign_bd_address -target_address_space $ps_data -offset 0xA0020000 -range 64K $npu_regs
}
if {$camera} {
    source [file join $root .. camera add_camera.tcl]
    add_ov7670_camera zynq_ultra_ps_e_0 reset_pl/peripheral_aresetn control_interconnect memory_interconnect
}
assign_bd_address
validate_bd_design -force
if {[get_property CONFIG.C_EXT_RESET_HIGH [get_bd_cells reset_pl]] ne "0"} {
    error "The PL reset must follow the active-low PS reset."
}
save_bd_design

set bd [get_files npu_system.bd]
if {$camera || $gemm} { set_property SYNTH_CHECKPOINT_MODE None $bd }
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top npu_system_wrapper [get_filesets sources_1]
update_compile_order -fileset sources_1
puts "BD_VALIDATED [get_property DIRECTORY [current_project]]"
if {$prepare} {
    set handoff [file join $output ${artifact}_handoff.xsa]
    write_hw_platform -fixed -force -file $handoff
    puts "XSA_HANDOFF $handoff"
    close_project
    return
}

proc require_complete {name} {
    set status [get_property STATUS [get_runs $name]]
    if {![string match {*Complete*} $status]} { error "$name failed: $status" }
}

# Child run processes have their own Vivado parameters.
set hook [file join $output threads.tcl]
set fp [open $hook w]
puts $fp {set_param general.maxThreads 2}
close $fp
foreach run [get_runs -filter {IS_SYNTHESIS == 1}] {
    set_property STEPS.SYNTH_DESIGN.TCL.PRE $hook $run
}
set_property STEPS.INIT_DESIGN.TCL.PRE $hook [get_runs impl_1]

launch_runs synth_1 -jobs 1
wait_on_run synth_1
require_complete synth_1
launch_runs impl_1 -jobs 1 -to_step route_design
wait_on_run impl_1
require_complete impl_1
open_run impl_1
file mkdir $reports
report_utilization -file [file join $reports utilization_routed.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $reports timing_routed.rpt]
set timing_check_file [file join $reports check_timing_routed.rpt]
check_timing -verbose -file $timing_check_file
set timing_check_fp [open $timing_check_file r]
set timing_checks [read $timing_check_fp]
close $timing_check_fp
foreach check {no_clock unconstrained_internal_endpoints no_input_delay no_output_delay generated_clocks} {
    set pattern [format {checking %s \(([0-9]+)\)} $check]
    if {![regexp $pattern $timing_checks unused count]} {
        error "Timing check '$check' was not found in $timing_check_file"
    }
    if {$camera && $check in {no_input_delay no_output_delay}} {
        # Camera pin timing is asynchronous to aclk, as documented in the camera XDC.
        # This variant has no other exposed PL signals.
        set limit [expr {$check eq "no_input_delay" ? 13 : 5}]
    } else {
        set limit 0
    }
    if {$count > $limit} { error "Timing check '$check' reported $count issue(s)" }
}
report_clock_interaction -file [file join $reports clock_interaction_routed.rpt]
report_drc -file [file join $reports drc_routed.rpt]
report_route_status -file [file join $reports route_status_routed.rpt]
if {$camera} {
    report_io -file [file join $reports io_routed.rpt]
    report_cdc -details -file [file join $reports cdc_routed.rpt]
}
if {[llength [get_cells -hierarchical -quiet -filter {IS_BLACKBOX == 1}]]} { error "Unresolved black boxes" }
if {[llength [get_drc_violations -quiet -filter {SEVERITY == Error}]]} { error "Routed design has DRC errors" }
foreach type {max min} {
    set paths [get_timing_paths -delay_type $type -max_paths 1]
    if {![llength $paths] || [get_property SLACK [lindex $paths 0]] < 0} {
        error "Routed $type timing check failed"
    }
}
close_design
launch_runs impl_1 -jobs 1 -to_step write_bitstream
wait_on_run impl_1
require_complete impl_1
open_run impl_1
write_hw_platform -fixed -include_bit -force -file $xsa
puts "XSA_EXPORTED $xsa"
close_project
