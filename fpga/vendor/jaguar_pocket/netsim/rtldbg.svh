// temporary: SDRAM controller state around the first refresh mismatch (RTL build only)
always @(posedge clk) if (cycle >= 45640 && cycle < 45660)
  $display("DBG %0d rc=%0d due=%b selfr=%b init=%b", cycle, dut.jaguar_top.sdram.refresh_count,
           dut.jaguar_top.sdram.refresh_due, dut.jaguar_top.sdram.self_refresh, dut.jaguar_top.sdram.init);
