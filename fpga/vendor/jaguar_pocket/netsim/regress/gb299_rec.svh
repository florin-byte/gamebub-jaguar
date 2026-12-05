// GB-299 (simulation only, +define+GB_REC, +rec=<file>): the complete traffic between Tom, the SDRAM controller,
// the block cache and the SDRAM model, one event per line, from clock 0. Included in tb_net. All numbers hex,
// the first field after the type is the clock. Every line is written from the values before the edge.
//   R  clk addr tag state            read request at the controller input (addr = {ras_latch, column})
//   S  clk tag                       READ command of a 64-bit ch1 read issued (seen one clock later)
//   D  clk tag data                  ch1_rd_done with the complete word
//   V  clk addr din be dram_a        Tom's write strobe at the source (raw CAS, before the GB-286 registers)
//   W  clk addr din be state         write request at the controller input
//   w  clk addr din be found sidx    the same write as the block cache sees it one clock later
//   A  clk row / P clk               ACT / precharge request at the controller input
//   K  clk addr hit found sidx castag fillpend      registered CAS in the block cache
//   f  clk blk caddr filltag donetag data own wrgo  a completion while a fill is pending
//   C  clk caddr data be vwr vbit    block cache RAM write (port B, as applied)
//   L  clk act b0 b1 b2 b3 sweeping swslot swnew    slot table change
//   T  clk addr word hit usefast hitl tag           the word Tom captures (four edges after the releasing sample)
//   H  clk                           the adapter counted a differing hit
//   MA clk ba row / MP clk ba a10 / MR clk ba row col / MW clk ba row col mask dq   SDRAM model commands
`define JT dut.jaguar_top
    integer rec_fd = 0;
    string  rec_path;
    reg [31:0] rec_clk = 0;
    reg rec_sc = 0, rec_rd = 0;
    reg [1:0] rec_cap = 0;
    reg [7:0] rec_act = 0;
    reg [19:0] rec_blk = 0;
    reg rec_sw = 0;
    reg [31:0] rec_hb = 0;
    initial if ($value$plusargs("rec=%s", rec_path)) rec_fd = $fopen(rec_path, "w");
    final if (rec_fd != 0) begin $fwrite(rec_fd, "END %x\n", rec_clk); $fclose(rec_fd); end
    always @(posedge clk) begin
        rec_clk <= rec_clk + 1;
        if (rec_fd != 0) begin
            if (`JT.ch1_reqr_r) $fwrite(rec_fd, "R %x %x %x %x\n", rec_clk, {`JT.ras_latch, `JT.ch1_addr_r}, `JT.bc_go_tag, `JT.sdram.state);
            if (`JT.ch1_rd_start) $fwrite(rec_fd, "S %x %x\n", rec_clk, `JT.ch1_start_tag);
            if (`JT.ch1_rd_done) $fwrite(rec_fd, "D %x %x %x\n", rec_clk, `JT.ch1_rd_tag, `JT.ch1_dout);
            if (`JT.ch1_reqw) $fwrite(rec_fd, "V %x %x %x %x %x\n", rec_clk, {`JT.ras_latch, `JT.dram_a_jag[7:0]}, `JT.ch1_din, `JT.ch1_be, `JT.dram_a_jag);
            if (`JT.ch1_reqw_r) $fwrite(rec_fd, "W %x %x %x %x %x\n", rec_clk, {`JT.ras_latch, `JT.ch1_caddr_r[7:0]}, `JT.ch1_din_r, `JT.ch1_be_r, `JT.sdram.state);
            if (`JT.old_ch1_reqw) $fwrite(rec_fd, "w %x %x %x %x %x %x\n", rec_clk, `JT.sdram_addr, `JT.ch1_din_r, `JT.ch1_be_r, `JT.blkcache.sfound, `JT.blkcache.sidx);
            if (`JT.ch1_act_r) $fwrite(rec_fd, "A %x %x\n", rec_clk, `JT.ch1_caddr_r);
            if (`JT.ch1_pch_r) $fwrite(rec_fd, "P %x\n", rec_clk);
            if (`JT.blkcache.cas_r) $fwrite(rec_fd, "K %x %x %x %x %x %x %x\n", rec_clk, `JT.blkcache.addr_d, `JT.blkcache.hit,
                `JT.blkcache.sfound_d, `JT.blkcache.sidx, `JT.blkcache.cas_tag, `JT.blkcache.fill_pend);
            if (`JT.blkcache.fill_pend && `JT.blkcache.done_r) $fwrite(rec_fd, "f %x %x %x %x %x %x %x %x\n", rec_clk, `JT.blkcache.fill_blk,
                `JT.blkcache.fill_addr, `JT.blkcache.fill_tag, `JT.blkcache.done_tag_r, `JT.blkcache.rd_data_r, `JT.blkcache.fill_own, `JT.blkcache.wr_go);
            if (`JT.blkcache.wb_be != 0 || `JT.blkcache.wb_vwr) $fwrite(rec_fd, "C %x %x %x %x %x %x\n", rec_clk, `JT.blkcache.wb_addr,
                `JT.blkcache.wb_data, `JT.blkcache.wb_be, `JT.blkcache.wb_vwr, `JT.blkcache.wb_vbit);
            rec_act <= `JT.blkcache.slot_act; rec_sw <= `JT.blkcache.sweeping;
            rec_blk <= {`JT.blkcache.slot_blk[3], `JT.blkcache.slot_blk[2], `JT.blkcache.slot_blk[1], `JT.blkcache.slot_blk[0]};
            if (rec_act != `JT.blkcache.slot_act || rec_sw != `JT.blkcache.sweeping ||
                rec_blk != {`JT.blkcache.slot_blk[3], `JT.blkcache.slot_blk[2], `JT.blkcache.slot_blk[1], `JT.blkcache.slot_blk[0]})
                $fwrite(rec_fd, "L %x %x %x %x %x %x %x %x %x\n", rec_clk, `JT.blkcache.slot_act, `JT.blkcache.slot_blk[0], `JT.blkcache.slot_blk[1],
                    `JT.blkcache.slot_blk[2], `JT.blkcache.slot_blk[3], `JT.blkcache.sweeping, `JT.blkcache.sw_slot, `JT.blkcache.sw_newblk);
            // Tom's capture: the read's startcas falls one edge after the releasing sample S; the capture is at S+4.
            rec_sc <= `JT.startcas;
            if (`JT.dram_go_rd) rec_rd <= 1;
            if (rec_sc && !`JT.startcas) begin
                if (rec_rd) rec_cap <= 2'd1;
                rec_rd <= `JT.dram_go_rd;
            end else if (rec_cap != 0) rec_cap <= rec_cap + 2'd1;
            if (rec_cap == 2'd3) $fwrite(rec_fd, "T %x %x %x %x %x %x %x\n", rec_clk, `JT.sdram_addr, `JT.dram_q, `JT.bc_hit, `JT.use_fastram,
                `JT.rdhs.hit_l, `JT.blkcache.last_tag);
            rec_hb <= `JT.rdhs.dg_hit_bad;
            if (rec_hb != `JT.rdhs.dg_hit_bad) $fwrite(rec_fd, "H %x\n", rec_clk);
        end
    end
    always @(posedge dram_clk) if (rec_fd != 0) begin
        case (mem.cmd)
            3'b011: $fwrite(rec_fd, "MA %x %x %x\n", rec_clk, dram_ba, dram_a);
            3'b010: $fwrite(rec_fd, "MP %x %x %x\n", rec_clk, dram_ba, dram_a[10]);
            3'b101: $fwrite(rec_fd, "MR %x %x %x %x\n", rec_clk, dram_ba, mem.row[dram_ba], dram_a[9:0]);
            3'b100: $fwrite(rec_fd, "MW %x %x %x %x %x %x\n", rec_clk, dram_ba, mem.row[dram_ba], dram_a[9:0], dram_a[12:11], dram_dq);
            default: ;
        endcase
    end
`undef JT
