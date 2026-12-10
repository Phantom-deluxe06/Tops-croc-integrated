`timescale 1ns/1ps
// ai_acc_sva.sv - assertions for ai_acc and ai_wbank (bound, RTL unchanged)
module ai_acc_sva (
  input logic clk_i, rst_ni, irq_o, irqen_q, en_q, wloaded_q, eng_req_o, reg_req_i, reg_rvalid_o,
  input logic clear_pulse, overrun_q, resvalid_q,
  input logic [9:0] eng_addr_o, input logic [2:0] qs_q, input logic [2:0] frames_q, input logic [2:0] result_q,
  input logic [31:0] deccnt_q
);
  a_irq_gated: assert property (@(posedge clk_i) disable iff (!rst_ni) irq_o |-> irqen_q)
               else $error("SVA FAIL ai_acc: irq_o high while IRQ_EN = 0");
  a_eng_addr:  assert property (@(posedge clk_i) disable iff (!rst_ni) eng_req_o |-> eng_addr_o <= 10'd680)
               else $error("SVA FAIL ai_acc: weight read beyond the 681-word image");
  a_start_gated: assert property (@(posedge clk_i) disable iff (!rst_ni)
                   (qs_q != 3'd0) && ($past(qs_q) == 3'd0) |-> $past(en_q) && $past(wloaded_q))
               else $error("SVA FAIL ai_acc: MLP started without EN and W_LOADED");
  a_rvalid_follows_req: assert property (@(posedge clk_i) disable iff (!rst_ni) reg_req_i |=> reg_rvalid_o)
               else $error("SVA FAIL ai_acc: register request without rvalid on the next cycle");
  a_no_spurious_rvalid: assert property (@(posedge clk_i) disable iff (!rst_ni) !reg_req_i |=> !reg_rvalid_o)
               else $error("SVA FAIL ai_acc: rvalid without a request");
  a_overrun_sticky: assert property (@(posedge clk_i) disable iff (!rst_ni) overrun_q && !clear_pulse |=> overrun_q)
               else $error("SVA FAIL ai_acc: OVERRUN dropped without CLEAR");
  a_result_sticky:  assert property (@(posedge clk_i) disable iff (!rst_ni) resvalid_q && !clear_pulse |=> resvalid_q)
               else $error("SVA FAIL ai_acc: RESULT_VALID dropped without CLEAR");
  a_frames_range:   assert property (@(posedge clk_i) disable iff (!rst_ni) frames_q <= 3'd3)
               else $error("SVA FAIL ai_acc: frame counter above 3");
  a_state_legal:    assert property (@(posedge clk_i) disable iff (!rst_ni) qs_q <= 3'd5)
               else $error("SVA FAIL ai_acc: illegal FSM state");
  a_result_legal:   assert property (@(posedge clk_i) disable iff (!rst_ni) result_q <= 3'd5)
               else $error("SVA FAIL ai_acc: RESULT above 5");
  a_deccnt_step:    assert property (@(posedge clk_i) disable iff (!rst_ni)
                      $changed(deccnt_q) |-> deccnt_q == $past(deccnt_q) + 32'd1)
               else $error("SVA FAIL ai_acc: DECISION_CNT did not step by 1");
  c_decision: cover property (@(posedge clk_i) disable iff (!rst_ni) $rose(resvalid_q));
  c_unknown:  cover property (@(posedge clk_i) disable iff (!rst_ni) $rose(resvalid_q) && result_q == 3'd5);
endmodule

bind ai_acc ai_acc_sva u_ai_acc_sva (
  .clk_i, .rst_ni, .irq_o, .irqen_q, .en_q, .wloaded_q, .eng_req_o, .reg_req_i, .reg_rvalid_o, .clear_pulse,
  .overrun_q, .resvalid_q, .eng_addr_o, .qs_q, .frames_q, .result_q, .deccnt_q);

module ai_wbank_sva (input logic clk_i, rst_ni, cpu_req_i, cpu_gnt_o, cpu_rvalid_o, eng_req_i);
  a_engine_priority: assert property (@(posedge clk_i) disable iff (!rst_ni) cpu_gnt_o |-> !eng_req_i)
               else $error("SVA FAIL ai_wbank: CPU granted while the engine reads");
  a_gnt_needs_req:   assert property (@(posedge clk_i) disable iff (!rst_ni) cpu_gnt_o |-> cpu_req_i)
               else $error("SVA FAIL ai_wbank: grant without request");
  a_rvalid_after_gnt: assert property (@(posedge clk_i) disable iff (!rst_ni) cpu_gnt_o |=> cpu_rvalid_o)
               else $error("SVA FAIL ai_wbank: grant without rvalid on the next cycle");
  a_no_spurious_rvalid: assert property (@(posedge clk_i) disable iff (!rst_ni) !cpu_gnt_o |=> !cpu_rvalid_o)
               else $error("SVA FAIL ai_wbank: rvalid without a grant");
  c_conflict: cover property (@(posedge clk_i) disable iff (!rst_ni) cpu_req_i && eng_req_i);
endmodule

bind ai_wbank ai_wbank_sva u_ai_wbank_sva (.clk_i, .rst_ni, .cpu_req_i, .cpu_gnt_o, .cpu_rvalid_o, .eng_req_i);
