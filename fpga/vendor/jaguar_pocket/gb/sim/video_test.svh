// Exercise the real shell with synthetic console CE/blanking, independent of
// its CPU boot time. The native regression never enables these forces.
task automatic video_test;
    int count, stride, expected;
    force dut.hb = 1'b1;
    force dut.vb = 1'b1;
    force dut.vid_ce = 1'b0;
    repeat (8) @(negedge clk);
    reset = 0; pll_locked = 1;
    for (int period = 4; period <= 8; period += 4) begin
        stride = 16 / period;
        count = 0;
        force dut.vb = 1'b0; force dut.hb = 1'b0;
        for (int t = 0; t < 5144; t++) begin
            if (t % period == 0) force dut.vid_ce = 1'b1;
            else force dut.vid_ce = 1'b0;
            @(posedge clk);
            // The shell's video outputs are registered: video_de answers the previous clock.
            expected = t > 0 && ((t - 1) % 16 == 0) && count < 320;
            if (video_de !== 1'(expected))
                $fatal(1, "Video period=%0d clock=%0d de=%b expected=%b", period, t, video_de, 1'(expected));
            if (video_de) begin
                if ((t - 1) / period != count * stride)
                    $fatal(1, "Video sampling shifted at pixel %0d", count);
                count++;
            end
            @(negedge clk);
        end
        if (count != 320) $fatal(1, "Video width=%0d", count);
        force dut.hb = 1'b1; force dut.vid_ce = 1'b0;
        repeat (8) @(negedge clk);
        $display("VIDEO PASS native_period=%0d, 320 pixels span the full active line", period);
    end
    release dut.hb; release dut.vb; release dut.vid_ce;
endtask
