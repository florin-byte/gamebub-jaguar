`timescale 1ns/1ps
// GB-293: a 64-bit ch1 read is two READ commands (lower half, then upper half two clocks later with
// saved_addr). Read A is queued behind a cartridge read; the console, not stalled, asks for read B `gap`
// clocks after A. Does A's completed word still hold A's upper half?
module tb_r2;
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
    reg [3:0]  tag = 0, pipe_tag = 0;
    always @(posedge clk) begin
        pipe_addr <= ch1_addr; pipe_caddr <= ch1_caddr; pipe_din <= ch1_din; pipe_reqr <= ch1_reqr;
        pipe_reqw <= ch1_reqw; pipe_ref <= ch1_ref; pipe_act <= ch1_act; pipe_pch <= ch1_pch;
        pipe_rnw <= ch1_rnw; pipe_be <= ch1_be; pipe_64 <= ch1_64; pipe_tag <= tag;
    end
    wire rd_done;
    wire [3:0] rd_tag;
    sdram dut (
        .init(init), .clk(clk),
        .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh),
        .SDRAM_BA(sba), .SDRAM_nCS(scs_n), .SDRAM_nWE(swe_n),
        .SDRAM_nRAS(sras_n), .SDRAM_nCAS(scas_n), .SDRAM_CKE(scke), .SDRAM_CLK(sclk),
        .ch1_rd_done(rd_done), .ch1_tag(pipe_tag), .ch1_rd_tag(rd_tag), .ch1_raw(raw),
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
    logic [63:0] first_word = 0, second_word = 0;
    logic [3:0] first_tag = 0, second_tag = 0;
    int n_done = 0;
    always @(posedge clk) if (rd_done) begin
        n_done <= n_done + 1;
        if (n_done == 0) begin first_word <= ch1_dout; first_tag <= rd_tag; end
        if (n_done == 1) begin second_word <= ch1_dout; second_tag <= rd_tag; end
    end
    task automatic wr(input [7:0] col, input [63:0] w);
        ch1_rnw = 0; ch1_caddr = {5'b0, col}; ch1_din = w; ch1_be = 8'hFF; ch1_reqw = 1; step(); ch1_reqw = 0;
        repeat (30) step(); ch1_rnw = 1;
    endtask
    initial begin
        int r, gap, busy;
        if ($value$plusargs("raw=%d", r)) raw = r[0];
        gap = 4; if ($value$plusargs("gap=%d", gap)) begin end
        busy = 1; if ($value$plusargs("busy=%d", busy)) begin end
        repeat (8) step(); init = 0; repeat (14000) step();
        ch1_caddr = 0; ch1_act = 1; step(); ch1_act = 0; repeat (16) step();
        wr(8'h20, 64'hAAAA1111_AAAA2222);
        wr(8'h21, 64'hBBBB3333_BBBB4444);
        @(negedge clk); n_done = 0;
        if (busy) begin ch2_addr = 23'h100; ch2_req = 1; step(); ch2_req = 0; end
        ch1_addr = 8'h20; tag = 4'd1; ch1_reqr = 1; step(); ch1_reqr = 0;      // read A
        repeat (gap - 1) step();
        ch1_addr = 8'h21; tag = 4'd2; ch1_reqr = 1; step(); ch1_reqr = 0;      // read B, `gap` clocks after A
        repeat (60) step();
        $display("RESULT raw=%0d busy=%0d gap=%0d: completions %0d | first tag %0d word %016x | second tag %0d word %016x",
            raw, busy, gap, n_done, first_tag, first_word, second_tag, second_word);
        if (n_done >= 1 && first_tag == 1 && first_word !== 64'hAAAA1111_AAAA2222)
            $display("BAD: read A completed with a word that is not A's");
        else if (n_done >= 1 && first_tag == 1) $display("ok: read A complete and correct");
        else $display("NOTE: first completion is tag %0d", first_tag);
        if (n_done < 2) $display("NOTE: only %0d completion(s) for two requests", n_done);
        $finish;
    end
endmodule
