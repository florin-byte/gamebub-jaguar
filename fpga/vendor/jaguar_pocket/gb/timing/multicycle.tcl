# Atari Jaguar on the Game Bub: multicycle constraints proved on the netlist being implemented.
#
# The console runs on a clock four times faster than its original one and most of its registers load in
# one quarter only. plat_xdc.py (phase_analysis.py) proves, from the netlist alone, how many clocks every
# (launch register, capture pin) pair really has. gb293_multicycle exports the netlist after opt_design,
# runs that proof and applies the result, restricted to cells on the console clock. Afterwards the same
# export and proof on the routed netlist, compared with verify_mc.py, shows that nothing the tools changed
# later invalidated a constraint (first timing-clean build: the two netlists were identical).
#
# Use: build.tcl in this folder (the platform's direct build with this step called right after opt_design).
# Settings, before sourcing: gb_dir = folder for the exported graph (default: the current folder),
# gb_py = a Python 3 interpreter that is not Vivado's own (default: python).
set_param general.maxThreads 8
if {![info exists gb_dir]} {set gb_dir [pwd]}
if {![info exists gb_py]} {set gb_py python}
if {![info exists gb_tag]} {set gb_tag mc}
set gb_tools [file dirname [file normalize [info script]]]

proc gb_export_graph {out} {
    set fh [open $out w]
    foreach c [get_cells -hier -filter {IS_PRIMITIVE}] {
        set ref [get_property REF_NAME $c]
        if {$ref eq "GND" || $ref eq "VCC"} continue
        set init [get_property -quiet INIT $c]
        set cinv [get_property -quiet IS_C_INVERTED $c]
        puts $fh "C\t[get_property NAME $c]\t$ref\t$init\t$cinv"
        foreach p [get_pins -of_objects $c -filter {DIRECTION == IN}] {
            set pn [get_property REF_PIN_NAME $p]
            set net [get_nets -quiet -of_objects $p]
            if {[llength $net] == 0} { puts $fh "P\t$pn\tOPEN"; continue }
            set ty [get_property TYPE $net]
            if {$ty eq "GROUND"} { puts $fh "P\t$pn\tCONST0"; continue }
            if {$ty eq "POWER"}  { puts $fh "P\t$pn\tCONST1"; continue }
            set drv [get_pins -quiet -leaf -of_objects $net -filter {DIRECTION == OUT}]
            if {[llength $drv] == 1} {
                puts $fh "P\t$pn\tD\t[get_property NAME $drv]"
            } elseif {[llength $drv] == 0} {
                puts $fh "P\t$pn\tPORT\t[get_ports -quiet -of_objects $net]"
            } else {
                puts $fh "P\t$pn\tMULTI\t$drv"
            }
        }
    }
    close $fh
}

proc gb_mc {n} {
    global f t gbcore gb_applied gb_skipped
    set nf {}; foreach c $f { if {[info exists gbcore($c)]} { lappend nf $c } }
    set nt {}; foreach p $t { set s "$p"; if {[info exists gbcore([string range $s 0 [expr {[string last / $s] - 1}]])]} { lappend nt $p } }
    incr gb_skipped [expr {[llength $f] - [llength $nf] + [llength $t] - [llength $nt]}]
    if {![llength $nf] || ![llength $nt]} return
    set_multicycle_path -setup $n -from $nf -to $nt
    set_multicycle_path -hold [expr {$n - 1}] -from $nf -to $nt
    incr gb_applied
}

proc gb293_multicycle {} {
    global gb_dir gb_py gbcore gb_applied gb_skipped gb_tag
    set t0 [clock seconds]
    file mkdir $gb_dir/export_$gb_tag
    if {![info exists ::gb_reuse_graph]} { gb_export_graph $gb_dir/export_$gb_tag/graph.tsv }
    puts "JAGUAR: graph exported in [expr {[clock seconds] - $t0}] s"
    # Vivado points Python at its own library; the analysis runs with the project's interpreter.
    foreach v {PYTHONHOME PYTHONPATH} { if {[info exists ::env($v)]} { unset ::env($v) } }
    puts [exec $gb_py $::gb_tools/plat_xdc.py $gb_dir/export_$gb_tag/graph.tsv $gb_dir/export_$gb_tag/multicycle.tcl]
    set ck [get_clocks -of_objects [get_pins handheld_top/core/shell/running_reg/C]]
    if {[llength $ck] != 1} {error "JAGUAR: console clock not found"}
    puts "JAGUAR: console clock $ck period [get_property PERIOD $ck]"
    foreach c [all_registers -clock $ck -cells] { set gbcore($c) 1 }
    foreach c [get_cells -hier -filter {REF_NAME =~ RAMB*}] {
        set k [get_clocks -quiet -of_objects [get_pins -quiet -of_objects $c -filter {REF_PIN_NAME == CLKARDCLK || REF_PIN_NAME == CLKBWRCLK}]]
        if {[llength $k] == 1 && [lindex $k 0] eq $ck} { set gbcore($c) 1 }
    }
    puts "JAGUAR: sequential cells on the console clock: [array size gbcore]"
    set fh [open $gb_dir/export_$gb_tag/multicycle.tcl r]; set text [read $fh]; close $fh
    set n [regsub -all -line {^set_multicycle_path -setup (\d+) -from \$f -to \$t; set_multicycle_path -hold \d+ -from \$f -to \$t$} $text {gb_mc \1} text]
    set gb_applied 0; set gb_skipped 0
    uplevel #0 $text
    puts "JAGUAR: constraint lines $n, applied $gb_applied, objects left out (other clocks) $gb_skipped, [expr {[clock seconds] - $t0}] s"
    if {$n == 0 || $gb_applied == 0} {error "JAGUAR: no multicycle constraints applied"}
}

