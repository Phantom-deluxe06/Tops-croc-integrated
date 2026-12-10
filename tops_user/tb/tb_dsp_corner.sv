// tb_dsp_corner.sv - Level-1 directed corner tests for dsp_v2 (self-checking).
// Data from model/gen_dsp_corner.py (bit-exact golden).  Phases:
//  P1 all 44 corner frames at 1 MSPS, with register read-back of bands/AGC_SHIFT/PEAK per frame
//  P2 same frames with random sample gaps (100..160 clocks)  -> must be identical
//  P3 EN toggled low mid-frame -> samples ignored, frame still exact
//  P4 CLEAR mid-run -> counters/flags clear, next frame exact
//  P5 register-map behaviour (undefined read = 0, RO writes ignored, BAND_SEL, FRAME_CYC)
//  P6 forced overrun (sample every 8 clocks) -> sticky OVERRUN, no hang, CLEAR, clean recovery
//  P7 reset in the middle of processing -> clean restart
//  P8 CR-1: STATUS bit 4 shows fe_overrun_i, CTRL.CLEAR gives exactly one fe_clear_o pulse
`timescale 1ns/1ps
module tb_dsp_corner;
  localparam int NF = 44;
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
  logic fe_ovr = 1'b0, fe_clr; int clr_cnt = 0;
  logic rq, rw, rg, rv; logic [31:0] ra, rwd, rrd;

  dsp_v2 dut (.clk_i(clk), .rst_ni(rst_n), .sample_i(sample), .sample_valid_i(sv),
    .smp_o(smp_o), .smp_valid_o(smp_v), .smp_first_o(smp_f), .smp_last_o(smp_l),
    .bands_o(bands), .frame_done_o(fdone), .fe_overrun_i(fe_ovr), .fe_clear_o(fe_clr),
    .reg_req_i(rq), .reg_we_i(rw), .reg_addr_i(ra), .reg_wdata_i(rwd),
    .reg_gnt_o(rg), .reg_rvalid_o(rv), .reg_rdata_o(rrd));

  logic [15:0] smp_mem [0:NF*256-1];
  logic [6:0]  band_mem [0:NF*32-1];
  logic [3:0]  shift_mem [0:NF-1];
  logic [15:0] peak_mem [0:NF-1];
  string       names [0:NF-1];

  int errors = 0, checks = 0;
  task automatic check(input bit ok, input string msg);
    checks++;
    if (!ok) begin errors++; if (errors <= 25) $display("  FAIL: %s", msg); end
  endtask

  task automatic reg_wr(input [11:0] a, input [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 1; ra <= {20'd0,a}; rwd <= d;
    @(posedge clk_tb); rq <= 0; rw <= 0;
  endtask
  task automatic reg_rd(input [11:0] a, output [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 0; ra <= {20'd0,a};
    @(posedge clk_tb); rq <= 0;
    @(posedge clk_tb); d = rrd;
  endtask

  // ---------------- always-on monitors ----------------
  int smp_cnt = 0, first_cnt = 0, last_cnt = 0, fd_cnt = 0;
  always @(posedge clk_tb) begin
    if (smp_v) begin
      smp_cnt++;
      if (smp_o !== sample) check(0, "smp_o does not equal the accepted input sample");
    end
    if (smp_f) first_cnt++;
    if (smp_l) last_cnt++;
    if (fdone) fd_cnt++;
  end

  logic fe_clr_p = 1'b0;
  always @(posedge clk_tb) begin
    if (fe_clr) clr_cnt++;
    if (fe_clr && fe_clr_p) check(0, "fe_clear_o longer than one cycle");
    fe_clr_p <= fe_clr;
  end

  // ---------------- per-frame checker ----------------
  bit  chk_on = 0, rb_on = 0;
  int  exp_base = 0;          // index of expected frame #0 of this phase
  int  fidx = 0;              // frames seen in this phase
  always @(posedge clk_tb) if (fdone && chk_on) begin
    automatic int f = exp_base + fidx;
    for (int b = 0; b < 32; b++)
      check(bands[b*7 +: 7] === band_mem[f*32 + b],
            $sformatf("frame %0d (%s) band %0d: got %0d exp %0d", f, names[f], b, bands[b*7 +: 7], band_mem[f*32+b]));
    fidx++;
  end
  // register read-back of the frame that just finished (not used while streaming at overrun speed)
  always @(posedge clk_tb) if (fdone && rb_on) begin
    automatic int f; automatic logic [31:0] d;
    repeat (3) @(posedge clk_tb);
    f = exp_base + fidx - 1;
    reg_rd(12'h00C, d); check(d === {28'd0, shift_mem[f]}, $sformatf("frame %0d AGC_SHIFT got %0d exp %0d", f, d, shift_mem[f]));
    reg_rd(12'h010, d); check(d === {16'd0, peak_mem[f]},  $sformatf("frame %0d PEAK got %0d exp %0d", f, d, peak_mem[f]));
    for (int b = 0; b < 32; b++) begin
      reg_wr(12'h018, b); reg_rd(12'h01C, d);
      check(d === {25'd0, band_mem[f*32+b]}, $sformatf("frame %0d BAND_DATA[%0d] got %0d exp %0d", f, b, d, band_mem[f*32+b]));
    end
  end

  // ---------------- stream helpers ----------------
  task automatic send(input int idx, input int period);
    @(posedge clk_tb); sample <= $signed(smp_mem[idx]); sv <= 1;
    @(posedge clk_tb); sv <= 0;
    repeat (period - 2) @(posedge clk_tb);
  endtask
  task automatic send_frames(input int first, input int count, input int period, input bit rnd);
    for (int f = first; f < first + count; f++)
      for (int i = 0; i < 256; i++)
        send(f*256 + i, rnd ? 100 + ($urandom % 61) : period);
  endtask
  task automatic drain; repeat (30000) @(posedge clk_tb); endtask
  task automatic phase_begin(input int base);
    fidx = 0; exp_base = base; chk_on = 1;
  endtask
  task automatic phase_end; chk_on = 0; rb_on = 0; endtask

  logic [31:0] rd;
  int bank_pad;
  initial begin
    $readmemh("data/corner/dsp_smp.mem", smp_mem);
    $readmemh("data/corner/dsp_bands.mem", band_mem);
    $readmemh("data/corner/dsp_shift.mem", shift_mem);
    $readmemh("data/corner/dsp_peak.mem", peak_mem);
    begin int fd, id; string nm; fd = $fopen("data/corner/dsp_names.txt", "r");
      while (!$feof(fd)) if ($fscanf(fd, "%d %s\n", id, nm) == 2) names[id] = nm; $fclose(fd); end
    sv = 0; sample = 0; rq = 0; rw = 0; ra = 0; rwd = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);

    // ---- reset values ----
    reg_rd(12'h000, rd); check(rd === 0, "CTRL reset value");
    reg_rd(12'h004, rd); check(rd[3:2] === 2'b00 && rd[0] === 1'b0, "STATUS reset value (no flags, idle)");
    reg_rd(12'h008, rd); check(rd === 0, "FRAME_COUNT reset value");
    // samples while EN=0 are ignored
    for (int i = 0; i < 20; i++) send(300 + i, 10);
    check(smp_cnt == 0, "samples accepted while EN=0");

    // ================= P1: all corner frames =================
    $display("P1: %0d corner frames @1 MSPS with register read-back", NF);
    reg_wr(12'h000, 32'h1);
    phase_begin(0); rb_on = 1;
    send_frames(0, NF, 100, 0);
    drain; phase_end();
    check(fidx == NF, $sformatf("P1 frames done %0d exp %0d", fidx, NF));
    check(smp_cnt == NF*256 && first_cnt == NF && last_cnt == NF, "P1 forward-stream counts");
    reg_rd(12'h008, rd); check(rd === NF, "P1 FRAME_COUNT");
    reg_rd(12'h004, rd); check(rd[3] === 1'b0, "P1 no overrun at 1 MSPS"); check(rd[2] === 1'b1, "P1 FRAME_DONE sticky set");
    reg_rd(12'h014, rd); $display("   FRAME_CYC = %0d", rd); check(rd > 2000 && rd < 25600, "FRAME_CYC in range");

    // ================= P2: random gaps =================
    $display("P2: same frames, random sample gaps");
    phase_begin(0);
    send_frames(0, NF, 0, 1);
    drain; phase_end();
    check(fidx == NF, $sformatf("P2 frames done %0d exp %0d", fidx, NF));

    // ================= P3: EN toggled mid-frame =================
    $display("P3: EN low mid-frame");
    begin int cnt_before; phase_begin(8);                    // frame 8 = sine bin 10
      for (int i = 0; i < 100; i++) send(8*256 + i, 100);
      reg_wr(12'h000, 32'h0);
      cnt_before = smp_cnt;
      for (int i = 0; i < 50; i++) send(8*256 + 7 + i, 100);   // junk, must be ignored
      check(smp_cnt == cnt_before, "P3 samples accepted while EN=0");
      reg_rd(12'h000, rd); check(rd[0] === 1'b0, "P3 CTRL.EN reads 0");
      reg_wr(12'h000, 32'h1);
      for (int i = 100; i < 256; i++) send(8*256 + i, 100);
      drain; phase_end();
      check(fidx == 1, $sformatf("P3 frames done %0d exp 1", fidx));
    end

    // ================= P4: CLEAR mid-run =================
    $display("P4: CLEAR");
    phase_begin(10);
    send_frames(10, 1, 100, 0);
    drain;
    reg_wr(12'h000, 32'h3);                              // EN + CLEAR
    reg_rd(12'h008, rd); check(rd === 0, "P4 FRAME_COUNT after CLEAR");
    reg_rd(12'h004, rd); check(rd[3:2] === 2'b00, "P4 sticky flags after CLEAR");
    reg_rd(12'h000, rd); check(rd[1:0] === 2'b01, "P4 CTRL.CLEAR self-clears, EN stays");
    chk_on = 1; fidx = 0; exp_base = 11;
    send_frames(11, 1, 100, 0);
    drain; phase_end();
    reg_rd(12'h008, rd); check(rd === 1, "P4 FRAME_COUNT counts again after CLEAR");
    check(fidx == 1, "P4 frame after CLEAR");

    // ================= P5: register map =================
    $display("P5: register map");
    reg_rd(12'h020, rd); check(rd === 0, "undefined offset 0x20 reads 0");
    reg_rd(12'hFFC, rd); check(rd === 0, "undefined offset 0xFFC reads 0");
    begin logic [31:0] fc; reg_rd(12'h008, fc);
      reg_wr(12'h008, 32'h1234); reg_wr(12'h004, 32'hF); reg_wr(12'h014, 32'h55); reg_wr(12'h01C, 32'h7F);
      reg_rd(12'h008, rd); check(rd === fc, "write to RO FRAME_COUNT ignored");
      reg_rd(12'h004, rd); check(rd[3] === 1'b0, "write of 0xF to RO STATUS must not set OVERRUN");
    end
    reg_wr(12'h018, 32'hFFFF_FFE5); reg_rd(12'h018, rd); check(rd === 5, "BAND_SEL keeps only 5 bits");
    reg_wr(12'h018, 32'd31); reg_rd(12'h018, rd); check(rd === 31, "BAND_SEL = 31");
    reg_rd(12'h014, rd); check(rd === 32'd2689, $sformatf("FRAME_CYC deterministic got %0d exp 2689", rd));

    // ================= P6: forced overrun =================
    $display("P6: forced overrun (sample every 8 clocks)");
    phase_begin(0); chk_on = 0;
    send_frames(10, 6, 8, 0);                            // frame = 2048 clk < 2689 clk processing
    drain;
    reg_rd(12'h004, rd); check(rd[3] === 1'b1, "P6 OVERRUN sticky set");
    reg_rd(12'h004, rd); check(rd[0] === 1'b0, "P6 DSP returned to idle (no hang)");
    reg_wr(12'h000, 32'h3);
    reg_rd(12'h004, rd); check(rd[3] === 1'b0, "P6 OVERRUN cleared by CLEAR");
    // finish any partially collected frame so the recovery run starts on a frame boundary
    bank_pad = 0;
    while (dut.wr_idx_q != 0 && bank_pad < 300) begin send(0, 100); bank_pad++; end
    drain;
    $display("   recovery run (aligned after %0d padding samples)", bank_pad);
    chk_on = 0; fidx = 0;
    reg_wr(12'h000, 32'h3);
    phase_begin(0);
    send_frames(0, 6, 100, 0);
    drain; phase_end();
    check(fidx == 6, $sformatf("P6 recovery frames done %0d exp 6", fidx));
    reg_rd(12'h004, rd); check(rd[3] === 1'b0, "P6 no overrun in recovery run");

    // ================= P7: reset mid-processing =================
    $display("P7: reset while processing");
    phase_begin(16); chk_on = 0;
    send_frames(16, 1, 20, 0);                           // fast frame, then processing starts
    wait (dut.pstate_q != 0);
    repeat (500) @(posedge clk_tb);
    rst_n = 0; repeat (3) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb);
    reg_rd(12'h000, rd); check(rd === 0, "P7 CTRL after reset");
    reg_rd(12'h008, rd); check(rd === 0, "P7 FRAME_COUNT after reset");
    reg_rd(12'h004, rd); check(rd[3:0] === 4'b0000 || rd[3:2] === 2'b00, "P7 STATUS flags after reset");
    drain;
    reg_wr(12'h000, 32'h1);
    phase_begin(17);
    send_frames(17, 3, 100, 0);
    drain; phase_end();
    check(fidx == 3, $sformatf("P7 frames after reset %0d exp 3", fidx));

    // ================= P8: CR-1 =================
    $display("P8: CR-1 FE_OVERRUN in STATUS bit 4");
    reg_rd(12'h004, rd); check(rd[4] === 1'b0, "P8 STATUS.FE_OVERRUN 0 while the extractor flag is 0");
    fe_ovr = 1'b1;
    reg_rd(12'h004, rd); check(rd[4] === 1'b1, "P8 STATUS.FE_OVERRUN follows the extractor flag");
    check(rd[3] === 1'b0, "P8 FE_OVERRUN does not touch the DSP OVERRUN bit");
    clr_cnt = 0;
    reg_wr(12'h000, 32'h1);                                 // EN only
    reg_wr(12'h018, 32'h2);                                 // bit 1 set, but not the CTRL register
    reg_rd(12'h000, rd);
    check(clr_cnt == 0, "P8 no clear pulse without CTRL.CLEAR");
    reg_wr(12'h000, 32'h3);                                 // EN | CLEAR
    repeat (2) @(posedge clk_tb);
    check(clr_cnt == 1, $sformatf("P8 CTRL.CLEAR gives exactly one fe_clear_o pulse (got %0d)", clr_cnt));
    fe_ovr = 1'b0;                                          // (the extractor clears its flag on that pulse)
    reg_rd(12'h004, rd); check(rd[4] === 1'b0, "P8 STATUS.FE_OVERRUN back to 0");

    $display("------------------------------------------------------------");
    $display("checks = %0d, failures = %0d", checks, errors);
    if (errors == 0) $display("TEST PASSED  (dsp_v2 corner tests)");
    else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
  initial begin #(150_000_000); $display("TEST FAILED  watchdog (150 ms)"); $finish; end
endmodule
