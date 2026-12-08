// ============================================================================
// ai_wbank.sv - AI-Acc weight bank: 1024 x 32 bits, CPU port + engine port
// ----------------------------------------------------------------------------
// TOPS AI-Acc, Phase 4.1
//
// What is stored (layout fixed by export_rtl.py, see ai_acc_pkg.sv):
//   word   0..479 : layer-0 weights, 4 INT8 per word (byte 0 = lowest index)
//   word 480..607 : layer-1 weights
//   word 608..627 : layer-2 weights
//   word 628..680 : 53 INT32 biases, one per word
//   word 681..1023: unused (room for a slightly bigger retrained network)
//
// Two users share ONE single-port SRAM:
//   * CPU    : writes the weight image at boot (and may read it back to check)
//   * engine : reads weights while computing
// Rule: the ENGINE ALWAYS WINS. A CPU request only gets 'cpu_gnt_o' in a
// cycle where the engine is not reading. This matches the OBI handshake:
// the bus simply waits (req high, gnt low) until the SRAM is free.
//
// Timing: request in cycle N -> data (and cpu_rvalid_o) in cycle N+1.
// cpu_rvalid_o also pulses after a write (OBI wants a response for writes).
// ============================================================================
module ai_wbank #(
    parameter bit USE_MACRO = 1'b1,
    parameter int NUM_WORDS = 1024,
    localparam int AW = $clog2(NUM_WORDS)
) (
    input  logic          clk_i,
    input  logic          rst_ni,

    // ---- CPU port (driven by the OBI wrapper) ----
    input  logic          cpu_req_i,
    input  logic          cpu_we_i,
    input  logic [AW-1:0] cpu_addr_i,
    input  logic [31:0]   cpu_wdata_i,
    output logic          cpu_gnt_o,
    output logic          cpu_rvalid_o,
    output logic [31:0]   cpu_rdata_o,

    // ---- engine port (read only, from mlp_engine) ----
    input  logic          eng_req_i,
    input  logic [AW-1:0] eng_addr_i,
    output logic [31:0]   eng_rdata_o      // valid the cycle after eng_req_i
);

  logic          req, we;
  logic [AW-1:0] addr;
  logic [31:0]   rdata;

  // ---- arbitration: engine first ----
  assign cpu_gnt_o = cpu_req_i && !eng_req_i;

  assign req  = eng_req_i || cpu_req_i;
  assign we   = !eng_req_i && cpu_we_i;
  assign addr = eng_req_i ? eng_addr_i : cpu_addr_i;

  ai_sram_1rw #(
    .NUM_WORDS (NUM_WORDS),
    .USE_MACRO (USE_MACRO)
  ) u_sram (
    .clk_i   (clk_i),
    .req_i   (req),
    .we_i    (we),
    .addr_i  (addr),
    .wdata_i (cpu_wdata_i),
    .rdata_o (rdata)
  );

  // ---- response to the CPU, one cycle after the grant ----
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) cpu_rvalid_o <= 1'b0;
    else         cpu_rvalid_o <= cpu_gnt_o;
  end

  assign cpu_rdata_o = rdata;
  assign eng_rdata_o = rdata;

endmodule
