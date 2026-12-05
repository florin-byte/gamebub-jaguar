// GB-271: SystemVerilog replacements for mem/bram.vhd.

module spram #(parameter addr_width=8, data_width=8,
    parameter mem_init_file=" ", mem_name="MEM") (
    input wire clock,
    input wire [addr_width-1:0] address,
    input wire [data_width-1:0] data,
    input wire enable,
    input wire wren,
    output wire [data_width-1:0] q,
    input wire cs);
    spram_sz #(addr_width, data_width, 2**addr_width, mem_init_file, mem_name)
        ram (clock, address, data, enable, wren, q, cs);
endmodule

module spram_sz #(parameter addr_width=8, data_width=8, numwords=256,
    parameter mem_init_file=" ", mem_name="MEM") (
    input wire clock,
    input wire [addr_width-1:0] address,
    input wire [data_width-1:0] data,
    input wire enable,
    input wire wren,
    output wire [data_width-1:0] q,
    input wire cs);
    (* ram_style = "block" *) reg [data_width-1:0] mem [0:numwords-1];
    reg [data_width-1:0] result = '0;
    integer i;
    initial begin
        for (i=0; i<numwords; i=i+1) mem[i] = '0;
        if (mem_init_file != " " && mem_init_file != "") $readmemh(mem_init_file, mem);
    end
    // The original spram_sz ignores enable (clock input enable is BYPASS).
    always @(posedge clock) begin
        if (wren && cs) begin
            mem[address] <= data;
            result <= data;
        end else result <= mem[address];
    end
    assign q = cs ? result : {data_width{1'b1}};
endmodule

module dpram #(
    parameter addr_width=8, data_width=8,
    parameter mem_init_file=" ") (
    input wire clock,
    input wire [addr_width-1:0] address_a,
    input wire [data_width-1:0] data_a,
    input wire enable_a,
    input wire wren_a,
    output wire [data_width-1:0] q_a,
    input wire cs_a,
    input wire [addr_width-1:0] address_b,
    input wire [data_width-1:0] data_b,
    input wire enable_b,
    input wire wren_b,
    output wire [data_width-1:0] q_b,
    input wire cs_b);
    xilinx_tdp #(addr_width, data_width, 2**addr_width, addr_width, data_width, 2**addr_width, mem_init_file)
        ram (clock, address_a, data_a, enable_a, wren_a, q_a, cs_a,
             clock, address_b, data_b, enable_b, wren_b, q_b, cs_b);
endmodule

module dpram_dif #(
    parameter addr_width_a=8, data_width_a=8, addr_width_b=8, data_width_b=8,
    parameter mem_init_file=" ") (
    input wire clock,
    input wire [addr_width_a-1:0] address_a,
    input wire [data_width_a-1:0] data_a,
    input wire enable_a,
    input wire wren_a,
    output wire [data_width_a-1:0] q_a,
    input wire cs_a,
    input wire [addr_width_b-1:0] address_b,
    input wire [data_width_b-1:0] data_b,
    input wire enable_b,
    input wire wren_b,
    output wire [data_width_b-1:0] q_b,
    input wire cs_b);
    xilinx_tdp #(addr_width_a, data_width_a, 2**addr_width_a, addr_width_b, data_width_b, 2**addr_width_b, mem_init_file)
        ram (clock, address_a, data_a, enable_a, wren_a, q_a, cs_a,
             clock, address_b, data_b, enable_b, wren_b, q_b, cs_b);
endmodule

module dpram_n #(
    parameter addr_width=8, data_width=8,
    parameter size=0,
    parameter mem_init_file=" ") (
    input wire clock_a,
    input wire [addr_width-1:0] address_a,
    input wire [data_width-1:0] data_a,
    input wire enable_a,
    input wire wren_a,
    output wire [data_width-1:0] q_a,
    input wire cs_a,
    input wire clock_b,
    input wire [addr_width-1:0] address_b,
    input wire [data_width-1:0] data_b,
    input wire enable_b,
    input wire wren_b,
    output wire [data_width-1:0] q_b,
    input wire cs_b);
    xilinx_tdp #(addr_width, data_width, size, addr_width, data_width, size, mem_init_file)
        ram (clock_a, address_a, data_a, enable_a, wren_a, q_a, cs_a,
             clock_b, address_b, data_b, enable_b, wren_b, q_b, cs_b);
endmodule

module dpram_difclk #(
    parameter addr_width_a=8, data_width_a=8, addr_width_b=8, data_width_b=8,
    parameter mem_init_file=" ") (
    input wire clock0,
    input wire clock1,
    input wire [addr_width_a-1:0] address_a,
    input wire [data_width_a-1:0] data_a,
    input wire enable_a,
    input wire wren_a,
    output wire [data_width_a-1:0] q_a,
    input wire cs_a,
    input wire [addr_width_b-1:0] address_b,
    input wire [data_width_b-1:0] data_b,
    input wire enable_b,
    input wire wren_b,
    output wire [data_width_b-1:0] q_b,
    input wire cs_b);
    xilinx_tdp #(addr_width_a, data_width_a, 2**addr_width_a, addr_width_b, data_width_b, 2**addr_width_b, mem_init_file)
        ram (clock0, address_a, data_a, enable_a, wren_a, q_a, cs_a,
             clock1, address_b, data_b, enable_b, wren_b, q_b, cs_b);
endmodule

// Narrow-lane array follows the Vivado asymmetric true-dual-port template.
// Each port has one clocked process and one write per lane.
module xilinx_tdp #(
    parameter AW_A=8, DW_A=8, N_A=256, AW_B=8, DW_B=8, N_B=256,
    parameter INIT_FILE=" "
) (
    input wire clk_a, input wire [AW_A-1:0] addr_a,
    input wire [DW_A-1:0] data_a, input wire en_a, wr_a,
    output wire [DW_A-1:0] q_a, input wire cs_a,
    input wire clk_b, input wire [AW_B-1:0] addr_b,
    input wire [DW_B-1:0] data_b, input wire en_b, wr_b,
    output wire [DW_B-1:0] q_b, input wire cs_b
);
    localparam MIN_W = DW_A < DW_B ? DW_A : DW_B;
    localparam RA = DW_A / MIN_W, RB = DW_B / MIN_W;
    (* ram_style = "block" *) reg [MIN_W-1:0] mem [0:N_A*RA-1];
    reg [DW_A-1:0] read_a = '0;
    reg [DW_B-1:0] read_b = '0;
    integer i, a, b;
    initial begin
        for (i=0; i<N_A*RA; i=i+1) mem[i] = '0;
        if (INIT_FILE != " " && INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end
    always @(posedge clk_a) if (en_a) begin
        for (a=0; a<RA; a=a+1) begin
            if (wr_a && cs_a) begin
                mem[addr_a*RA+a] <= data_a[a*MIN_W +: MIN_W];
                read_a[a*MIN_W +: MIN_W] <= data_a[a*MIN_W +: MIN_W];
            end else read_a[a*MIN_W +: MIN_W] <= mem[addr_a*RA+a];
        end
    end
    always @(posedge clk_b) if (en_b) begin
        for (b=0; b<RB; b=b+1) begin
            if (wr_b && cs_b) begin
                mem[addr_b*RB+b] <= data_b[b*MIN_W +: MIN_W];
                read_b[b*MIN_W +: MIN_W] <= data_b[b*MIN_W +: MIN_W];
            end else read_b[b*MIN_W +: MIN_W] <= mem[addr_b*RB+b];
        end
    end
    assign q_a = cs_a ? read_a : {DW_A{1'b1}};
    assign q_b = cs_b ? read_b : {DW_B{1'b1}};
endmodule
