`timescale 1ns/1ps
// GB-297: real Tom memory FSM and submodules, sustained same-row phrase reads.
// No forced state/signals. This checks interface timing, not game execution.
module tb_tom_gap;
reg sys_clk=0;
always #5 sys_clk=~sys_clk;
reg [1:0] phase=0;
always @(posedge sys_clk) phase<=phase+2'd1;
wire pclk=phase==0, tlw=phase==3;
reg resetl=0, request=0;
integer stall_mode=0;
// Mode 2 deliberately holds ready low: demonstrates reissued go strobes.
wire [1:0] casl;
wire d3a,startwep;
reg old_cas=1;
wire cas_edge=old_cas && !(&casl);
wire ready=!(stall_mode==2 || (stall_mode==1 && cas_edge));
wire go_rd=d3a && !startwep && tlw;
always @(posedge sys_clk) old_cas<=&casl;
_mem dut (
.bbreq('0),
.gbreq('0),
.obbreq('0),
.sizin('0),
.dbrl(2'b11),
.dreqin('0),
.rwin(1'b1),
.bs(4'hf),
.match(1'b1),
.intdev('0),
.dram(1'b1),
.fextdev('0),
.fintdev('0),
.fdram(1'b1),
.from('0),
.cpu32('0),
.refreq('0),
.dspd('0),
.romspd('0),
.iospd('0),
.a('0),
.mw(2'd3),
.ourack('0),
.resetl(resetl),
.clk(pclk),
.bglin(1'b1),
.brlin(1'b1),
.ihandler('0),
.bigend('0),
.bgain('0),
.abs('0),
.testen('0),
.waitl(1'b1),
.fastrom('0),
.m68k('0),
.pclk(pclk),
.w_in(4'd8),
.rw_in(1'b1),
.mreq_in(request),
.justify_in('0),
.tlw(tlw),
.ram_rdy(ready),
.sys_clk(sys_clk),
.turbo('0),
.casl(casl),.d3a(d3a),.startwep(startwep));
integer cycle=0,previous=-1,count=0,min_gap=999;
always @(posedge sys_clk) begin
cycle=cycle+1;
if(resetl && go_rd) begin
if(previous>=0) begin
if(cycle-previous<min_gap) min_gap=cycle-previous;
$display("GO cycle=%0d gap=%0d stall=%0d",cycle,cycle-previous,stall_mode);
end
previous=cycle; count=count+1;
end
end
initial begin
if($value$plusargs("stall=%d",stall_mode)) begin end
repeat(20) @(negedge sys_clk);
resetl=1;request=1;
repeat(200) @(negedge sys_clk);
$display("TOM_GAP stall=%0d count=%0d min_gap=%0d",stall_mode,count,min_gap);
if(count<4 || min_gap!=(stall_mode==2 ? 4 : stall_mode==1 ? 12 : 8)) $fatal(1,"Unexpected Tom request gap");
$finish;
end
endmodule
