// GB-271: explicit memory control ports; original remains unchanged.
//
// sdram
// Copyright (c) 2015-2019 Sorgelig
//
// Some parts of SDRAM code used from project:
// http://hamsterworks.co.nz/mediawiki/index.php/Simple_SDRAM_Controller
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.


// This module is highly specialized to match Jaguar.
// Ch1 is geared for DRAM and requires using ras/cas addresses and refresh commands. Uses BA 0x0X only.
// Ch2 is geared for ROM and uses BA 0x1X only. Assumes refresh provided by Ch1 or self_refresh on.

//SDRAM
//-BA 0 and 1 used for DRAM
//-Original DRAM uses columns A0-A7 and rows A0-A9 x16 = 256 addresses per active and there are 4 chips
//-SDRAM uses columns SA3-SA10 which map to A0-A7. SA0 is used to switch between 2 chips. BA0 is used to swap the other chips in single RAM. Dual RAM uses the other SDRAM chip.

//-BA 2 and 3 used for ROM and BIOSes
//-Jag M BIOS (K not supported) is located at Bank 3, max row = 7F-7F, unless 32MB RAM and no cd and cart is >15.875MB
//-NVROM BIOS is located at Bank 3, max row = 7E-7E
//-CDROM BIOS is located at Bank 3, max row = 7C-7D
//-Cart ROM (up to 16MB) is located at Banks 2 and 3, rows = 00-7F,possibly overlapping 78-7F
//-For 64MB SDRAM, no overlapping as BIOSes are moved higher rows 80 (FC-FF)
////-NVRAM is located at Bank 3, max row = 7B-7B

module sdram
(
	input             init,        // reset to initialize RAM
	input             clk,         // clock ~100MHz
`ifdef GAMEBUB_SDRAM_CLK
	input             clk_sdram,   // same frequency as clk, phase set outside: forwarded to SDRAM_CLK
`endif

`ifdef GAMEBUB_SPLIT_DQ
    input wire [15:0] SDRAM_DQ_IN,
    output wire [15:0] SDRAM_DQ_OUT,
    output wire SDRAM_DQ_OE,
`elsif SDRAM_DQ_REG_PORT
    inout reg [15:0] SDRAM_DQ,
`else
	inout wire [15:0] SDRAM_DQ,    // 16 bit bidirectional data bus
`endif
	output reg [12:0] SDRAM_A,     // 13 bit multiplexed address bus
	output            SDRAM_DQML,  // two byte masks
	output            SDRAM_DQMH,  //
	output reg  [1:0] SDRAM_BA,    // two banks
	output            SDRAM_nCS,   // a single chip select
	output            SDRAM_nWE,   // write enable
	output            SDRAM_nRAS,  // row address select
	output            SDRAM_nCAS,  // columns address select
	output            SDRAM_CKE,   // clock enable
	output            SDRAM_CLK,   // clock for chip

//	input      [26:1] ch1_addr,    // 24 bit address for 8bit mode. addr[0] = 0 for 16bit mode for correct operations.
	input      [10:3] ch1_addr,    // 24 bit address for 8bit mode. addr[0] = 0 for 16bit mode for correct operations.
	input      [12:0] ch1_caddr,   // direct control.
	output reg [63:0] ch1_dout,    // data output to cpu
	input      [63:0] ch1_din,     // data input from cpu
	input             ch1_reqr,    // request
	input             ch1_reqw,    // request
	input             ch1_ref,     // refquest
	input             ch1_act,     // actquest
	input             ch1_pch,     // pchquest
	input             ch1_rnw,     // 1 - read, 0 - write
	input      [7:0]  ch1_be,      // Byte enable (bits) for burst writes. TODO
	output reg        ch1_ready,
	output reg        ch1_ontime = 1'b0, // last read was issued in its request cycle (Pocket port)
	output reg        ch1_rd_done = 1'b0,// pulse: a 64-bit ch1 read's word is complete in ch1_dout (Pocket port)
`ifdef GAMEBUB_FILL_TAG
	input      [3:0]  ch1_tag,     // identity of a read request, valid with ch1_reqr
	output reg [3:0]  ch1_rd_tag = 4'd0, // identity of the read whose word ch1_rd_done announces
`endif
	input             ch1_64,
`ifdef GAMEBUB_RD_HANDSHAKE
	output reg        ch1_rd_start = 1'b0,    // pulse: the READ command of a 64-bit ch1 read was issued at this edge
	output reg [3:0]  ch1_start_tag = 4'd0,   // identity of that read
`endif
`ifdef GAMEBUB_REQ_LATCH
	input             ch1_raw,     // 1 = deferred requests take their inputs when executed (as upstream)
`endif

	input      [23:1] ch2_addr,    // 24 bit address for 8bit mode. addr[0] = 0 for 16bit mode for correct operations.
	input             ch2_addr_ext,// Use top of SDRAM if chip is 64MB (ignored if 32MB)
	output reg [31:0] ch2_dout,    // data output to cpu
	input      [15:0] ch2_din,     // data input from cpu
	input             ch2_req,     // request
	input             ch2_rnw,     // 1 - read, 0 - write
	input      [1:0]  ch2_be,      // Byte enable (bits) for writes.
	output reg        ch2_ready,
	output reg        ch2_rd_busy = 1'b0, // a ch2 READ is queued or in flight (Pocket port)
`ifdef POCKET_DRAMINIT
	input             ch2_dram,    // this ch2 request targets Jaguar DRAM, BA 0/1 (Pocket port)
	input             ch2_dram_en, // the init pass is running; low clears the request's DRAM tag (Pocket port)
`endif

	input      [23:0] ch3_addr,    // 24 bit address for 8bit mode. addr[0] = 0 for 16bit mode for correct operations.
	output reg [31:0] ch3_dout,    // data output to cpu
	input      [31:0] ch3_din,     // data input from cpu
	input             ch3_req,     // request
	input             ch3_rnw,     // 1 - read, 0 - write
	output reg        ch3_ready,

	output reg        ram64,

	input             self_refresh // 1 - self control, 0 - refresh on ch1_ref
);

// SIMULATION ONLY. Quartus takes the `else branch and sees the original
// tri-state assignments unchanged.
//
// The simulator turns an `inout reg` into an out/enable pair and treats each
// procedural assignment site as its own latched driver, OR-resolving them all.
// With nine assignment sites in this module, every SDRAM write came back OR'd
// with every earlier one (0x0000, then 0x0002, then a write of 0x0001 reached
// the bus as 0x0003). That corrupted all SDRAM traffic, so the real BIOS failed
// its RAM test and never reached video setup. Idling at 0 does not help: the
// accumulation is across assignment SITES. The fix is to drive the bus from
// exactly one place.
`ifndef SDRAM_DQ_REG_PORT
reg [15:0] dq_out_r = 16'h0;
reg        dq_oe_r  = 1'b0;
// Idle at 0, not Z: sim/sdram_model.sv also idles at 0, so with OR-resolution
// exactly one side contributes at a time.
`ifdef GAMEBUB_SPLIT_DQ
assign SDRAM_DQ_OUT = dq_out_r;
assign SDRAM_DQ_OE = dq_oe_r;
`elsif VERILATOR
assign SDRAM_DQ = dq_oe_r ? dq_out_r : 16'h0000;
`else
assign SDRAM_DQ = dq_oe_r ? dq_out_r : 16'bZ;
`endif
`define DQ_IDLE      dq_oe_r <= 1'b0
`define DQ_DRIVE(v)  begin dq_out_r <= (v); dq_oe_r <= 1'b1; end
`else
`define DQ_IDLE      SDRAM_DQ <= 16'bZ
`define DQ_DRIVE(v)  SDRAM_DQ <= (v)
`endif

assign SDRAM_nCS  = 0;
assign SDRAM_nRAS = command[2];
assign SDRAM_nCAS = command[1];
assign SDRAM_nWE  = command[0];
assign SDRAM_CKE  = 1;
assign {SDRAM_DQMH,SDRAM_DQML} = SDRAM_A[12:11];


// Burst length = 4
localparam BURST_LENGTH        = 2;
localparam BURST_CODE          = (BURST_LENGTH == 8) ? 3'b011 : (BURST_LENGTH == 4) ? 3'b010 : (BURST_LENGTH == 2) ? 3'b001 : 3'b000;  // 000=1, 001=2, 010=4, 011=8
localparam ACCESS_TYPE         = 1'b0;     // 0=sequential, 1=interleaved
localparam CAS_LATENCY         = 3'd2;     // 2 for < 100MHz, 3 for >100MHz
localparam OP_MODE             = 2'b00;    // only 00 (standard operation) allowed
localparam NO_WRITE_BURST      = 1'b1;     // 0=write burst enabled, 1=only single access write
localparam MODE                = {3'b000, NO_WRITE_BURST, OP_MODE, CAS_LATENCY, ACCESS_TYPE, BURST_CODE};

localparam sdram_startup_cycles= 14'd12100;// 100us, plus a little more, @ 100MHz
localparam cycles_per_refresh  = 14'd780;  // (64000*100)/8192-1 Calc'd as (64ms @ 100MHz)/8192 rows
//localparam cycles_per_refresh  = 14'd608;  // (64000*78)/8192-1 Calc'd as (64ms @ 78MHz)/8192 rows
localparam startup_refresh_max = 14'b11111111111111;

// SDRAM commands - ras, cas, we
wire [2:0] CMD_NOP             = 3'b111;
//wire [2:0] CMD_BURST_STOP      = 3'b110;
wire [2:0] CMD_ACTIVE          = 3'b011;
wire [2:0] CMD_READ            = 3'b101;
wire [2:0] CMD_WRITE           = 3'b100;
wire [2:0] CMD_PRECHARGE       = 3'b010;
wire [2:0] CMD_AUTO_REFRESH    = 3'b001;
wire [2:0] CMD_LOAD_MODE       = 3'b000;

reg [13:0] refresh_count = startup_refresh_max - sdram_startup_cycles;
`ifdef POCKET_DRAMINIT
// refresh_due == (refresh_count > cycles_per_refresh) on every clock: assigned next to each refresh_count
// assignment from the same expression, so STATE_IDLE reads a register rather than a 14-bit compare.
wire [13:0] rc_inc  = refresh_count + 1'b1;
wire [13:0] rc_rfsh = refresh_count - cycles_per_refresh + 1'd1;
reg        refresh_due;
`endif
reg  [2:0] command;

localparam STATE_STARTUP = 0;
localparam STATE_WAIT    = 1;
localparam STATE_RW1     = 2;
localparam STATE_RW2     = 3;
localparam STATE_IDLE    = 4;
localparam STATE_IDLE_1  = 5;
localparam STATE_IDLE_2  = 6;
localparam STATE_IDLE_3  = 7;
localparam STATE_IDLE_4  = 8;
localparam STATE_IDLE_5  = 9;
localparam STATE_IDLE_6  = 10;
localparam STATE_RFSH    = 11;
localparam STATE_RW3     = 12;
localparam STATE_RW4     = 13;
localparam STATE_ACT1    = 14;
localparam STATE_ACT2    = 15;
localparam STATE_PRE1    = 16;
localparam STATE_PRE2    = 17;

(*noprune*) reg [CAS_LATENCY+BURST_LENGTH+2:0] data_ready_delay1, data_ready_delay2;
reg [15:0] dq_reg;
//reg [31:0] ch1_dout_;
//assign ch1_dout[31:0] = {ch1_dout_[31:16],data_ready_delay1[0] ? dq_reg[15:0] : ch1_dout_[15:0]};

// Declared at module level: a block-local declaration with an initial value is read by some simulators
// (Verilator 5.032) as an assignment on every clock. Same hardware.
reg  [4:0] state = STATE_STARTUP;
// GAMEBUB_REQ_LATCH: a ch1 request that arrives while the controller is busy is only remembered as a
// pending bit; upstream then executes a write with the column, data, byte enables and rnw that are on
// the inputs in the cycle it gets to it (and an ACT with the row of that cycle and of two cycles
// later). The console holds them only while it is stalled; when it is not (a block cache hit), or when
// its request passes through the GB-286 registers, they have moved on. The request is kept as asked.
`ifdef GAMEBUB_REQ_LATCH
reg  [12:0] lw_caddr = 13'd0, la_caddr = 13'd0;
reg  [63:0] lw_din = 64'd0;
reg  [7:0]  lw_be = 8'd0;
reg         lw_rnw = 1'b1;
wire        lw_live  = ch1_raw | ch1_reqw;
wire [12:0] xw_caddr = lw_live ? ch1_caddr : lw_caddr;
wire [63:0] xw_din   = lw_live ? ch1_din   : lw_din;
wire [7:0]  xw_be    = lw_live ? ch1_be    : lw_be;
wire        xw_rnw   = lw_live ? ch1_rnw   : lw_rnw;
wire [12:0] xa_caddr  = (ch1_raw | ch1_act) ? ch1_caddr : la_caddr;
wire [12:0] xa2_caddr = ch1_raw ? ch1_caddr : la_caddr;
// diagnostics, read through the hierarchy
reg  [15:0] dg_wdef = 16'd0, dg_wdiff = 16'd0, dg_adiff = 16'd0, dg_wov = 16'd0, dg_rov = 16'd0;
`else
wire [12:0] xw_caddr = ch1_caddr;
wire [63:0] xw_din   = ch1_din;
wire [7:0]  xw_be    = ch1_be;
wire        xw_rnw   = ch1_rnw;
wire [12:0] xa_caddr  = ch1_caddr;
wire [12:0] xa2_caddr = ch1_caddr;
`endif
`ifdef GAMEBUB_FILL_TAG
// The tag travels with the read: taken when the READ command goes out, shifted with data_ready_delay1.
reg  [3:0] tag_pipe [0:CAS_LATENCY+BURST_LENGTH+2];
reg  [3:0] saved_tag = 4'd0;
integer    tp;
`endif

always @(posedge clk) begin

	reg        saved_wr;
	reg [12:0] cas_addr;
	reg [63:0] saved_data;
	reg  [7:0] saved_mask;
	reg [10:3] saved_addr;
    reg [10:3] active_col; // GB-298: READ2 belongs to READ1, not to the pending request

	reg [15:0] ch2_data;
	reg [23:1] ch2_add;
	reg        ch2_add_ext;
	reg        ch2_wr;
`ifdef POCKET_DRAMINIT
	reg        ch2_add_dram;
`endif

	reg [31:0] ch3_data;
	reg [22:1] ch3_add;
	reg        ch3_wr;
	reg [3:0]  ch_temp;

	reg       ch;
	reg       ch1_rqr, ch1_rqw, ch2_rq;
	reg       ch1_rf, ch1_ac, ch1_pc;
	reg       ch1_active;

	ch1_rqr <= ch1_rqr | ch1_reqr;
	ch1_rqw <= ch1_rqw | ch1_reqw;
	ch1_rf <= ch1_rf | ch1_ref;
	ch1_ac <= ch1_ac | ch1_act;
	ch1_pc <= (ch1_pc | ch1_pch) && ch1_active;

	refresh_count <= refresh_count+1'b1;
`ifdef POCKET_DRAMINIT
	refresh_due   <= rc_inc > cycles_per_refresh;
`endif

	data_ready_delay1 <= data_ready_delay1>>1;
`ifdef GAMEBUB_RD_HANDSHAKE
	ch1_rd_start <= 1'b0;
`endif
`ifdef GAMEBUB_FILL_TAG
	for (tp = 0; tp < CAS_LATENCY+BURST_LENGTH+2; tp = tp + 1) tag_pipe[tp] <= tag_pipe[tp+1];
`endif
	data_ready_delay2 <= data_ready_delay2>>1;

`ifdef GAMEBUB_SPLIT_DQ
    dq_reg <= SDRAM_DQ_IN;
`else
	dq_reg <= SDRAM_DQ;
`endif

	// MSB Byte is read/written FIRST now. ElectronAsh.
	if(data_ready_delay1[3]) ch1_dout[31:16] <= dq_reg;
	if(data_ready_delay1[2]) ch1_dout[15:00] <= dq_reg;
	if(data_ready_delay1[1]) ch1_dout[63:48] <= dq_reg;
	if(data_ready_delay1[0]) ch1_dout[47:32] <= dq_reg;
	if(data_ready_delay1[2] && ~ch1_64) ch1_ready <= 1;
	if(data_ready_delay1[0] && ch1_64) ch1_ready <= 1;
	ch1_rd_done <= data_ready_delay1[0] && ch1_64;   // high while ch1_dout holds the full word
`ifdef GAMEBUB_FILL_TAG
	ch1_rd_tag  <= tag_pipe[0];
`endif

	if(data_ready_delay2[1]) ch2_dout[31:16] <= dq_reg;
	if(data_ready_delay2[0]) ch2_dout[15:00] <= dq_reg;
	if(data_ready_delay2[0]) ch2_ready <= 1;
	if(data_ready_delay2[0]) ch2_rd_busy <= 0;

	`DQ_IDLE;
	if (ch2_req) begin
		ch2_rq      <= 1;
		ch2_data    <= ch2_din;
		ch2_add     <= ch2_addr;
		ch2_add_ext <= ch2_addr_ext;
		ch2_wr      <= !ch2_rnw;
`ifdef POCKET_DRAMINIT
		ch2_add_dram <= ch2_dram;
`endif
		ch2_ready   <= 0;
		ch2_rd_busy <= ch2_rnw;
		ch_temp     <= ch_tmp;
	end
`ifdef POCKET_DRAMINIT
	// The tag is read only when a ch2 request is taken in STATE_IDLE. Clearing it here means it is
	// already 0 before the console's first request, so that request's timing can't change it.
	if (!ch2_dram_en) ch2_add_dram <= 1'b0;
`endif
	if (ch1_reqr) begin
		saved_addr <= ch1_addr;
`ifdef GAMEBUB_FILL_TAG
		saved_tag  <= ch1_tag;
`endif
		ch1_ontime <= 0;            // set below only if the READ goes out this cycle
	end
`ifdef GAMEBUB_REQ_LATCH
	if (ch1_reqw) begin
		lw_caddr <= ch1_caddr; lw_din <= ch1_din; lw_be <= ch1_be; lw_rnw <= ch1_rnw;
		if (ch1_rqw && ~&dg_wov) dg_wov <= dg_wov + 16'd1;
	end
	if (ch1_act) la_caddr <= ch1_caddr;
	if (ch1_reqr && ch1_rqr && ~&dg_rov) dg_rov <= dg_rov + 16'd1;
`endif
	ch3_ready <= 0;


	command <= CMD_NOP;
	case (state)
		STATE_STARTUP: begin
			SDRAM_A    <= 0;
			SDRAM_BA   <= 0;

			// All the commands during the startup are NOPS, except these
			if (refresh_count == startup_refresh_max-63) begin
				// ensure all rows are closed
				command     <= CMD_PRECHARGE;
				SDRAM_A[10] <= 1;  // all banks
				SDRAM_BA    <= 2'b00;
			end
			if (refresh_count == startup_refresh_max-55) begin
				// these refreshes need to be at least tREF (66ns) apart
				command     <= CMD_AUTO_REFRESH;
			end
			if (refresh_count == startup_refresh_max-47) begin
				command     <= CMD_AUTO_REFRESH;
			end
			if (refresh_count == startup_refresh_max-39) begin
				// Now load the mode register
				command     <= CMD_LOAD_MODE;
				SDRAM_A     <= MODE;
			end
			if (refresh_count == startup_refresh_max-32) begin
				// Determine chip size is 64MB or 32MB
				{SDRAM_BA,SDRAM_A} <= {2'b00,13'h0}; // no auto precharge
				ch         <= 0;
				command    <= CMD_ACTIVE;
			end
			if (refresh_count == startup_refresh_max-30) begin
				// activate bank 0
				SDRAM_A <= {13'h0000}; // no auto precharge
				command  <= CMD_WRITE;
				`DQ_DRIVE(16'h0);
				SDRAM_A[12:11] <= 2'b00; //~be; always write
			end
			if (refresh_count == startup_refresh_max-28) begin
				// Write 2 to column 0
				SDRAM_A <= {13'h0000}; // no auto precharge
				command  <= CMD_WRITE;
				`DQ_DRIVE(16'h2);
				SDRAM_A[12:11] <= 2'b00; //~be; always write
			end
			if (refresh_count == startup_refresh_max-27) begin
				// Write 1 to column bit-9
				SDRAM_A <= {13'h0200}; // no auto precharge
				command  <= CMD_WRITE;
				`DQ_DRIVE(16'h1);
				SDRAM_A[12:11] <= 2'b00; //~be; always write
			end
			if (refresh_count == startup_refresh_max-26) begin
				// Read column 0
				SDRAM_A <= {13'h0000}; // no auto precharge
				command <= CMD_READ;
			end
			if (refresh_count == startup_refresh_max-24+CAS_LATENCY) begin
				// If column 9-bit write didn't overwrite column 0 then 64MB
				ram64 <= (dq_reg[0] == 1'b0);
			end
			if (refresh_count == startup_refresh_max-24+CAS_LATENCY+BURST_LENGTH) begin
				// Close bank
				{SDRAM_BA,SDRAM_A} <= {2'b00,2'b00,1'b0,10'h0}; // no auto precharge
				command    <= CMD_PRECHARGE;
			end

			if (!refresh_count) begin
				state   <= STATE_IDLE;
				refresh_count <= 0;
`ifdef POCKET_DRAMINIT
				refresh_due   <= 1'b0;
`endif
			end
		end

		STATE_IDLE_6: state <= STATE_IDLE_5;
		STATE_IDLE_5: state <= STATE_IDLE_4;
		STATE_IDLE_4: state <= STATE_IDLE_3;
		STATE_IDLE_3: state <= STATE_IDLE_2;
		STATE_IDLE_2: state <= STATE_IDLE_1;
		STATE_IDLE_1: state <= STATE_IDLE;

		STATE_RFSH: begin
			//------------------------------------------------------------------------
			//-- Start the refresh cycle.
			//-- This tasks tRFC (66ns), so 7 idle cycles are needed @ 120MHz
			//------------------------------------------------------------------------
			state    <= STATE_IDLE_6;
			command  <= CMD_AUTO_REFRESH;
			refresh_count <= refresh_count - cycles_per_refresh + 1'd1;
`ifdef POCKET_DRAMINIT
			refresh_due   <= rc_rfsh > cycles_per_refresh;
`endif
			ch2_ready   <= 0;
		end

		STATE_IDLE: begin
			ch1_ready   <= 1;
			ch2_ready   <= 1;
`ifdef POCKET_DRAMINIT
			if (refresh_due && (self_refresh))  begin
`else
			if ((refresh_count > cycles_per_refresh) && (self_refresh))  begin
`endif
				// Priority is to issue a refresh if one is outstanding
				state <= STATE_RFSH;
				ch2_ready   <= 0;
			end
			else if(ch1_rf | ch1_ref) begin	// Trying to save one clock cycle, by checking for ch1_req here.
														// Note: this will only work for accesses where we're in STATE_IDLE when ch1_req pulses High.
				state <= STATE_RFSH;
				ch1_active <= 0;
				ch1_rf <= 0;
				ch2_ready  <= 0;
			end
			else if(ch1_ac | ch1_act) begin	// Trying to save one clock cycle, by checking for ch1_req here.
														// Note: this will only work for accesses where we're in STATE_IDLE when ch1_req pulses High.
				{SDRAM_BA,SDRAM_A} <= {2'b00,xa_caddr[12:0]}; // no auto precharge
`ifdef GAMEBUB_REQ_LATCH
				if (!ch1_act && la_caddr != ch1_caddr && ~&dg_adiff) dg_adiff <= dg_adiff + 16'd1;
`endif
				ch         <= 0;
				command    <= CMD_ACTIVE;
				state      <= STATE_ACT1;
				ch1_ac     <= 0;
				ch1_active <= 1;
			end
			else if((ch1_pc | ch1_pch) && ch1_active) begin	// Trying to save one clock cycle, by checking for ch1_req here.
														// Note: this will only work for accesses where we're in STATE_IDLE when ch1_req pulses High.
				{SDRAM_BA,SDRAM_A} <= {2'b00,2'b00,1'b0,10'h0}; // no auto precharge
				ch         <= 0;
				command    <= CMD_PRECHARGE;
				state      <= STATE_PRE1;
				ch1_pc     <= 0;
				ch1_active <= 0;
			end
			else if((ch1_rqr | ch1_reqr)) begin	// Trying to save one clock cycle, by checking for ch1_req here.
														// Note: this will only work for accesses where we're in STATE_IDLE when ch1_req pulses High.
//				{SDRAM_BA,SDRAM_A} <= {2'b00,2'b00,1'b0,1'b0,ch1_caddr[7:0],1'b0}; // no auto precharge
				{SDRAM_BA,SDRAM_A} <= {2'b00,2'b00,1'b0,1'b0,ch1_reqr?ch1_addr[10:3]:saved_addr[10:3],1'b0}; // no auto precharge
				command <= CMD_READ;
				state   <= ch1_64 ? STATE_RW1 : STATE_IDLE_4;
				data_ready_delay1[CAS_LATENCY+BURST_LENGTH+2] <= 1;
`ifdef GAMEBUB_FILL_TAG
				tag_pipe[CAS_LATENCY+BURST_LENGTH+2] <= ch1_reqr ? ch1_tag : saved_tag;
`endif
`ifdef GAMEBUB_RD_HANDSHAKE
				ch1_rd_start  <= ch1_64;
				ch1_start_tag <= ch1_reqr ? ch1_tag : saved_tag;
`endif
				ch1_ontime <= ch1_reqr;     // taken at once: all 64 bits by go + 8
				active_col <= ch1_reqr ? ch1_addr[10:3] : saved_addr[10:3];
				saved_wr   <= 0;
				ch1_rqr <= 0;
				ch     <= 0;
			end
			else if((ch1_rqw | ch1_reqw)) begin	// Trying to save one clock cycle, by checking for ch1_req here.
														// Note: this will only work for accesses where we're in STATE_IDLE when ch1_req pulses High.
				{SDRAM_BA,SDRAM_A} <= {2'b00,2'b00,1'b0,1'b0,xw_caddr[7:0],1'b0}; // no auto precharge
				command  <= CMD_WRITE;
`ifdef GAMEBUB_REQ_LATCH
				if (!ch1_reqw) begin
					if (~&dg_wdef) dg_wdef <= dg_wdef + 16'd1;
					if ({lw_caddr[7:0], lw_din, lw_be, lw_rnw} != {ch1_caddr[7:0], ch1_din, ch1_be, ch1_rnw} && ~&dg_wdiff)
						dg_wdiff <= dg_wdiff + 16'd1;
				end
`endif
				`DQ_DRIVE(xw_din[31:16]);
				SDRAM_A[12:11] <= ~xw_be[3:2];
				state <= STATE_RW2;
				saved_data <= xw_din;
				saved_wr   <= ~xw_rnw;
				saved_mask[7:0] <= ~xw_be[7:0];
				ch1_rqw <= 0;
				ch     <= 0;
			end
			else if(ch2_rq) begin
//				{cas_addr[12:9],SDRAM_BA,SDRAM_A,cas_addr[8:0]} <= {2'b00, 1'b1, 1'b0, 1'b1, ch2_add[22:10], 1'b0, ch2_add[9:1]}; // auto precharge
`ifdef POCKET_DRAMINIT
				// BA[1] = 0 for Jaguar DRAM (BA 0/1), else 1 as upstream
				{cas_addr[12:9],SDRAM_BA,SDRAM_A,cas_addr[8:0]} <= {2'b00, 1'b1, ch2_add_ext, ~ch2_add_dram, ch_temp, ch2_add[19:10], ch2_add[9:1]}; // auto precharge
`else
				{cas_addr[12:9],SDRAM_BA,SDRAM_A,cas_addr[8:0]} <= {2'b00, 1'b1, ch2_add_ext, 1'b1, ch_temp, ch2_add[19:10], ch2_add[9:1]}; // auto precharge
`endif
				saved_data <= {ch2_data,ch2_data,ch2_data,ch2_data};
				saved_wr   <= ch2_wr;
				saved_mask[3:2] <= ~ch2_be[1:0]; // first write uses [3:2]
				ch         <= 1;
				ch2_rq     <= 0;
				command    <= CMD_ACTIVE;
				state      <= STATE_WAIT;
				ch2_ready  <= 0;
			end
		end

		STATE_WAIT: begin
			state <= STATE_RW1;	// Wait state (NOP) for CL=2.
										// CL=3 would need an extra wait state here, I think? ElectronAsh.
		end

		STATE_RW1: begin
			SDRAM_A <= cas_addr;
			if(saved_wr) begin
				command  <= CMD_WRITE;
				`DQ_DRIVE(saved_data[31:16]);
				SDRAM_A[12:11] <= saved_mask[3:2];//(ch == 0) ? saved_mask[3:2] : 2'b00; //~be; always write
				state <= (ch == 0) ? STATE_RW2 : STATE_IDLE_3;
			end else if (ch == 1) begin
				command <= CMD_READ;
				state   <= STATE_IDLE_3;
				data_ready_delay2[CAS_LATENCY+BURST_LENGTH] <= 1;
			end else begin
				state   <= STATE_RW2;
			end
		end

		STATE_RW2: begin
			if (saved_wr) begin
				state       <= ch1_64 ? STATE_RW3 : STATE_IDLE;
				command     <= CMD_WRITE;
				`DQ_DRIVE(saved_data[15:0]);
				SDRAM_A[12:11] <= saved_mask[1:0];
				SDRAM_A[0] <= 1'b1;
				ch1_ready   <= ch1_64 ? 1'b0 : 1'b1;
			end else begin
				{SDRAM_BA,SDRAM_A} <= {2'b01,2'b00,1'b0,1'b0,active_col[10:3],1'b0}; // no auto precharge
				command <= CMD_READ;
				state   <= STATE_IDLE_4;
			end;
		end

		STATE_RW3: begin
			state       <= STATE_RW4;
			command     <= CMD_WRITE;
			`DQ_DRIVE(saved_data[63:48]);
			SDRAM_A[12:11] <= saved_mask[7:6];
			SDRAM_BA <= {2'b01};
			SDRAM_A[0] <= 1'b0;
		end

		STATE_RW4: begin
			state       <= STATE_IDLE;
			command     <= CMD_WRITE;
			`DQ_DRIVE(saved_data[47:32]);
			SDRAM_A[12:11] <= saved_mask[5:4];
			SDRAM_A[0] <= 1'b1;
			ch1_ready   <= 1;
		end

		STATE_ACT1: begin
			state      <= STATE_ACT2;
		end

		STATE_ACT2: begin
			{SDRAM_BA,SDRAM_A} <= {2'b01,xa2_caddr[12:0]}; // no auto precharge
			command    <= CMD_ACTIVE;
			state      <= STATE_IDLE;
		end

		STATE_PRE1: begin
			state      <= STATE_PRE2;
		end

		STATE_PRE2: begin
			{SDRAM_BA,SDRAM_A} <= {2'b01,2'b00,1'b0,10'h0}; // no auto precharge
			command    <= CMD_PRECHARGE;
			state      <= STATE_IDLE;
		end
	endcase

	if(ch3_req && ch3_rnw) begin
		ch3_dout  <= ch3_din;
//		ch3_data  <= ch3_din;
		ch3_ready <= 0;
	end

	if (init) begin
		state <= STATE_STARTUP;
		refresh_count <= startup_refresh_max - sdram_startup_cycles;
`ifdef POCKET_DRAMINIT
		refresh_due   <= (startup_refresh_max - sdram_startup_cycles) > cycles_per_refresh;
`endif
		ch2_ready <= 0;
		ch2_rd_busy <= 0;
		ch1_ontime <= 0;
`ifdef POCKET_DRAMINIT
		// Nothing may be pending when startup ends: init's first ACT must find the banks idle.
		// These flags have no reset, and a pending ACT survives a PLL loss.
		ch1_rqr <= 0; ch1_rqw <= 0; ch2_rq <= 0;
		ch1_rf <= 0; ch1_ac <= 0; ch1_pc <= 0; ch1_active <= 0;
`endif
	end
end
wire [3:0] ch_tmp = ch2_addr[23:20]==4'h5 ? ch3_addr[23:20] : ch2_addr[23:20]==4'h4 ? ch3_addr[19:16] : ch2_addr[23:20]==4'h3 ? ch3_addr[15:12]
                  : ch2_addr[23:20]==4'h2 ? ch3_addr[11:8]  : ch2_addr[23:20]==4'h1 ? ch3_addr[7:4]   : ch2_addr[23:20]==4'h0 ? ch3_addr[3:0]
						: ch2_addr[23:20];

// GAMEBUB_SDRAM_CLK: the chip's clock comes from its own MMCM output instead of the inverted
// controller clock, so its phase can be chosen (and trimmed at run time) for the board. With the
// W9825G6KH-6 at CL2 (tAC 6 ns) and 106.25 MHz the fixed 180 degrees does not close on paper.
`ifdef GAMEBUB_SDRAM_CLK
ODDR #(.DDR_CLK_EDGE("OPPOSITE_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) sdramclk_ddr (
	.Q(SDRAM_CLK), .C(clk_sdram), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
`else
altddio_out
#(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
)
sdramclk_ddr
(
	.datain_h(1'b0),
	.datain_l(1'b1),
	.outclock(clk),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);
`endif

endmodule

module spram_byte_32x15
(
	input             clk,
	input      [14:0] addr,
	output     [31:0] dout,
	input      [31:0] din,
	input      [3:0]  wr,

	input      [14:0] addr_b,
	output     [31:0] dout_b,
	input      [31:0] din_b,
	input      [3:0]  wr_b,

	input             use_16_bit,
	input      [15:0] addr_16,
	output     [15:0] dout_16,
	input      [15:0] din_16,
	input      [1:0]  wr_16,

	input      [15:0] addr_b_16,
	output     [15:0] dout_b_16,
	input      [15:0] din_b_16,
	input      [1:0]  wr_b_16
);

// Register the LSB to align the output mux with dpram's registered q outputs
logic addr_16_lsb_r, addr_b_16_lsb_r;
always_ff @(posedge clk) begin
	addr_16_lsb_r   <= addr_16[0];
	addr_b_16_lsb_r <= addr_b_16[0];
end

// Even address (LSB=0) → upper half [31:16]; odd (LSB=1) → lower half [15:0]
assign dout_16   = addr_16_lsb_r   ? dout[15:0]   : dout[31:16];
assign dout_b_16 = addr_b_16_lsb_r ? dout_b[15:0] : dout_b[31:16];

dpram #(.addr_width(15), .data_width(8)) dram_bram_inst0
(
	.clock     ( clk ),

	.address_a ( use_16_bit ? addr_16[15:1] : addr ),
	.data_a    ( use_16_bit ? din_16[15:8]  : din[31:24] ),
	.wren_a    ( use_16_bit ? (~addr_16[0]  & wr_16[1])  : wr[3] ),
	.q_a       ( dout[31:24] ),

	.address_b ( use_16_bit ? addr_b_16[15:1] : addr_b ),
	.data_b    ( use_16_bit ? din_b_16[15:8]  : din_b[31:24] ),
	.wren_b    ( use_16_bit ? (~addr_b_16[0]  & wr_b_16[1])  : wr_b[3] ),
	.q_b       ( dout_b[31:24] ),
    .enable_a(1'b1),
    .enable_b(1'b1),
    .cs_a(1'b1),
    .cs_b(1'b1)
);
dpram #(.addr_width(15), .data_width(8)) dram_bram_inst1
(
	.clock     ( clk ),

	.address_a ( use_16_bit ? addr_16[15:1] : addr ),
	.data_a    ( use_16_bit ? din_16[7:0]   : din[23:16] ),
	.wren_a    ( use_16_bit ? (~addr_16[0]  & wr_16[0])  : wr[2] ),
	.q_a       ( dout[23:16] ),

	.address_b ( use_16_bit ? addr_b_16[15:1] : addr_b ),
	.data_b    ( use_16_bit ? din_b_16[7:0]   : din_b[23:16] ),
	.wren_b    ( use_16_bit ? (~addr_b_16[0]  & wr_b_16[0])  : wr_b[2] ),
	.q_b       ( dout_b[23:16] ),
    .enable_a(1'b1),
    .enable_b(1'b1),
    .cs_a(1'b1),
    .cs_b(1'b1)
);
dpram #(.addr_width(15), .data_width(8)) dram_bram_inst2
(
	.clock     ( clk ),

	.address_a ( use_16_bit ? addr_16[15:1] : addr ),
	.data_a    ( use_16_bit ? din_16[15:8]  : din[15:8] ),
	.wren_a    ( use_16_bit ? (addr_16[0]   & wr_16[1])  : wr[1] ),
	.q_a       ( dout[15:8] ),

	.address_b ( use_16_bit ? addr_b_16[15:1] : addr_b ),
	.data_b    ( use_16_bit ? din_b_16[15:8]  : din_b[15:8] ),
	.wren_b    ( use_16_bit ? (addr_b_16[0]   & wr_b_16[1])  : wr_b[1] ),
	.q_b       ( dout_b[15:8] ),
    .enable_a(1'b1),
    .enable_b(1'b1),
    .cs_a(1'b1),
    .cs_b(1'b1)
);
dpram #(.addr_width(15), .data_width(8)) dram_bram_inst3
(
	.clock     ( clk ),

	.address_a ( use_16_bit ? addr_16[15:1] : addr ),
	.data_a    ( use_16_bit ? din_16[7:0]   : din[7:0] ),
	.wren_a    ( use_16_bit ? (addr_16[0]   & wr_16[0])  : wr[0] ),
	.q_a       ( dout[7:0] ),

	.address_b ( use_16_bit ? addr_b_16[15:1] : addr_b ),
	.data_b    ( use_16_bit ? din_b_16[7:0]   : din_b[7:0] ),
	.wren_b    ( use_16_bit ? (addr_b_16[0]   & wr_b_16[0])  : wr_b[0] ),
	.q_b       ( dout_b[7:0] ),
    .enable_a(1'b1),
    .enable_b(1'b1),
    .cs_a(1'b1),
    .cs_b(1'b1)
);
endmodule

