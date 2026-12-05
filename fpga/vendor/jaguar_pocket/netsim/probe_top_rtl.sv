// GB-271 trial synthesis only: jaguar_top with clk_sys and clk_ram on one net, as on the Pocket.
// Out-of-context top; every other port goes straight through.
`default_nettype none
module probe_top (
    input  wire        clk,
    input  wire        pll_locked,
    input  wire        reset,
    input  wire        sr_ext,
    input  wire        cart_wr,
    input  wire [24:0] cart_addr,
    input  wire [15:0] cart_data,
    input  wire        bios_wr,
    input  wire [24:0] bios_addr,
    input  wire [15:0] bios_data,
    input  wire        download_active,
    output wire [12:0] dram_a,
    output wire [1:0]  dram_ba,
    inout  wire [15:0] dram_dq,
    output wire [1:0]  dram_dqm,
    output wire        dram_clk,
    output wire        dram_cke,
    output wire        dram_ras_n,
    output wire        dram_cas_n,
    output wire        dram_we_n,
    output wire [7:0]  vga_r,
    output wire [7:0]  vga_g,
    output wire [7:0]  vga_b,
    output wire        vga_hs,
    output wire        vga_vs,
    output wire        hblank,
    output wire        vblank,
    output wire        vid_ce,
    output wire        interlaced,
    output wire [15:0] aud_l,
    output wire [15:0] aud_r,
    input  wire [31:0] joystick_0,
    input  wire [31:0] joystick_1,
    input  wire        save_wr,
    input  wire [9:0]  save_waddr,
    input  wire [15:0] save_wdata,
    input  wire [9:0]  save_raddr,
    output wire [15:0] save_rdata
);
    wire [15:0] sram_dq_nc;
`ifdef GAMEBUB_RD_HANDSHAKE
    reg [1:0] hs_mode=1;
    integer hs_arg;
    initial if ($value$plusargs("rd_hs=%d",hs_arg)) hs_mode=2'(hs_arg);
`endif
`ifdef GAMEBUB_BLIT_NOHIT
    reg blit_hits=0;   // +blit_hits=1: the blitter's reads may be cache hits, as before GB-305
    integer bh_arg;
    initial if ($value$plusargs("blit_hits=%d",bh_arg)) blit_hits=1'(bh_arg);
`ifdef GB_ADDRLOG
    integer al_clk = 0, al_n = 0;
    function al_watch(input [17:0] x);
        al_watch = (x == 18'h21015) || (x == 18'h21014) || (x == 18'h21011);
    endfunction
    reg [7:0] al_act = 0;
    reg al_fp = 0;
    always @(posedge clk) begin
        al_clk <= al_clk + 1;
        al_act <= jaguar_top.blkcache.slot_act;
        al_fp <= jaguar_top.blkcache.fill_pend;
        if (jaguar_top.blkcache.slot_act != al_act)
            $display("AL clk=%0d slots act=%b blk=%0d,%0d,%0d,%0d", al_clk, jaguar_top.blkcache.slot_act,
                jaguar_top.blkcache.slot_blk[0], jaguar_top.blkcache.slot_blk[1], jaguar_top.blkcache.slot_blk[2], jaguar_top.blkcache.slot_blk[3]);
        if (jaguar_top.old_ch1_reqw && al_watch(jaguar_top.sdram_addr))
            $display("AL clk=%0d WRITE addr=%05x din=%016x be=%02x found=%b", al_clk, jaguar_top.sdram_addr,
                jaguar_top.ch1_din_r, jaguar_top.ch1_be_r, jaguar_top.blkcache.sfound);
        if (jaguar_top.blkcache.fill_pend && !al_fp && al_watch({jaguar_top.blkcache.fill_blk, jaguar_top.blkcache.fill_addr[12:0]}))
            $display("AL clk=%0d FILL ARMED addr=%05x tag=%x", al_clk, {jaguar_top.blkcache.fill_blk, jaguar_top.blkcache.fill_addr[12:0]}, jaguar_top.blkcache.fill_tag);
        if (jaguar_top.blkcache.fill_pend && jaguar_top.blkcache.done_r && al_watch({jaguar_top.blkcache.fill_blk, jaguar_top.blkcache.fill_addr[12:0]}))
            $display("AL clk=%0d FILL DONE? addr=%05x tag=%x done_tag=%x data=%08x own=%b wr_go=%b", al_clk,
                {jaguar_top.blkcache.fill_blk, jaguar_top.blkcache.fill_addr[12:0]}, jaguar_top.blkcache.fill_tag,
                jaguar_top.blkcache.done_tag_r, jaguar_top.blkcache.rd_data_r, jaguar_top.blkcache.fill_own, jaguar_top.blkcache.wr_go);
        if (al_clk > 136400000 && al_n < 300 && al_watch(jaguar_top.sdram_addr) &&
            (jaguar_top.ch1_req || jaguar_top.ch1_rd_done || jaguar_top.ch1_reqr_r)) begin
            al_n <= al_n + 1;
            $display("AL clk=%0d READ addr=%05x cas=%b go_r=%b done=%b rtag=%x hit=%b bcq=%08x dout=%016x", al_clk, jaguar_top.sdram_addr,
                jaguar_top.ch1_req, jaguar_top.ch1_reqr_r, jaguar_top.ch1_rd_done, jaguar_top.ch1_rd_tag, jaguar_top.bc_hit, jaguar_top.bc_q, jaguar_top.ch1_dout);
        end
    end
    final $display("BLK dg_bad=%0d dg_cmp=%0d bad_a=%05x q=%08x d=%08x fill=%0d stale=%0d lost=%0d", jaguar_top.blkcache.dg_bad,
        jaguar_top.blkcache.dg_cmp, jaguar_top.blkcache.dg_bad_a, jaguar_top.blkcache.dg_bad_q, jaguar_top.blkcache.dg_bad_d,
        jaguar_top.blkcache.dg_fill, jaguar_top.blkcache.dg_stale, jaguar_top.blkcache.dg_lost);
`endif
`ifdef GB_HITLOG
    localparam HL = 28;
    reg [255:0] hl_ring [0:HL-1];
    integer hl_i, hl_post = -1, hl_n = 0, hl_clk = 0;
    reg [31:0] hl_bad = 0;
    always @(posedge clk) begin
        hl_clk <= hl_clk + 1;
        for (hl_i = HL-1; hl_i > 0; hl_i = hl_i - 1) hl_ring[hl_i] <= hl_ring[hl_i-1];
        hl_ring[0] <= {hl_clk[31:0], 14'b0, jaguar_top.sdram_addr, jaguar_top.bc_q, jaguar_top.ch1_dout,
                       16'b0, jaguar_top.blkcache.wb_addr, jaguar_top.blkcache.wb_data,
                       jaguar_top.blkcache.wb_be, jaguar_top.blkcache.wb_vwr, jaguar_top.blkcache.wb_vbit,
                       jaguar_top.dram_go_rd, jaguar_top.old_ch1_reqw, jaguar_top.ch1_rd_done, jaguar_top.bc_hit,
                       jaguar_top.rdhs.ga, jaguar_top.rdhs.c, jaguar_top.rdhs.active, jaguar_top.startcas,
                       jaguar_top.ch1_rd_tag, jaguar_top.rdhs.tag, 5'b0};
        hl_bad <= jaguar_top.rdhs.dg_hit_bad;
        if (jaguar_top.rdhs.dg_hit_bad != hl_bad && hl_n < 6) begin hl_post <= 6; hl_n <= hl_n + 1; end
        else if (hl_post > 0) hl_post <= hl_post - 1;
        if (hl_post == 0) begin
            hl_post <= -1;
            $display("HITBAD %0d cache=%08x sdram=%08x", hl_n, jaguar_top.rdhs.dg_bad_cache, jaguar_top.rdhs.dg_bad_sdram);
            for (hl_i = HL-1; hl_i >= 0; hl_i = hl_i - 1)
                $display("HL clk=%0d addr=%05x bcq=%08x dout=%016x | wb a=%04x d=%08x be=%x vwr=%b vbit=%b | go=%b reqw=%b done=%b hit=%b ga=%0d c=%0d act=%b cas=%b rtag=%x tag=%x",
                    hl_ring[hl_i][255:224], hl_ring[hl_i][209:192], hl_ring[hl_i][191:160], hl_ring[hl_i][159:96],
                    hl_ring[hl_i][79:64], hl_ring[hl_i][63:32], hl_ring[hl_i][31:28], hl_ring[hl_i][27], hl_ring[hl_i][26],
                    hl_ring[hl_i][25], hl_ring[hl_i][24], hl_ring[hl_i][23], hl_ring[hl_i][22],
                    hl_ring[hl_i][21:19], hl_ring[hl_i][18:15], hl_ring[hl_i][14], hl_ring[hl_i][13],
                    hl_ring[hl_i][12:9], hl_ring[hl_i][8:5]);
        end
    end
`endif
    final $display("RDHS2 early=%0d desync=%0d hits=%0d hit_bad=%0d abandoned=%0d",jaguar_top.rdhs.dg_early,
        jaguar_top.rdhs.dg_desync,jaguar_top.rdhs.dg_hits,jaguar_top.rdhs.dg_hit_bad,jaguar_top.rdhs.dg_abandoned);
    final $display("RDHS starts=%0d requests=%0d responses=%0d consumed=%0d repeats=%0d foreign=%0d invariant=%0d max_wait=%0d hist=%0d/%0d/%0d/%0d",
        jaguar_top.rdhs.dg_started,jaguar_top.rdhs.dg_requests,jaguar_top.rdhs.dg_responses,
        jaguar_top.rdhs.dg_consumed,jaguar_top.rdhs.dg_repeated,jaguar_top.rdhs.dg_foreign,
        jaguar_top.rdhs.dg_without_response,jaguar_top.rdhs.dg_max_wait,
        jaguar_top.rdhs.dg_le8,jaguar_top.rdhs.dg_le12,jaguar_top.rdhs.dg_le16,jaguar_top.rdhs.dg_gt16);
`endif
    jaguar_top jaguar_top (
        .clk_sys(clk), .clk_ram(clk), .pll_locked(pll_locked), .reset(reset),
`ifdef POCKET_DRAMINIT
        .sr_ext(sr_ext),
`endif
`ifdef GAMEBUB_RD_HANDSHAKE
        .gb_rd_hs(hs_mode),
`endif
`ifdef GAMEBUB_BLIT_NOHIT
        .gb_blit_hits(blit_hits),
`endif
`ifdef GAMEBUB_FILL_TAG
        .gb_fill_mode(2'd0),
`endif
`ifdef GAMEBUB_REQ_LATCH
        .gb_req_raw(1'b0),
`endif
`ifdef GAMEBUB_CACHE_SWITCH
        .gb_cache_off(1'b0),
`endif
`ifdef GAMEBUB_HIT_ONTIME
        .gb_late_hit(1'b0),
`endif
        .cart_wr(cart_wr), .cart_addr(cart_addr), .cart_data(cart_data),
        .bios_wr(bios_wr), .bios_addr(bios_addr), .bios_data(bios_data),
        .download_active(download_active),
        .dram_a(dram_a), .dram_ba(dram_ba), .dram_dq(dram_dq), .dram_dqm(dram_dqm),
        .dram_clk(dram_clk), .dram_cke(dram_cke), .dram_ras_n(dram_ras_n),
        .dram_cas_n(dram_cas_n), .dram_we_n(dram_we_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
        .hblank(hblank), .vblank(vblank), .vid_ce(vid_ce), .interlaced(interlaced),
        .aud_l(aud_l), .aud_r(aud_r),
        .joystick_0(joystick_0), .joystick_1(joystick_1),
        .cache_a_sel(3'd0), .cache_b_sel(3'd0), .cache_c_sel(3'd0), .cache_d_sel(3'd0),
        .sram_cache_en(1'b0), .sram_bist_en(1'b0),
        .sram_a(), .sram_dq(sram_dq_nc), .sram_oe_n(), .sram_we_n(), .sram_ub_n(), .sram_lb_n(),
        .save_wr(save_wr), .save_waddr(save_waddr), .save_wdata(save_wdata),
        .save_raddr(save_raddr), .save_rdata(save_rdata),
        .dbg_os_seen(), .dbg_vf_done(), .dbg_bios_diff(), .dbg_cart_diff(), .dbg_lq_ovf(),
        .dbg_rom_maxlat(), .dbg_rom_mincyc(), .dbg_rom_late(),
        .dbg_rd(), .dbg_rd_region(), .dbg_stall(), .dbg_cache_a(), .dbg_cache_b(),
        .dbg_cached_blocks(), .dbg_reassign(), .dbg_cache_c(), .dbg_cache_d(),
        .dbg_sram_disabled(), .dbg_sram_hits(), .dbg_sram_fallbacks(), .dbg_sram_qmax(),
        .dbg_sram_bist_done(), .dbg_sram_bist_err(), .dbg_sram_bist_w2()
    );
endmodule
`default_nettype wire
