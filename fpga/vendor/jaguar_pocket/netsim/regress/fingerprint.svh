// Port-only monitor. Sample after the DUT settles, independently of legacy tracing.
localparam logic [63:0] FP_OFFSET = 64'hcbf29ce484222325;
logic [63:0] fp_video = FP_OFFSET, fp_audio = FP_OFFSET;
longint unsigned fp_tick = 0, fp_ce = 0, fp_sync_at = 0, fp_audio_at = 0;
longint unsigned fp_frame = 0, fp_active = 0, fp_lit = 0, fp_samples = 0;
logic [4:0] fp_prev_sync = 0;
logic [31:0] fp_prev_audio = 0;
bit fp_started = 0;
int fp_fd;
string fp_path;
function automatic logic [63:0] fp_byte(input logic [63:0] h, input byte unsigned b);
    return (h ^ {56'd0, b}) * 64'h100000001b3;
endfunction
function automatic logic [63:0] fp_u64(input logic [63:0] h, input logic [63:0] v);
    logic [63:0] result;
    result = h;
    for (int i = 0; i < 8; i++) result = fp_byte(result, v[i*8 +: 8]);
    return result;
endfunction
initial begin
    if (!$value$plusargs("fp=%s", fp_path)) $fatal(1, "Missing +fp=<path>");
    fp_fd = $fopen(fp_path, "w");
    if (!fp_fd) $fatal(1, "Cannot open fingerprint %s", fp_path);
    forever begin
        @(posedge clk); #0.002;
        fp_tick++;
        // The rising boundary belongs to the new interval. The first row covers startup.
        if (vblank && !fp_prev_sync[3]) begin
            $fdisplay(fp_fd, "%0d,%0d,%016x,%0d,%0d,%016x,%0d",
                fp_frame, fp_tick, fp_video, fp_active, fp_lit, fp_audio, fp_samples);
            $fflush(fp_fd);
            fp_frame++;
            fp_video = FP_OFFSET; fp_audio = FP_OFFSET;
            fp_active = 0; fp_lit = 0; fp_samples = 0;
            fp_ce = 0; fp_sync_at = 0; fp_audio_at = fp_tick;
            fp_started = 0;
        end
        if (vid_ce) fp_ce++;
        if (!fp_started || {hblank,vblank,vga_hs,vga_vs,interlaced} != fp_prev_sync) begin
            fp_video = fp_byte(fp_video, 8'h53);
            fp_video = fp_u64(fp_video, fp_ce - fp_sync_at);
            fp_video = fp_byte(fp_video, {3'b0,hblank,vblank,vga_hs,vga_vs,interlaced});
            fp_sync_at = fp_ce;
        end
        if (vid_ce && !hblank && !vblank) begin
            fp_video = fp_byte(fp_video, 8'h50);
            fp_video = fp_byte(fp_video, vga_r);
            fp_video = fp_byte(fp_video, vga_g);
            fp_video = fp_byte(fp_video, vga_b);
            fp_active++;
            if ({vga_r,vga_g,vga_b} != 0) fp_lit++;
        end
        // Seed each frame with current audio and timing; no dependency on the prior frame hash.
        if (!fp_started || {aud_l,aud_r} != fp_prev_audio) begin
            fp_audio = fp_u64(fp_audio, fp_tick - fp_audio_at);
            fp_audio = fp_byte(fp_audio, aud_l[7:0]);
            fp_audio = fp_byte(fp_audio, aud_l[15:8]);
            fp_audio = fp_byte(fp_audio, aud_r[7:0]);
            fp_audio = fp_byte(fp_audio, aud_r[15:8]);
            fp_samples++;
            fp_audio_at = fp_tick;
        end
        fp_prev_sync = {hblank,vblank,vga_hs,vga_vs,interlaced};
        fp_prev_audio = {aud_l,aud_r};
        fp_started = 1;
    end
end
final begin
    if (fp_fd) $fclose(fp_fd);
end
