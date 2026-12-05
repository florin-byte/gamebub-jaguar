// SPDX-License-Identifier: GPL-2.0-or-later
// GameBub rev2 boundary; console logic uses the 106.25 MHz platform system clock.
// HostV0 byte map (32-bit aligned; byte 0 = wdata[7:0]):
//   00000000: read-only ID (JAG1).
//   10000000..10ffffff: cartridge, write only (file id 0).
//   20000000..2001ffff: BIOS, write only (file id 1).
//   30000000..300007ff: EEPROM, read/write, big-endian file words (file id 2).
//   f0000000..f000000f: standard HostV0 command / parameters / response words.
// FileWriteStart/End bracket each file. EEPROM FileReadStart returns 2048 bytes.
// Loader input is little-endian; jaguar_top swaps each halfword for the 68000.
// Console configuration is fixed to the tested defaults; SDRAM phase trim is zero.
module jaguar_gb_top (
    input wire clk_sys, reset, pll_locked,
    input wire clk_sdram,                 // clk_sys frequency, phase from the MMCM: forwarded SDRAM clock
    output reg ps_en = 0, ps_incdec = 0,  // MMCM fine phase shift of clk_sdram
    input wire ps_done,
    input wire host_enable, host_write,
    input wire [31:0] host_address, host_wdata,
    output reg [31:0] host_rdata = 0,
    output reg host_done = 0,
    input wire host_cmd_request,
    output wire host_cmd_busy,
    output reg host_cmd_done = 0, host_cmd_error = 0,
    input wire [31:0] joystick_0, joystick_1,
    input wire [15:0] sdram_dq_in,
    output wire [15:0] sdram_dq_out,
    output wire sdram_dq_oe, sdram_clk, sdram_cke, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire [12:0] sdram_a,
    output wire [1:0] sdram_ba, sdram_dqm,
    output reg [7:0] video_r = 0, video_g = 0, video_b = 0,
    output reg video_de = 0, video_hblank = 1, video_vblank = 1,
    output reg [2:0] video_mode = 1,
    output wire [15:0] audio_l, audio_r
);
    reg [31:0] cmd [0:3];
    reg running = 0, setup_complete = 0, downloading = 0;
    reg run_next, download_next;
    reg sr_ext = 1;
    wire console_reset = reset | !running;
    reg [16:0] startup = 0;
    wire ready = startup[16];
    always @(posedge clk_sys)
        if (!pll_locked) startup <= 0;
        else if (!ready) startup <= startup + 1'b1;

    localparam IDLE=0, LOAD_LO=1, LOAD_HI=2, SAVE_LO=3, SAVE_HI=4,
               READ_LO=5, READ_HI=6, READ_DONE=7;
    reg [3:0] state = IDLE;
    reg [31:0] address = 0, payload = 0;
    reg [15:0] read_low = 0;
    // One incoming halfword per 64 clocks. The core drains one per 32 clocks,
    // including refresh margin. This bound holds even with continuous host writes.
    reg [5:0] cooldown = 0;
    wire load_fire = (state == LOAD_LO || state == LOAD_HI) && cooldown == 0;
    wire second = state == LOAD_HI || state == SAVE_HI || state == READ_HI || state == READ_DONE;
    wire [24:0] byte_address = {address[24:2], 2'b00} + (second ? 25'd2 : 25'd0);
    wire [15:0] halfword = second ? payload[31:16] : payload[15:0];
    wire save_wr = state == SAVE_LO || state == SAVE_HI;
    wire [15:0] save_data = {halfword[7:0], halfword[15:8]};
    wire [15:0] save_q;
    wire command_fire = host_cmd_request && !host_cmd_done && !host_cmd_error &&
                        state == IDLE && cooldown == 0 && !host_enable;
    assign host_cmd_busy = host_cmd_request && !host_cmd_done && !host_cmd_error;

    always @* begin
        run_next = running;
        download_next = downloading;
        if (command_fire) begin
            case (cmd[0][15:0])
                16'h0100: if (ready && setup_complete && !downloading) run_next = 1;
                16'h0101, 16'h0302: run_next = 0;
                16'h0300: if (!running && cmd[1] <= 2) download_next = 1;
                16'h0301: download_next = 0;
                default: ;
            endcase
        end
        if (reset) begin run_next = 0; download_next = 0; end
    end

    always @(posedge clk_sys) begin
        running <= run_next;
        downloading <= download_next;
        // Look ahead to the values of the reset/download registers at this edge,
        // as Pocket's synchronizer middle stages do. No PLL term in this register.
        sr_ext <= reset | !run_next | download_next;
        host_done <= 0;
        if (cooldown != 0) cooldown <= cooldown - 1'b1;
        if (!host_cmd_request) begin host_cmd_done <= 0; host_cmd_error <= 0; end
        if (command_fire) begin
            host_cmd_done <= 1;
            case (cmd[0][15:0])
                16'h0000: cmd[0] <= !ready ? 1 : !setup_complete ? 2 : running ? 4 : 3;
                16'h0102: setup_complete <= 1;
                16'h0100: if (!ready || !setup_complete || downloading) begin
                    host_cmd_done <= 0; host_cmd_error <= 1;
                end
                16'h0101, 16'h0200, 16'h0301, 16'h0303: ;
                16'h0300: if (running || cmd[1] > 2) begin
                    host_cmd_done <= 0; host_cmd_error <= 1;
                end
                16'h0302: cmd[0] <= cmd[1] == 2 ? 2048 : 0;
                default: begin host_cmd_done <= 0; host_cmd_error <= 1; end
            endcase
        end
        case (state)
            IDLE: if (host_enable && !host_done) begin
                address <= host_address;
                payload <= host_wdata;
                host_rdata <= 0;
                if (host_write && downloading && ready &&
                    ((host_address >= 32'h10000000 && host_address < 32'h11000000) ||
                     (host_address >= 32'h20000000 && host_address < 32'h20020000)))
                    state <= LOAD_LO;
                else if (host_address >= 32'h30000000 && host_address < 32'h30000800)
                    state <= host_write ? SAVE_LO : READ_LO;
                else begin
                    host_done <= 1;
                    if (host_address >= 32'hf0000000 && host_address < 32'hf0000010) begin
                        host_rdata <= cmd[host_address[3:2]];
                        if (host_write) cmd[host_address[3:2]] <= host_wdata;
                    end else if (!host_write && host_address == 0)
                        host_rdata <= 32'h4a414731;
                end
            end
            LOAD_LO: if (load_fire) begin cooldown <= 63; state <= LOAD_HI; end
            LOAD_HI: if (load_fire) begin cooldown <= 63; host_done <= 1; state <= IDLE; end
            SAVE_LO: state <= SAVE_HI;
            SAVE_HI: begin host_done <= 1; state <= IDLE; end
            // altsyncram port B reads synchronously with an unregistered output.
            READ_LO: state <= READ_HI;
            READ_HI: begin read_low <= save_q; state <= READ_DONE; end
            READ_DONE: begin
                host_rdata <= {save_q[7:0], save_q[15:8], read_low[7:0], read_low[15:8]};
                host_done <= 1; state <= IDLE;
            end
            default: state <= IDLE;
        endcase
        if (reset) begin
            state <= IDLE; cooldown <= 0; host_done <= 0;
            setup_complete <= 0; host_cmd_done <= 0; host_cmd_error <= 0;
            for (integer i=0; i<4; i=i+1) cmd[i] <= 0;
        end
    end

    wire vid_ce, hb, vb;
    // Buttons and sticks change at human speed; one register keeps the platform's stick
    // thresholds out of the console's joystick read path.
    reg [31:0] joy0_r = 0, joy1_r = 0;
    always @(posedge clk_sys) begin joy0_r <= joystick_0; joy1_r <= joystick_1; end
    reg hb_old = 1, vb_old = 1;
    reg [8:0] pixels = 0;
    reg [9:0] lines = 0;
    reg line_active = 0;
    reg [3:0] pixel_gap = 0;
    // Native CE is clamped to /1 or /2 in jaguar.v, even when Tom repeats
    // pixels at a slower programmed rate. The NTSC active window spans about
    // 5144 system clocks: sample every sixteen to retain the full 320-pixel
    // picture (quarter /1, halve /2), rather than cropping its right half.
    // Restart at each line, so the first pixel is always retained.
    wire take_pixel = vid_ce && !hb && !vb && pixel_gap == 0;
    // The platform writes its frame memory straight from these; one register stage keeps the
    // console's pixel logic and this window logic out of that path (all six move together).
    wire [7:0] core_r, core_g, core_b;
    always @(posedge clk_sys) begin
        video_r <= core_r; video_g <= core_g; video_b <= core_b;
        video_de <= take_pixel && pixels < 320 && lines < 240;
        video_hblank <= hb; video_vblank <= vb;
    end
    always @(posedge clk_sys) begin
        hb_old <= hb; vb_old <= vb;
        if (pixel_gap != 0) pixel_gap <= pixel_gap - 1'b1;
        if (take_pixel) begin
            pixel_gap <= 15;
            if (pixels < 320) pixels <= pixels + 1'b1;
            line_active <= 1;
        end
        if (hb) begin pixels <= 0; pixel_gap <= 0; end
        if (hb && !hb_old) begin
            if (line_active && lines < 1023) lines <= lines + 1'b1;
            line_active <= 0;
        end
        if (vb && !vb_old) begin
            video_mode <= lines <= 210 ? 3'd0 : lines <= 232 ? 3'd1 : 3'd2;
            lines <= 0;
        end
        if (reset) begin
            pixels <= 0; lines <= 0; line_active <= 0; pixel_gap <= 0;
            hb_old <= 1; vb_old <= 1; video_mode <= 2;
        end
    end

    jaguar_top console (
        .clk_sys(clk_sys), .clk_ram(clk_sys), .pll_locked(pll_locked),
`ifdef GAMEBUB_SDRAM_CLK
        .clk_sdram(clk_sdram),
`endif
        .reset(console_reset), .sr_ext(sr_ext), .download_active(downloading),
        .cart_wr(load_fire && address[31:28] == 1), .cart_addr(byte_address), .cart_data(halfword),
        .bios_wr(load_fire && address[31:28] == 2), .bios_addr(byte_address), .bios_data(halfword),
        .save_wr(save_wr), .save_waddr(byte_address[10:1]), .save_wdata(save_data),
        .save_raddr(byte_address[10:1]), .save_rdata(save_q),
        .joystick_0(joy0_r), .joystick_1(joy1_r),
`ifdef GAMEBUB_BLIT_SWITCH
        .gb_blit_old(1'b0),
`endif
`ifdef GAMEBUB_CACHE_SWITCH
        .gb_cache_off(1'b0),
`endif
`ifdef GAMEBUB_FILL_TAG
        .gb_fill_mode(2'd0),
`endif
`ifdef GAMEBUB_HIT_ONTIME
        .gb_late_hit(1'b0),
`endif
`ifdef GAMEBUB_REQ_LATCH
        .gb_req_raw(1'b0),
`endif
`ifdef GAMEBUB_RD_HANDSHAKE
        .gb_rd_hs(2'd2),
`endif
`ifdef GAMEBUB_BLIT_NOHIT
        .gb_blit_hits(1'b0),
`endif
        .cache_a_sel(3'd0), .cache_b_sel(3'd1), .cache_c_sel(3'd4), .cache_d_sel(3'd5),
        .sram_cache_en(1'b0), .sram_bist_en(1'b0), .sram_dq(),
        .dram_dq_in(sdram_dq_in), .dram_dq_out(sdram_dq_out), .dram_dq_oe(sdram_dq_oe),
        .dram_a(sdram_a), .dram_ba(sdram_ba), .dram_dqm(sdram_dqm),
        .dram_clk(sdram_clk), .dram_cke(sdram_cke), .dram_ras_n(sdram_ras_n),
        .dram_cas_n(sdram_cas_n), .dram_we_n(sdram_we_n),
        .vga_r(core_r), .vga_g(core_g), .vga_b(core_b),
        .hblank(hb), .vblank(vb), .vid_ce(vid_ce),
        .aud_l(audio_l), .aud_r(audio_r)
    );
endmodule
