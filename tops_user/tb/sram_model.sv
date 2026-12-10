// behavioural stand-in for the SAED32 SRAM1RW512x32 macro (simulation only; synthesis uses the real macro)
module SRAM1RW512x32(input logic CE, input logic [8:0] A, input logic WEB, input logic OEB, input logic CSB, input logic [31:0] I, output logic [31:0] O);
  logic [31:0] m [0:511]; logic [31:0] q;
  always_ff @(posedge CE) if (!CSB) begin if (!WEB) m[A] <= I; else q <= m[A]; end
  assign O = OEB ? '0 : q;
endmodule
