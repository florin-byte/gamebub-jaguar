// GB-271: SDRAM clock output using the 7-series ODDR primitive.
module altddio_out #(
    parameter extend_oe_disable  = "OFF",
    parameter intended_device_family = "Cyclone V",
    parameter invert_output      = "OFF",
    parameter lpm_hint           = "UNUSED",
    parameter lpm_type           = "altddio_out",
    parameter oe_reg             = "UNREGISTERED",
    parameter power_up_high      = "OFF",
    parameter width              = 1
) (
    input  wire [width-1:0] datain_h,
    input  wire [width-1:0] datain_l,
    input  wire             outclock,
    input  wire             outclocken,
    input  wire             aclr,
    input  wire             aset,
    input  wire             sclr,
    input  wire             sset,
    input  wire             oe,
    output wire [width-1:0] dataout
);
    genvar bit_index;
    generate for (bit_index=0; bit_index<width; bit_index=bit_index+1) begin : bits_out
        wire q;
        ODDR #(.DDR_CLK_EDGE("SAME_EDGE"),
               .INIT(power_up_high == "ON"), .SRTYPE("ASYNC")) ddr (
            .Q(q), .C(outclock), .CE(outclocken),
            .D1(datain_h[bit_index]), .D2(datain_l[bit_index]),
            .R(aclr), .S(aset));
        assign dataout[bit_index] = oe ? (invert_output == "ON" ? ~q : q) : 1'bz;
    end endgenerate
endmodule
