// GB-271: synthesizable subset of altsyncram used by jaguar_top.
// See NOTES.md for supported configurations and collision semantics.
module altsyncram #(
    parameter                operation_mode              = "SINGLE_PORT",
    parameter integer        width_a                     = 16,
    parameter integer        widthad_a                   = 8,
    parameter integer        numwords_a                  = 256,
    parameter integer        width_b                     = 1,
    parameter integer        widthad_b                   = 1,
    parameter integer        numwords_b                  = 1,
    parameter integer        width_byteena_a             = 1,
    parameter integer        width_byteena_b             = 1,
    parameter                intended_device_family      = "Cyclone V",
    parameter                lpm_type                    = "altsyncram",
    parameter                lpm_hint                    = "",
    parameter                init_file                   = "",
    parameter                outdata_reg_a               = "CLOCK0",
    parameter                outdata_reg_b               = "CLOCK0",
    parameter                outdata_aclr_a              = "NONE",
    parameter                outdata_aclr_b              = "NONE",
    parameter                address_reg_b               = "CLOCK0",
    parameter                indata_reg_b                = "CLOCK0",
    parameter                wrcontrol_wraddress_reg_b   = "CLOCK0",
    parameter                clock_enable_input_a        = "BYPASS",
    parameter                clock_enable_input_b        = "BYPASS",
    parameter                clock_enable_output_a       = "BYPASS",
    parameter                clock_enable_output_b       = "BYPASS",
    parameter                power_up_uninitialized      = "FALSE",
    parameter                read_during_write_mode_port_a = "NEW_DATA_NO_NBE_READ",
    parameter                read_during_write_mode_port_b = "NEW_DATA_NO_NBE_READ",
    parameter                read_during_write_mode_mixed_ports = "DONT_CARE",
    parameter                ram_block_type              = "AUTO",
    parameter                byte_size                   = 8,
    parameter                maximum_depth               = 0,
    parameter                width_eccstatus             = 3
) (
    input  wire                        clock0,
    input  wire                        clock1,
    input  wire                        clocken0,
    input  wire                        clocken1,
    input  wire                        clocken2,
    input  wire                        clocken3,
    input  wire                        aclr0,
    input  wire                        aclr1,
    input  wire [widthad_a-1:0]        address_a,
    input  wire [width_a-1:0]          data_a,
    input  wire                        wren_a,
    input  wire                        rden_a,
    input  wire                        addressstall_a,
    input  wire [width_byteena_a-1:0]  byteena_a,
    output wire [width_a-1:0]          q_a,
    input  wire [widthad_b-1:0]        address_b,
    input  wire [width_b-1:0]          data_b,
    input  wire                        wren_b,
    input  wire                        rden_b,
    input  wire                        addressstall_b,
    input  wire [width_byteena_b-1:0]  byteena_b,
    output wire [width_b-1:0]          q_b,
    output wire [width_eccstatus-1:0]  eccstatus
);
    // All live instances have equal port widths and whole-word enables.
    // READ_FIRST storage preserves mixed-port OLD_DATA. Same-port new data
    // is forwarded outside the RAM, leaving one write statement per port.
    (* ram_style = "block" *) reg [width_a-1:0] mem [0:numwords_a-1];
    reg [width_a-1:0] read_a = '0, write_a = '0;
    reg [width_b-1:0] read_b = '0, write_b = '0;
    reg bypass_a = 0, bypass_b = 0;
    wire en_a = clock_enable_input_a == "BYPASS" || clocken0;
    wire en_b = clock_enable_input_b == "BYPASS" ||
                (address_reg_b == "CLOCK1" ? clocken1 : clocken0);
    wire clk_b = address_reg_b == "CLOCK1" ? clock1 : clock0;
    wire [width_a-1:0] result_a = bypass_a ? write_a : read_a;
    wire [width_b-1:0] result_b = bypass_b ? write_b : read_b;
    integer i;
    initial begin
        if (power_up_uninitialized == "FALSE")
            for (i = 0; i < numwords_a; i = i + 1) mem[i] = '0;
        if (init_file != "" && init_file != " ") $readmemh(init_file, mem);
    end
    always @(posedge clock0) begin
        if (en_a) begin
            if (wren_a && byteena_a[0]) mem[address_a] <= data_a;
            if (rden_a) read_a <= mem[address_a];
            bypass_a <= wren_a && byteena_a[0] &&
                        read_during_write_mode_port_a != "OLD_DATA";
            write_a <= data_a;
        end
    end
    generate if (operation_mode == "BIDIR_DUAL_PORT") begin : port_b
        always @(posedge clk_b) begin
            if (en_b) begin
                if (wren_b && byteena_b[0]) mem[address_b] <= data_b;
                if (rden_b) read_b <= mem[address_b];
                bypass_b <= wren_b && byteena_b[0] &&
                            read_during_write_mode_port_b != "OLD_DATA";
                write_b <= data_b;
            end
        end
    end endgenerate
    generate if (outdata_reg_a == "UNREGISTERED") begin : out_a_direct
        assign q_a = result_a;
    end else begin : out_a_registered
        reg [width_a-1:0] out_a = '0;
        always @(posedge clock0)
            if (clock_enable_output_a == "BYPASS" || clocken0) out_a <= result_a;
        assign q_a = out_a;
    end endgenerate
    generate if (outdata_reg_b == "UNREGISTERED") begin : out_b_direct
        assign q_b = result_b;
    end else begin : out_b_registered
        reg [width_b-1:0] out_b = '0;
        always @(posedge clk_b)
            if (clock_enable_output_b == "BYPASS" ||
                (outdata_reg_b == "CLOCK1" ? clocken1 : clocken0)) out_b <= result_b;
        assign q_b = out_b;
    end endgenerate
    assign eccstatus = '0;
endmodule
