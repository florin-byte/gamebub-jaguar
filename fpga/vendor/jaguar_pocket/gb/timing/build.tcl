# Atari Jaguar on the Game Bub: full build = the platform's direct build (scripts/rev2/vivado_direct_impl.tcl,
# unchanged) with the multicycle step of multicycle.tcl called right after opt_design.
# vivado -mode batch -source build.tcl -tclargs <bundle folder> <output folder> <core name>
# Set gb_py before sourcing if `python` is not a Python 3 on the path.
set gb_dir [file normalize [lindex $argv 1]]
source [file join [file dirname [file normalize [info script]]] multicycle.tcl]
set gb_impl [file normalize [file join $gb_tools .. .. .. .. .. scripts rev2 vivado_direct_impl.tcl]]
set fh [open $gb_impl r]; set gb_text [read $fh]; close $fh
set gb_marker "\n    opt_design {*}\$directive\n"
set gb_at [string first $gb_marker $gb_text]
if {$gb_at < 0 || [string last $gb_marker $gb_text] != $gb_at} {error "JAGUAR: could not place the multicycle step"}
set gb_text [string replace $gb_text $gb_at [expr {$gb_at + [string length $gb_marker] - 1}] "${gb_marker}    gb293_multicycle\n"]
set synth_fresh true
eval $gb_text
