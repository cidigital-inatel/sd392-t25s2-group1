# Standalone PE benchmark, not the full ZCU102 block design.
set pe_dir [file normalize [file join [file dirname [info script]] ../..]]
if {[info exists ::env(PE_REPORT_DIR)] && $::env(PE_REPORT_DIR) ne ""} {
    set out_dir [file normalize $::env(PE_REPORT_DIR)]
} else {
    set out_dir [file join $pe_dir build pe timing]
}
file mkdir $out_dir
cd $out_dir
set_param general.maxThreads 2
set part xczu9eg-ffvb1156-2-e
create_project -in_memory -part $part
add_files [file join $pe_dir rtl processing_element.v]
add_files [file join $pe_dir tb pe_timing_wrapper.sv]
add_files -fileset constrs_1 [file join $pe_dir constraints pe.xdc]
synth_design -top pe_timing_wrapper -part $part
report_utilization -file [file join $out_dir utilization_synth.rpt]
opt_design
place_design
route_design
report_utilization -file [file join $out_dir utilization_routed.rpt]
report_timing_summary -delay_type min_max -report_unconstrained \
    -file [file join $out_dir timing_routed.rpt]
report_timing -delay_type max -max_paths 10 -file [file join $out_dir setup_routed.rpt]
report_timing -delay_type min -max_paths 10 -file [file join $out_dir hold_routed.rpt]
check_timing -verbose -file [file join $out_dir check_timing_routed.rpt]
report_drc -file [file join $out_dir drc_routed.rpt]
puts "PE benchmark reports: $out_dir"
exit
