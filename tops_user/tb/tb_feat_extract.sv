// tb_feat_extract.sv - feature extractor vs golden vectors (tv_adc -> tv_extract)
// +NSIG=<n> signals (4 frames each), +PERIOD=<clocks per sample> (default 100)
`timescale 1ns/1ps
module tb_feat_extract;
  int SAMPLE_PERIOD = 100;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;
  logic signed [15:0] s; logic v, f, l;
  logic [195:0] feat; logic done, ovr;
  feat_extract dut (.clk_i(clk), .rst_ni(rst_n), .smp_i(s), .smp_valid_i(v), .smp_first_i(f),
                    .smp_last_i(l), .feat_o(feat), .done_o(done), .overrun_o(ovr), .clear_i(1'b0));
  logic [15:0] adc_mem [0:204799];
  logic [6:0]  exp_mem [0:22399];
  int nsig, nframes, errors = 0, fidx = 0;
  always @(posedge clk_tb) if (done) begin
    for (int j = 0; j < 28; j++)
      if (feat[j*7 +: 7] !== exp_mem[fidx*28 + j]) begin
        errors++;
        if (errors < 12) $display("MISMATCH frame %0d feat %0d: got %0d exp %0d", fidx, j, feat[j*7+:7], exp_mem[fidx*28+j]);
      end
    fidx++;
  end
  initial begin
    if (!$value$plusargs("NSIG=%d", nsig)) nsig = 4;
    if (!$value$plusargs("PERIOD=%d", SAMPLE_PERIOD)) SAMPLE_PERIOD = 100;
    nframes = nsig * 4;
    $readmemh("data/tv/tv_adc.mem", adc_mem);
    $readmemh("data/tv/tv_extract.mem", exp_mem);
    v = 0; f = 0; l = 0; s = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);
    for (int n = 0; n < nframes * 256; n++) begin
      @(posedge clk_tb); s <= adc_mem[n]; v <= 1; f <= (n % 256 == 0); l <= (n % 256 == 255);
      @(posedge clk_tb); v <= 0; f <= 0; l <= 0;
      repeat (SAMPLE_PERIOD - 2) @(posedge clk_tb);
    end
    repeat (200) @(posedge clk_tb);
    $display("frames=%0d/%0d overrun=%0b", fidx, nframes, ovr);
    if (errors == 0 && fidx == nframes && !ovr) $display("TEST PASSED  (%0d frames, %0d features bit-exact)", fidx, fidx*28);
    else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
endmodule
