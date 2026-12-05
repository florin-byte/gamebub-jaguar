// GB-304 read-only progress, cache evidence and physical SDRAM dump.
    string g304_program, g304_dump;
    int g304_fd;
    longint g304_hot_reads = 0, g304_hot_hits = 0, g304_cold_reads = 0, g304_cold_hits = 0;
    function automatic [63:0] g304_phrase(input int byte_addr);
        logic [17:0] a;
        a = 18'(byte_addr >> 3);
        return {mem.mem[{2'd1,3'd0,a[17:8],1'b0,a[7:0],1'b0}],
                mem.mem[{2'd1,3'd0,a[17:8],1'b0,a[7:0],1'b1}],
                mem.mem[{2'd0,3'd0,a[17:8],1'b0,a[7:0],1'b0}],
                mem.mem[{2'd0,3'd0,a[17:8],1'b0,a[7:0],1'b1}]};
    endfunction
    always @(posedge clk) if (dut.jaguar_top.ch1_req) begin
        if (dut.jaguar_top.sdram_addr[17:13] == 1) begin
            g304_hot_reads++;
            if (dut.jaguar_top.use_fastram) g304_hot_hits++;
        end
        if (dut.jaguar_top.sdram_addr[17:13] == 5) begin
            g304_cold_reads++;
            if (dut.jaguar_top.use_fastram) g304_cold_hits++;
        end
    end
    always @(negedge clk) if ($test$plusargs("prog") && cycle % 1000000 == 0)
        $display("GB304 cycle=%0d stage=%016x PCbus=%06x idle=%b cached=%08x hot=%0d/%0d cold=%0d/%0d",
            cycle, g304_phrase('h60000), {dut.jaguar_top.m68k_addr,1'b0},
            dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.state_inst.blit_idle, dut.jaguar_top.dbg_cached_blocks,
            g304_hot_hits,g304_hot_reads,g304_cold_hits,g304_cold_reads);
    // +timing=<file>: for every DRAM read made while the blitter owns the bus, the clocks from the request (go)
    // to the controller's READ command as the adapter sees it (rd_start) and to the releasing sample S.
    integer g304_t = 0, g304_go = -1, g304_st = -1, g304_tfd = 0;
    reg g304_q3b_d = 0, g304_own = 0;
    reg [17:0] g304_a = 0;
    string g304_tpath;
    wire g304_q3b = dut.jaguar_top.jaguar_inst.tom_inst.mem_inst.q3b;
    initial if ($value$plusargs("timing=%s", g304_tpath)) begin
        g304_tfd = $fopen(g304_tpath, "w");
        $fdisplay(g304_tfd, "# clock_of_S addr go_to_rd_start go_to_S hit_fast(up_sel) hit_old(use_fastram)");
    end
    always @(posedge clk) begin
        g304_t <= g304_t + 1;
        g304_q3b_d <= g304_q3b;
        if (dut.jaguar_top.rdhs.go) begin
            g304_go <= g304_t; g304_st <= -1; g304_a <= dut.jaguar_top.sdram_addr;
            g304_own <= dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.data_inst.blit_back;
        end else if (dut.jaguar_top.rdhs.rd_start && g304_st < 0) g304_st <= g304_t;
        if (g304_q3b && !g304_q3b_d && g304_go >= 0) begin
            if (g304_own && g304_tfd != 0)
                $fdisplay(g304_tfd, "%0d %05x %0d %0d %b %b", g304_t - 1, g304_a, g304_st < 0 ? -1 : g304_st - g304_go,
                    g304_t - 1 - g304_go, dut.jaguar_top.rdhs.up_sel, dut.jaguar_top.use_fastram);
            g304_go <= -1;
        end
    end
    // What the 68000 reads from the blitter status, and the blitter's idle flag at its edges (first 40 of each).
    integer g304_sr = 0, g304_ie = 0, g304_blits = 0;
    reg g304_idle_d = 1;
    reg [15:0] g304_last = 16'hffff;
    wire g304_idle = dut.jaguar_top.jaguar_inst.tom_inst.gpu_inst.blit_inst.state_inst.blit_idle;
    always @(posedge clk) if ($test$plusargs("prog")) begin
        g304_idle_d <= g304_idle;
        if (g304_idle != g304_idle_d && g304_ie < 40) begin
            g304_ie <= g304_ie + 1; $display("GB304 idle=%b at clock %0d", g304_idle, g304_t);
        end
        if (!g304_idle && g304_idle_d) g304_blits <= g304_blits + 1;
        if (dut.jaguar_top.m68k_clk && {dut.jaguar_top.m68k_addr, 1'b0} >= 24'hf02238 && {dut.jaguar_top.m68k_addr, 1'b0} <= 24'hf0223b &&
            dut.jaguar_top.jaguar_inst.fx68k_rw && !dut.jaguar_top.jaguar_inst.fx68k_as_n &&
            dut.jaguar_top.m68k_bus_do != g304_last && g304_sr < 40) begin
            g304_sr <= g304_sr + 1; g304_last <= dut.jaguar_top.m68k_bus_do;
            $display("GB304 status read addr=%06x data=%04x idle=%b at clock %0d", {dut.jaguar_top.m68k_addr, 1'b0},
                dut.jaguar_top.m68k_bus_do, g304_idle, g304_t);
        end
    end
    reg [23:0] g304_ah [0:11];
    reg g304_left = 0;
    wire [23:0] g304_ca = {dut.jaguar_top.m68k_addr, 1'b0};
    wire g304_ok = (g304_ca >= 24'he02000 && g304_ca < 24'he03000) || g304_ca[23:16] == 8'hf0 || g304_ca < 24'h070000;
    always @(posedge clk) if ($test$plusargs("prog") && !dut.jaguar_top.jaguar_inst.fx68k_as_n && g304_t > 2000000) begin
        if (g304_ca != g304_ah[0]) begin
            for (int i = 11; i > 0; i--) g304_ah[i] <= g304_ah[i-1];
            g304_ah[0] <= g304_ca;
        end
        if (!g304_ok && !g304_left) begin
            g304_left <= 1;
            $display("GB304 CPU left the program at clock %0d: %06x after %06x %06x %06x %06x %06x %06x %06x %06x %06x %06x %06x %06x",
                g304_t, g304_ca, g304_ah[0], g304_ah[1], g304_ah[2], g304_ah[3], g304_ah[4], g304_ah[5], g304_ah[6], g304_ah[7],
                g304_ah[8], g304_ah[9], g304_ah[10], g304_ah[11]);
        end
    end
    final begin
        $display("GB304 blits started=%0d idle at the end=%b", g304_blits, g304_idle);
        if (g304_tfd != 0) $fclose(g304_tfd);
        if ($value$plusargs("memory=%s", g304_dump)) begin
            g304_fd = $fopen(g304_dump, "w");
            for (int area = 0; area < 4; area++) begin
                for (int i = 0; i < 34; i++)
                    $fdisplay(g304_fd, "%06x %016x", (area < 2 ? 'h10000 : 'h50000) + (area % 2)*'h1000 + i*8,
                        g304_phrase((area < 2 ? 'h10000 : 'h50000) + (area % 2)*'h1000 + i*8));
            end
            $fdisplay(g304_fd, "stage %016x", g304_phrase('h60000));
            $fclose(g304_fd);
        end
    end
