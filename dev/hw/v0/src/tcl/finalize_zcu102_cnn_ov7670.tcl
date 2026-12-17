# Gera o XSA com a OV7670 usando o mesmo fluxo e as mesmas verificacoes da v0.
# vivado -mode batch -source finalize_zcu102_cnn_ov7670.tcl ?-tclargs SOURCE_XPR | --resume BUILD_XPR?
set enable_ov7670 1
source [file join [file dirname [file normalize [info script]]] finalize_zcu102_cnn_mnist.tcl]
