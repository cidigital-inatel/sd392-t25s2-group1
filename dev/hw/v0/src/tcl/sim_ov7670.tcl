# Simula camera -> reducao -> CNN real. Sao varios quadros VGA completos: pode levar dezenas de minutos no XSim.
set hw_dir [file normalize [file join [file dirname [info script]] .. ..]]
set rtl_dir [file join $hw_dir src rtl]
create_project -force ov7670_sim [file join $hw_dir build ov7670_sim] -part xczu9eg-ffvb1156-2-e
add_files -norecurse [glob [file join $rtl_dir cnn_mnist *.v] [file join $rtl_dir ov7670 *.v]]
set mem_files [glob [file join $rtl_dir cnn_mnist *.mem]]
add_files -norecurse $mem_files
set_property file_type {Memory File} [get_files $mem_files]
set tb [file join $hw_dir src tb ov7670 ov7670_mnist_axis_tb.v]
set vectors [glob [file join $hw_dir src tb cnn_mnist *.mem]]
add_files -fileset sim_1 -norecurse [concat $tb $vectors]
set_property file_type SystemVerilog [get_files $tb]
set_property file_type {Memory File} [get_files $vectors]
set_property top ov7670_mnist_axis [get_filesets sources_1]
set_property top ov7670_mnist_axis_tb [get_filesets sim_1]
set_property xsim.simulate.runtime {0ns} [get_filesets sim_1]
update_compile_order -fileset sim_1
launch_simulation
run all
close_sim
close_project
