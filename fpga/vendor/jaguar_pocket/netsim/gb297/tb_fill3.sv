`timescale 1ns/1ps
// GB-293: Codex's GB-295 controller test (real SDRAM controller, GB-286 input registers, SDRAM model,
// cartridge read ahead of read A, reads A and B eight clocks apart) on the block cache with the three
// fill modes. +mode=2: B must end up holding A's upper half (the defect). +mode=0: B holds its own.
// +mode=1: B is not filled at all (two reads were in flight).
module tb_fill3;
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
    logic        ram64;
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
    wire [3:0] go_tag, rd_tag;
    logic [1:0] mode = 0;
    sdram dut (
        .init(init), .clk(clk),
        .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh),
        .SDRAM_BA(sba), .SDRAM_nCS(scs_n), .SDRAM_nWE(swe_n),
        .SDRAM_nRAS(sras_n), .SDRAM_nCAS(scas_n), .SDRAM_CKE(scke), .SDRAM_CLK(sclk),
        .ch1_rd_done(rd_done), .ch1_tag(go_tag), .ch1_rd_tag(rd_tag), .ch1_raw(1'b0),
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
    reg [7:0] cas_latch = 0;
    reg [9:0] ras_latch = 0;
    reg old_reqw = 0;
    always @(posedge clk) begin
        old_reqw <= pipe_reqw;
        if (pipe_reqr) cas_latch <= pipe_addr;
        if (pipe_reqw) cas_latch <= pipe_caddr[7:0];
        if (pipe_act) ras_latch <= pipe_caddr[9:0];
    end
    reg cas = 0;
    wire hit;
    wire [31:0] q;
    blkcache cache (.clk(clk), .rst(1'b0), .sdram_addr({ras_latch, cas_latch}), .rd_cas(cas),
        .wr_go(old_reqw), .wr_data(pipe_din[63:32]), .wr_be(pipe_be[7:4]),
        .rd_done(rd_done), .rd_data(ch1_dout[63:32]),
        .rd_go(pipe_reqr), .go_tag(go_tag), .rd_tag(rd_tag), .fill_mode(mode),
        .hit(hit), .q(q), .cached_blocks(), .n_reassign());
    int cyc = 0, base = 1000000, n_done = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (cyc >= base && cyc < base + 30)
            $display("t=%0d go=%b tag=%x cas=%b addr=%05x hit=%b q=%08x done=%b rtag=%x data=%08x pend=%b ftag=%x outst=%0d wb=%x/%04x/%08x",
                cyc - base, ch1_reqr, go_tag, cas, {ras_latch, cas_latch}, hit, q, rd_done, rd_tag, ch1_dout[63:32],
                cache.fill_pend, cache.fill_tag, cache.outst, cache.wb_be, cache.wb_addr, cache.wb_data);
        if (rd_done) begin
            n_done++;
            if (n_done == 1 && ch1_dout[63:32] !== 32'h11112222) $fatal(1, "bad A response");
            if (n_done == 2 && ch1_dout[63:32] !== 32'h33334444) $fatal(1, "bad B response");
        end
    end
    task automatic step; @(posedge clk); #1; @(negedge clk); endtask
    initial begin
        int m;
        if ($value$plusargs("mode=%d", m)) mode = m[1:0];
        repeat (8) step(); init = 0; repeat (14000) step();
        ch1_caddr = 0; ch1_act = 1; step(); ch1_act = 0; repeat (16) step();
        mem.preload(0, 0, 10'h040, 16'h7777); mem.preload(0, 0, 10'h041, 16'h8888);
        mem.preload(1, 0, 10'h040, 16'h1111); mem.preload(1, 0, 10'h041, 16'h2222);
        mem.preload(0, 0, 10'h042, 16'h9999); mem.preload(0, 0, 10'h043, 16'haaaa);
        mem.preload(1, 0, 10'h042, 16'h3333); mem.preload(1, 0, 10'h043, 16'h4444);
        cache.slot_act = 1;
        ch1_rnw = 0; ch1_caddr = 13'h20; ch1_din = 64'h1111222277778888; ch1_reqw = 1; step(); ch1_reqw = 0;
        repeat (20) step(); ch1_rnw = 1;
        ch2_addr = 23'h100; ch2_req = 1; step(); ch2_req = 0;
        base = cyc;
        for (int t = 0; t < 32; t++) begin
            ch1_reqr = (t == 0 || t == 8);
            ch1_addr = (t < 8) ? 8'h20 : 8'h21;
            cas = (t == 5 || t == 13);
            step();
        end
        if (n_done != 2) $fatal(1, "expected two real responses, got %0d", n_done);
        $display("RESULT mode=%0d B: hit=%b q=%08x | fills=%0d not armed=%0d stale=%0d lost=%0d compared=%0d bad=%0d",
            mode, hit, q, cache.dg_fill, cache.dg_noarm, cache.dg_stale, cache.dg_lost, cache.dg_cmp, cache.dg_bad);
        case (mode)
            2: if (hit && q === 32'h11112222) $display("PASS: original mode reproduces the defect (B holds A's half)");
               else $fatal(1, "original mode did not reproduce the defect");
            0: if (hit && q === 32'h33334444) $display("PASS: exact mode fills B with its own completion");
               else $fatal(1, "exact mode failed");
            1: if (!hit) $display("PASS: safe mode leaves B invalid (two reads were in flight)");
               else $fatal(1, "safe mode filled B");
            default: ;
        endcase
        $finish;
    end
endmodule
