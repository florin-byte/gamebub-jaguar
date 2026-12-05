// GB-303 (simulation only, +define+GB_CONS): who takes Tom's DRAM data from the bus, and when.
//
// Two tools in one include.
//
// 1. +cons=<file>: at every load of a real consumer, the age of the bus sample it takes is counted, and
//    whether that sample differed from the true content of the SDRAM model on the driven segments.
//    k = 1..4 is the clk_sys edge after the releasing sample S at which the sample was on the bus
//    (as in gb300_chk.svh); k = 0 means the consumer did not take a fresh DRAM sample.
//      Consumers behind Tom's d register (the bus sample of edge S+k is in d after that edge and is
//      loaded at edge S+k+1):
//        BLIT  the blitter's registers that load from the bus while the blitter owns it. Every such load is
//              written to the file (not only the bad ones); info says which register:
//                1x dstd (x = dstdld), 2x dstz (x = dstzld): at load_strobe
//                4x srcd1, 8x srcz1, cx patd (x = the load enables): at the console clock tick
//        GLOD  the GPU gateway's load_data (lodstrb, external data)
//        GPRG  the GPU gateway's prog_data (pdatstrb)
//      Consumers that take the bus itself:
//        M68K  m68k_data (m68k_clk) while the 68000 reads
//        JERR  Jerry's bus latch (dinlatch at Jerry's clk)
//    "bad" is an upper bound: the differing bits are not necessarily the ones the consumer uses. Every
//    bad event goes to the file (clock, consumer, k, address, oe, bus, truth, value taken, hit).
//
// 2. +ideal=1: the DRAM word offered to Tom is replaced by the true content of the SDRAM model in every
//    clock. Release timing (ram_rdy) is untouched. A run with +ideal=1 that gives the same frames and the
//    same output trace as the run without it shows that no consumer's behaviour depended on a bus sample
//    that differed from the truth, whichever consumer it was.
`define JT dut.jaguar_top
`ifndef GB_HITSIG
`define GB_HITSIG up_sel   // the build 11 adapter (selftest of the probes) has hit_l instead
`endif
`define TOM `JT.jaguar_inst.tom_inst
`define BD `TOM.gpu_inst.blit_inst.data_inst
`define GW `TOM.gpu_inst.gateway_inst
`define JB `JT.jaguar_inst.jerry_inst.jbus_inst
    localparam int CN_BLIT = 0, CN_GLOD = 1, CN_GPRG = 2, CN_M68K = 3, CN_JERR = 4;
    integer cn_clk = 0, cn_fd = 0, cn_logged = 0, cn_i, cn_j;
    integer cn_n [0:4][0:4], cn_bad [0:4][0:4];
    reg cn_ideal = 0;
    string cn_path;
    reg [2:0] cn_k = 0, cn_kd = 0;
    reg cn_badd = 0, cn_hitd = 0;
    reg [17:0] cn_ad = 0;
    reg [2:0] cn_oed = 0;
    reg [63:0] cn_busd = 0, cn_trd = 0;
    wire [17:0] cn_a = `JT.sdram_addr;
    wire [63:0] cn_truth = {mem.mem[{2'd1, 3'd0, cn_a[17:8], 1'b0, cn_a[7:0], 1'b0}], mem.mem[{2'd1, 3'd0, cn_a[17:8], 1'b0, cn_a[7:0], 1'b1}],
                            mem.mem[{2'd0, 3'd0, cn_a[17:8], 1'b0, cn_a[7:0], 1'b0}], mem.mem[{2'd0, 3'd0, cn_a[17:8], 1'b0, cn_a[7:0], 1'b1}]};
    wire [2:0] cn_oe = `JT.dram_oe;
    wire [63:0] cn_m = {{32{cn_oe[2]}}, {16{cn_oe[1]}}, {16{cn_oe[0]}}};
    wire cn_q3b = `TOM.mem_inst.q3b;
    wire cn_win = cn_q3b && cn_oe != 0 && cn_k < 4;
    wire cn_bad_now = cn_win && ((`JT.dram_q ^ cn_truth) & cn_m) != 0;
    wire cn_bad16_now = cn_win && cn_oe[0] && (`JT.dram_q[15:0] != cn_truth[15:0]);
    wire cn_hit = `JT.gb_rd_hs[1] ? `JT.rdhs.`GB_HITSIG : `JT.use_fastram;
    wire [2:0] cn_know = cn_win ? cn_k + 3'd1 : 3'd0;
    wire cn_blit_own = `BD.blit_back | (|`BD.blit_breq);

    task automatic cn_event(input int who, input [2:0] k, input bit bad, input [17:0] a, input [2:0] oe,
                            input [63:0] bus, input [63:0] tr, input [63:0] taken, input bit hit, input [7:0] info, input bit always_log = 0);
        cn_n[who][k] = cn_n[who][k] + 1;
        if (bad) cn_bad[who][k] = cn_bad[who][k] + 1;
        if (bad || always_log) begin
            if (cn_fd != 0 && cn_logged < 4000000) begin
                cn_logged = cn_logged + 1;
                $fdisplay(cn_fd, "%0d %0d %0d %05x %x %016x %016x %016x %b %02x", cn_clk, who, k, a, oe, bus, tr, taken, hit, info);
            end
        end
    endtask

    initial begin
        for (cn_i = 0; cn_i < 5; cn_i = cn_i + 1) for (cn_j = 0; cn_j < 5; cn_j = cn_j + 1) begin cn_n[cn_i][cn_j] = 0; cn_bad[cn_i][cn_j] = 0; end
        if ($value$plusargs("cons=%s", cn_path)) begin
            cn_fd = $fopen(cn_path, "w");
            if (!cn_fd) $fatal(1, "Cannot open %s", cn_path);
            $fdisplay(cn_fd, "# clk consumer(0 BLIT,1 GLOD,2 GPRG,3 M68K,4 JERR) k addr oe bus truth taken hit info");
        end
        if ($test$plusargs("ideal")) cn_ideal = 1;
    end
    // The truth is put on Tom's DRAM input half a clock before every rising edge, from the state after the
    // previous one: the same as a combinational path from the address.
    always @(negedge clk) if (cn_ideal) force `JT.dram_q = cn_truth;

    always @(posedge clk) begin
        cn_clk <= cn_clk + 1;
        cn_k <= !cn_q3b ? 3'd0 : (cn_k == 3'd4 ? 3'd4 : cn_k + 3'd1);
        // what Tom's d register holds after this edge
        cn_kd <= (cn_win && `TOM.dinlatch != 0) ? cn_k + 3'd1 : 3'd0;
        cn_badd <= cn_bad_now; cn_hitd <= cn_hit; cn_ad <= cn_a; cn_oed <= cn_oe; cn_busd <= `JT.dram_q; cn_trd <= cn_truth;
        if (`BD.load_strobe && cn_blit_own && `BD.dstdld != 0)
            cn_event(CN_BLIT, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {`BD.load_data_1, `BD.load_data_0}, cn_hitd, {6'h04, `BD.dstdld}, 1);
        if (`BD.load_strobe && cn_blit_own && `BD.dstzld != 0)
            cn_event(CN_BLIT, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {`BD.load_data_1, `BD.load_data_0}, cn_hitd, {6'h08, `BD.dstzld}, 1);
        if (~`BD.old_clk && `BD.clk && cn_blit_own && `BD.srcd1ld != 0)
            cn_event(CN_BLIT, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {`BD.load_data_1, `BD.load_data_0}, cn_hitd, {6'h10, `BD.srcd1ld}, 1);
        if (~`BD.old_clk && `BD.clk && cn_blit_own && `BD.srcz1ld != 0)
            cn_event(CN_BLIT, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {`BD.load_data_1, `BD.load_data_0}, cn_hitd, {6'h20, `BD.srcz1ld}, 1);
        if (~`BD.old_clk && `BD.clk && cn_blit_own && `BD.patdld != 0)
            cn_event(CN_BLIT, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {`BD.load_data_1, `BD.load_data_0}, cn_hitd, {6'h30, `BD.patdld}, 1);
        if (`GW.lodstrb && !`GW.lodwr)
            cn_event(CN_GLOD, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {32'd0, `GW.lodin}, cn_hitd, 8'd0);
        if (`GW.pdatstrb)
            cn_event(CN_GPRG, cn_kd, cn_badd, cn_ad, cn_oed, cn_busd, cn_trd, {32'd0, `GW.lodatai}, cn_hitd, 8'd0);
        if (`JT.m68k_clk && `JT.jaguar_inst.fx68k_bus_en && `JT.jaguar_inst.fx68k_rw && cn_oe[0])
            cn_event(CN_M68K, cn_know, cn_bad16_now, cn_a, cn_oe, `JT.dram_q, cn_truth, {48'd0, `JT.m68k_bus_do}, cn_hit, 8'd0);
        if (`JB.dinlatch != 0 && `JB.clk && cn_oe[0])
            cn_event(CN_JERR, cn_know, cn_bad16_now, cn_a, cn_oe, `JT.dram_q, cn_truth, {32'd0, `JB.d2[31:16], `JB.d1a[15:8], `JB.d1[7:0]}, cn_hit, {6'd0, `JB.dinlatch});
    end
    final begin
        $display("CONS mode=%0d ideal=%0d (columns: k=0 not a fresh DRAM sample, k=1..4)", `JT.gb_rd_hs, cn_ideal);
        $display("CONS BLIT n=%0d/%0d/%0d/%0d/%0d bad=%0d/%0d/%0d/%0d/%0d", cn_n[0][0], cn_n[0][1], cn_n[0][2], cn_n[0][3], cn_n[0][4], cn_bad[0][0], cn_bad[0][1], cn_bad[0][2], cn_bad[0][3], cn_bad[0][4]);
        $display("CONS GLOD n=%0d/%0d/%0d/%0d/%0d bad=%0d/%0d/%0d/%0d/%0d", cn_n[1][0], cn_n[1][1], cn_n[1][2], cn_n[1][3], cn_n[1][4], cn_bad[1][0], cn_bad[1][1], cn_bad[1][2], cn_bad[1][3], cn_bad[1][4]);
        $display("CONS GPRG n=%0d/%0d/%0d/%0d/%0d bad=%0d/%0d/%0d/%0d/%0d", cn_n[2][0], cn_n[2][1], cn_n[2][2], cn_n[2][3], cn_n[2][4], cn_bad[2][0], cn_bad[2][1], cn_bad[2][2], cn_bad[2][3], cn_bad[2][4]);
        $display("CONS M68K n=%0d/%0d/%0d/%0d/%0d bad=%0d/%0d/%0d/%0d/%0d", cn_n[3][0], cn_n[3][1], cn_n[3][2], cn_n[3][3], cn_n[3][4], cn_bad[3][0], cn_bad[3][1], cn_bad[3][2], cn_bad[3][3], cn_bad[3][4]);
        $display("CONS JERR n=%0d/%0d/%0d/%0d/%0d bad=%0d/%0d/%0d/%0d/%0d", cn_n[4][0], cn_n[4][1], cn_n[4][2], cn_n[4][3], cn_n[4][4], cn_bad[4][0], cn_bad[4][1], cn_bad[4][2], cn_bad[4][3], cn_bad[4][4]);
        if (cn_fd != 0) $fclose(cn_fd);
    end
`undef JB
`undef GW
`undef BD
`undef TOM
`undef JT
