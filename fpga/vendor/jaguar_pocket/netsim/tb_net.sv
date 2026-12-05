`timescale 1ns/1ps
module tb_net;
    logic clk = 0;
    always #(1000.0 / 106.363636 / 2.0) clk = ~clk;
    logic reset = 1, download_active = 0;
    logic cart_wr = 0, bios_wr = 0;
    logic [24:0] cart_addr = 0, bios_addr = 0;
    logic [15:0] cart_data = 0, bios_data = 0;
    wire [12:0] dram_a;
    wire [1:0] dram_ba, dram_dqm;
    wire [15:0] dram_dq;
    wire dram_clk, dram_cke, dram_ras_n, dram_cas_n, dram_we_n;
    wire [7:0] vga_r, vga_g, vga_b;
    wire vga_hs, vga_vs, hblank, vblank, vid_ce, interlaced;
    wire [15:0] aud_l, aud_r, save_rdata;
    probe_top dut (
        .clk(clk), .pll_locked(1'b1), .reset(reset),
        .sr_ext(reset | download_active),
        .cart_wr(cart_wr), .cart_addr(cart_addr), .cart_data(cart_data),
        .bios_wr(bios_wr), .bios_addr(bios_addr), .bios_data(bios_data),
        .download_active(download_active),
        .joystick_0(32'd0), .joystick_1(32'd0),
        .save_wr(1'b0), .save_waddr(10'd0), .save_wdata(16'd0), .save_raddr(10'd0),
        .dram_a(dram_a),
        .dram_ba(dram_ba),
        .dram_dq(dram_dq),
        .dram_dqm(dram_dqm),
        .dram_clk(dram_clk),
        .dram_cke(dram_cke),
        .dram_ras_n(dram_ras_n),
        .dram_cas_n(dram_cas_n),
        .dram_we_n(dram_we_n),
        .vga_r(vga_r),
        .vga_g(vga_g),
        .vga_b(vga_b),
        .vga_hs(vga_hs),
        .vga_vs(vga_vs),
        .hblank(hblank),
        .vblank(vblank),
        .vid_ce(vid_ce),
        .interlaced(interlaced),
        .aud_l(aud_l),
        .aud_r(aud_r),
        .save_rdata(save_rdata));
    sdram_model mem (.clk(dram_clk), .dq(dram_dq), .a(dram_a), .ba(dram_ba),
        .cs_n(1'b0), .ras_n(dram_ras_n), .cas_n(dram_cas_n), .we_n(dram_we_n));

    // Loader data has the same byte swap as APF data_loader.
    task automatic put_word(input bit cart, input int addr, input logic [15:0] word_data);
        @(negedge clk);
        if (cart) begin cart_addr = 25'(addr); cart_data = {word_data[7:0], word_data[15:8]}; cart_wr = 1; end
        else begin bios_addr = 25'(addr); bios_data = {word_data[7:0], word_data[15:8]}; bios_wr = 1; end
        @(negedge clk);
        cart_wr = 0; bios_wr = 0;
        repeat (8) @(negedge clk);
    endtask

    task automatic load_image(input string path, input bit cart);
        int fd, hi, lo, addr;
        fd = $fopen(path, "rb");
        if (!fd) $fatal(1, "Cannot open %s", path);
        addr = 0;
        forever begin
            hi = $fgetc(fd);
            if (hi < 0) break;
            lo = $fgetc(fd);
            if (lo < 0) $fatal(1, "Odd image length: %s", path);
            if (cart) put_word(1, addr, {8'(hi), 8'(lo)});
            else begin
                if (addr >= 131072) $fatal(1, "BIOS exceeds 128 KiB");
                // Same BIOS placement as tb_jaguar_bios, without DUT internals.
                mem.preload(2'b11, {6'b111111, 7'(addr >> 10)},
                    {1'b1, 9'(addr >> 1)}, {8'(hi), 8'(lo)});
            end
            addr += 2;
            if (addr > 33554432) $fatal(1, "Cartridge exceeds loader address space");
        end
        $fclose(fd);
        $display("Loaded %s: %0d bytes", path, addr);
    endtask

    string bios_path, cart_path, trace_path;
    longint unsigned cycles = 320000, cycle = 0;
    longint unsigned dump_from = 64'hFFFFFFFFFFFFFFFF, dump_to = 0;
    int trace_fd;
    logic [63:0] checksum = 64'hcbf29ce484222325;
    wire [127:0] outputs = {dram_a, dram_ba, dram_dq, dram_dqm,
        dram_clk, dram_cke, dram_ras_n, dram_cas_n, dram_we_n,
        vga_r, vga_g, vga_b, vga_hs, vga_vs, hblank, vblank,
        vid_ce, interlaced, aud_l, aud_r, save_rdata};
    // Sample both clock phases after sequential and combinational settling.
    task automatic sample_outputs;
        for (int b = 0; b < 16; b++)
            checksum = (checksum ^ {56'd0, outputs[b*8 +: 8]}) * 64'h100000001b3;
    endtask
    initial begin
        if ($value$plusargs("cycles=%d", cycles)) begin end
        if (cycles == 0) $fatal(1, "cycles must be positive");
        if ($value$plusargs("dump_from=%d", dump_from)) begin end
        if ($value$plusargs("dump_to=%d", dump_to)) begin end
        if (!$value$plusargs("trace=%s", trace_path)) trace_path = "net.trace";
        trace_fd = $fopen(trace_path, "w");
        if (!trace_fd) $fatal(1, "Cannot open trace %s", trace_path);
        repeat (cycles) begin
            @(posedge clk); #0.001; sample_outputs();
            if (cycle >= dump_from && cycle < dump_to) $display("DUMP %0d H a=%04x ba=%x dq=%04x dqm=%x ck=%b cke=%b ras=%b cas=%b we=%b rgb=%02x%02x%02x hs=%b vs=%b hb=%b vb=%b ce=%b il=%b aud=%04x%04x sv=%04x", cycle, dram_a, dram_ba, dram_dq, dram_dqm, dram_clk, dram_cke, dram_ras_n, dram_cas_n, dram_we_n, vga_r, vga_g, vga_b, vga_hs, vga_vs, hblank, vblank, vid_ce, interlaced, aud_l, aud_r, save_rdata);
            // +trace_posedge: hash the rising-edge samples only, so an output that merely moves from the
            // falling edge to the next rising edge (FAST_CLOCK) leaves the trace unchanged.
            @(negedge clk); #0.001; if (!$test$plusargs("trace_posedge")) sample_outputs();
            if (cycle >= dump_from && cycle < dump_to) $display("DUMP %0d L a=%04x ba=%x dq=%04x dqm=%x ck=%b cke=%b ras=%b cas=%b we=%b rgb=%02x%02x%02x hs=%b vs=%b hb=%b vb=%b ce=%b il=%b aud=%04x%04x sv=%04x", cycle, dram_a, dram_ba, dram_dq, dram_dqm, dram_clk, dram_cke, dram_ras_n, dram_cas_n, dram_we_n, vga_r, vga_g, vga_b, vga_hs, vga_vs, hblank, vblank, vid_ce, interlaced, aud_l, aud_r, save_rdata);
            cycle++;
            if ((cycle % 4096) == 0 || cycle == cycles)
                $fdisplay(trace_fd, "%0d %016x", cycle, checksum);
        end
        $fclose(trace_fd);
        $display("Completed %0d cycles", cycle);
`ifdef MONITORS
        monitors_report();
`endif
`ifdef CACHE_STATS
        $display("CACHE_STATS reads %0d, served from the cache %0d, stalled %0d, slot reassignments %0d, cached blocks %08x",
            cs_reads, cs_hits, cs_reads - cs_hits, dut.jaguar_top.dbg_reassign, dut.jaguar_top.dbg_cached_blocks);
`endif
`ifdef BLIT_ACTIVITY
        $display("BLIT_ACTIVITY srcd2 loads %0d, dstd loads %0d, a1 flag loads %0d, a2 flag loads %0d, blitter write-data cycles %0d, blitter address cycles %0d",
            ba_srcd2, ba_dstd, ba_a1f, ba_a2f, ba_wd, ba_addr);
`endif
        $finish;
    end
`ifdef CACHE_STATS
    // RTL build only: Tom's DRAM reads (CAS edges) and how many the block cache serves without a stall.
    longint cs_reads = 0, cs_hits = 0;
    always @(posedge clk) if (dut.jaguar_top.ch1_req) begin
        cs_reads++;
        if (dut.jaguar_top.use_fastram) cs_hits++;
    end
`endif
`ifdef BLIT_ACTIVITY
    // RTL build only: how much the blitter works in a run (fast-clock cycles in which each strobe is high).
    longint ba_srcd2 = 0, ba_dstd = 0, ba_a1f = 0, ba_a2f = 0, ba_wd = 0, ba_addr = 0;
    always @(posedge clk) begin
        if (dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.data_inst.srcd2ldg) ba_srcd2++;
        if (|dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.data_inst.dstdldg) ba_dstd++;
        if (dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.address_inst.a1flagldg) ba_a1f++;
        if (dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.address_inst.a2flagldg) ba_a2f++;
        if (dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.wdata_oe) ba_wd++;
        if (dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.blit_addr_oe) ba_addr++;
    end
`endif
    initial begin
        repeat (50000) @(negedge clk);
        download_active = 1;
`ifdef GB304
        if ($value$plusargs("prog=%s", g304_program)) load_image(g304_program, 0);
        else
`endif
        if ($value$plusargs("bios=%s", bios_path)) load_image(bios_path, 0);
        else begin
            put_word(0, 'h000000, 'h0000);
            put_word(0, 'h000002, 'h2000);
            put_word(0, 'h000004, 'h0080);
            put_word(0, 'h000006, 'h0400);
            put_word(0, 'h000400, 'h60fe);
        end
        if ($value$plusargs("cart=%s", cart_path)) load_image(cart_path, 1);
        @(negedge clk); download_active = 0;
        repeat (200) @(negedge clk);
        reset = 0;
    end
`ifdef GB304
`include "gb304/probe.svh"
`endif
`ifdef RTLDBG
`include "rtldbg.svh"
`endif
`ifdef MONITORS
`include "monitors.svh"
`endif
`ifdef REGRESS
`include "fingerprint.svh"
`endif
`ifdef GB_CHK
`include "gb300_chk.svh"
`endif
`ifdef GB_CONS
`include "gb303_cons.svh"
`endif
`ifdef GB_WAVE
`include "gb299_wave.svh"
`endif
`ifdef GB_REC
`include "gb299_rec.svh"
`endif
`ifdef INJECT
`include "inject.svh"
`endif
endmodule
