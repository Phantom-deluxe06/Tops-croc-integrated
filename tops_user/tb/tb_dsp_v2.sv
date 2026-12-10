// tb_dsp_v2.sv - checks dsp_v2 against the golden vectors (data/tv).
// Streams 1 sample per SAMPLE_PERIOD clocks (default 100 = 1 MSPS at 100 MHz),
// frames back-to-back with NO gaps. Compares all 32 bands of every frame.
// +NSIG=<n> number of test signals (4 frames each), default 4.
`timescale 1ns/1ps
module tb_dsp_v2;
  int SAMPLE_PERIOD = 100;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;

  logic signed [15:0] sample; logic sv;
  logic signed [15:0] smp_o; logic smp_v, smp_f, smp_l;
  logic [223:0] bands; logic fdone;
  logic rq, rw, rg, rv; logic [31:0] ra, rwd, rrd;

  dsp_v2 dut (.clk_i(clk), .rst_ni(rst_n), .sample_i(sample), .sample_valid_i(sv),
    .smp_o(smp_o), .smp_valid_o(smp_v), .smp_first_o(smp_f), .smp_last_o(smp_l),
    .bands_o(bands), .frame_done_o(fdone), .fe_overrun_i(1'b0), .fe_clear_o(),
    .reg_req_i(rq), .reg_we_i(rw), .reg_addr_i(ra), .reg_wdata_i(rwd),
    .reg_gnt_o(rg), .reg_rvalid_o(rv), .reg_rdata_o(rrd));

  logic [15:0] adc_mem [0:204799];
  logic [6:0]  exp_mem [0:25599];
  int nsig, errors = 0, frames_checked = 0, fidx = 0, nframes, first_cnt = 0, last_cnt = 0, smp_cnt = 0;

  task automatic reg_wr(input [11:0] a, input [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 1; ra <= {20'd0,a}; rwd <= d;
    @(posedge clk_tb); rq <= 0; rw <= 0;
  endtask
  task automatic reg_rd(input [11:0] a, output [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 0; ra <= {20'd0,a};
    @(posedge clk_tb); rq <= 0;
    @(posedge clk_tb); d = rrd;
  endtask

  // output checker: every frame_done compares against the next expected frame
  always @(posedge clk_tb) begin
    if (smp_v) smp_cnt++;
    if (smp_f) first_cnt++;
    if (smp_l) last_cnt++;
    if (fdone) begin
      for (int b = 0; b < 32; b++)
        if (bands[b*7 +: 7] !== exp_mem[fidx*32 + b]) begin
          errors++;
          if (errors < 10) $display("MISMATCH frame %0d band %0d: got %0d exp %0d",
                                    fidx, b, bands[b*7 +: 7], exp_mem[fidx*32+b]);
        end
      fidx++; frames_checked++;
    end
  end

  logic [31:0] rd;
  initial begin
    if (!$value$plusargs("NSIG=%d", nsig)) nsig = 4;
    if (!$value$plusargs("PERIOD=%d", SAMPLE_PERIOD)) SAMPLE_PERIOD = 100;
    nframes = nsig * 4;
    $readmemh("data/tv/tv_adc.mem", adc_mem);
    $readmemh("data/tv/tv_bands.mem", exp_mem);
    sv = 0; sample = 0; rq = 0; rw = 0; ra = 0; rwd = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);
    reg_wr(12'h000, 32'h1);                         // EN
    for (int n = 0; n < nframes * 256; n++) begin
      @(posedge clk_tb); sample <= adc_mem[n]; sv <= 1;
      @(posedge clk_tb); sv <= 0;
      repeat (SAMPLE_PERIOD - 2) @(posedge clk_tb);
    end
    repeat (20000) @(posedge clk_tb);                  // let the last frame finish
    reg_rd(12'h008, rd); $display("FRAME_COUNT = %0d", rd);
    reg_rd(12'h014, rd); $display("FRAME_CYC   = %0d cycles (budget 25600)", rd);
    reg_rd(12'h004, rd); $display("STATUS      = 0x%0h (bit3 = overrun)", rd);
    $display("smp fwd=%0d first=%0d last=%0d (exp %0d/%0d/%0d)", smp_cnt, first_cnt, last_cnt,
             nframes*256, nframes, nframes);
    if (errors == 0 && frames_checked == nframes && first_cnt == nframes && last_cnt == nframes)
      $display("TEST PASSED  (%0d frames, %0d bands bit-exact)", frames_checked, frames_checked*32);
    else $display("TEST FAILED  errors=%0d frames_checked=%0d/%0d", errors, frames_checked, nframes);
    $finish;
  end
endmodule
