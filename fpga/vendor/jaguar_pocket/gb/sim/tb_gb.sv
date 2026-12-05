`timescale 1ns/1ps
module tb_gb;
    logic clk = 0;
    // Match the regression's clock period: comparison is in cycles, not seconds.
    always #(1000.0 / 106.363636 / 2.0) clk = ~clk;
    logic reset = 1, pll_locked = 0;
    logic pending = 0, host_write = 0, host_cmd_request = 0;
    logic [31:0] host_address = 0, host_wdata = 0;
    wire [31:0] host_rdata;
    wire host_done, host_cmd_busy, host_cmd_done, host_cmd_error;
    // MemoryInterface contract: enable falls combinationally in the done cycle.
    // fpga/src/main/scala/net/gamebub/framework/interface/HostV0.scala:33-46;
    // the platform connects it unchanged at HandheldTop.scala:290-296.
    wire host_enable = pending && !host_done;
    wire [15:0] sdram_dq_in, sdram_dq_out;
    wire sdram_dq_oe, sdram_clk, sdram_cke, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [12:0] sdram_a;
    wire [1:0] sdram_ba, sdram_dqm;
    wire [7:0] sh_r, sh_g, sh_b;
    wire sh_hblank, sh_vblank, video_de;
    wire [2:0] video_mode;
    wire [15:0] aud_l, aud_r;
    jaguar_gb_top dut (
        .clk_sys(clk), .clk_sdram(~clk), .reset(reset), .pll_locked(pll_locked),
        .ps_done(1'b0), .ps_en(), .ps_incdec(),
        .host_enable(host_enable), .host_write(host_write),
        .host_address(host_address), .host_wdata(host_wdata),
        .host_rdata(host_rdata), .host_done(host_done),
        .host_cmd_request(host_cmd_request), .host_cmd_busy(host_cmd_busy),
        .host_cmd_done(host_cmd_done), .host_cmd_error(host_cmd_error),
        .joystick_0(32'd0), .joystick_1(32'd0),
        .sdram_dq_in(sdram_dq_in), .sdram_dq_out(sdram_dq_out), .sdram_dq_oe(sdram_dq_oe),
        .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .video_r(sh_r), .video_g(sh_g), .video_b(sh_b),
        .video_de(video_de), .video_hblank(sh_hblank), .video_vblank(sh_vblank),
        .video_mode(video_mode), .audio_l(aud_l), .audio_r(aud_r)
    );
    sdram_model_split mem (
        .clk(sdram_clk), .dq_out(sdram_dq_out), .dq_oe(sdram_dq_oe), .dq_in(sdram_dq_in),
        .a(sdram_a), .ba(sdram_ba), .cs_n(1'b0),
        .ras_n(sdram_ras_n), .cas_n(sdram_cas_n), .we_n(sdram_we_n)
    );
    // Observe the console output ports, before the shell's pixel selection.
    // This is the unmodified legacy REGRESS monitor and its original signal set.
    // The fingerprint is the console's: it takes the console's own video signals, as the console
    // bench does, so that registers on the shell's outputs do not move its frame boundary (the sound
    // hash counts clocks from it). The raster capture below uses the shell's outputs (sh_*).
    wire [7:0] vga_r = dut.core_r, vga_g = dut.core_g, vga_b = dut.core_b;
    wire hblank = dut.hb, vblank = dut.vb;
    wire vid_ce = dut.console.vid_ce;
    wire vga_hs = dut.console.vga_hs, vga_vs = dut.console.vga_vs;
    wire interlaced = dut.console.interlaced;
`include "fingerprint.svh"

    task automatic access(input bit wr, input int unsigned addr,
                          input int unsigned data, output int unsigned result);
        int timeout;
        // Called on a falling edge: no extra idle cycle between transactions.
        pending = 1; host_write = wr; host_address = addr; host_wdata = data;
        timeout = 0;
        do begin
            @(posedge clk); #0.003;
            timeout = timeout + 1;
            if (timeout > 4096) $fatal(1, "Host memory timeout at %08x", addr);
        end while (!host_done);
        result = host_rdata;
        @(negedge clk); pending = 0;
    endtask
    task automatic write32(input int unsigned addr, input int unsigned data);
        int unsigned ignored;
        access(1, addr, data, ignored);
    endtask
    task automatic read32(input int unsigned addr, output int unsigned data);
        access(0, addr, 0, data);
    endtask
    // firmware/handheld/src/core/command.rs:83-140: write command/args, assert
    // request, wait for done/error, read response while request stays asserted,
    // then clear request. HostV0 request is a level, not a pulse.
    task automatic command(input int unsigned opcode, input int unsigned arg1,
                           input int unsigned arg2, input bit expect_error,
                           output int unsigned response);
        int timeout;
        write32('hf0000000, opcode); write32('hf0000004, arg1);
        write32('hf0000008, arg2); write32('hf000000c, 0);
        host_cmd_request = 1;
        timeout = 0;
        do begin
            @(posedge clk); #0.003;
            timeout = timeout + 1;
            if (timeout > 4096) $fatal(1, "Command timeout %04x", opcode);
        end while (!host_cmd_done && !host_cmd_error);
        if (host_cmd_error != expect_error || host_cmd_done == expect_error)
            $fatal(1, "Command %04x done=%b error=%b expected error=%b",
                opcode, host_cmd_done, host_cmd_error, expect_error);
        @(negedge clk);
        read32('hf0000000, response);
        if (host_cmd_error != expect_error || host_cmd_done == expect_error)
            $fatal(1, "Command completion was not held during response read");
        host_cmd_request = 0;
        @(negedge clk);
        if (host_cmd_busy || host_cmd_done || host_cmd_error)
            $fatal(1, "Command completion did not clear");
    endtask
    task automatic status(input int expected);
        int unsigned value;
        command('h0000, 0, 0, 0, value);
        if (value != expected) $fatal(1, "GET_STATUS got %0d expected %0d", value, expected);
        $display("STATUS %0d PASS", value);
    endtask

    // File payload is sent unchanged in 16 KiB chunks (files.rs:142-190;
    // bitstream/mod.rs:19). SpiCommand::new uses byte_swap=true (driver
    // device/drivers/fpga/mod.rs:733-740); write_u32 uses to_le_bytes (:556-560).
    // File bytes b0,b1,b2,b3 therefore occupy wdata[7:0]..[31:24].
    // Framework command base: core/info.rs:33; commands/status: command.rs:10-45.
    task automatic load_file(input string path, input int id, input int unsigned base);
        int fd, size, n;
        int unsigned data, ignored;
        int bytes_in_word;
        int load_limit;
        load_limit = 0;
        if (id == 0 && $value$plusargs("load_bytes=%d", load_limit)) begin end
        command('h0300, id, 0, 0, ignored);
        fd = $fopen(path, "rb");
        if (!fd) $fatal(1, "Cannot open %s", path);
        size = 0;
        forever begin
            // Explicit chunk boundary; no invented host pacing between words.
            for (int offset = 0; offset < 16384; offset += 4) begin
                data = 0; bytes_in_word = 0;
                for (int b = 0; b < 4; b++) begin
                    n = $fgetc(fd);
                    if (n >= 0) begin data[b*8 +: 8] = 8'(n); bytes_in_word++; end
                end
                if (bytes_in_word == 0) break;
                if (bytes_in_word != 4) $fatal(1, "Unaligned file %s", path);
                write32(base + size, data); size += 4;
            end
            if ($feof(fd) || (load_limit != 0 && size >= load_limit)) break;
        end
        $fclose(fd);
        command('h0301, id, size, 0, ignored);
        // The last accepted halfword must drain before inspecting the model.
        repeat (256) @(negedge clk);
        verify_file(path, id == 1, size);
        $display("LOAD file=%0d bytes=%0d SDRAM byte-for-byte PASS overflow=%b", id, size, dut.console.dbg_lq_ovf);
    endtask
    task automatic verify_file(input string path, input bit bios, input int size);
        int fd, hi, lo;
        logic [24:0] index;
        logic [12:0] row;
        logic [9:0] col;
        logic [15:0] expected;
        fd = $fopen(path, "rb");
        if (!fd) $fatal(1, "Cannot reopen %s", path);
        for (int addr = 0; addr < size; addr += 2) begin
            hi = $fgetc(fd); lo = $fgetc(fd); expected = {8'(hi),8'(lo)};
            // Same physical BIOS placement as tb_net.sv:86-87. Cartridge
            // uses bank 2; sdram_dual maps byte address bits [23:10] to row.
            row = bios ? (13'h1f80 | 13'(addr >> 10)) : 13'(addr >> 10);
            // sdram_dual.sv:459: ch2_add_ext becomes cas_addr[9].
            col = (bios ? 10'h200 : 10'h000) | 10'((addr >> 1) & 511);
            index = {bios ? 2'b11 : 2'b10, row, col};
            if (mem.mem[index] !== expected)
                $fatal(1, "SDRAM byte order/data addr=%08x index=%07x got=%04x expected=%04x",
                    addr, index, mem.mem[index], expected);
        end
        $fclose(fd);
    endtask

    function automatic byte unsigned save_byte(input int n);
        return 8'((n * 73) ^ (n >> 3) ^ (n >> 8) ^ 'ha5);
    endfunction
    task automatic eeprom_test;
        int unsigned ignored, data, expected;
        // files.rs:110-115,193-207 and :253-317: FileWriteStart/End then
        // FileReadStart(size), memory reads, FileReadEnd. Test all 2048 bytes.
        command('h0300, 2, 0, 0, ignored);
        for (int addr = 0; addr < 2048; addr += 4) begin
            for (int b = 0; b < 4; b++) data[b*8 +: 8] = save_byte(addr+b);
            write32('h30000000 + addr, data);
        end
        command('h0301, 2, 2048, 0, ignored);
        command('h0302, 2, 0, 0, data);
        if (data != 2048) $fatal(1, "EEPROM size=%0d", data);
        for (int addr = 0; addr < 2048; addr += 4) begin
            read32('h30000000 + addr, data);
            for (int b = 0; b < 4; b++) expected[b*8 +: 8] = save_byte(addr+b);
            if (data !== expected) $fatal(1, "EEPROM addr=%0d got=%08x expected=%08x", addr, data, expected);
        end
        command('h0303, 2, 0, 0, ignored);
        // Restore the old regression's zero-initialized EEPROM before boot.
        command('h0300, 2, 0, 0, ignored);
        for (int addr = 0; addr < 2048; addr += 4) write32('h30000000 + addr, 0);
        command('h0301, 2, 2048, 0, ignored);
        $display("EEPROM PASS 2048 bytes, nonuniform pattern, restored baseline zeros");
    endtask

    `include "gb/sim/video_test.svh"
    bit host_ready = 0;
    string bios_path, cart_path, out_dir, scenario;
    int unsigned result;
    initial begin
        if ($test$plusargs("video_only")) begin video_test(); $finish; end
        repeat (8) @(negedge clk); reset = 0; pll_locked = 1;
        status(1);
        command('h0100, 0, 0, 1, result); // run before setup must fail
        command('hdead, 0, 0, 1, result);
        command('h0300, 3, 0, 1, result); // invalid writable file
        repeat (65536) @(negedge clk);
        // firmware/core/mod.rs:396,424,460-474: setup, load files, complete,
        // halt status, run. Negative tests precede this real boot sequence.
        status(2);
        command('h0100, 0, 0, 1, result);
        eeprom_test();
        if ($test$plusargs("protocol_only")) begin
            command('h0102, 0, 0, 0, result); status(3);
            command('h0300, 1, 0, 0, result);
            command('h0100, 0, 0, 1, result);
            command('h0301, 1, 0, 0, result);
            command('h0100, 0, 0, 0, result); status(4);
            command('h0300, 0, 0, 1, result);
            command('h0200, 1, 0, 0, result);
            command('h0101, 0, 0, 0, result); status(3);
            command('h0302, 0, 0, 0, result);
            if (result != 0) $fatal(1, "Non-save read size");
            command('h0303, 0, 0, 0, result);
            $display("PROTOCOL PASS states 1/2/3/4, errors, request and memory handshake");
            $finish;
        end
        if (!$value$plusargs("bios=%s", bios_path)) $fatal(1, "Missing BIOS path");
        load_file(bios_path, 1, 'h20000000);
        if ($value$plusargs("cart=%s", cart_path)) load_file(cart_path, 0, 'h10000000);
        if (dut.console.dbg_lq_ovf) $fatal(1, "Loader queue overflow");
        command('h0102, 0, 0, 0, result); status(3);
        // +start_delay=N: clocks to wait before the run command.
        begin
            int start_delay;
            start_delay = 0;
            if ($value$plusargs("start_delay=%d", start_delay)) begin end
            repeat (start_delay) @(posedge clk);
        end
        command('h0100, 0, 0, 0, result); status(4);
        command('h0200, 1, 0, 0, result);
        host_ready = 1;
        $display("HOST BOOT PASS");
    end

    // Check sr_ext at every edge after register updates, including command
    // transitions: jaguar_top.sv:33-36 and Pocket core_top.sv:745-761.
    initial forever begin
        @(posedge clk); #0.004;
        if (dut.sr_ext !== (reset | !dut.running | dut.downloading))
            $fatal(1, "sr_ext differs from registered reset/download request");
        if (dut.console.dbg_lq_ovf) $fatal(1, "Loader queue overflow");
    end

    // Capture what HandheldTop samples BEFORE the clock edge updates the shell
    // counters. Post-edge sampling of combinational video_de would miss pixels.
    logic [23:0] image [0:76799];
    int x = 0, y = 0, shell_pixels = 0, shell_lines = 0;
    int native_x = 0, native_lines = 0, native_min = 1000000, native_max = 0;
    int shell_min = 1000000, shell_max = 0;
    int discarded_lit = 0, bottom224_lit = 0;
    int lit_min_x = 320, lit_max_x = -1, lit_min_y = 240, lit_max_y = -1;
    bit old_hb = 1, old_vb = 1;
    int raster_frame = 0, raster_fd, ppm_fd;
    int capture1 = 45, capture2 = 60;
    task automatic dump_image(input int frame);
        string name;
        name = $sformatf("%s/%s-frame-%0d.ppm", out_dir, scenario, frame);
        ppm_fd = $fopen(name, "wb");
        if (!ppm_fd) $fatal(1, "Cannot open %s", name);
        $fwrite(ppm_fd, "P6\n320 240\n255\n");
        for (int i = 0; i < 76800; i++)
            $fwrite(ppm_fd, "%c%c%c", image[i][23:16], image[i][15:8], image[i][7:0]);
        $fclose(ppm_fd);
        $display("IMAGE %s lit_bbox=%0d,%0d..%0d,%0d", name, lit_min_x, lit_min_y, lit_max_x, lit_max_y);
    endtask
    initial begin
        if (!$value$plusargs("out=%s", out_dir)) out_dir = "gb/sim/out";
        if (!$value$plusargs("scenario=%s", scenario)) scenario = "bios";
        if ($value$plusargs("capture1=%d", capture1)) begin end
        if ($value$plusargs("capture2=%d", capture2)) begin end
        raster_fd = $fopen({out_dir,"/",scenario,".raster.csv"}, "w");
        if (!raster_fd) $fatal(1, "Cannot open raster output");
        $fdisplay(raster_fd, "frame,native_min,native_max,native_lines,shell_min,shell_max,shell_lines,shell_pixels,video_mode,lit_x0,lit_y0,lit_x1,lit_y1,discarded_lit,bottom224_lit");
        forever begin
            @(posedge clk);
            if (sh_vblank && !old_vb) begin
                $fdisplay(raster_fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                    raster_frame, native_min, native_max, native_lines, shell_min, shell_max,
                    shell_lines, shell_pixels, video_mode, lit_min_x, lit_min_y, lit_max_x, lit_max_y, discarded_lit, bottom224_lit);
                $fflush(raster_fd);
                if (raster_frame == capture1 || (scenario == "game" && raster_frame == capture2)) dump_image(raster_frame);
                raster_frame++;
                x = 0; y = 0; shell_pixels = 0; shell_lines = 0;
                discarded_lit = 0; bottom224_lit = 0;
                native_lines = 0; native_min = 1000000; native_max = 0;
                shell_min = 1000000; shell_max = 0;
                lit_min_x = 320; lit_max_x = -1; lit_min_y = 240; lit_max_y = -1;
                for (int i = 0; i < 76800; i++) image[i] = 0;
            end
            if (sh_hblank && !old_hb) begin
                if (native_x != 0) begin
                    if (native_x < native_min) native_min = native_x;
                    if (native_x > native_max) native_max = native_x;
                    native_lines++;
                end
                if (x != 0) begin
                    if (x < shell_min) shell_min = x;
                    if (x > shell_max) shell_max = x;
                    shell_lines++; y++;
                end
                native_x = 0; x = 0;
            end
            if (vid_ce && !hblank && !vblank) native_x++;
            // The shell registers its video outputs, so the selection is judged on its own signals.
            if (!reset && dut.take_pixel && !(dut.pixels < 320 && dut.lines < 240) &&
                {dut.core_r,dut.core_g,dut.core_b} != 0) discarded_lit++;
            if (!reset && video_de) begin
                if (x >= 320 || y >= 240) $fatal(1, "Platform raster exceeds 320x240");
                image[y*320+x] = {sh_r,sh_g,sh_b};
                if ({sh_r,sh_g,sh_b} != 0) begin
                    if (y >= 224) bottom224_lit++;
                    if (x < lit_min_x) lit_min_x = x;
                    if (x > lit_max_x) lit_max_x = x;
                    if (y < lit_min_y) lit_min_y = y;
                    if (y > lit_max_y) lit_max_y = y;
                end
                x++; shell_pixels++;
            end
            old_hb = sh_hblank; old_vb = sh_vblank;
        end
    end

    longint unsigned cycles = 250000000, tick = 0;
    int target_frames = 71;
    initial begin
        if ($value$plusargs("cycles=%d", cycles)) begin end
        if ($value$plusargs("frames=%d", target_frames)) begin end
        forever begin
            @(posedge clk); #0.005; tick++;
            if (tick % 5000000 == 0) begin
                $display("PROGRESS cycles=%0d frames=%0d host_ready=%b", tick, fp_frame, host_ready);
                $fflush();
            end
            if (fp_frame >= target_frames || tick >= cycles) begin
                $display("SUMMARY cycles=%0d frames=%0d dbg_os_seen=%b dbg_lq_ovf=%b video_mode=%0d host_ready=%b",
                    tick, fp_frame, dut.console.dbg_os_seen, dut.console.dbg_lq_ovf, video_mode, host_ready);
                $fflush(fp_fd); $fclose(raster_fd);
                $finish;
            end
        end
    end
endmodule
