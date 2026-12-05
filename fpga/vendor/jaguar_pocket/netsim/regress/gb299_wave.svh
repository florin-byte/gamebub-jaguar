// GB-299 (simulation only, +define+GB_WAVE, Verilator --trace, +wave=<file> +wave0=<clock> +wave1=<clock>): the
// complete waveform of the whole bench between two clocks (the clock count of gb299_rec.svh: posedges of clk
// from time 0). The dump is opened at the first clock and the simulation ends at the second.
    integer wv_clk = 0, wv0 = 0, wv1 = 0;
    string  wv_path;
    reg     wv_on = 0;
    initial if ($value$plusargs("wave=%s", wv_path)) begin
        if (!$value$plusargs("wave0=%d", wv0) || !$value$plusargs("wave1=%d", wv1)) $fatal(1, "wave0/wave1 missing");
        wv_on = 1;
    end
    always @(posedge clk) begin
        wv_clk <= wv_clk + 1;
        if (wv_on && wv_clk == wv0) begin $dumpfile(wv_path); $dumpvars(0, tb_net); $display("WAVE open at clock %0d time %0t", wv_clk, $time); end
        if (wv_on && wv_clk == wv1) begin $dumpflush; $display("WAVE done at clock %0d time %0t", wv_clk, $time); $finish; end
    end
