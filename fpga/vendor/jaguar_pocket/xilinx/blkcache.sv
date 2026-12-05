// GB-271: explicit memory control ports; original remains unchanged.
// Self-selecting block cache for Tom's DRAM reads.
//
// Replaces upstream's FAST_SDRAM fixed-region caches (two 256 KB regions
// chosen by an OSD/menu setting). The same BRAM -- the upper 32 bits of
// 64 Ki DRAM words -- is split into 8 slots of one 64 KB DRAM block each,
// and the slots follow the game's hot blocks by themselves:
//
//   * every Tom read counts against its 64 KB block (32 blocks);
//   * at the end of each window (2^23 clk = 79 ms) the hottest block that has
//     no slot is compared with the coldest slotted block; each scan item takes
//     two clocks (read, then compare); if it is at least twice as hot (and not
//     trivially cold), that slot is reassigned: its
//     valid bits are swept to 0 (8 Ki clk), then it serves the new block;
//   * a slot fills from Tom's own reads: a read of a not-yet-valid word
//     stalls as upstream does, and when SDRAM delivers the full word its
//     upper half is written into the slot and marked valid. No extra SDRAM
//     traffic is ever generated;
//   * every Tom write to a slotted block is written through (byte enables);
//     a write of all four upper bytes also marks the word valid.
//
// Hit (Tom not stalled, upper half from BRAM) = the block has an active slot
// and the word's valid bit is set -- a registered decision made from the
// registered sdram_addr, in the same shape as upstream's
// ram_rdy = ~ch1_req || use_fastram. By design, no raw Tom strobe reaches any
// state here except through one input register.
//
// Timing (E0 = the edge sampling dram_go_rd into the GB-286 input boundary):
// cas_latch takes the captured column at E1; lookup follows sdram_addr,
// BRAM q and valid at E3, hit registered at E4, raw CAS at E5, Tom consumes
// at E8. An idle SDRAM read supplies the lower half at E7. Cache scanning
// and replacement are unchanged; write-through strobe/data/masks move together.

`default_nettype none

module blkcache (
    input  wire        clk,
    input  wire        rst,            // console reset: forget all slots

    input  wire [17:0] sdram_addr,     // {ras_latch, cas_latch}: 64-bit word address
    input  wire        rd_cas,         // ch1_req (raw): a read's CAS edge
    input  wire        wr_go,          // old_ch1_reqw (a register): write-through cycle
    input  wire [31:0] wr_data,        // ch1_din_r[63:32]
    input  wire [3:0]  wr_be,          // ch1_be_r[7:4], active high
    input  wire        rd_done,        // sdram: a ch1 read's full word just latched
    input  wire [31:0] rd_data,        // ch1_dout[63:32]
`ifdef GAMEBUB_FILL_TAG
    input  wire        rd_go,          // the read request as the SDRAM controller receives it
    output wire [3:0]  go_tag,         // identity of that request, to the controller
    input  wire [3:0]  rd_tag,         // from the controller with rd_done: which request completed
    input  wire [1:0]  fill_mode,      // 0 exact, 1 safe, 2 original (see below)
`endif

    output reg         hit,            // registered; valid from E3 to the next read
    output wire [31:0] q,              // cached upper half

    output wire [31:0] cached_blocks,  // diag: one bit per 64 KB block
    output reg  [7:0]  n_reassign      // diag: slot reassignments (saturating)
);
    initial begin hit = 1'b0; n_reassign = 8'd0; end

    // GAMEBUB_CACHE_SLOTS (GB-289): number of 64 KB slots, 8 (upstream), 4 or 2. Only the first NSLOT
    // slots are ever given a block, and the data and valid memories are NSLOT x 8 Ki words deep, so 4
    // slots take half the block RAM. On GameBub the platform's two frame memories leave room for 4.
    // Measured on the BIOS and Tempest 2000 start (150M cycles): 12-13 % of Tom's reads stall with 8
    // slots, 28 % with 4, 42 % with 2, and the frames are identical in all three.
`ifdef GAMEBUB_CACHE_SLOTS
    localparam integer NSLOT = `GAMEBUB_CACHE_SLOTS;
`else
    localparam integer NSLOT = 8;
`endif
    localparam integer AW = (NSLOT == 8) ? 16 : (NSLOT == 4) ? 15 : 14;   // memory address width
    initial if (NSLOT != 8 && NSLOT != 4 && NSLOT != 2) $error("GAMEBUB_CACHE_SLOTS must be 8, 4 or 2");

    // ---- slot table ---------------------------------------------------------
    reg  [4:0] slot_blk [0:7];
    reg  [7:0] slot_act = 8'd0;          // slot serves slot_blk
    integer    i;
    initial for (i = 0; i < 8; i = i + 1) slot_blk[i] = i[4:0];

    wire [4:0] blk  = sdram_addr[17:13];
    wire [12:0] wrd = sdram_addr[12:0];
    reg  [2:0] sidx;
    reg        sfound;
    always @(*) begin
        sidx = 3'd0; sfound = 1'b0;
        for (i = 0; i < 8; i = i + 1)
            if (slot_act[i] && slot_blk[i] == blk) begin sidx = i[2:0]; sfound = 1'b1; end
    end
    genvar g;
    generate for (g = 0; g < 32; g = g + 1) begin : cb
        assign cached_blocks[g] = (slot_act[0] && slot_blk[0] == g) || (slot_act[1] && slot_blk[1] == g) ||
                                  (slot_act[2] && slot_blk[2] == g) || (slot_act[3] && slot_blk[3] == g) ||
                                  (slot_act[4] && slot_blk[4] == g) || (slot_act[5] && slot_blk[5] == g) ||
                                  (slot_act[6] && slot_blk[6] == g) || (slot_act[7] && slot_blk[7] == g);
    end endgenerate

    // ---- memories: data 64 Ki x 32 (4 x 8-bit lanes), valid 64 Ki x 1 -------
    // Port A: lookup reads. Port B: all writes (write-through, fill, sweep).
    wire [15:0] la = {sidx, wrd};
    reg  [15:0] wb_addr;
    reg  [31:0] wb_data;
    reg  [3:0]  wb_be;
    reg         wb_vwr, wb_vbit;
    wire        v_q;
    generate for (g = 0; g < 4; g = g + 1) begin : lane
        dpram #(.addr_width(AW), .data_width(8)) d (
            .clock     ( clk ),
            .address_a ( la[AW-1:0] ),
            .data_a    ( 8'd0 ),
            .wren_a    ( 1'b0 ),
            .q_a       ( q[8*g +: 8] ),
            .address_b ( wb_addr[AW-1:0] ),
            .data_b    ( wb_data[8*g +: 8] ),
            .wren_b    ( wb_be[g] ),
            .q_b       ( ),
    .enable_a(1'b1),
    .enable_b(1'b1),
    .cs_a(1'b1),
    .cs_b(1'b1)
);
    end endgenerate
    dpram #(.addr_width(AW), .data_width(1)) vram (
        .clock     ( clk ),
        .address_a ( la[AW-1:0] ),
        .data_a    ( 1'b0 ),
        .wren_a    ( 1'b0 ),
        .q_a       ( v_q ),
        .address_b ( wb_addr[AW-1:0] ),
        .data_b    ( wb_vbit ),
        .wren_b    ( wb_vwr ),
        .q_b       ( ),
    .enable_a(1'b1),
    .enable_b(1'b1),
    .cs_a(1'b1),
    .cs_b(1'b1)
);

    // ---- input registers ----------------------------------------------
    // rd_cas is Tom's raw CAS strobe and is registered here. wr_go
    // (old_ch1_reqw) and rd_done are registers already, so the write-through
    // and fill use them directly -- one stage less on the write path, which
    // narrows the write-then-read window guarded below.
    reg        cas_r = 1'b0, done_r = 1'b0;
    reg [31:0] rd_data_r = 32'd0;
    always @(posedge clk) begin
        cas_r  <= rd_cas;
        done_r <= rd_done;  rd_data_r <= rd_data;
    end
    // A write-through reaches the RAM 2 clk after wr_go. Until it has, a
    // lookup of that word could return the old upper half marked valid, so
    // a hit on an address with a write in flight is refused (Tom stalls).
    reg [17:0] wf_addr0 = 18'd0, wf_addr1 = 18'd0;
    reg        wf0 = 1'b0, wf1 = 1'b0;
    always @(posedge clk) begin
        wf0 <= wr_go;  wf_addr0 <= sdram_addr;
        wf1 <= wf0;    wf_addr1 <= wf_addr0;
    end
    wire wr_inflight = (wr_go && 1'b1) || (wf0 && wf_addr0 == sdram_addr) || (wf1 && wf_addr1 == sdram_addr);

    // ---- hit: registered from the registered lookup --------------------------
    // la follows sdram_addr; q/v_q are the RAM outputs one clock later. sfound
    // is delayed to match.
    reg sfound_d = 1'b0;
    reg [17:0] addr_d = 18'd0;
    always @(posedge clk) begin
        sfound_d <= sfound;
        addr_d   <= sdram_addr;
        // valid only if the address the RAM looked up is still the current one
        hit <= sfound_d && v_q && (addr_d == sdram_addr) && !wr_inflight && !rst;
    end

    // ---- fill on miss ---------------------------------------------------------
    reg        fill_pend = 1'b0;
    reg [15:0] fill_addr = 16'd0;
    reg [4:0]  fill_blk = 5'd0;

    // ---- whose completion is it (GAMEBUB_FILL_TAG) -------------------------------
    // A read the cache serves still runs in the SDRAM, and Tom issues the next read without waiting
    // for it. When the SDRAM is late (a cartridge read ahead of it), that completion arrives after the
    // CAS of the next read; if the next read missed, the original fill took it as its own and stored
    // the previous word's upper half in the new word, marked valid (GB-295). Every request gets a
    // tag that the controller returns with rd_done. fill_mode: 0 = fill with the completion carrying
    // the missed read's tag; 1 = arm a fill only if the missed read is the only one in flight;
    // 2 = the original behaviour. In modes 0 and 1 a fill whose completion loses the RAM port to a
    // write-through, or that is still pending at the next CAS, is dropped: the word stays invalid.
`ifdef GAMEBUB_FILL_TAG
    reg [3:0] issued_id = 4'd0, last_tag = 4'd0, cas_tag = 4'd0, fill_tag = 4'd0, done_tag_r = 4'd0;
    reg [3:0] outst = 4'd0;
    assign go_tag = issued_id;
    wire [3:0] cas_now = rd_go ? issued_id : last_tag;   // the request this CAS belongs to
    always @(posedge clk) begin
        if (rd_go) begin last_tag <= issued_id; issued_id <= issued_id + 4'd1; end
        if (rd_cas) cas_tag <= cas_now;
        done_tag_r <= rd_tag;
        if (rd_go && !rd_done) begin if (~&outst) outst <= outst + 4'd1; end
        else if (rd_done && !rd_go) begin if (outst != 0) outst <= outst - 4'd1; end
        if (rst) outst <= 4'd0;
    end
    wire fill_arm = (fill_mode != 2'd1) || (outst == 4'd1);
    wire fill_own = (fill_mode != 2'd0) || (done_tag_r == fill_tag);
    // Diagnostics (read through the hierarchy by the GameBub shell; nothing depends on them).
    reg [15:0] dg_fill = 16'd0, dg_noarm = 16'd0, dg_stale = 16'd0, dg_lost = 16'd0, dg_bad = 16'd0;
    reg [31:0] dg_cmp = 32'd0, dg_bad_q = 32'd0, dg_bad_d = 32'd0;
    reg [17:0] dg_bad_a = 18'd0;
    reg [15:0] dg_issued = 16'd0, dg_retired = 16'd0;
    reg        rec_hit [0:15];
    reg [31:0] rec_q [0:15];
    reg [17:0] rec_a [0:15];
    reg        rec_hit_r = 1'b0;
    reg [31:0] rec_q_r = 32'd0;
    reg [17:0] rec_a_r = 18'd0;
    always @(posedge clk) begin
        if (rd_go) dg_issued <= dg_issued + 16'd1;
        if (rd_done) dg_retired <= dg_retired + 16'd1;
        // what the cache gave Tom at the CAS of each request, compared when that request completes
        if (rd_cas) begin rec_hit[cas_now] <= hit; rec_q[cas_now] <= q; rec_a[cas_now] <= sdram_addr; end
        rec_hit_r <= rec_hit[rd_tag]; rec_q_r <= rec_q[rd_tag]; rec_a_r <= rec_a[rd_tag];
        if (done_r && rec_hit_r) begin
            dg_cmp <= dg_cmp + 32'd1;
            if (rec_q_r != rd_data_r) begin
                if (dg_bad == 0) begin dg_bad_a <= rec_a_r; dg_bad_q <= rec_q_r; dg_bad_d <= rd_data_r; end
                if (~&dg_bad) dg_bad <= dg_bad + 16'd1;
            end
        end
        if (cas_r && sfound_d && !hit && !fill_arm && ~&dg_noarm) dg_noarm <= dg_noarm + 16'd1;
        if (fill_pend && done_r && done_tag_r != fill_tag && ~&dg_stale) dg_stale <= dg_stale + 16'd1;
    end
`endif

    // ---- heat counters and reassignment --------------------------------------
    reg  [15:0] heat [0:31];
    initial for (i = 0; i < 32; i = i + 1) heat[i] = 16'd0;
    reg  [22:0] win = 23'd0;
    reg  [5:0]  scan = 6'd63;           // 0..31 scanning blocks, 32..39 scanning slots, 63 idle
    reg  [15:0] hot_v, cold_v;
    reg  [4:0]  hot_b;
    reg  [2:0]  cold_s;
    reg         hot_ok;
    reg         scan_read;
    reg  [15:0] scan_heat;
    reg  [4:0]  scan_block;
    reg         scan_slot_active;
    reg  [4:0]  req_blk = 5'd0;
    reg         sweeping = 1'b0;
    reg  [2:0]  sw_slot = 3'd0;
    reg  [12:0] sw_idx = 13'd0;
    reg  [4:0]  sw_newblk = 5'd0;

    function in_any_slot(input [4:0] b);
        integer k;
        begin
            in_any_slot = 1'b0;
            for (k = 0; k < 8; k = k + 1)
                if ((slot_act[k] || (sweeping && sw_slot == k)) && slot_blk[k] == b) in_any_slot = 1'b1;
        end
    endfunction

always @(posedge clk) begin
    wb_be <= 4'd0; wb_vwr <= 1'b0;

    // count reads per block (registered CAS, registered address)
    if (cas_r && ~&heat[addr_d[17:13]]) heat[addr_d[17:13]] <= heat[addr_d[17:13]] + 1'b1;

    // a read that missed in a slotted block: fill it when SDRAM delivers
`ifdef GAMEBUB_FILL_TAG
    if (cas_r && sfound_d && !hit) begin
        fill_pend <= fill_arm;
        fill_addr <= {sidx, addr_d[12:0]};
        fill_blk  <= addr_d[17:13];
        fill_tag  <= cas_tag;
    end else if (cas_r && fill_mode != 2'd2) fill_pend <= 1'b0;   // still pending at the next read: stale
`else
    if (cas_r && sfound_d && !hit) begin
        fill_pend <= 1'b1;
        fill_addr <= {sidx, addr_d[12:0]};
        fill_blk  <= addr_d[17:13];
    end
`endif

    // port B, in priority order: write-through, fill, sweep
    if (wr_go && sfound) begin
        wb_addr <= {sidx, sdram_addr[12:0]};
        wb_data <= wr_data;
        wb_be   <= wr_be;
        if (&wr_be) begin wb_vwr <= 1'b1; wb_vbit <= 1'b1; end
        if (fill_pend && fill_addr == {sidx, sdram_addr[12:0]}) fill_pend <= 1'b0;   // superseded
`ifdef GAMEBUB_FILL_TAG
        // the fill's own completion arrives while the write has the port: give the fill up
        if (fill_mode != 2'd2 && fill_pend && done_r && fill_own) begin
            fill_pend <= 1'b0; if (~&dg_lost) dg_lost <= dg_lost + 16'd1;
        end
    end else if (fill_pend && done_r && fill_own) begin
        fill_pend <= 1'b0;
        if (~&dg_fill) dg_fill <= dg_fill + 16'd1;
`else
    end else if (fill_pend && done_r) begin
        fill_pend <= 1'b0;
`endif
        // only if the slot still serves that block
        if (slot_act[fill_addr[15:13]] && slot_blk[fill_addr[15:13]] == fill_blk) begin
            wb_addr <= fill_addr;
            wb_data <= rd_data_r;
            wb_be   <= 4'hF;
            wb_vwr  <= 1'b1; wb_vbit <= 1'b1;
        end
    end else if (sweeping) begin
        wb_addr <= {sw_slot, sw_idx};
        wb_vwr  <= 1'b1; wb_vbit <= 1'b0;
        sw_idx  <= sw_idx + 1'b1;
        if (&sw_idx) begin
            sweeping <= 1'b0;
            slot_blk[sw_slot] <= sw_newblk;
            slot_act[sw_slot] <= 1'b1;
            if (~&n_reassign) n_reassign <= n_reassign + 1'b1;
        end
    end

    // window: scan blocks for the hottest unslotted one, then slots for the
    // coldest; decide; reset the counters.
    win <= win + 1'b1;
    if (&win && scan == 6'd63 && !sweeping) begin
        scan <= 6'd0; scan_read <= 1'b0;
        hot_v <= 16'd0; hot_ok <= 1'b0; cold_v <= 16'hFFFF; cold_s <= 3'd0;
    end else if (scan < 6'd32) begin
        if (!scan_read) begin
            scan_heat <= heat[scan[4:0]];
            scan_block <= scan[4:0];
            scan_read <= 1'b1;
        end else begin
            if (!in_any_slot(scan_block) && scan_heat > hot_v) begin
                hot_v <= scan_heat; hot_b <= scan_block; hot_ok <= 1'b1;
            end
            scan <= scan + 1'b1;
            scan_read <= 1'b0;
        end
    end else if (scan < 6'd40) begin
        if (!scan_read) begin
            scan_slot_active <= slot_act[scan[2:0]];
            scan_block <= slot_blk[scan[2:0]];
            scan_heat <= slot_act[scan[2:0]] ? heat[slot_blk[scan[2:0]]] : 16'd0;
            scan_read <= 1'b1;
        end else begin
            // An inactive slot counts as perfectly cold.
            if ({1'b0, scan[2:0]} >= NSLOT[3:0]) begin
                // not a usable slot in this build
            end else if (!scan_slot_active) begin
                if (cold_v != 16'd0) begin cold_v <= 16'd0; cold_s <= scan[2:0]; end
            end else if (scan_heat < cold_v) begin
                cold_v <= scan_heat; cold_s <= scan[2:0];
            end
            scan <= scan + 1'b1;
            scan_read <= 1'b0;
        end
    end else if (scan == 6'd40) begin
        if (hot_ok && hot_v >= 16'd256 && {1'b0, hot_v} > {cold_v, 1'b0} && !sweeping) begin
            slot_act[cold_s] <= 1'b0;                       // stop serving the old block now
            sw_slot <= cold_s; sw_idx <= 13'd0; sw_newblk <= hot_b;
            sweeping <= 1'b1;
        end
        for (i = 0; i < 32; i = i + 1) heat[i] <= 16'd0;
        scan <= 6'd63;
    end

    if (rst) begin
        slot_act <= 8'd0; sweeping <= 1'b0; fill_pend <= 1'b0; scan <= 6'd63; scan_read <= 1'b0; win <= 23'd0;
        for (i = 0; i < 32; i = i + 1) heat[i] <= 16'd0;
    end
end

endmodule

`default_nettype wire
