`timescale 1ns/1ps
// dsp_v2_sva.sv - assertions for dsp_v2, attached with 'bind' (the RTL is not edited).
// Every failure prints "SVA FAIL"; scripts/regress.sh treats that as a test failure.
module dsp_v2_sva (
  input logic clk_i, rst_ni,
  input logic sample_valid_i, en_q, smp_valid_o, smp_first_o, smp_last_o, frame_done_o,
  input logic [223:0] bands_o,
  input logic reg_req_i, reg_rvalid_o, clear_pulse, overrun_q,
  input logic [8:0] wr_idx_q, input logic [2:0] pstate_q, input logic [4:0] shift_q,
  input logic [31:0] frame_count_q
);
  // aux: samples seen since the last 'first'
  int unsigned since_first;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) since_first <= 0;
    else if (smp_valid_o) since_first <= smp_first_o ? 1 : since_first + 1;

  a_done_pulse:  assert property (@(posedge clk_i) disable iff (!rst_ni) frame_done_o |=> !frame_done_o)
                 else $error("SVA FAIL dsp_v2: frame_done_o high for more than one cycle");
  a_smp_pulse:   assert property (@(posedge clk_i) disable iff (!rst_ni) smp_valid_o |-> en_q && sample_valid_i)
                 else $error("SVA FAIL dsp_v2: smp_valid_o without an accepted input sample");
  a_first_valid: assert property (@(posedge clk_i) disable iff (!rst_ni) (smp_first_o || smp_last_o) |-> smp_valid_o)
                 else $error("SVA FAIL dsp_v2: first/last flag without smp_valid_o");
  a_last_256:    assert property (@(posedge clk_i) disable iff (!rst_ni) smp_last_o |-> since_first == 255)
                 else $error("SVA FAIL dsp_v2: smp_last_o is not the 256th sample after smp_first_o");
  a_bands_only_on_done: assert property (@(posedge clk_i) disable iff (!rst_ni) $changed(bands_o) |-> frame_done_o)
                 else $error("SVA FAIL dsp_v2: bands_o changed without frame_done_o");
  a_count_only_on_done: assert property (@(posedge clk_i) disable iff (!rst_ni)
                   $changed(frame_count_q) |-> frame_done_o || $past(clear_pulse))
                 else $error("SVA FAIL dsp_v2: FRAME_COUNT changed without a frame or CLEAR");
  a_overrun_sticky: assert property (@(posedge clk_i) disable iff (!rst_ni) overrun_q && !clear_pulse |=> overrun_q)
                 else $error("SVA FAIL dsp_v2: OVERRUN dropped without CLEAR");
  a_rvalid_follows_req: assert property (@(posedge clk_i) disable iff (!rst_ni) reg_req_i |=> reg_rvalid_o)
                 else $error("SVA FAIL dsp_v2: register request without rvalid on the next cycle");
  a_no_spurious_rvalid: assert property (@(posedge clk_i) disable iff (!rst_ni) !reg_req_i |=> !reg_rvalid_o)
                 else $error("SVA FAIL dsp_v2: rvalid without a request");
  a_idx_range:   assert property (@(posedge clk_i) disable iff (!rst_ni) wr_idx_q <= 9'd255)
                 else $error("SVA FAIL dsp_v2: write index beyond 255");
  a_state_legal: assert property (@(posedge clk_i) disable iff (!rst_ni) pstate_q <= 3'd5)
                 else $error("SVA FAIL dsp_v2: illegal FSM state");
  a_shift_range: assert property (@(posedge clk_i) disable iff (!rst_ni) shift_q <= 5'd13)
                 else $error("SVA FAIL dsp_v2: AGC shift above 13");
  // coverage: the interesting events really happened (a never-triggered assertion proves nothing)
  c_done:    cover property (@(posedge clk_i) disable iff (!rst_ni) frame_done_o);
  c_overrun: cover property (@(posedge clk_i) disable iff (!rst_ni) $rose(overrun_q));
endmodule

bind dsp_v2 dsp_v2_sva u_dsp_v2_sva (
  .clk_i, .rst_ni, .sample_valid_i, .en_q, .smp_valid_o, .smp_first_o, .smp_last_o, .frame_done_o, .bands_o,
  .reg_req_i, .reg_rvalid_o, .clear_pulse, .overrun_q, .wr_idx_q, .pstate_q, .shift_q, .frame_count_q);
