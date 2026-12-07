set_param general.maxThreads 2
set root [file normalize [file join [file dirname [info script]] ..]]
if {$argv ni {{} {--integrated}}} { error "Usage: simulate.tcl ?--integrated?" }
set output [file join $root build sim]
set rtl [list [file join $root rtl processing_element.v] [file join $root rtl npu_tile_axis.v]]
set top npu_tile_axis
set tb npu_tile_tb
set project npu_tile_sim
if {$argv eq "--integrated"} {
    set output [file join $root build integration sim]
    set rtl [glob -directory [file join $root rtl] *.v]
    set top npu_system_axi
    set tb tb_npu_system_axi
    set project npu_v1_sim
}
create_project -force $project $output -part xczu9eg-ffvb1156-2-e
add_files -norecurse $rtl
add_files -fileset sim_1 -norecurse [file join $root tb ${tb}.sv]
set_property top $top [get_filesets sources_1]
set_property top $tb [get_filesets sim_1]
set_property xsim.simulate.runtime {0ns} [get_filesets sim_1]
launch_simulation
run all
close_sim
set log [file join $output ${project}.sim sim_1 behav xsim simulate.log]
set fp [open $log r]
set result [read $fp]
close $fp
if {![regexp {PASS NPU (tile|system)} $result]} { error "Testbench did not report PASS. See $log" }
close_project
