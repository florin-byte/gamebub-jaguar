// GB-300 (simulation only, +define+GB_CHK): in the whole console, where every consumer of Tom's data bus is the
// real one, the DRAM word offered to Tom after he has been released is compared with the true content of the
// SDRAM model, in every clock in which the bus is driven from the DRAM (dram_oe) and Tom's input latch is open
// (q3b: the four clk_sys edges S+1..S+4 after the releasing sample S), on the 16/32-bit segments that are driven.
// k = 1..4 counts those edges. k = 2 is where the GPU's data load takes the bus (through Tom's d register),
// k = 4 where _dbus.stdata closes; k = 1 is only needed by a consumer earlier than the GPU (GB-300 report: the
// blitter with GAMEBUB_BLIT_STROBE_P2 can be one) and is counted apart.
`define JT dut.jaguar_top
`ifndef GB_HITSIG
`define GB_HITSIG up_sel   // the build 11 adapter (selftest of the probes) has hit_l instead
`endif
    integer ck_clk = 0, ck_n [1:4], ck_bad [1:4], ck_badhit [1:4], ck_shown = 0, ck_i;
    reg ck_q3b = 0;
    reg [2:0] ck_k = 0;
    wire [17:0] ck_a = `JT.sdram_addr;
    wire [63:0] ck_truth = {mem.mem[{2'd1, 3'd0, ck_a[17:8], 1'b0, ck_a[7:0], 1'b0}], mem.mem[{2'd1, 3'd0, ck_a[17:8], 1'b0, ck_a[7:0], 1'b1}],
                            mem.mem[{2'd0, 3'd0, ck_a[17:8], 1'b0, ck_a[7:0], 1'b0}], mem.mem[{2'd0, 3'd0, ck_a[17:8], 1'b0, ck_a[7:0], 1'b1}]};
    wire [63:0] ck_m = {{32{`JT.dram_oe[2]}}, {16{`JT.dram_oe[1]}}, {16{`JT.dram_oe[0]}}};
    wire ck_q3b_now = `JT.jaguar_inst.tom_inst.mem_inst.q3b;
    wire ck_hit = `JT.gb_rd_hs[1] ? `JT.rdhs.`GB_HITSIG : `JT.use_fastram;
    initial for (ck_i = 1; ck_i <= 4; ck_i = ck_i + 1) begin ck_n[ck_i] = 0; ck_bad[ck_i] = 0; ck_badhit[ck_i] = 0; end
    always @(posedge clk) begin
        ck_clk <= ck_clk + 1;
        ck_q3b <= ck_q3b_now;
        ck_k <= !ck_q3b_now ? 3'd0 : (ck_k == 3'd4 ? 3'd4 : ck_k + 3'd1);
        if (ck_q3b_now && `JT.dram_oe != 0 && ck_k < 4) begin
            ck_n[ck_k + 1] <= ck_n[ck_k + 1] + 1;
            if (((`JT.dram_q ^ ck_truth) & ck_m) != 0) begin
                ck_bad[ck_k + 1] <= ck_bad[ck_k + 1] + 1;
                if (ck_hit) ck_badhit[ck_k + 1] <= ck_badhit[ck_k + 1] + 1;
                if (ck_k >= 1 && ck_shown < 12) begin
                    ck_shown <= ck_shown + 1;
                    $display("CHKBAD clk=%0d k=%0d addr=%05x oe=%x bus=%016x true=%016x hit=%b state=%0d", ck_clk, ck_k + 1, ck_a,
                        `JT.dram_oe, `JT.dram_q, ck_truth, ck_hit, `JT.sdram.state);
                end
            end
        end
    end
    final $display("CHK mode=%0d checked k1..k4=%0d/%0d/%0d/%0d wrong=%0d/%0d/%0d/%0d of which hits=%0d/%0d/%0d/%0d", `JT.gb_rd_hs,
        ck_n[1], ck_n[2], ck_n[3], ck_n[4], ck_bad[1], ck_bad[2], ck_bad[3], ck_bad[4], ck_badhit[1], ck_badhit[2], ck_badhit[3], ck_badhit[4]);
`undef JT
