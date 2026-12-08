// ============================================================================
// sim_stub_SRAM1RW512x32.v - ONLY for quick checks WITHOUT the SAED32 PDK
// ----------------------------------------------------------------------------
// Copies the pin behaviour of SRAM1RW512x32 in
//   SAED32_EDK/lib/sram/verilog/saed32sram.v
// (read/write on rising CE, CSB/WEB/OEB active low, data after the edge).
// On the lab server DO NOT use this file: compile the real saed32sram.v.
// ============================================================================
module SRAM1RW512x32 (A, CE, WEB, OEB, CSB, I, O);
  input  [8:0]  A;
  input         CE, WEB, OEB, CSB;
  input  [31:0] I;
  output [31:0] O;
  reg    [31:0] memory [0:511];
  reg    [31:0] data_out;
  always @(posedge CE) if (!CSB &&  WEB) data_out = memory[A];
  always @(posedge CE) if (!CSB && !WEB) memory[A] = I;
  assign O = OEB ? 32'bz : data_out;
endmodule
