`timescale 1ns/1ps
// GB-293: a ch1 write request that reaches the real SDRAM controller while it is busy (a cartridge read is
// running), through the GB-286 input registers, with the console's bus moving on two clocks later because
// it was not stalled. Then the word is read back through the controller.
// +raw=1 (upstream behaviour): the SDRAM must end up with something other than what was asked.
// +raw=0 (GAMEBUB_REQ_LATCH): the SDRAM holds exactly the requested word at the requested column.
module tb_wdef;
    localparam real CLK_NS = 9.40171;
    logic clk = 0;
    always #(CLK_NS/2.0) clk = ~clk;
    logic        init = 1;
    wire  [15:0] dq;
    logic [12:0] sa;
    logic [1:0]  sba;
    logic        scs_n, sras_n, scas_n, swe_n, sdqml, sdqmh, scke, sclk;
    logic [10:3] ch1_addr  = '0;
    logic [12:0] ch1_caddr = '0;
    logic [63:0] ch1_dout, ch1_din = 64'h0;
    logic        ch1_reqr = 0, ch1_reqw = 0, ch1_ref = 0, ch1_act = 0, ch1_pch = 0;
    logic        ch1_rnw = 1, ch1_ready, ch1_64 = 1;
    logic [7:0]  ch1_be = 8'hFF;
    logic [23:1] ch2_addr = '0;
    logic        ch2_addr_ext = 0;
    logic [31:0] ch2_dout;
    logic [15:0] ch2_din = '0;
    logic        ch2_req = 0, ch2_rnw = 1, ch2_ready;
    logic [1:0]  ch2_be = 2'b11;
    logic        ram64, raw = 0;
    reg [7:0]  pipe_addr = 0;
    reg [12:0] pipe_caddr = 0;
    reg [63:0] pipe_din = 0;
    reg pipe_reqr = 0, pipe_reqw = 0, pipe_ref = 0, pipe_act = 0, pipe_pch = 0, pipe_rnw = 0, pipe_64 = 0;
    reg [7:0]  pipe_be = 0;
    always @(posedge clk) begin
        pipe_addr <= ch1_addr; pipe_caddr <= ch1_caddr; pipe_din <= ch1_din; pipe_reqr <= ch1_reqr;
        pipe_reqw <= ch1_reqw; pipe_ref <= ch1_ref; pipe_act <= ch1_act; pipe_pch <= ch1_pch;
        pipe_rnw <= ch1_rnw; pipe_be <= ch1_be; pipe_64 <= ch1_64;
    end
    wire rd_done;
    wire [3:0] rd_tag;
    sdram dut (
        .init(init), .clk(clk),
        .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh),
        .SDRAM_BA(sba), .SDRAM_nCS(scs_n), .SDRAM_nWE(swe_n),
        .SDRAM_nRAS(sras_n), .SDRAM_nCAS(scas_n), .SDRAM_CKE(scke), .SDRAM_CLK(sclk),
        .ch1_rd_done(rd_done), .ch1_tag(4'd0), .ch1_rd_tag(rd_tag), .ch1_raw(raw),
        .ch1_addr(pipe_addr), .ch1_caddr(pipe_caddr), .ch1_dout(ch1_dout),
        .ch1_din(pipe_din), .ch1_reqr(pipe_reqr), .ch1_reqw(pipe_reqw),
        .ch1_ref(pipe_ref), .ch1_act(pipe_act), .ch1_pch(pipe_pch),
        .ch1_rnw(pipe_rnw), .ch1_be(pipe_be), .ch1_ready(ch1_ready), .ch1_64(pipe_64),
        .ch2_addr(ch2_addr), .ch2_addr_ext(ch2_addr_ext), .ch2_dout(ch2_dout),
        .ch2_din(ch2_din), .ch2_req(ch2_req), .ch2_rnw(ch2_rnw),
        .ch2_be(ch2_be), .ch2_ready(ch2_ready),
        .ch3_addr(24'h543210), .ch3_dout(), .ch3_din(32'h0), .ch3_req(1'b1),
        .ch3_rnw(1'b1), .ch3_ready(),
        .ram64(ram64), .self_refresh(1'b0)
    );
    sdram_model mem (.clk(sclk), .dq(dq), .a(sa), .ba(sba),
        .cs_n(scs_n), .ras_n(sras_n), .cas_n(scas_n), .we_n(swe_n));
    task automatic step; @(posedge clk); #1; @(negedge clk); endtask
    logic [63:0] got;
    task automatic rd(input [7:0] col, output [63:0] w);
        ch1_rnw = 1; ch1_addr = col; ch1_reqr = 1; step(); ch1_reqr = 0;
        repeat (30) step();
        w = ch1_dout;
    endtask
    task automatic wr(input [7:0] col, input [63:0] w);
        ch1_rnw = 0; ch1_caddr = {5'b0, col}; ch1_din = w; ch1_be = 8'hFF; ch1_reqw = 1; step(); ch1_reqw = 0;
        repeat (30) step(); ch1_rnw = 1;
    endtask
    initial begin
        int r, hold;
        logic [63:0] a, b;
        if ($value$plusargs("raw=%d", r)) raw = r[0];
        hold = 2; if ($value$plusargs("hold=%d", hold)) begin end
        repeat (8) step(); init = 0; repeat (14000) step();
        ch1_caddr = 0; ch1_act = 1; step(); ch1_act = 0; repeat (16) step();
        // two words with known contents, written while the controller is idle
        wr(8'h20, 64'h0A0A0A0A_0B0B0B0B);
        wr(8'h30, 64'h0C0C0C0C_0D0D0D0D);
        rd(8'h20, a); rd(8'h30, b);
        if (a !== 64'h0A0A0A0A_0B0B0B0B || b !== 64'h0C0C0C0C_0D0D0D0D) $fatal(1, "setup readback %016x %016x", a, b);
        // a cartridge read keeps the controller busy; one clock later the console asks to write word 0x20,
        // holds its bus for `hold` clocks and moves on to the next access (column 0x30, other data).
        ch2_addr = 23'h100; ch2_req = 1; step(); ch2_req = 0;
        ch1_rnw = 0; ch1_caddr = 13'h20; ch1_din = 64'h11112222_33334444; ch1_be = 8'hFF; ch1_reqw = 1; step(); ch1_reqw = 0;
        repeat (hold - 1) step();
        ch1_caddr = 13'h30; ch1_din = 64'hDEADBEEF_CAFEF00D; ch1_be = 8'h0F; ch1_rnw = 1;
        repeat (40) step();
        rd(8'h20, a); rd(8'h30, b);
        $display("RESULT raw=%0d hold=%0d: word 0x20 = %016x (asked 1111222233334444), word 0x30 = %016x (was 0c0c0c0c0d0d0d0d) | deferred %0d changed %0d",
            raw, hold, a, b, dut.dg_wdef, dut.dg_wdiff);
        if (raw) begin
            if (a === 64'h11112222_33334444 && b === 64'h0C0C0C0C_0D0D0D0D) $display("NOTE: raw mode did not corrupt with this hold");
            else $display("PASS: upstream behaviour loses or corrupts the deferred write");
        end else begin
            if (a === 64'h11112222_33334444 && b === 64'h0C0C0C0C_0D0D0D0D) $display("PASS: the deferred write is executed as asked");
            else $fatal(1, "request latch failed");
        end
        $finish;
    end
endmodule
