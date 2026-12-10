// ============================================================================
// tops_top.sv - TOPS accelerator top level (everything behind ONE OBI port)
// ----------------------------------------------------------------------------
//   Croc OBI (0x2000_0000 .. 0x2000_3FFF)
//        |
//   tops_obi_if  (one transaction at a time -> simple register port)
//        |  address bits [13:12] pick the block
//        +-- 0x0000 ADC adapter   (adc_adapter)
//        +-- 0x1000 DSP           (dsp_v2)
//        +-- 0x2000 AI accelerator(ai_acc)
//        +-- 0x3000 weight bank   (ai_wbank, CPU port; engine port -> ai_acc)
//
// Sample path:  ADC pins -> adc_adapter -> dsp_v2 -+-> bands --------+
//                                                  +-> feat_extract -+-> ai_acc -> irq
// Croc must only route 0x2000_0000..0x2000_3FFF here (everything else goes to
// Croc's own error subordinate), so all four address quadrants are valid.
// ============================================================================
module tops_top #(
    parameter type obi_req_t = logic,
    parameter type obi_rsp_t = logic,
    parameter int unsigned IdWidth = 1,
    /// 1 = SAED32 SRAM macros for the weight bank (synthesis), 0 = flops (simulation)
    parameter bit WBANK_USE_MACRO = 1'b1
) (
    input  logic        clk_i,
    input  logic        rst_ni,

    // ---- OBI subordinate (from Croc's user-domain demux) ----
    input  obi_req_t    obi_req_i,
    output obi_rsp_t    obi_rsp_o,

    // ---- ADC pins ----
    input  logic [15:0] adc_par_data_i,
    input  logic        adc_par_strobe_i,
    input  logic        adc_par_iq_i,
    output logic        adc_convst_o,
    output logic        adc_spi_sclk_o,
    output logic        adc_spi_cs_n_o,
    input  logic        adc_spi_miso_i,

    // ---- interrupt (AI decision) ----
    output logic        irq_o
);
  // --------------------------------------------------------------------------
  // OBI -> register port
  // --------------------------------------------------------------------------
  logic        r_req, r_we, r_gnt, r_rvalid;
  logic [31:0] r_addr, r_wdata, r_rdata;
  logic [3:0]  r_be;

  tops_obi_if #(.obi_req_t(obi_req_t), .obi_rsp_t(obi_rsp_t), .IdWidth(IdWidth)) u_obi (
    .clk_i, .rst_ni, .obi_req_i, .obi_rsp_o,
    .reg_req_o(r_req), .reg_we_o(r_we), .reg_addr_o(r_addr), .reg_be_o(r_be),
    .reg_wdata_o(r_wdata), .reg_gnt_i(r_gnt), .reg_rvalid_i(r_rvalid), .reg_rdata_i(r_rdata)
  );

  // --------------------------------------------------------------------------
  // block select (addr_q in tops_obi_if is stable until the response is out)
  // --------------------------------------------------------------------------
  logic [1:0] sel;
  assign sel = r_addr[13:12];

  logic        adc_req, dsp_req, ai_req, wb_req;
  assign adc_req = r_req && (sel == 2'd0);
  assign dsp_req = r_req && (sel == 2'd1);
  assign ai_req  = r_req && (sel == 2'd2);
  assign wb_req  = r_req && (sel == 2'd3);

  logic        adc_gnt, dsp_gnt, ai_gnt, wb_gnt;
  logic        adc_rv,  dsp_rv,  ai_rv,  wb_rv;
  logic [31:0] adc_rd,  dsp_rd,  ai_rd,  wb_rd;

  always_comb begin
    case (sel)
      2'd0:    begin r_gnt = adc_gnt; r_rvalid = adc_rv; r_rdata = adc_rd; end
      2'd1:    begin r_gnt = dsp_gnt; r_rvalid = dsp_rv; r_rdata = dsp_rd; end
      2'd2:    begin r_gnt = ai_gnt;  r_rvalid = ai_rv;  r_rdata = ai_rd;  end
      default: begin r_gnt = wb_gnt;  r_rvalid = wb_rv;  r_rdata = wb_rd;  end
    endcase
  end

  // --------------------------------------------------------------------------
  // blocks
  // --------------------------------------------------------------------------
  logic signed [15:0] adc_smp;   logic adc_smp_v;
  logic signed [15:0] dsp_smp;   logic dsp_smp_v, dsp_smp_first, dsp_smp_last;
  logic [223:0]       bands;     logic bands_v;
  logic [195:0]       feats;     logic feats_v, fe_overrun, fe_clear;
  logic               eng_req;   logic [9:0] eng_addr; logic [31:0] eng_rdata;

  adc_adapter u_adc (
    .clk_i, .rst_ni,
    .par_data_i(adc_par_data_i), .par_strobe_i(adc_par_strobe_i), .par_iq_i(adc_par_iq_i),
    .convst_o(adc_convst_o), .spi_sclk_o(adc_spi_sclk_o), .spi_cs_n_o(adc_spi_cs_n_o),
    .spi_miso_i(adc_spi_miso_i),
    .sample_o(adc_smp), .sample_valid_o(adc_smp_v),
    .reg_req_i(adc_req), .reg_we_i(r_we), .reg_addr_i(r_addr), .reg_wdata_i(r_wdata),
    .reg_gnt_o(adc_gnt), .reg_rvalid_o(adc_rv), .reg_rdata_o(adc_rd)
  );

  dsp_v2 u_dsp (
    .clk_i, .rst_ni,
    .sample_i(adc_smp), .sample_valid_i(adc_smp_v),
    .smp_o(dsp_smp), .smp_valid_o(dsp_smp_v), .smp_first_o(dsp_smp_first), .smp_last_o(dsp_smp_last),
    .bands_o(bands), .frame_done_o(bands_v),
    .fe_overrun_i(fe_overrun), .fe_clear_o(fe_clear),                 // CR-1
    .reg_req_i(dsp_req), .reg_we_i(r_we), .reg_addr_i(r_addr), .reg_wdata_i(r_wdata),
    .reg_gnt_o(dsp_gnt), .reg_rvalid_o(dsp_rv), .reg_rdata_o(dsp_rd)
  );

  feat_extract u_fe (
    .clk_i, .rst_ni,
    .smp_i(dsp_smp), .smp_valid_i(dsp_smp_v), .smp_first_i(dsp_smp_first), .smp_last_i(dsp_smp_last),
    .feat_o(feats), .done_o(feats_v), .overrun_o(fe_overrun), .clear_i(fe_clear)
  );

  ai_acc u_ai (
    .clk_i, .rst_ni,
    .bands_i(bands), .bands_valid_i(bands_v), .feat_i(feats), .feat_valid_i(feats_v),
    .eng_req_o(eng_req), .eng_addr_o(eng_addr), .eng_rdata_i(eng_rdata),
    .reg_req_i(ai_req), .reg_we_i(r_we), .reg_addr_i(r_addr), .reg_wdata_i(r_wdata),
    .reg_gnt_o(ai_gnt), .reg_rvalid_o(ai_rv), .reg_rdata_o(ai_rd),
    .irq_o
  );

  ai_wbank #(.USE_MACRO(WBANK_USE_MACRO)) u_wbank (
    .clk_i, .rst_ni,
    .cpu_req_i(wb_req), .cpu_we_i(r_we), .cpu_addr_i(r_addr[11:2]), .cpu_wdata_i(r_wdata),
    .cpu_gnt_o(wb_gnt), .cpu_rvalid_o(wb_rv), .cpu_rdata_o(wb_rd),
    .eng_req_i(eng_req), .eng_addr_i(eng_addr), .eng_rdata_o(eng_rdata)
  );
endmodule
