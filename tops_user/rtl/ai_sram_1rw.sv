// ============================================================================
// ai_sram_1rw.sv - Single-port 32-bit SRAM, switchable: SAED32 macro or flops
// ----------------------------------------------------------------------------
// TOPS AI-Acc, Phase 4.1
//
// One interface, two implementations, chosen by USE_MACRO:
//   USE_MACRO = 1 : SAED32 'SRAM1RW512x32' hard macros (lib/sram), one per
//                   512 words. Needs saed32sram.v in simulation and
//                   saed32sram_tt1p05v25c.db in DC.
//   USE_MACRO = 0 : plain register array -> DC builds it from DFF standard
//                   cells (lib/stdcell_rvt). Fallback if the macro flow
//                   gets stuck in PD.
//
// Timing (same for both, like any synchronous SRAM):
//   cycle N   : req_i=1, we_i, addr_i, wdata_i presented
//   edge N->N+1: write happens / read data is captured
//   cycle N+1 : rdata_o valid (read).  A write cycle leaves rdata_o unchanged.
//
// SAED32 macro pins (from saed32sram.v):
//   CE  = clock (rising edge)   CSB = chip select, active LOW
//   WEB = write enable, active LOW (1 = read)   OEB = output enable, active LOW
//   A[8:0] address, I[31:0] write data, O[31:0] read data. No byte enables.
// ============================================================================
module ai_sram_1rw #(
    parameter int NUM_WORDS = 1024,          // must be a multiple of 512 if USE_MACRO
    parameter bit USE_MACRO = 1'b1,
    localparam int AW = $clog2(NUM_WORDS)
) (
    input  logic          clk_i,
    input  logic          req_i,
    input  logic          we_i,
    input  logic [AW-1:0] addr_i,
    input  logic [31:0]   wdata_i,
    output logic [31:0]   rdata_o
);

  generate
    if (USE_MACRO) begin : g_macro
      // ----------------------------------------------------------------------
      // Bank of SRAM1RW512x32. Upper address bits select the macro.
      // ----------------------------------------------------------------------
      localparam int NB = NUM_WORDS / 512;
      localparam int BW = (NB > 1) ? $clog2(NB) : 1;

      logic [31:0]   bank_rdata [NB];
      logic [BW-1:0] bank_sel;
      logic [BW-1:0] bank_sel_q;     // which macro answered -> registered,
                                     // because its data appears next cycle

      if (NB > 1) begin : g_sel
        assign bank_sel = addr_i[AW-1:9];
      end else begin : g_nosel
        assign bank_sel = '0;
      end

      for (genvar b = 0; b < NB; b++) begin : g_bank
        SRAM1RW512x32 u_sram (
          .A   (addr_i[8:0]),
          .CE  (clk_i),
          .WEB (~we_i),
          .OEB (1'b0),                               // output always enabled
          .CSB (~(req_i && (bank_sel == BW'(b)))),   // only the addressed macro
          .I   (wdata_i),
          .O   (bank_rdata[b])
        );
      end

      always_ff @(posedge clk_i) begin
        if (req_i && !we_i) bank_sel_q <= bank_sel;
      end

      assign rdata_o = bank_rdata[bank_sel_q];

    end else begin : g_flops
      // ----------------------------------------------------------------------
      // Flip-flop fallback. No reset on purpose: memories are not reset,
      // and a reset on 32k bits would only waste area.
      // ----------------------------------------------------------------------
      logic [31:0] mem [NUM_WORDS];
      logic [31:0] rdata_q;

      always_ff @(posedge clk_i) begin
        if (req_i) begin
          if (we_i) mem[addr_i] <= wdata_i;
          else      rdata_q     <= mem[addr_i];
        end
      end

      assign rdata_o = rdata_q;
    end
  endgenerate

endmodule
