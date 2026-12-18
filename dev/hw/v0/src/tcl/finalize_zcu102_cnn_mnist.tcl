# Batch build: finalize_zcu102_cnn_mnist.tcl ?SOURCE_XPR?
# Creates a separate project and exports hardware only after routed checks pass.
set_param general.maxThreads 2
set hw_dir [file normalize [file join [file dirname [info script]] .. ..]]
set repo_dir [file normalize [file join $hw_dir .. .. ..]]
set resume 0
set source_xpr [file join $hw_dir vivado ai_fpga.xpr]
if {[llength $argv] == 2 && [lindex $argv 0] eq "--resume"} {
    set resume 1
    set source_xpr [file normalize [lindex $argv 1]]
} elseif {[llength $argv] <= 1} {
    if {[llength $argv]} { set source_xpr [file normalize [lindex $argv 0]] }
} else { error "Uso: finalize_zcu102_cnn_mnist.tcl ?SOURCE_XPR? | --resume BUILD_XPR" }
if {$resume} {
    set work [file dirname $source_xpr]
} else {
    set work [file join $repo_dir .synth "cnn_release_[clock format [clock seconds] -format %Y%m%d_%H%M%S]_[pid]"]
}
set reports [file join $work reports]
# enable_ov7670 e definido por finalize_zcu102_cnn_ov7670.tcl; sem ele, o resultado e o da v0.
if {![info exists enable_ov7670]} { set enable_ov7670 0 }
set product [expr {$enable_ov7670 ? "zcu102_cnn_ov7670" : "zcu102_cnn_mnist"}]
set output [file join $hw_dir build [expr {$enable_ov7670 ? "cnn_ov7670_delivery" : "cnn_mnist_delivery"}]]
file mkdir $reports
open_project $source_xpr
if {[get_property PART [current_project]] ne "xczu9eg-ffvb1156-2-e"} {
    error "Dispositivo diferente da ZCU102."
}
if {!$resume} {
    save_project_as -exclude_run_results cnn $work
    close_project
    open_project [file join $work cnn.xpr]
}
config_ip_cache -disable_cache
puts "BUILD_PROJECT=[file join $work cnn.xpr]"
puts "REPORT_DIR=$reports"

set bd [get_files *mpsoc_preset.bd]
if {[llength $bd] != 1} { error "Esperado um mpsoc_preset.bd." }
open_bd_design [lindex $bd 0]
if {$resume} {
    set has_sensor [expr {[llength [get_bd_cells -quiet ov7670_0]] != 0}]
    if {$has_sensor != $enable_ov7670 || [llength [get_bd_cells -quiet camera_dma]]} {
        error "Projeto e variante de camera incompativeis."
    }
} else {

# Reset only the stream path; DMA register access remains available for recovery.
if {![llength [get_bd_cells -quiet cnn_reset_gpio]]} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 cnn_reset_gpio
    set_property -dict [list CONFIG.C_GPIO_WIDTH {1} CONFIG.C_ALL_OUTPUTS {1} \
        CONFIG.C_DOUT_DEFAULT {0x00000001} CONFIG.C_IS_DUAL {0}] [get_bd_cells cnn_reset_gpio]
    create_bd_cell -type ip -vlnv xilinx.com:ip:util_vector_logic:2.0 cnn_stream_reset
    set_property -dict [list CONFIG.C_SIZE {1} CONFIG.C_OPERATION {and}] [get_bd_cells cnn_stream_reset]
    set_property CONFIG.NUM_MI 2 [get_bd_cells smartconnect_0]
    connect_bd_intf_net [get_bd_intf_pins smartconnect_0/M01_AXI] [get_bd_intf_pins cnn_reset_gpio/S_AXI]
    connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0] [get_bd_pins cnn_reset_gpio/s_axi_aclk]
    connect_bd_net [get_bd_pins rst_ps8_0_99M/peripheral_aresetn] \
        [get_bd_pins cnn_reset_gpio/s_axi_aresetn] [get_bd_pins cnn_stream_reset/Op1]
    connect_bd_net [get_bd_pins cnn_reset_gpio/gpio_io_o] [get_bd_pins cnn_stream_reset/Op2]
    foreach pin {axis_data_fifo_0/s_axis_aresetn axis_data_fifo_1/s_axis_aresetn zcu102_cnn_mnist_axis_0/aresetn} {
        set p [get_bd_pins $pin]
        disconnect_bd_net [get_bd_nets -of_objects $p] $p
        connect_bd_net [get_bd_pins cnn_stream_reset/Res] $p
    }
    assign_bd_address -offset 0xA0010000 -range 64K \
        -target_address_space [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] \
        [get_bd_addr_segs cnn_reset_gpio/S_AXI/Reg]
}

if {$enable_ov7670} { source [file join $hw_dir src tcl bd_add_ov7670.tcl] }

# Force parameter propagation; a saved "validated" flag can hide empty SmartConnect SBDs.
validate_bd_design -force
save_bd_design
reset_target all $bd
if {$enable_ov7670} { set_property SYNTH_CHECKPOINT_MODE Hierarchical $bd }
generate_target all $bd
set wrappers [get_files -quiet *mpsoc_preset_wrapper.v]
if {[llength $wrappers]} { remove_files $wrappers }
add_files -norecurse [make_wrapper -files $bd -top]
set_property top mpsoc_preset_wrapper [get_filesets sources_1]
set mem_files [glob -directory [file join $hw_dir src rtl cnn_mnist] *.mem]
if {[llength $mem_files] != 16} { error "Esperados 16 arquivos .mem." }
foreach mem $mem_files {
    if {![llength [get_files -quiet -all *[file tail $mem]]]} { add_files -norecurse $mem }
    set_property file_type {Memory File} [get_files -all *[file tail $mem]]
}
update_compile_order -fileset sources_1
}
set pre [file join $hw_dir src tcl limit_build_threads.tcl]
if {![llength [get_files -quiet -all *limit_build_threads.tcl]]} {
    add_files -fileset utils_1 -norecurse $pre
}
foreach r [get_runs -filter {IS_SYNTHESIS == 1}] {
    set properties [list_property $r]
    if {[lsearch -exact $properties AUTO_INCREMENTAL_CHECKPOINT] >= 0} {
        set_property AUTO_INCREMENTAL_CHECKPOINT 0 $r
    }
    if {[lsearch -exact $properties INCREMENTAL_CHECKPOINT] >= 0} {
        set_property INCREMENTAL_CHECKPOINT {} $r
    }
    if {[lsearch -exact $properties STEPS.SYNTH_DESIGN.TCL.PRE] >= 0} {
        set_property STEPS.SYNTH_DESIGN.TCL.PRE $pre $r
    }
}
set_property STEPS.INIT_DESIGN.TCL.PRE $pre [get_runs impl_1]
report_ip_status -file [file join $reports ip_status.rpt]
if {![string match "*Complete*" [get_property STATUS [get_runs synth_1]]]} {
    launch_runs synth_1 -jobs 1
    wait_on_run synth_1
}
if {![string match "*Complete*" [get_property STATUS [get_runs synth_1]]]} { error "Sintese incompleta." }
open_run synth_1
report_drc -file [file join $reports drc_synth.rpt]
set boxes [get_cells -hier -filter {IS_BLACKBOX == 1}]
if {[llength $boxes]} { error "Black boxes nao resolvidas: $boxes" }
report_utilization -file [file join $reports utilization_synth.rpt]
close_design

if {![string match "route_design Complete*" [get_property STATUS [get_runs impl_1]]] &&
    ![string match "write_bitstream Complete*" [get_property STATUS [get_runs impl_1]]]} {
    launch_runs impl_1 -to_step route_design -jobs 1
    wait_on_run impl_1
}
if {![string match "*Complete*" [get_property STATUS [get_runs impl_1]]]} { error "Implementacao incompleta." }
open_run impl_1
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $reports timing_routed.rpt]
report_utilization -file [file join $reports utilization_routed.rpt]
report_drc -file [file join $reports drc_routed.rpt]
if {$enable_ov7670} {
    report_io -file [file join $reports io_routed.rpt]
    report_cdc -details -file [file join $reports cdc_routed.rpt]
    report_route_status -file [file join $reports route_status_routed.rpt]
}
check_timing -verbose -file [file join $reports check_timing_routed.rpt]
set boxes [get_cells -hier -filter {IS_BLACKBOX == 1}]
if {[llength $boxes]} { error "Black boxes presentes apos implementacao." }
if {[llength [get_drc_violations -quiet -filter {SEVERITY == Error}]]} { error "DRC com erros; exportacao interrompida." }
foreach type {max min} {
    set paths [get_timing_paths -delay_type $type -max_paths 1]
    if {![llength $paths]} { error "Nenhum caminho de timing $type foi analisado." }
    set slack [get_property SLACK [lindex $paths 0]]
    puts "ROUTED_SLACK_$type=$slack"
    if {$slack < 0} { error "Timing $type nao atendido: $slack ns." }
}
close_design
if {![string match "write_bitstream Complete*" [get_property STATUS [get_runs impl_1]]]} {
    launch_runs impl_1 -to_step write_bitstream -jobs 1
    wait_on_run impl_1
}
if {![string match "*Complete*" [get_property STATUS [get_runs impl_1]]]} { error "Bitstream incompleto." }
open_run impl_1
file mkdir $output
write_hw_platform -fixed -include_bit -force -file [file join $output $product.xsa]
file copy -force [file join [get_property DIRECTORY [get_runs impl_1]] mpsoc_preset_wrapper.bit] \
    [file join $output $product.bit]
set hwh [glob -nocomplain [file join $work cnn.gen sources_1 bd mpsoc_preset hw_handoff mpsoc_preset.hwh]]
if {[llength $hwh] == 1} { file copy -force [lindex $hwh 0] [file join $output $product.hwh] }
file mkdir [file join $output reports]
foreach report [glob -directory $reports *.rpt] {
    file copy -force $report [file join $output reports [file tail $report]]
}
puts "RELEASE_XSA=[file join $output $product.xsa]"
puts "RELEASE_PROJECT=[file join $work cnn.xpr]"
close_project
