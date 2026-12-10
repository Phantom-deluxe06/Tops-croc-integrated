`timescale 1ns/1ps
// feat_extract_sva.sv - assertions for feat_extract (bound, RTL unchanged)
module feat_extract_sva (
  input logic clk_i, rst_ni, smp_valid_i, smp_first_i, smp_last_i, done_o, overrun_o, clear_i,
  input logic [195:0] feat_o, input logic [3:0] st_q, input logic [8:0] n_q
);
  logic seen_last;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) seen_last <= 1'b0;
    else if (done_o) seen_last <= 1'b0;
    else if (smp_valid_i && smp_last_i) seen_last <= 1'b1;

  a_done_pulse: assert property (@(posedge clk_i) disable iff (!rst_ni) done_o |=> !done_o)
                else $error("SVA FAIL feat_extract: done_o high for more than one cycle");
  a_feat_only_on_done: assert property (@(posedge clk_i) disable iff (!rst_ni) $changed(feat_o) |-> done_o)
                else $error("SVA FAIL feat_extract: feat_o changed without done_o");
  a_done_after_last: assert property (@(posedge clk_i) disable iff (!rst_ni) done_o |-> seen_last)
                else $error("SVA FAIL feat_extract: done_o without a preceding last sample");
  a_overrun_sticky: assert property (@(posedge clk_i) disable iff (!rst_ni) overrun_o && !clear_i |=> overrun_o)
                else $error("SVA FAIL feat_extract: overrun_o dropped without clear_i");
  a_overrun_cleared: assert property (@(posedge clk_i) disable iff (!rst_ni)
                       clear_i && !(smp_valid_i && st_q != 4'd0) |=> !overrun_o)
                else $error("SVA FAIL feat_extract: clear_i did not clear overrun_o");
  a_state_legal: assert property (@(posedge clk_i) disable iff (!rst_ni) st_q <= 4'd10)
                else $error("SVA FAIL feat_extract: illegal FSM state");
  // after an overrun a dropped first/last sample leaves the index running until the next 'first' (sticky error state)
  a_n_range: assert property (@(posedge clk_i) disable iff (!rst_ni) !overrun_o |-> n_q <= 9'd255)
                else $error("SVA FAIL feat_extract: sample index beyond 255 without an overrun");
  c_done:    cover property (@(posedge clk_i) disable iff (!rst_ni) done_o);
  c_overrun: cover property (@(posedge clk_i) disable iff (!rst_ni) $rose(overrun_o));
endmodule

bind feat_extract feat_extract_sva u_feat_extract_sva (
  .clk_i, .rst_ni, .smp_valid_i, .smp_first_i, .smp_last_i, .done_o, .overrun_o, .clear_i, .feat_o, .st_q, .n_q);
