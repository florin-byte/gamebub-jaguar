`timescale 1ns/1ps

module tb_blkcache_scan;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg rst = 1'b0;
    reg [17:0] sdram_addr = 18'd0;
    reg rd_cas = 1'b0;
    reg wr_go = 1'b0;
    reg [31:0] wr_data = 32'd0;
    reg [3:0] wr_be = 4'd0;
    reg rd_done = 1'b0;
    reg [31:0] rd_data = 32'd0;
    wire old_hit, new_hit;
    wire [31:0] old_q, new_q, old_blocks, new_blocks;
    wire [7:0] old_reassign, new_reassign;

    blkcache_ref old_cache (
        .clk(clk), .rst(rst), .sdram_addr(sdram_addr), .rd_cas(rd_cas),
        .wr_go(wr_go), .wr_data(wr_data), .wr_be(wr_be),
        .rd_done(rd_done), .rd_data(rd_data), .hit(old_hit), .q(old_q),
        .cached_blocks(old_blocks), .n_reassign(old_reassign)
    );
    blkcache new_cache (
        .clk(clk), .rst(rst), .sdram_addr(sdram_addr), .rd_cas(rd_cas),
        .wr_go(wr_go), .wr_data(wr_data), .wr_be(wr_be),
        .rd_done(rd_done), .rd_data(rd_data), .hit(new_hit), .q(new_q),
        .cached_blocks(new_blocks), .n_reassign(new_reassign)
    );

    task automatic read_block(input [4:0] block_id, input integer count);
        integer j;
        begin
            @(negedge clk);
            sdram_addr = {block_id, 13'd0};
            rd_cas = 1'b1;
            for (j = 0; j < count; j = j + 1) begin
                @(negedge clk);
                sdram_addr = {block_id, j[12:0]};
            end
            rd_cas = 1'b0;
            repeat (3) @(negedge clk);
        end
    endtask

    task automatic run_window(input [4:0] hot_block, input [7:0] expected_count);
        integer timeout;
        reg [31:0] before_blocks;
        begin
            read_block(hot_block, 300);
            before_blocks = old_blocks;
            @(negedge clk);
            force old_cache.win = 23'h7fffff;
            force new_cache.win = 23'h7fffff;
            @(posedge clk);
            #1;
            release old_cache.win;
            release new_cache.win;

            // Reads continue to update heat counters while scanning.
            read_block(5'd11, 5);
            if (old_cache.heat[11] != 16'd5 || new_cache.heat[11] != 16'd5)
                $fatal(1, "window %0d: reads during scan were not counted old=%0d new=%0d",
                       expected_count, old_cache.heat[11], new_cache.heat[11]);

            timeout = 0;
            while ((old_reassign != expected_count || new_reassign != expected_count) && timeout < 20000) begin
                @(negedge clk);
                timeout = timeout + 1;
            end
            if (timeout == 20000)
                $fatal(1, "timeout: reassign counts old=%0d new=%0d", old_reassign, new_reassign);
            if (old_blocks !== new_blocks)
                $fatal(1, "window %0d: cached_blocks differ old=%08x new=%08x", expected_count, old_blocks, new_blocks);
            if (old_reassign !== new_reassign)
                $fatal(1, "window %0d: n_reassign differs old=%0d new=%0d", expected_count, old_reassign, new_reassign);
            if (old_blocks === before_blocks)
                $fatal(1, "window %0d: expected a reassignment for hot block %0d", expected_count, hot_block);
            if (!old_blocks[hot_block])
                $fatal(1, "window %0d: hot block %0d was not cached", expected_count, hot_block);
            $display("window %0d: hot block %0d, cached_blocks=%08x", expected_count, hot_block, old_blocks);
        end
    endtask

    initial begin
        run_window(5'd8, 8'd1);
        run_window(5'd9, 8'd2);
        run_window(5'd10, 8'd3);
        $display("blkcache scan comparison passed");
        $finish;
    end
endmodule

module dpram #(
    parameter addr_width = 8,
    parameter data_width = 8
) (
    input wire clock,
    input wire [addr_width-1:0] address_a,
    input wire [data_width-1:0] data_a,
    input wire wren_a,
    output reg [data_width-1:0] q_a,
    input wire [addr_width-1:0] address_b,
    input wire [data_width-1:0] data_b,
    input wire wren_b,
    output reg [data_width-1:0] q_b,
    input wire enable_a,
    input wire enable_b,
    input wire cs_a,
    input wire cs_b
);
    reg [data_width-1:0] mem [0:(1<<addr_width)-1];
    always @(posedge clock) begin
        if (enable_a && cs_a) begin
            if (wren_a) mem[address_a] <= data_a;
            q_a <= wren_a ? data_a : mem[address_a];
        end
        if (enable_b && cs_b) begin
            if (wren_b) mem[address_b] <= data_b;
            q_b <= wren_b ? data_b : mem[address_b];
        end
    end
endmodule
