# Generate a functional netlist for the default PE on the ZCU102 device.
set pe_dir [file normalize [file join [file dirname [info script]] ../..]]
if {[info exists ::env(PE_NETLIST_DIR)] && $::env(PE_NETLIST_DIR) ne ""} {
    set out_dir [file normalize $::env(PE_NETLIST_DIR)]
} else {
    set out_dir [file join $pe_dir build pe netlist]
}
file mkdir $out_dir
cd $out_dir
set_param general.maxThreads 2
set part xczu9eg-ffvb1156-2-e
create_project -in_memory -part $part
add_files [file join $pe_dir rtl processing_element.v]
add_files -fileset constrs_1 [file join $pe_dir constraints pe.xdc]
synth_design -top processing_element -part $part
write_verilog -force -mode funcsim [file join $out_dir processing_element_netlist.v]
report_utilization -file [file join $out_dir utilization.rpt]
exit
