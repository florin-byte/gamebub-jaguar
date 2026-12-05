// Lint only. NEVER include this file in a Vivado synthesis source set.
(* black_box *) module ODDR #(
    parameter DDR_CLK_EDGE="OPPOSITE_EDGE", INIT=1'b0, SRTYPE="SYNC"
) (output wire Q, input wire C, CE, D1, D2, R, S);
endmodule
