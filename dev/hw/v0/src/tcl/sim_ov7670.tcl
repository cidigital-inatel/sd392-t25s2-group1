# tclsh dev/hw/v0/src/tcl/sim_ov7670.tcl (Vivado 2024.2 no PATH)
# Também pode ser chamado pelo Vivado em batch.
set hw_dir [file normalize [file join [file dirname [info script]] .. ..]]
set rtl [file join $hw_dir src rtl]
set tb [file join $hw_dir src tb]
set output [file join $hw_dir build ov7670_test]
file mkdir $output
set start [pwd]
cd $output
set failure [catch {
    foreach mem [glob [file join $rtl cnn_mnist *.mem] [file join $tb cnn_mnist *.mem]] {
        file copy -force $mem .
    }
    set sources [glob [file join $rtl cnn_mnist *.v] [file join $rtl ov7670 *.v]]
    exec xvlog {*}$sources >compile.log 2>@1
    exec xvlog -sv [file join $tb ov7670 ov7670_mnist_axis_tb.v] >>compile.log 2>@1
    exec xelab -timescale 1ns/1ps -mt 2 ov7670_mnist_axis_tb -s cam_tb >elab.log 2>@1
    exec xsim cam_tb --runall >sim.log 2>@1
    set fd [open sim.log r]
    set log [read $fd]
    close $fd
    puts $log
    if {![regexp -line {^PASS$} $log] || [regexp -nocase -line {^(fatal|error):} $log]} {
        error "Teste de camera sem PASS ou com erros"
    }
} reason]
cd $start
if {$failure} { error "$reason. Consulte os logs em $output" }
