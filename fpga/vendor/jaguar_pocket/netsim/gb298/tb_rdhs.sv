`timescale 1ns/1ps
// GB-298: the read handshake adapter (xilinx/gb_rdhs.sv) between Tom's real memory automaton (_mem), the
// real data latch (_dbus), the GB-286 input registers, the real SDRAM controller and the SDRAM model.
// What Tom captures is compared with the model's contents at the requested column, all 64 bits.
// +mode=0: today's behaviour with an ideal cache hit (Tom not stalled); +mode=1: the adapter, full
// response; +mode=2: the adapter, committed read, with +hit=0 no cache hits, 1 every read a hit, 2 every
// second read a hit. The cache model has the real cache's timing (hit and upper half registered at the
// fourth edge after the go; before that they still show the previous read's).
// +case: 0 idle, 1 read behind an ACT, 2 behind a cartridge read, 3 as 0, 4 same address, 5 write after
// the reads, 6 reset in a read, 7 a go that Tom does not follow (the request is withdrawn after it).
module tb_rdhs;
    localparam real CLK_NS = 9.40171;
    logic clk = 0;
    always #(CLK_NS/2.0) clk = ~clk;
    logic        init = 1;
    wire  [15:0] dq;
    logic [12:0] sa;
    logic [1:0]  sba;
    logic        scs_n, sras_n, scas_n, swe_n, sdqml, sdqmh, scke, sclk;
    logic [10:3] ch1_addr  = '0;
    logic [12:0] ch1_caddr = '0;
    logic [63:0] ch1_dout, ch1_din = 64'h0;
    wire ch1_reqr;
    logic       unused_reqr = 0, ch1_reqw = 0, ch1_ref = 0, ch1_act = 0, ch1_pch = 0;
    logic        ch1_rnw = 1, ch1_ready, ch1_64 = 1;
    logic [7:0]  ch1_be = 8'hFF;
    logic [23:1] ch2_addr = '0;
    logic        ch2_addr_ext = 0;
    logic [31:0] ch2_dout;
    logic [15:0] ch2_din = '0;
    logic        ch2_req = 0, ch2_rnw = 1, ch2_ready;
    logic [1:0]  ch2_be = 2'b11;
    logic        ram64, raw = 0;
    reg [7:0]  pipe_addr = 0;
    reg [12:0] pipe_caddr = 0;
    reg [63:0] pipe_din = 0;
    reg pipe_reqr = 0, pipe_reqw = 0, pipe_ref = 0, pipe_act = 0, pipe_pch = 0, pipe_rnw = 0, pipe_64 = 0;
    reg [7:0]  pipe_be = 0;
    reg [3:0]  tag = 0, pipe_tag = 0;
    always @(posedge clk) begin
        pipe_addr <= ch1_addr; pipe_caddr <= ch1_caddr; pipe_din <= ch1_din; pipe_reqr <= ch1_reqr;
        pipe_reqw <= ch1_reqw; pipe_ref <= ch1_ref; pipe_act <= ch1_act; pipe_pch <= ch1_pch;
        pipe_rnw <= ch1_rnw; pipe_be <= ch1_be; pipe_64 <= ch1_64; pipe_tag <= tag;
    end
    wire rd_done, rd_start;
    wire [3:0] rd_tag, start_tag;
    sdram dut (
        .init(init), .clk(clk),
        .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh),
        .SDRAM_BA(sba), .SDRAM_nCS(scs_n), .SDRAM_nWE(swe_n),
        .SDRAM_nRAS(sras_n), .SDRAM_nCAS(scas_n), .SDRAM_CKE(scke), .SDRAM_CLK(sclk),
        .ch1_rd_done(rd_done), .ch1_tag(pipe_tag), .ch1_rd_tag(rd_tag), .ch1_raw(raw),
        .ch1_rd_start(rd_start), .ch1_start_tag(start_tag),
        .ch1_addr(pipe_addr), .ch1_caddr(pipe_caddr), .ch1_dout(ch1_dout),
        .ch1_din(pipe_din), .ch1_reqr(pipe_reqr), .ch1_reqw(pipe_reqw),
        .ch1_ref(pipe_ref), .ch1_act(pipe_act), .ch1_pch(pipe_pch),
        .ch1_rnw(pipe_rnw), .ch1_be(pipe_be), .ch1_ready(ch1_ready), .ch1_64(pipe_64),
        .ch2_addr(ch2_addr), .ch2_addr_ext(ch2_addr_ext), .ch2_dout(ch2_dout),
        .ch2_din(ch2_din), .ch2_req(ch2_req), .ch2_rnw(ch2_rnw),
        .ch2_be(ch2_be), .ch2_ready(ch2_ready),
        .ch3_addr(24'h543210), .ch3_dout(), .ch3_din(32'h0), .ch3_req(1'b1),
        .ch3_rnw(1'b1), .ch3_ready(),
        .ram64(ram64), .self_refresh(1'b0)
    );
    sdram_model mem (.clk(sclk), .dq(dq), .a(sa), .ba(sba),
        .cs_n(scs_n), .ras_n(sras_n), .cas_n(scas_n), .we_n(swe_n));
    task automatic step; @(posedge clk); #1; @(negedge clk); endtask

    reg [1:0] phase=0;
    always @(posedge clk) phase <= phase+2'd1;
    wire pclk=phase==0, tlw=phase==3;
    reg resetl=0, request=0;
    wire [1:0] casl;
    wire d3a,startwep,startcas;
    wire [7:0] dinlatch;
    reg old_cas=1;
    wire cas_edge=old_cas && !(&casl);
    wire go_rd=d3a && !startwep && tlw;
    integer mode=1, scenario=0;
    wire hs_req,hs_ready;
    wire [63:0] hs_q;
    wire ready=mode!=0 ? hs_ready : 1'b1;
    reg [31:0] cached_upper=0;
    // Ideal, known-correct cache hit: upper half frozen at CAS. This isolates
    // the lower-half deadline from cache replacement/fill behaviour.
    wire [63:0] dram_q=mode!=0 ? hs_q : {cached_upper,ch1_dout[31:0]};
    always @(posedge clk) if(cas_edge) cached_upper<=32'(reference_word(ch1_addr)>>32);
    assign ch1_reqr=mode!=0 ? hs_req : go_rd;
    always @(posedge clk) old_cas<=&casl;
    integer hit_mode=0, hit_n=0;
    reg hit_m=0;
    reg [31:0] hitq_m=0;
    reg [2:0] hit_age=0;
    always @(posedge clk) begin
        if (go_rd && !tom.q3a && !hs.active) hit_age<=3'd1;
        else if (hit_age!=0) hit_age<=hit_age==3'd4 ? 3'd0 : hit_age+3'd1;
        if (hit_age==3'd4) begin
            hit_m<=hit_mode==1 || (hit_mode==2 && hit_n[0]);
            hitq_m<=32'(reference_word(ch1_addr)>>32);
            hit_n<=hit_n+1;
        end
    end
    gb_rdhs hs(.clk(clk),.reset(!resetl),.enable(mode!=0),.fast(mode==2),
        .rd_start(rd_start),.start_tag(start_tag),.hit(hit_m),.hit_q(hitq_m),
        .go(go_rd),.startcas(startcas),.go_tag(tag),
        .rd_done(rd_done),.rd_tag(rd_tag),.rd_data(ch1_dout),
        .req(hs_req),.ready(hs_ready),.q(hs_q));
_mem tom (
.bbreq('0),
.gbreq('0),
.obbreq('0),
.sizin('0),
.dbrl(2'b11),
.dreqin('0),
.rwin(1'b1),
.bs(4'hf),
.match(1'b1),
.intdev('0),
.dram(1'b1),
.fextdev('0),
.fintdev('0),
.fdram(1'b1),
.from('0),
.cpu32('0),
.refreq('0),
.dspd('0),
.romspd('0),
.iospd('0),
.a('0),
.mw(2'd3),
.ourack('0),
.resetl(resetl),
.clk(pclk),
.bglin(1'b1),
.brlin(1'b1),
.ihandler('0),
.bigend('0),
.bgain('0),
.abs('0),
.testen('0),
.waitl(1'b1),
.fastrom('0),
.m68k('0),
.pclk(pclk),
.w_in(4'd8),
.rw_in(1'b1),
.mreq_in(request),
.justify_in('0),
.tlw(tlw),
.ram_rdy(ready),
.sys_clk(clk),
.turbo('0),
.casl(casl),.d3a(d3a),.startwep(startwep),
.startcas_out(startcas),.dinlatch(dinlatch));

    reg prev_start=0;
    integer started=0,consumed=0,issued=0,bad=0,aborted=0,orphans=0,start_age=0;
    reg start_pending=0;
    integer cycle=0,max_wait=0,read_index=0;
    reg [7:0] requested_col[0:63];
    integer begin_cycle[0:63];
    reg [63:0] expected_capture;
    function automatic [63:0] reference_word(input [7:0] col);
        reference_word={mem.mem[{2'd1,13'd0,1'b0,col,1'b0}],
                        mem.mem[{2'd1,13'd0,1'b0,col,1'b1}],
                        mem.mem[{2'd0,13'd0,1'b0,col,1'b0}],
                        mem.mem[{2'd0,13'd0,1'b0,col,1'b1}]};
    endfunction
    _dbus dbus(.din(dram_q),.dr(16'd0),.dinlatch(dinlatch),
        .dmuxd(3'd0),.dmuxu(3'd0),.dren(1'b0),.xdsrc(1'b1),
        .ourack(1'b0),.wd(64'd0),.clk(pclk),.dp(),.dob(),.dout(),.d5(),.d(),.sys_clk(clk));
    always @(posedge clk) begin
        cycle=cycle+1;
        prev_start<=startcas;
        if (ch1_reqr) issued=issued+1;
        if (!resetl) begin
            aborted=aborted+started-read_index;
            read_index=started;
        end else begin
            // q3a holds repeated go. q3b or an earlier state produces a new go.
            // A go that q3a does not follow within four clocks was withdrawn: nobody will capture it.
            if (start_pending) begin
                if (tom.q3a) start_pending=0;
                else if (start_age==4) begin start_pending=0; started=started-1; orphans=orphans+1; end
                else start_age=start_age+1;
            end
            if (go_rd && !tom.q3a) begin
                requested_col[started]=ch1_addr;
                begin_cycle[started]=cycle;started=started+1;
                start_pending=1; start_age=0;
            end
            if (pclk && tom.q3b) begin
                if(read_index>=started) $fatal(1,"Capture without request");
                expected_capture=reference_word(requested_col[read_index]);
                if(dram_q!==expected_capture) begin
                    bad=bad+1;
                    if(bad<3) $display("BAD mode=%0d case=%0d col=%02x got=%016x expected=%016x",mode,scenario,requested_col[read_index],dram_q,expected_capture);
                    if(mode!=0) $fatal(1,"Wrong word at real dbus capture");
                end
                if(cycle-begin_cycle[read_index]>max_wait) max_wait=cycle-begin_cycle[read_index];
                consumed=consumed+1;read_index=read_index+1;
                #1;
                if(mode!=0 && dbus.stdata!==expected_capture) $fatal(1,"Wrong dbus stdata");
            end
        end
    end
    // q3b is high before the edges S+1..S+4 (S = the sample that released Tom). The capture check above is the
    // one at S+4; the bus must already carry the word before S+2 and S+3 (GB-300).
    integer early_bad=0;
    reg [2:0] qk=0;
    always @(posedge clk) begin
        qk <= !tom.q3b ? 3'd0 : qk+3'd1;
        if (resetl && tom.q3b && (qk==3'd1 || qk==3'd2) && read_index<started &&
            dram_q!==reference_word(requested_col[read_index])) begin
            early_bad=early_bad+1;
            if (early_bad<3) $display("EARLYBAD mode=%0d case=%0d S+%0d col=%02x got=%016x expected=%016x",mode,scenario,qk+1,
                requested_col[read_index],dram_q,reference_word(requested_col[read_index]));
            if (mode!=0) $fatal(1,"Wrong word on the bus before the capture");
        end
    end
    always @(negedge clk) if (resetl && prev_start && !startcas) begin
        if(scenario!=4) ch1_addr = ch1_addr==8'h20 ? 8'h21 : 8'h20;
    end
    always @(posedge clk) if (pipe_reqr) tag<=tag+4'd1;

    initial begin
        if($value$plusargs("mode=%d",mode)) begin end
        if($value$plusargs("case=%d",scenario)) begin end
        if($value$plusargs("hit=%d",hit_mode)) begin end
        repeat(8) step(); init=0; repeat(14000) step();
        for(int c=0;c<2;c++) begin
            mem.preload(0,0,10'h40+10'(2*c),16'h1000+16'(c));
            mem.preload(0,0,10'h41+10'(2*c),16'h2000+16'(c));
            mem.preload(1,0,10'h40+10'(2*c),16'h3000+16'(c));
            mem.preload(1,0,10'h41+10'(2*c),16'h4000+16'(c));
        end
        ch1_caddr=0; ch1_act=1; step(); ch1_act=0;
        repeat(16) step();
        if(scenario==1) begin
            // Real second ACT, then let Tom's first go queue behind it.
            ch1_pch=1;step();ch1_pch=0;repeat(8) step();
        end
        ch1_addr=8'h20;resetl=1;request=1;
        if(scenario==1) begin
            wait(d3a && !tlw); @(negedge clk);ch1_act=1;step();ch1_act=0;
        end
        if(scenario==2) begin
            wait(d3a && !tlw); @(negedge clk); ch2_req=1; step();ch2_req=0;
        end
        if(scenario==6) begin
            wait(hs.active || go_rd); repeat(2) step(); resetl=0;request=0;
            repeat(20) step();resetl=1;request=1;
        end
        if(scenario==7) begin
            repeat(60) step();
            // withdrawn after the edge that samples the go and before the console clock that would set q3a
            wait(go_rd && !tom.q3a); @(posedge clk); @(negedge clk); request=0;
            repeat(30) step(); request=1;
        end
        repeat(180) step();request=0;
        repeat(40) step();
        if(scenario==5) begin
            ch1_rnw=0;ch1_caddr=13'h20;ch1_din=64'h123456789abcdef0;
            ch1_reqw=1;step();ch1_reqw=0;repeat(30) step();
            if(reference_word(8'h20)!==64'h123456789abcdef0) $fatal(1,"Post-read write lost");
        end
        if (started<2 || started!=consumed+aborted) begin
            $display("ACCT mode=%0d case=%0d started=%0d consumed=%0d aborted=%0d orphans=%0d",mode,scenario,started,consumed,aborted,orphans);
            $fatal(1,"Transaction accounting");
        end
        if(mode!=0 && (issued!=started+orphans || hs.dg_without_response!=0 || hs.dg_abandoned!=orphans || hs.active))
            $fatal(1,"Request accounting: issued %0d started %0d orphans %0d abandoned %0d active %b",issued,started,orphans,hs.dg_abandoned,hs.active);
        if(scenario==7 && orphans==0) $fatal(1,"Case 7 did not produce a withdrawn go");
        if(mode==2 && (hs.dg_early!=0 || hs.dg_desync!=0 || hs.dg_hit_bad!=0))
            $fatal(1,"Committed read: early %0d desync %0d hit_bad %0d",hs.dg_early,hs.dg_desync,hs.dg_hit_bad);
        if(mode==2 && hit_mode==1 && hs.dg_hits!=consumed) $fatal(1,"Hits %0d of %0d",hs.dg_hits,consumed);
        if(mode==2 && hit_mode==0 && hs.dg_hits!=0) $fatal(1,"Hits without a cache");
        if (early_bad!=0) $display("EARLY mode=%0d case=%0d words wrong on the bus at S+2/S+3: %0d",mode,scenario,early_bad);
        $display("PASS mode=%0d hit=%0d hits=%0d case=%0d starts=%0d req=%0d consumed=%0d aborted=%0d orphans=%0d abandoned=%0d bad=%0d max_go_consume=%0d ready_max=%0d hist=%0d/%0d/%0d/%0d repeated=%0d foreign=%0d",
            mode,hit_mode,hs.dg_hits,scenario,started,issued,consumed,aborted,orphans,hs.dg_abandoned,bad,max_wait,hs.dg_max_wait,
            hs.dg_le8,hs.dg_le12,hs.dg_le16,hs.dg_gt16,hs.dg_repeated,hs.dg_foreign);
        $finish;
    end
endmodule
