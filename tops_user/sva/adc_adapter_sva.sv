`timescale 1ns/1ps
// adc_adapter_sva.sv - assertions for adc_adapter (bound, RTL unchanged)
module adc_adapter_sva (
  input logic clk_i, rst_ni, en_q, cpol_q, sample_valid_o, spi_cs_n_o, spi_sclk_o, convst_o,
  input logic reg_req_i, reg_rvalid_o, missed_q, flush_pulse, input logic [31:0] cnt_q
);
  a_valid_pulse: assert property (@(posedge clk_i) disable iff (!rst_ni) sample_valid_o |=> !sample_valid_o)
                 else $error("SVA FAIL adc_adapter: sample_valid_o high for more than one cycle");
  a_cs_needs_en: assert property (@(posedge clk_i) disable iff (!rst_ni) !spi_cs_n_o |-> en_q || $past(en_q))
                 else $error("SVA FAIL adc_adapter: CS active while disabled");
  a_convst_needs_en: assert property (@(posedge clk_i) disable iff (!rst_ni) convst_o |-> en_q || $past(en_q))
                 else $error("SVA FAIL adc_adapter: CONVST active while disabled");
  // with CS high, SCLK may only move to follow a CPOL change (one clock later) or right after a frame
  a_sclk_quiet:  assert property (@(posedge clk_i) disable iff (!rst_ni)
                   $changed(spi_sclk_o) && spi_cs_n_o && $past(spi_cs_n_o) |-> spi_sclk_o == $past(cpol_q))
                 else $error("SVA FAIL adc_adapter: SCLK toggled while CS was high");
  a_missed_sticky: assert property (@(posedge clk_i) disable iff (!rst_ni) missed_q && !flush_pulse |=> missed_q)
                 else $error("SVA FAIL adc_adapter: MISSED dropped without FLUSH");
  a_cnt_on_sample: assert property (@(posedge clk_i) disable iff (!rst_ni) $changed(cnt_q) |-> sample_valid_o || $past(flush_pulse))
                 else $error("SVA FAIL adc_adapter: SAMPLE_CNT changed without a sample or FLUSH");
  a_rvalid_follows_req: assert property (@(posedge clk_i) disable iff (!rst_ni) reg_req_i |=> reg_rvalid_o)
                 else $error("SVA FAIL adc_adapter: register request without rvalid on the next cycle");
  a_no_spurious_rvalid: assert property (@(posedge clk_i) disable iff (!rst_ni) !reg_req_i |=> !reg_rvalid_o)
                 else $error("SVA FAIL adc_adapter: rvalid without a request");
  c_sample: cover property (@(posedge clk_i) disable iff (!rst_ni) sample_valid_o);
  c_spi:    cover property (@(posedge clk_i) disable iff (!rst_ni) $fell(spi_cs_n_o));
endmodule

bind adc_adapter adc_adapter_sva u_adc_adapter_sva (
  .clk_i, .rst_ni, .en_q, .cpol_q, .sample_valid_o, .spi_cs_n_o, .spi_sclk_o, .convst_o,
  .reg_req_i, .reg_rvalid_o, .missed_q, .flush_pulse, .cnt_q);
