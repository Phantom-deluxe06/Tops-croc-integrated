// Copyright 2024 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51
//
// Authors:
// - Philippe Sauter <phsauter@iis.ee.ethz.ch>

module user_domain import user_pkg::*; import croc_pkg::*; #(
  parameter int unsigned GpioCount = 16,
  parameter int unsigned NumExternalIrqs = 4
) (
  input  logic      clk_i,
  input  logic      ref_clk_i,
  input  logic      rst_ni,
  input  logic      testmode_i,

  input  sbr_obi_req_t user_sbr_obi_req_i, // User Sbr (rsp_o), Croc Mgr (req_i)
  output sbr_obi_rsp_t user_sbr_obi_rsp_o,

  output mgr_obi_req_t user_mgr_obi_req_o, // User Mgr (req_o), Croc Sbr (rsp_i)
  input  mgr_obi_rsp_t user_mgr_obi_rsp_i,

  input  logic [      GpioCount-1:0] gpio_in_sync_i, // synchronized GPIO inputs
  output logic [NumExternalIrqs-1:0] interrupts_o,   // interrupts to core

  // ---- TOPS accelerator ADC pins ----
  input  logic [15:0] tops_adc_par_data_i,
  input  logic        tops_adc_par_strobe_i,
  input  logic        tops_adc_par_iq_i,
  output logic        tops_adc_convst_o,
  output logic        tops_adc_spi_sclk_o,
  output logic        tops_adc_spi_cs_n_o,
  input  logic        tops_adc_spi_miso_i
);

  // TOPS decision interrupt -> external interrupt 0, others unused
  logic tops_irq;
  assign interrupts_o = {{(NumExternalIrqs-1){1'b0}}, tops_irq};


  //////////////////////
  // User Manager MUX //
  /////////////////////

  // No manager so we don't need a obi_mux module and just terminate the request properly
  assign user_mgr_obi_req_o = '0;


  ////////////////////////////
  // User Subordinate DEMUX //
  ////////////////////////////

  // ----------------------------------------------------------------------------------------------
  // User Subordinate Buses
  // ----------------------------------------------------------------------------------------------

  // collection of signals from the demultiplexer
  sbr_obi_req_t [NumDemuxSbr-1:0] all_user_sbr_obi_req;
  sbr_obi_rsp_t [NumDemuxSbr-1:0] all_user_sbr_obi_rsp;

  // Error Subordinate Bus
  sbr_obi_req_t user_error_obi_req;
  sbr_obi_rsp_t user_error_obi_rsp;

  // OBI bus to your design
  sbr_obi_req_t user_design_obi_req;
  sbr_obi_rsp_t user_design_obi_rsp;

  // Fanout into more readable signals
  assign user_error_obi_req               = all_user_sbr_obi_req[UserError];
  assign all_user_sbr_obi_rsp[UserError]  = user_error_obi_rsp;
  assign user_design_obi_req              = all_user_sbr_obi_req[UserDesign];
  assign all_user_sbr_obi_rsp[UserDesign] = user_design_obi_rsp;


  //-----------------------------------------------------------------------------------------------
  // Demultiplex to User Subordinates according to address map
  //-----------------------------------------------------------------------------------------------

  logic [cf_math_pkg::idx_width(NumDemuxSbr)-1:0] user_idx;
  // DC fix from the Croc flow (commit 98147f6): UserError is a 5-bit enum but default_idx_i is
  // idx_width(NumDemuxSbr) bits wide; without this cast DC fails to link addr_decode (LINK-3/LINK-25).
  logic [cf_math_pkg::idx_width(NumDemuxSbr)-1:0] user_err_idx;
  assign user_err_idx = UserError;

  addr_decode #(
    .NoIndices ( NumDemuxSbr                    ),
    .NoRules   ( $size(UserAddrMap)             ),
    .addr_t    ( logic[SbrObiCfg.DataWidth-1:0] ),
    .rule_t    ( addr_map_rule_t                ),
    .Napot     ( 1'b0                           )
  ) i_addr_decode_periphs (
    .addr_i           ( user_sbr_obi_req_i.a.addr ),
    .addr_map_i       ( UserAddrMap               ),
    .idx_o            ( user_idx                  ),
    .dec_valid_o      (),
    .dec_error_o      (),
    .en_default_idx_i ( 1'b1      ),
    .default_idx_i    ( user_err_idx )
  );

  obi_demux #(
    .ObiCfg      ( SbrObiCfg     ),
    .obi_req_t   ( sbr_obi_req_t ),
    .obi_rsp_t   ( sbr_obi_rsp_t ),
    .NumMgrPorts ( NumDemuxSbr   ),
    .NumMaxTrans ( 2             )
  ) i_obi_demux (
    .clk_i,
    .rst_ni,

    .sbr_port_select_i ( user_idx             ),
    .sbr_port_req_i    ( user_sbr_obi_req_i   ),
    .sbr_port_rsp_o    ( user_sbr_obi_rsp_o   ),

    .mgr_ports_req_o   ( all_user_sbr_obi_req ),
    .mgr_ports_rsp_i   ( all_user_sbr_obi_rsp )
  );


//-------------------------------------------------------------------------------------------------
// User Subordinates
//-------------------------------------------------------------------------------------------------

  ///////////////////////////////////////////////////////////
  // TOPS RF signal-classification accelerator (0x2000_0000) //
  ///////////////////////////////////////////////////////////
  tops_top #(
    .obi_req_t       ( sbr_obi_req_t     ),
    .obi_rsp_t       ( sbr_obi_rsp_t     ),
    .IdWidth         ( SbrObiCfg.IdWidth ),
    .WBANK_USE_MACRO ( 1'b1              )
  ) i_tops (
    .clk_i,
    .rst_ni,
    .obi_req_i        ( user_design_obi_req ),
    .obi_rsp_o        ( user_design_obi_rsp ),
    .adc_par_data_i   ( tops_adc_par_data_i   ),
    .adc_par_strobe_i ( tops_adc_par_strobe_i ),
    .adc_par_iq_i     ( tops_adc_par_iq_i     ),
    .adc_convst_o     ( tops_adc_convst_o     ),
    .adc_spi_sclk_o   ( tops_adc_spi_sclk_o   ),
    .adc_spi_cs_n_o   ( tops_adc_spi_cs_n_o   ),
    .adc_spi_miso_i   ( tops_adc_spi_miso_i   ),
    .irq_o            ( tops_irq              )
  );

  // Error Subordinate
  obi_err_sbr #(
    .ObiCfg      ( SbrObiCfg     ),
    .obi_req_t   ( sbr_obi_req_t ),
    .obi_rsp_t   ( sbr_obi_rsp_t ),
    .NumMaxTrans ( 1             ),
    .RspData     ( 32'hBADCAB1E  )
  ) i_user_err (
    .clk_i,
    .rst_ni,
    .testmode_i ( testmode_i         ),
    .obi_req_i  ( user_error_obi_req ),
    .obi_rsp_o  ( user_error_obi_rsp )
  );

endmodule
