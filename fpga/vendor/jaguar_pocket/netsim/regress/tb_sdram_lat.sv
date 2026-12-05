// Read latency of the SDRAM controller's channel 1, seen from the request (GB-286).
//
// One request is a single-cycle ch1_reqr pulse with ch1_addr valid, as jaguar_top.sv drives it from
// dram_go_rd. "Edge 0" is the rising clock edge that samples the pulse. The bench reports, per read:
//   visible  : the first edge N after which ch1_dout holds the complete 64-bit word
//   capture  : N + 1, the first edge at which a register fed by ch1_dout would take the word
//   done     : the edge after which ch1_rd_done is high
//   ontime   : the controller's own "issued in the request cycle" flag after the read
// Three cases: a read that finds the controller idle; a read requested k cycles after the row was
// opened (ch1_pch, then ch1_act, then the read: the RAS-then-CAS order of a DRAM access); and a read
// requested k cycles after a channel 2 read request, which the controller queues behind channel 2.
//
// Data is placed with the model's preload(), not written through the bus. Every read must return the
// preloaded word; a wrong or missing word fails the bench. Latencies are printed, not judged: pass
// +exp_idle=<capture>, +exp_act=<worst capture> and/or +exp_ch2=<worst capture> to make them part of
// the verdict.
`timescale 1ns/1ps

module tb_sdram_lat;
    localparam real CLK_NS = 9.40171;          // 106.363636 MHz
    localparam [12:0] ROW  = 13'h0010;

    logic clk = 0;
    always #(CLK_NS/2.0) clk = ~clk;

    logic        init = 1;
    wire  [15:0] dq;
    wire  [12:0] sa;
    wire  [1:0]  sba;
    wire         scs_n, sras_n, scas_n, swe_n, sdqml, sdqmh, scke, sclk;

    logic [10:3] ch1_addr  = '0;
    logic [12:0] ch1_caddr = ROW;
    wire  [63:0] ch1_dout;
    logic        ch1_reqr = 0, ch1_act = 0, ch1_pch = 0;
    wire         ch1_ready, ch1_ontime, ch1_rd_done;

    logic [23:1] ch2_addr = 23'h001234;
    wire  [31:0] ch2_dout, ch3_dout;
    logic        ch2_req = 0;
    wire         ch2_ready, ch2_rd_busy, ch3_ready, ram64;

    // GB-286: match the single input-register bank in jaguar_top.
    reg [7:0] pipe_addr = 0;
    always @(posedge clk) pipe_addr <= ch1_addr;
    reg [12:0] pipe_caddr = 0;
    always @(posedge clk) pipe_caddr <= ch1_caddr;
    reg [63:0] pipe_din = 0;
    always @(posedge clk) pipe_din <= 64'h0;
    reg [0:0] pipe_reqr = 0;
    always @(posedge clk) pipe_reqr <= ch1_reqr;
    reg [0:0] pipe_reqw = 0;
    always @(posedge clk) pipe_reqw <= 1'b0;
    reg [0:0] pipe_ref = 0;
    always @(posedge clk) pipe_ref <= 1'b0;
    reg [0:0] pipe_act = 0;
    always @(posedge clk) pipe_act <= ch1_act;
    reg [0:0] pipe_pch = 0;
    always @(posedge clk) pipe_pch <= ch1_pch;
    reg [0:0] pipe_rnw = 0;
    always @(posedge clk) pipe_rnw <= 1'b1;
    reg [7:0] pipe_be = 0;
    always @(posedge clk) pipe_be <= 8'hFF;
    reg [0:0] pipe_64 = 0;
    always @(posedge clk) pipe_64 <= 1'b1;

    sdram dut (
        .init(init), .clk(clk),
        .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh),
        .SDRAM_BA(sba), .SDRAM_nCS(scs_n), .SDRAM_nWE(swe_n),
        .SDRAM_nRAS(sras_n), .SDRAM_nCAS(scas_n), .SDRAM_CKE(scke), .SDRAM_CLK(sclk),
        .ch1_addr(pipe_addr), .ch1_caddr(pipe_caddr), .ch1_dout(ch1_dout),
        .ch1_din(pipe_din), .ch1_reqr(pipe_reqr), .ch1_reqw(pipe_reqw),
        .ch1_ref(pipe_ref), .ch1_act(pipe_act), .ch1_pch(pipe_pch),
        .ch1_rnw(pipe_rnw), .ch1_be(pipe_be), .ch1_ready(ch1_ready),
        .ch1_ontime(ch1_ontime), .ch1_rd_done(ch1_rd_done), .ch1_64(pipe_64),
        .ch2_addr(ch2_addr), .ch2_addr_ext(1'b0), .ch2_dout(ch2_dout),
        .ch2_din(16'h0), .ch2_req(ch2_req), .ch2_rnw(1'b1),
        .ch2_be(2'b11), .ch2_ready(ch2_ready), .ch2_rd_busy(ch2_rd_busy),
`ifdef POCKET_DRAMINIT
        .ch2_dram(1'b0), .ch2_dram_en(1'b0),
`endif
        .ch3_addr(24'h0), .ch3_dout(ch3_dout), .ch3_din(32'h0), .ch3_req(1'b1),
        .ch3_rnw(1'b1), .ch3_ready(ch3_ready),
        .ram64(ram64), .self_refresh(1'b0)      // no controller-timed refresh: deterministic
    );

    sdram_model mem (
        .clk(sclk), .dq(dq), .a(sa), .ba(sba),
        .cs_n(scs_n), .ras_n(sras_n), .cas_n(scas_n), .we_n(swe_n)
    );

    function automatic [15:0] cell_v(input [1:0] b, input [9:0] c);
        cell_v = {b, 4'hA, c};
    endfunction
    // A 64-bit word is two bursts of two: bank 0 gives [31:0], bank 1 gives [63:32], first beat high.
    function automatic [63:0] word_v(input [7:0] a);
        logic [9:0] c;
        c = {1'b0, a, 1'b0};
        word_v = {cell_v(2'd1, c), cell_v(2'd1, c + 10'd1), cell_v(2'd0, c), cell_v(2'd0, c + 10'd1)};
    endfunction

    int errors = 0;

    // k = 0: the controller is idle. k > 0: a channel 2 read request (kind 1) or the ch1_act that
    // reopens the row (kind 2) was sampled k edges earlier.
    task automatic rd(input [7:0] a, input int kind, input int k, output int n_vis, output int n_done, output bit ontime);
        logic [63:0] e;
        int n;
        e = word_v(a);
        if (ch1_dout === e) begin $display("  ERROR: ch1_dout already holds the word of %02x", a); errors++; end
        @(negedge clk);
        if (k > 0 && kind == 2) begin
            ch1_pch = 1; @(negedge clk); ch1_pch = 0;
            repeat (12) @(negedge clk);
        end
        if (k > 0) begin
            if (kind == 1) ch2_req = 1; else ch1_act = 1;
            @(negedge clk); ch2_req = 0; ch1_act = 0;
            repeat (k - 1) @(negedge clk);
        end
        ch1_addr = a; ch1_reqr = 1;
        @(posedge clk); #1;                      // edge 0
        ch1_reqr = 0;
        n = 0; n_vis = -1; n_done = -1;
        while (n < 40 && (n_vis < 0 || n_done < 0)) begin
            @(posedge clk); #1; n++;
            if (n_vis  < 0 && ch1_dout === e) n_vis  = n;
            if (n_done < 0 && ch1_rd_done)    n_done = n;
        end
        ontime = ch1_ontime;
        if (n_vis < 0) begin $display("  ERROR: read of %02x never returned %016x (ch1_dout %016x)", a, e, ch1_dout); errors++; end
        repeat (30) @(posedge clk);
        if (ch1_dout !== e) begin $display("  ERROR: ch1_dout of %02x changed after the read: %016x", a, ch1_dout); errors++; end
    endtask

    int v, d, idle_cap, act_cap, ch2_cap, exp;
    bit ot;

    initial begin
        for (int b = 0; b < 2; b++)
            for (int c = 0; c < 1024; c++) mem.preload(2'(b), ROW, 10'(c), cell_v(2'(b), 10'(c)));
        repeat (8) @(posedge clk);
        init = 0;
        repeat (14000) @(posedge clk);           // controller start-up
        @(negedge clk); ch1_act = 1; @(negedge clk); ch1_act = 0;   // opens the row in banks 0 and 1
        repeat (16) @(posedge clk);

        $display("ch1 read latency from the edge that samples ch1_reqr (edge 0), clk = %.4f MHz", 1000.0 / CLK_NS);
        idle_cap = 0;
        for (int i = 0; i < 4; i++) begin
            rd(8'h20 + 8'(i * 3), 0, 0, v, d, ot);
            $display("  idle controller          : visible +%0d, capture +%0d, rd_done +%0d, ontime %0d", v, v + 1, d, ot);
            if (v + 1 > idle_cap) idle_cap = v + 1;
        end
        act_cap = 0;
        for (int k = 1; k <= 6; k++) begin
            rd(8'h80 + 8'(k * 7), 2, k, v, d, ot);
            $display("  %0d after ch1_act          : visible +%0d, capture +%0d, rd_done +%0d, ontime %0d", k, v, v + 1, d, ot);
            if (v + 1 > act_cap) act_cap = v + 1;
        end
        ch2_cap = 0;
        for (int k = 1; k <= 8; k++) begin
            rd(8'h40 + 8'(k * 5), 1, k, v, d, ot);
            $display("  %0d after a ch2 request   : visible +%0d, capture +%0d, rd_done +%0d, ontime %0d", k, v, v + 1, d, ot);
            if (v + 1 > ch2_cap) ch2_cap = v + 1;
        end
        $display("LATENCY idle capture +%0d, worst after ch1_act +%0d, worst after ch2 +%0d", idle_cap, act_cap, ch2_cap);
        if ($value$plusargs("exp_idle=%d", exp) && exp != idle_cap) begin
            $display("  ERROR: idle capture expected +%0d", exp); errors++;
        end
        if ($value$plusargs("exp_act=%d", exp) && exp != act_cap) begin
            $display("  ERROR: worst capture after ch1_act expected +%0d", exp); errors++;
        end
        if ($value$plusargs("exp_ch2=%d", exp) && exp != ch2_cap) begin
            $display("  ERROR: worst capture after ch2 expected +%0d", exp); errors++;
        end
        if (errors != 0) begin $display("RESULT: FAIL (%0d errors)", errors); $fatal(1); end
        $display("RESULT: PASS");
        $finish;
    end

    initial begin
        #4_000_000;
        $display("RESULT: FAIL (timeout)");
        $fatal(1);
    end
endmodule
