// GB-298/GB-299: one outstanding Tom read. All state belongs to clk_sys.
// startcas is _mem.q3a & dram, exported by the unmodified upstream core.
// Its falling edge acknowledges q3a -> q3b. Keep q even after retirement:
// _dbus.stdata captures on the following console edge while q3b is high.
//
// Tom's side, in clk_sys edges counted from the edge that sees go (edge 0): q3a is set at edge 1, ram_rdy
// is sampled at edges 5, 9, 13, ... (every console clock while q3a), and the word is captured four
// edges after the sample that found ram_rdy high.
//
// enable, fast = 0: full response. ram_rdy is released two clocks after the 64-bit response of this
//   read's own tag is in q (earliest capture at edge 17).
// enable, fast = 1: committed read. This module only decides WHEN Tom is released; the data go to Tom as on
//   the old path, live from the controller (GB-300: a register here delivered the lower half one clock
//   later than the old path, and the GPU's data load, which takes the bus two edges after the releasing
//   sample S through Tom's d register, got the previous read's half).
//   The controller reports the edge at which it issues this read's READ command (rd_start with the read's
//   tag). From there the data timing is fixed. With L = the edge at which the last beat of the lower half
//   is written into rd_data (five edges after rd_start is seen here), so that it is visible before edge
//   L+1, and the upper half visible before edge L+3:
//     cache miss: ram_rdy is high before edge L+1, so S >= L+1 and the whole word is on the bus before S+2;
//     cache hit:  ram_rdy is high before edge L-1, so S >= L-1 and the lower half is on the bus before S+2;
//                 the upper half is the cache's, frozen at edge 5 (the first edge at which the registered
//                 hit of this read exists, and the first edge at which Tom can sample ram_rdy) and shown
//                 until the same edge of the next read, which is after this read's last capture (S+4).
//   An idle controller gives L = 6: a hit is released at S = 5 and a miss at S = 9, exactly the old fixed
//   timing and the old data margins; a read that waits for the controller is released later by its delay.
//   Not proven for every consumer: a consumer that takes the bus before S+2 (the blitter with
//   GAMEBUB_BLIT_STROBE_P2 can, GB-300 report) has no more margin here than on the old path.
module gb_rdhs (
    input wire clk, reset, enable, fast,
    input wire go, startcas,
    input wire [3:0] go_tag,
    input wire rd_start,            // the controller issued a 64-bit ch1 READ (registered)
    input wire [3:0] start_tag,
    input wire rd_done,
    input wire [3:0] rd_tag,
    input wire [63:0] rd_data,
    input wire hit,                 // registered cache hit for the current address
    input wire [31:0] hit_q,        // cached upper half
    output wire req,
    output wire ready,
    output wire [63:0] q
);
    reg ready_r = 1'b1;
    reg [63:0] q_r = 64'd0;
    reg active = 0, saw_q3a = 0, valid = 0;
    reg [3:0] tag = 0;
    reg [1:0] age = 0;
    // A go is Tom's next-state term for q3a sampled at tlw; q3a (startcas) follows two clocks later.
    // If it does not (the request was withdrawn between the two), nobody will consume this read:
    // the transaction is closed so that the next go starts a new one. Its response, if it still
    // arrives, carries a tag that no longer matches and is ignored.
    reg [2:0] orphan = 0;
    wire abandon = active && !saw_q3a && !startcas && orphan == 3'd6;
    wire consume = active && saw_q3a && !startcas;
    assign req = enable && !reset && go && !active;

    // Committed read (fast). ga: edges since the request, saturating. c: edges since this read's READ
    // command was seen, 0 = not seen. The loader (c, q_r) keeps running after Tom has been released.
    reg [2:0] ga = 3'd7;
    reg [3:0] c = 0;
    reg lo_ok = 0, hit_l = 0, lo_loaded = 0, hi_loaded = 0;
    reg [1:0] chk = 0;
    // The cached upper half given for a hit, kept until that read's own response arrives (which can be
    // after the next request) and compared with it.
    reg pk_valid = 0;
    reg [3:0] pk_tag = 0;
    reg [31:0] pk_up = 0;
    wire hit_use = (ga == 3'd5) ? hit : hit_l;
    assign ready = ready_r | (fast & lo_ok & hit_use);
    // fast: what Tom sees. up_sel/up_r change only at edge 5 of a read, never at the request, because the
    // previous read is still being captured one edge after the earliest next request.
    reg up_sel = 0;
    reg [31:0] up_r = 0;
    assign q = fast ? {up_sel ? up_r : rd_data[63:32], rd_data[31:0]} : q_r;

    // Hierarchical console diagnostics: each value has its own sticky
    // saturation flag. They survive console reset; FPGA configuration clears
    // them. No control decision depends on a diagnostic counter. They count one clock late
    // (go_d, req_d), so that Tom's go does not have to reach 32-bit counters in its own clock.
    reg [31:0] dg_started=0, dg_requests=0, dg_responses=0, dg_consumed=0;
    reg [31:0] dg_repeated=0, dg_foreign=0, dg_without_response=0;
    reg [31:0] dg_max_wait=0, dg_le8=0, dg_le12=0, dg_le16=0, dg_gt16=0;
    reg dg_started_sat=0, dg_requests_sat=0, dg_responses_sat=0, dg_consumed_sat=0;
    reg dg_repeated_sat=0, dg_foreign_sat=0, dg_without_response_sat=0;
    reg dg_max_wait_sat=0, dg_le8_sat=0, dg_le12_sat=0, dg_le16_sat=0, dg_gt16_sat=0;
    reg [31:0] dg_abandoned = 0;
    reg dg_abandoned_sat = 0;
    // fast only: dg_early: words not complete in q one edge before the earliest capture (must stay 0);
    // dg_hits: reads released as cache hits; dg_hit_bad: of those, the cached upper half differed from
    // the SDRAM's when the read completed (first pair kept); dg_desync: the response of this read did not
    // arrive at the edge the READ command predicts (must stay 0).
    reg [31:0] dg_early = 0, dg_hits = 0, dg_hit_bad = 0, dg_desync = 0;
    reg [31:0] dg_bad_cache = 0, dg_bad_sdram = 0;
    reg dg_early_sat = 0, dg_hits_sat = 0, dg_hit_bad_sat = 0, dg_desync_sat = 0;
    reg [31:0] wait_clocks=0;
    reg wait_sat=0;
    reg go_d = 0, req_d = 0;
    task automatic count_sat(inout reg [31:0] value, inout reg saturated);
        if (&value) saturated = 1'b1;
        else value = value + 32'd1;
    endtask

    always @(posedge clk) begin
        go_d <= go && active && enable && !reset;
        req_d <= req;
        if (req_d) begin
            count_sat(dg_started, dg_started_sat);
            count_sat(dg_requests, dg_requests_sat);
        end
        if (go_d) count_sat(dg_repeated, dg_repeated_sat);
        if (reset || !enable) begin
            active <= 0; saw_q3a <= 0; valid <= 0; age <= 0;
            ready_r <= 1;
            ga <= 3'd7; c <= 0; lo_ok <= 0; hit_l <= 0; lo_loaded <= 0; hi_loaded <= 0; chk <= 0;
            pk_valid <= 0; up_sel <= 0;
            // Neither held data nor diagnostic counters are reset here.
        end else begin
            if (!req) begin
                if (active && !saw_q3a && !startcas && orphan != 3'd7) orphan <= orphan + 3'd1;
                if (ga != 3'd7) ga <= ga + 3'd1;
            end
            if (abandon) begin
                active <= 0; valid <= 0; saw_q3a <= 0; ready_r <= 1;
                count_sat(dg_abandoned, dg_abandoned_sat);
            end
            if (active) begin
                if (startcas) saw_q3a <= 1;
                if (fast || !ready_r) begin
                    if (&wait_clocks) wait_sat <= 1;
                    else wait_clocks <= wait_clocks + 32'd1;
                end
                if (!fast && valid && !ready_r) begin
                    if (age != 2) age <= age + 2'd1;
                    if (age == 1) begin
                        // q was captured two clk_sys edges before this edge.
                        ready_r <= 1;
                        if (wait_clocks + 32'd1 > dg_max_wait || wait_sat) begin
                            dg_max_wait <= wait_sat ? 32'hffffffff : wait_clocks + 32'd1;
                            dg_max_wait_sat <= wait_sat;
                        end
                        if (wait_clocks < 8) count_sat(dg_le8, dg_le8_sat);
                        else if (wait_clocks < 12) count_sat(dg_le12, dg_le12_sat);
                        else if (wait_clocks < 16) count_sat(dg_le16, dg_le16_sat);
                        else count_sat(dg_gt16, dg_gt16_sat);
                    end
                end
                if (consume) begin
                    active <= 0; valid <= 0; saw_q3a <= 0; ready_r <= 1;
                    count_sat(dg_consumed, dg_consumed_sat);
                    if (!fast) begin
                        if (!valid || !ready_r)
                            count_sat(dg_without_response, dg_without_response_sat);
                    end else begin
                        // The wait here is request -> the sample that released Tom (5, 9, 13, ...).
                        chk <= 2'd1;
                        if (hit_use) count_sat(dg_hits, dg_hits_sat);
                        if (wait_clocks > dg_max_wait || wait_sat) begin
                            dg_max_wait <= wait_sat ? 32'hffffffff : wait_clocks;
                            dg_max_wait_sat <= wait_sat;
                        end
                        if (wait_clocks <= 8) count_sat(dg_le8, dg_le8_sat);
                        else if (wait_clocks <= 12) count_sat(dg_le12, dg_le12_sat);
                        else if (wait_clocks <= 16) count_sat(dg_le16, dg_le16_sat);
                        else count_sat(dg_gt16, dg_gt16_sat);
                    end
                end
            end
            if (rd_done) begin
                if (!fast && active && rd_tag == tag && !valid) begin
                    q_r <= rd_data; valid <= 1; age <= 0;
                    count_sat(dg_responses, dg_responses_sat);
                end else if (!fast || (rd_tag != tag && !(pk_valid && rd_tag == pk_tag)))
                    count_sat(dg_foreign, dg_foreign_sat);
                if (fast && pk_valid && rd_tag == pk_tag) begin
                    pk_valid <= 0;
                    if (pk_up != rd_data[63:32]) begin
                        if (dg_hit_bad == 0) begin dg_bad_cache <= pk_up; dg_bad_sdram <= rd_data[63:32]; end
                        count_sat(dg_hit_bad, dg_hit_bad_sat);
                    end
                end
            end
            if (fast) begin
                // The cache's decision for this read: first valid at edge 5.
                if (ga == 3'd5) begin
                    hit_l <= hit;
                    up_sel <= hit;
                    if (hit) up_r <= hit_q;
                    if (hit) begin q_r[63:32] <= hit_q; pk_valid <= 1; pk_tag <= tag; pk_up <= hit_q; end
                end
                if (rd_start && start_tag == tag) c <= 4'd1;
                else if (c != 0 && c != 4'd15) c <= c + 4'd1;
                if (c == 4'd2) lo_ok <= 1;                       // edge L-2
                if (c == 4'd4 && active) ready_r <= 1;           // edge L
                if (c == 4'd5) begin q_r[31:0] <= rd_data[31:0]; lo_loaded <= 1; end   // edge L+1
                if (c == 4'd7) begin                             // edge L+3: the response edge
                    hi_loaded <= 1;
                    if (!hit_l) q_r[63:32] <= rd_data[63:32];
                    if (rd_done && rd_tag == tag) count_sat(dg_responses, dg_responses_sat);
                    else count_sat(dg_desync, dg_desync_sat);
                end
                // consume is seen one edge after the releasing sample S. At edge S+3, one before the
                // capture and the earliest edge of the next request, the word must be in q.
                if (chk == 2'd2) chk <= 0; else if (chk != 0) chk <= chk + 2'd1;
                if (chk == 2'd2 && !(lo_loaded && (hit_l || hi_loaded))) count_sat(dg_early, dg_early_sat);
            end
            // Last, so that a new request wins over everything that belongs to the previous read.
            if (req) begin
                active <= 1; saw_q3a <= 0; valid <= 0; age <= 0;
                tag <= go_tag; ready_r <= 0;
                wait_clocks <= 0; wait_sat <= 0;
                orphan <= 0;
                ga <= 3'd1; c <= 0; lo_ok <= 0; hit_l <= 0; lo_loaded <= 0; hi_loaded <= 0;
            end
        end
    end
endmodule
