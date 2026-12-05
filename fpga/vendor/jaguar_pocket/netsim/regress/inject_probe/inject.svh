// Corrupt the final RGB pipeline register during one active, lit pixel.
initial begin
    forever begin
        @(posedge clk); #0.001;
        if (!reset && vid_ce && !hblank && !vblank && {vga_r,vga_g,vga_b} != 0) break;
    end
    force dut.jaguar_top.jaguar_inst.tom_inst.pix_inst.pd6 = 24'h123456;
    @(posedge clk); #0.001;
    release dut.jaguar_top.jaguar_inst.tom_inst.pix_inst.pd6;
end
