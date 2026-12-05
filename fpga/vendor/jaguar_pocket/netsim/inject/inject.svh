// GB-274: late-capture injection. netsim/inject/inj_dpi.cpp does the work, driven by the map given with
// +injmap=<file> (timing/gb274/gen_inject.py); +inject_off switches it off. It runs 100 ps after every clock
// edge, when the registers have their new values, and sets how stale each endpoint pin is at the next edge.
always @(clk) begin
  #0.1;
  inj::inj_step();
end
final inj::inj_report();
