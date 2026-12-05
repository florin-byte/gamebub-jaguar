# Atari Jaguar on GameBub rev2: SDRAM pin timing.
#
# Chip: Winbond W9825G6KH-6 (datasheet revision A04, AC characteristics, grade -6). The controller
# (xilinx/upstream/mem/sdram_dual.sv) runs it at CL2, 106.25 MHz (tCK min at CL2: 7.5 ns):
#   tAC (CL2) max 6.0 ns   tOH min 3.0 ns
#   tDS / tAS / tCMS / tCKS (setup) 1.5 ns   tDH / tAH / tCMH / tCKH (hold) 0.8 ns
# Board allowances as in the Saturn build on the same board (saturn.xdc): trace 0.8 ns max, 0.2 ns min,
# clock skew 0.2 ns.
#
# The chip's clock is forwarded through an ODDR from its own MMCM output (GAMEBUB_SDRAM_CLK); its
# phase is set in JaguarCore.scala and can be trimmed at run time.
create_generated_clock -name jag_sdram_ck -divide_by 1 \
    -source [get_pins -hier -filter {NAME =~ */sdram/sdramclk_ddr/C}] [get_ports sdram_clk]
# The phase-shift control of the SDRAM clock is quasi-static (changed only from a settings register).

set jag_dram_outputs [get_ports {sdram_cs_n[*] sdram_cke[*] sdram_ras_n sdram_cas_n sdram_we_n sdram_ldqm sdram_udqm sdram_bs[*] sdram_a[*] sdram_dq[*]}]
# Setup 1.5 + skew 0.2; hold 0.8 + skew 0.2.
set_output_delay -clock jag_sdram_ck -max 1.7 $jag_dram_outputs
set_output_delay -clock jag_sdram_ck -min -1.0 $jag_dram_outputs
# Read data: tAC 6.0 + trace 0.8; tOH 3.0 + trace 0.2.
set_input_delay -clock jag_sdram_ck -max 6.8 [get_ports {sdram_dq[*]}]
set_input_delay -clock jag_sdram_ck -min 3.2 [get_ports {sdram_dq[*]}]
# Capture edge. With CL2 the chip drives a word after its clock edge X and holds it until tOH after
# X + T. The controller's delay line (data_ready_delay1 in sdram_dual.sv, checked against the CL2
# model in netsim/sdram_model_v5032.sv) takes it at the controller edge 3T, where the READ went out
# at edge 0 and X = phase + T: the second controller edge after X for any phase below T. Hold is
# checked at the edge before it, which is where the previous word would otherwise be taken.
set jag_dq_cap [get_cells -hier -filter {IS_SEQUENTIAL && NAME =~ */sdram/dq_reg_reg*}]
set_multicycle_path 2 -setup -from [get_ports {sdram_dq[*]}] -to $jag_dq_cap

# Diagnostic samples of the console's address bus (shell registers 0x48..0x54): read by the firmware only,
# taken once every 2^18 clocks; a sample caught in transition is acceptable, so they are not timed.
set_false_path -to [get_cells -hier -filter {IS_SEQUENTIAL && NAME =~ */shell/diag_abus0_reg*}]
