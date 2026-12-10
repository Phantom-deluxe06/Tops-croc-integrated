// tb_fe_corner.sv - Level-1 directed corner tests for feat_extract (self-checking).
// Data: model/gen_fe_corner.py (82 frames: DSP corner frames + constants, squares, tones, chirps, FSK/BPSK,
// bursts, noise, AM).  Runs:
//  R1 all frames @1 MSPS (period 100)          R2 same frames in shuffled order (frames must be independent)
//  R3 random sample gaps 36..120               R4 minimum period 35 -> exact, no overrun
//  R5 period 34 -> OVERRUN flagged             R6 clean recovery run after an overrun (reset-free)
//  R7 frame aborted by a new 'first' mid-frame R8 reset in the middle of a frame, then clean frame
//  R9 CR-1: clear_i clears the overrun flag; a drop in the same cycle as clear wins; clean frame afterwards
//  Monitors: done_o is a single-cycle pulse, one per frame; feat_o only changes together with done_o.
`timescale 1ns/1ps
module tb_fe_corner;
  localparam int NF = 82;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;
  logic signed [15:0] s; logic v, f, l;
  logic [195:0] feat; logic done, ovr; logic clr = 1'b0;
  feat_extract dut (.clk_i(clk), .rst_ni(rst_n), .smp_i(s), .smp_valid_i(v), .smp_first_i(f),
                    .smp_last_i(l), .feat_o(feat), .done_o(done), .overrun_o(ovr), .clear_i(clr));

  logic [15:0] smp_mem [0:NF*256-1];
  logic [6:0]  exp_mem [0:NF*28-1];
  string       names [0:NF-1];
  int order [0:NF-1];

  int errors = 0, checks = 0;
  task automatic check(input bit ok, input string msg);
    checks++;
    if (!ok) begin errors++; if (errors <= 25) $display("  FAIL: %s", msg); end
  endtask

  // ---- per-run checker ----
  bit chk_on = 0; int fidx = 0, done_cnt = 0;
  always @(posedge clk_tb) if (done) begin
    done_cnt++;
    if (chk_on) begin
      automatic int fr = order[fidx];
      for (int j = 0; j < 28; j++)
        check(feat[j*7 +: 7] === exp_mem[fr*28 + j],
              $sformatf("frame %0d (%s) feat %0d: got %0d exp %0d", fr, names[fr], j, feat[j*7+:7], exp_mem[fr*28+j]));
      fidx++;
    end
  end
  // protocol monitors
  logic done_prev = 0; logic [195:0] feat_prev = '0;
  always @(posedge clk_tb) begin
    if (done && done_prev) check(0, "done_o high for more than one cycle");
    if (feat !== feat_prev && !done && rst_n) check(0, "feat_o changed without done_o");
    done_prev <= done; feat_prev <= feat;
  end

  task automatic send(input int idx, input int i, input int period, input bit rnd);
    @(posedge clk_tb); s <= $signed(smp_mem[idx*256 + i]); v <= 1; f <= (i == 0); l <= (i == 255);
    @(posedge clk_tb); v <= 0; f <= 0; l <= 0;
    repeat ((rnd ? 36 + ($urandom % 85) : period) - 2) @(posedge clk_tb);
  endtask
  task automatic send_frame(input int idx, input int period, input bit rnd);
    for (int i = 0; i < 256; i++) send(idx, i, period, rnd);
  endtask
  task automatic run_all(input int period, input bit rnd, input bit shuffled);
    for (int k = 0; k < NF; k++) order[k] = shuffled ? (k*37 + 11) % NF : k;
    fidx = 0; chk_on = 1;
    for (int k = 0; k < NF; k++) send_frame(order[k], period, rnd);
    repeat (200) @(posedge clk_tb);
    chk_on = 0;
    check(fidx == NF, $sformatf("frames completed %0d exp %0d", fidx, NF));
  endtask
  task automatic do_reset; rst_n = 0; repeat (3) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb); done_cnt = 0; endtask

  initial begin
    $readmemh("data/corner/fe_smp.mem", smp_mem);
    $readmemh("data/corner/fe_exp.mem", exp_mem);
    begin int fd, id; string nm; fd = $fopen("data/corner/fe_names.txt", "r");
      while (!$feof(fd)) if ($fscanf(fd, "%d %s\n", id, nm) == 2) names[id] = nm; $fclose(fd); end
    v = 0; f = 0; l = 0; s = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);
    check(ovr === 1'b0 && feat === '0, "reset state: overrun 0, features 0");

    $display("R1: %0d frames @1 MSPS", NF);            run_all(100, 0, 0);  check(!ovr, "R1 no overrun");
    $display("R2: shuffled order");                    run_all(100, 0, 1);  check(!ovr, "R2 no overrun");
    $display("R3: random gaps 36..120");               run_all(100, 1, 0);  check(!ovr, "R3 no overrun");
    $display("R4: period 35 (minimum)");               do_reset(); run_all(35, 0, 0); check(!ovr, "R4 period 35 must not overrun");
    $display("R5: period 34 (too fast)");
    do_reset(); for (int k = 0; k < NF; k++) order[k] = k;
    chk_on = 0; send_frame(0, 34, 0); send_frame(1, 34, 0); repeat (200) @(posedge clk_tb);
    check(ovr === 1'b1, "R5 OVERRUN must be flagged at period 34");
    $display("R6: recovery after overrun (no reset)");
    // the last sample of a corrupted frame may have been dropped, so the extractor is mid-frame: next 'first' restarts it
    run_all(100, 0, 0);
    check(ovr === 1'b1, "R6 OVERRUN stays sticky until reset");

    $display("R7: frame aborted by a new first");
    do_reset(); for (int k = 0; k < NF; k++) order[k] = 40 + k % 10;
    for (int i = 0; i < 100; i++) send(3, i, 100, 0);          // frame 3 aborted after 100 samples
    fidx = 0; chk_on = 1; order[0] = 17;
    send_frame(17, 100, 0); repeat (200) @(posedge clk_tb); chk_on = 0;
    check(fidx == 1 && done_cnt == 1, $sformatf("R7 exactly one frame (fidx=%0d done_cnt=%0d)", fidx, done_cnt));

    $display("R8: reset in the middle of a frame");
    do_reset();
    for (int i = 0; i < 120; i++) send(5, i, 100, 0);
    rst_n = 0; repeat (3) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb); done_cnt = 0;
    check(feat === '0 && ovr === 1'b0, "R8 outputs cleared by reset");
    order[0] = 26; fidx = 0; chk_on = 1;
    send_frame(26, 100, 0); repeat (200) @(posedge clk_tb); chk_on = 0;
    check(fidx == 1 && done_cnt == 1, "R8 clean frame after reset");

    $display("R9: CR-1 clear input");
    do_reset();
    // early in a frame the extractor is quick (Hilbert delay line still filling), so cause the drop mid-frame
    for (int i = 0; i < 40; i++) send(0, i, 100, 0);
    send(0, 40, 5, 0); send(0, 41, 100, 0);                     // sample 41 arrives 5 clocks after 40 -> dropped
    check(ovr === 1'b1, "R9 overrun set by a dropped sample");
    @(posedge clk_tb) clr <= 1'b1; @(posedge clk_tb) clr <= 1'b0; @(posedge clk_tb);
    check(ovr === 1'b0, "R9 clear_i clears the overrun flag");
    send(0, 42, 5, 0);                                          // busy again; next sample dropped together with clear
    @(posedge clk_tb); s <= $signed(smp_mem[43]); v <= 1; clr <= 1'b1;
    @(posedge clk_tb); v <= 0; clr <= 1'b0; @(posedge clk_tb);
    check(ovr === 1'b1, "R9 a drop in the same cycle as clear keeps the flag set");
    repeat (100) @(posedge clk_tb);
    @(posedge clk_tb) clr <= 1'b1; @(posedge clk_tb) clr <= 1'b0; @(posedge clk_tb);
    check(ovr === 1'b0, "R9 second clear");
    order[0] = 30; fidx = 0; chk_on = 1; done_cnt = 0;
    send_frame(30, 100, 0); repeat (200) @(posedge clk_tb); chk_on = 0;
    check(fidx == 1 && done_cnt == 1 && ovr === 1'b0, "R9 clean, exact frame after clear (resync on 'first')");

    $display("------------------------------------------------------------");
    $display("checks = %0d, failures = %0d", checks, errors);
    if (errors == 0) $display("TEST PASSED  (feat_extract corner tests)"); else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
  initial begin #(300_000_000); $display("TEST FAILED  watchdog (300 ms)"); $finish; end
endmodule
