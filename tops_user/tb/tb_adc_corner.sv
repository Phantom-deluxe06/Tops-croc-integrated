// tb_adc_corner.sv - Level-1 directed corner tests for adc_adapter (self-checking).
// Independent SV model of the sample conversion (offset flip, sign extend, align to 14 bit).
//  R0 register reset values, clamping (WIDTH 8..16, FRAME_LEN 8..24, SCLK_DIV >= 2, CONVST_W >= 1), RO writes, undefined reads
//  R1 parallel: every WIDTH 8..16 x two's complement / offset binary x rising / falling strobe, corner words
//  R2 parallel: interleaved I/Q stream, IQ_SEL = 0 and 1      R3 parallel: EN = 0 ignores strobes
//  R4 parallel: convst period (RATE_DIV+1) and width (CONVST_W) for 5 settings, then convst-driven capture
//  R5 SPI: 4 modes x 8 (WIDTH, FRAME_LEN, SCLK_DIV) combos, junk in trailing frame bits, random MISO outside CS.
//     Monitor: SCLK idles at CPOL while CS high, exactly 2*FRAME_LEN SCLK edges per frame, half period = SCLK_DIV clocks
//  R6 SPI + convst (3 widths)   R7 rate too fast -> MISSED flag, samples still correct, FLUSH clears it
//  R8 EN dropped in the middle of an SPI frame -> CS/SCLK return to idle, no sample, clean restart
//  R9 reset in the middle of an SPI frame -> pins idle, registers at reset values, clean restart
//  R10 CR-2: FRAME_LEN < WIDTH -> the adapter uses max(FRAME_LEN, WIDTH) bits per frame, samples exact, SPI_CFG reads back as written
`timescale 1ns/1ps
module tb_adc_corner;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;
  logic [15:0] par_data = 0; logic par_strobe = 0, par_iq = 0, miso = 0;
  logic convst, sclk, cs_n;
  logic signed [15:0] smp; logic smp_v;
  logic rq = 0, rw = 0, rg, rv; logic [31:0] ra = 0, rwd = 0, rrd;

  adc_adapter dut (.clk_i(clk), .rst_ni(rst_n), .par_data_i(par_data), .par_strobe_i(par_strobe),
    .par_iq_i(par_iq), .convst_o(convst), .spi_sclk_o(sclk), .spi_cs_n_o(cs_n), .spi_miso_i(miso),
    .sample_o(smp), .sample_valid_o(smp_v), .reg_req_i(rq), .reg_we_i(rw), .reg_addr_i(ra),
    .reg_wdata_i(rwd), .reg_gnt_o(rg), .reg_rvalid_o(rv), .reg_rdata_o(rrd));

  int errors = 0, checks = 0;
  task automatic check(input bit ok, input string msg);
    checks++;
    if (!ok) begin errors++; if (errors <= 30) $display("  FAIL: %s", msg); end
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

  // ---------------- configuration of the current run ----------------
  int W = 14, FL = 16, CPOL = 0, CPHA = 0, DIV = 2; bit OFF = 0;
  int exp_q [$], got_q [$];
  always @(posedge clk_tb) if (smp_v) got_q.push_back(int'($signed(smp)));
  logic smp_v_p = 0;
  always @(posedge clk_tb) begin if (smp_v && smp_v_p) check(0, "sample_valid_o longer than 1 cycle"); smp_v_p <= smp_v; end

  // independent conversion model
  function automatic int conv(input int raw, input int w, input bit off);
    int v;
    v = raw & ((1 << w) - 1);
    if (off) v = v ^ (1 << (w - 1));
    if (v >= (1 << (w - 1))) v = v - (1 << w);
    if (w < 14) v = v * (1 << (14 - w));
    else if (w > 14) v = v >>> (w - 14);
    return v;
  endfunction
  // k-th corner word for width W
  int widx = 0;
  function automatic int rawval(input int k);
    int m; m = (1 << W) - 1;
    case (k % 12)
      0: return 0;               1: return 1;              2: return m;
      3: return 1 << (W - 1);    4: return (1 << (W - 1)) - 1;   5: return (1 << (W - 1)) | 1;
      6: return m - 1;           7: return 32'h5555 & m;   8: return 32'hAAAA & m;
      default: return $urandom & m;
    endcase
  endfunction

  // ---------------- SPI slave model ----------------
  bit spi_slave_on = 0; int ec = 0, cur_raw = 0; logic [23:0] frame;
  always @(negedge cs_n) if (spi_slave_on) begin
    cur_raw = rawval(widx); widx++;
    frame = (24'(cur_raw) << (FL - W)) | (24'($urandom) & ((24'd1 << (FL - W)) - 24'd1));   // junk after the sample
    ec = 0;
    if (CPHA == 0) miso = frame[FL-1];
  end
  always @(sclk) if (!cs_n && spi_slave_on) begin
    if (CPHA == 0 && (ec % 2) == 1) begin int k; k = (ec + 1) / 2; if (k < FL) miso = frame[FL-1-k]; end
    if (CPHA == 1 && (ec % 2) == 0) begin int k; k = ec / 2;       if (k < FL) miso = frame[FL-1-k]; end
    ec++;
  end
  always @(posedge cs_n) if (spi_slave_on) begin
    if (ec == 2*FL) exp_q.push_back(conv(cur_raw, W, OFF));   // only complete frames produce a sample
    miso = $urandom;                                           // garbage outside CS
  end

  // ---------------- SPI pin-protocol monitor (sampled on the falling clock edge) ----------------
  bit mon_spi = 0; int tog = 0, hcnt = 0, mon_frames = 0; logic sclk_p = 0, csn_p = 1;
  always @(negedge clk) begin
    if (mon_spi) begin
      if (!cs_n) begin
        hcnt++;
        if (sclk !== sclk_p) begin
          if (tog > 0 && hcnt != DIV) check(0, $sformatf("SCLK half period %0d clocks, exp %0d", hcnt, DIV));
          hcnt = 0; tog++;
        end
      end else begin
        if (!csn_p) begin
          if (tog != 2*FL) check(0, $sformatf("%0d SCLK edges in a frame, exp %0d", tog, 2*FL));
          mon_frames++;
        end
        if (sclk !== CPOL[0]) check(0, $sformatf("SCLK = %0b while CS high, exp CPOL = %0d", sclk, CPOL));
        tog = 0; hcnt = 0;
      end
    end
    sclk_p = sclk; csn_p = cs_n;
  end

  // ---------------- convst monitor ----------------
  int cw = 0, cper = 0; int cw_q [$], cp_q [$]; bit c_first = 1; logic cv_p = 0;
  always @(negedge clk) begin
    cper++;
    if (convst) cw++;
    if (convst && !cv_p) begin if (!c_first) cp_q.push_back(cper); c_first = 0; cper = 0; end
    if (!convst && cv_p) begin cw_q.push_back(cw); cw = 0; end
    cv_p = convst;
  end
  task automatic conv_mon_reset; cw_q.delete(); cp_q.delete(); c_first = 1; cw = 0; cper = 0; endtask
  task automatic check_convst(input string tag, input int width, input int period);
    check(cw_q.size() >= 3, $sformatf("%s: only %0d convst pulses", tag, cw_q.size()));
    foreach (cw_q[i]) if (cw_q[i] != width)  check(0, $sformatf("%s: convst width %0d exp %0d", tag, cw_q[i], width));
    foreach (cp_q[i]) if (cp_q[i] != period) check(0, $sformatf("%s: convst period %0d exp %0d", tag, cp_q[i], period));
  endtask

  // ---------------- parallel ADC model ----------------
  task automatic par_send(input int raw, input bit iq, input bit expect_it);
    @(negedge clk); par_data = 16'(raw); par_iq = iq;
    repeat (3) @(negedge clk); par_strobe = ~par_strobe;    // active edge (idle level = STROBE_FALL)
    repeat (6) @(negedge clk); par_strobe = ~par_strobe;    // back to idle
    repeat (6) @(negedge clk);
    if (expect_it) exp_q.push_back(conv(raw, W, OFF));
  endtask
  bit auto_par = 0;
  always @(posedge convst) if (auto_par) begin repeat (8) @(negedge clk); par_send(rawval(widx), 0, 1); widx++; end

  task automatic par_cfg(input int w, input bit off, input bit fall, input bit iqsel);
    reg_wr(12'h000, 0);
    W = w; OFF = off;
    @(negedge clk); par_strobe = fall; repeat (6) @(posedge clk_tb);
    reg_wr(12'h004, w);
    reg_wr(12'h000, 32'h11 | (off << 2) | (iqsel << 3) | (fall << 6));   // FLUSH + EN + options
    exp_q.delete(); got_q.delete(); widx = 0;
  endtask

  // compare samples, SAMPLE_CNT and LAST_SAMPLE
  task automatic cmp(input string tag);
    logic [31:0] d; int n;
    check(got_q.size() == exp_q.size(), $sformatf("%s: got %0d samples, exp %0d", tag, got_q.size(), exp_q.size()));
    n = (got_q.size() < exp_q.size()) ? got_q.size() : exp_q.size();
    for (int i = 0; i < n; i++)
      check(got_q[i] == exp_q[i], $sformatf("%s: sample %0d got %0d exp %0d", tag, i, got_q[i], exp_q[i]));
    reg_rd(12'h014, d); check(d == got_q.size(), $sformatf("%s: SAMPLE_CNT %0d exp %0d", tag, d, got_q.size()));
    if (exp_q.size() > 0) begin
      reg_rd(12'h018, d); check($signed(d) == exp_q[exp_q.size()-1], $sformatf("%s: LAST_SAMPLE %0d exp %0d", tag, $signed(d), exp_q[exp_q.size()-1]));
    end
  endtask

  // ---------------- SPI run ----------------
  task automatic spi_run(input string tag, input int w, input int fl, input int div, input int cpol, input int cpha,
                         input bit off, input int nsmp, input bit conv_en = 0, input int convw = 4,
                         input int rate = -1, input bit exp_missed = 0);
    logic [31:0] d; int r;
    reg_wr(12'h000, 0); repeat (5) @(posedge clk_tb);
    W = w; FL = (fl < w) ? w : fl;                          // CR-2: effective frame length = max(FRAME_LEN, WIDTH)
    DIV = div; CPOL = cpol; CPHA = cpha; OFF = off;
    r = (rate >= 0) ? rate : (2*FL + 4)*div + 30 + (conv_en ? convw : 0);   // FL = effective frame length (CR-2)
    reg_wr(12'h004, w); reg_wr(12'h008, r); reg_wr(12'h00C, (div << 8) | (fl << 2) | (cpha << 1) | cpol); reg_wr(12'h01C, convw);
    reg_wr(12'h000, 32'h2);                                    // SPI mode, EN=0: SCLK settles to the new CPOL
    repeat (5) @(posedge clk_tb);
    exp_q.delete(); got_q.delete(); conv_mon_reset(); widx = 0; mon_frames = 0;
    spi_slave_on = 1; mon_spi = 1;
    reg_wr(12'h000, 32'h13 | (off << 2) | (conv_en << 5));    // FLUSH + EN + SPI
    repeat (nsmp * (r + 1)) @(posedge clk_tb);
    @(posedge cs_n); reg_wr(12'h000, 32'h2);                   // stop between frames
    repeat (20) @(posedge clk_tb);
    spi_slave_on = 0; mon_spi = 0;
    // with MISSED a frame only starts on every 2nd/3rd tick, so fewer samples are expected
    check(got_q.size() >= (exp_missed ? 3 : nsmp - 1), $sformatf("%s: too few samples (%0d)", tag, got_q.size()));
    cmp(tag);
    reg_rd(12'h010, d); check(d[2] === exp_missed, $sformatf("%s: MISSED = %0b exp %0b", tag, d[2], exp_missed));
    if (conv_en && !exp_missed) check_convst(tag, convw, r + 1);
  endtask

  logic [31:0] rd;
  initial begin
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb);

    // ================= R0 =================
    $display("R0: registers");
    reg_rd(12'h000, rd); check(rd === 0, "CTRL reset");
    reg_rd(12'h004, rd); check(rd === 14, "WIDTH reset 14");
    reg_rd(12'h008, rd); check(rd === 99, "RATE_DIV reset 99");
    reg_rd(12'h00C, rd); check(rd === ((2 << 8) | (16 << 2)), $sformatf("SPI_CFG reset 0x%0h", rd));
    reg_rd(12'h010, rd); check(rd === 0, "STATUS reset");
    reg_rd(12'h014, rd); check(rd === 0, "SAMPLE_CNT reset");
    reg_rd(12'h018, rd); check(rd === 0, "LAST_SAMPLE reset");
    reg_rd(12'h01C, rd); check(rd === 4, "CONVST_W reset 4");
    reg_rd(12'h020, rd); check(rd === 0, "undefined 0x20 reads 0");
    reg_rd(12'hFFC, rd); check(rd === 0, "undefined 0xFFC reads 0");
    reg_wr(12'h004, 0);  reg_rd(12'h004, rd); check(rd === 8,  "WIDTH 0 clamps to 8");
    reg_wr(12'h004, 7);  reg_rd(12'h004, rd); check(rd === 8,  "WIDTH 7 clamps to 8");
    reg_wr(12'h004, 17); reg_rd(12'h004, rd); check(rd === 16, "WIDTH 17 clamps to 16");
    reg_wr(12'h004, 31); reg_rd(12'h004, rd); check(rd === 16, "WIDTH 31 clamps to 16");
    reg_wr(12'h004, 11); reg_rd(12'h004, rd); check(rd === 11, "WIDTH 11 kept");
    reg_wr(12'h00C, (0 << 8) | (4 << 2));  reg_rd(12'h00C, rd); check(rd[15:8] === 2 && rd[6:2] === 8, "SCLK_DIV 0 -> 2, FRAME_LEN 4 -> 8");
    reg_wr(12'h00C, (1 << 8) | (31 << 2) | 3); reg_rd(12'h00C, rd); check(rd[15:8] === 2 && rd[6:2] === 24 && rd[1:0] === 3, "SCLK_DIV 1 -> 2, FRAME_LEN 31 -> 24, CPOL/CPHA kept");
    reg_wr(12'h00C, (255 << 8) | (20 << 2)); reg_rd(12'h00C, rd); check(rd[15:8] === 255 && rd[6:2] === 20, "SCLK_DIV 255, FRAME_LEN 20 kept");
    reg_wr(12'h01C, 0); reg_rd(12'h01C, rd); check(rd === 1, "CONVST_W 0 clamps to 1");
    reg_wr(12'h008, 32'hFFFF_1234); reg_rd(12'h008, rd); check(rd === 32'h1234, "RATE_DIV keeps 16 bits");
    reg_wr(12'h010, 32'hFF); reg_wr(12'h014, 32'h55); reg_wr(12'h018, 32'h66);
    reg_rd(12'h010, rd); check(rd === 0, "STATUS write ignored");
    reg_rd(12'h014, rd); check(rd === 0, "SAMPLE_CNT write ignored");
    reg_rd(12'h018, rd); check(rd === 0, "LAST_SAMPLE write ignored");
    reg_wr(12'h000, 32'h7E); reg_rd(12'h000, rd); check(rd === 32'h6E, "CTRL: FLUSH reads 0, other bits kept");
    reg_wr(12'h000, 0);

    // ================= R1 =================
    $display("R1: parallel, widths 8..16 x format x edge");
    for (int w = 8; w <= 16; w++)
      for (int off = 0; off < 2; off++) begin
        bit fall; fall = (w + off) % 2;
        par_cfg(w, off, fall, 0);
        for (int k = 0; k < 14; k++) par_send(rawval(k), 0, 1);
        repeat (10) @(posedge clk_tb);
        cmp($sformatf("R1 par W%0d off%0d fall%0d", w, off, fall));
      end

    // ================= R2 =================
    $display("R2: interleaved I/Q");
    for (int sel = 0; sel < 2; sel++) begin
      par_cfg(14, 0, 0, sel);
      for (int k = 0; k < 24; k++) par_send(rawval(k), k % 2, (k % 2) == sel);
      repeat (10) @(posedge clk_tb);
      cmp($sformatf("R2 IQ_SEL=%0d", sel));
    end

    // ================= R3 =================
    $display("R3: EN = 0");
    par_cfg(14, 0, 0, 0);
    par_send(rawval(1), 0, 1); par_send(rawval(2), 0, 1);
    reg_wr(12'h000, 0);
    for (int k = 0; k < 6; k++) par_send(rawval(k), 0, 0);
    repeat (10) @(posedge clk_tb);
    cmp("R3 strobes ignored while EN=0");

    // ================= R4 =================
    $display("R4: convst timing");
    begin int rates [5] = '{9, 9, 99, 99, 1000}; int widths [5] = '{1, 4, 4, 50, 8};
      for (int i = 0; i < 5; i++) begin
        reg_wr(12'h000, 0); reg_wr(12'h008, rates[i]); reg_wr(12'h01C, widths[i]);
        par_cfg(14, 0, 0, 0); reg_wr(12'h000, 32'h21);       // EN + CONVST_EN (parallel)
        conv_mon_reset();
        repeat (6 * (rates[i] + 1)) @(posedge clk_tb);
        @(negedge convst); @(posedge clk_tb);                    // stop right after a pulse, never in the middle of one
        reg_wr(12'h000, 0); repeat (60) @(posedge clk_tb);
        check_convst($sformatf("R4 rate %0d width %0d", rates[i], widths[i]), widths[i], rates[i] + 1);
        check(got_q.size() == 0, "R4 no samples without strobes");
      end
    end
    $display("R4b: convst-driven capture");
    reg_wr(12'h008, 99); reg_wr(12'h01C, 4);
    par_cfg(12, 1, 0, 0); auto_par = 1;
    reg_wr(12'h000, 32'h25);                                   // EN + offset + CONVST_EN
    repeat (20 * 100) @(posedge clk_tb);
    auto_par = 0; repeat (60) @(posedge clk_tb);                 // let the ADC finish answering the last convst
    reg_wr(12'h000, 0); repeat (40) @(posedge clk_tb);
    check(exp_q.size() >= 18, $sformatf("R4b %0d convst-driven samples", exp_q.size()));
    cmp("R4b convst capture");

    // ================= R5 =================
    $display("R5: SPI 4 modes x 8 combos");
    begin int cw [8] = '{8, 12, 14, 16, 16, 10, 14, 9}; int cf [8] = '{8, 16, 16, 16, 24, 24, 14, 20}; int cd [8] = '{2, 2, 2, 2, 3, 5, 4, 2};
      for (int m = 0; m < 4; m++)
        for (int c = 0; c < 8; c++)
          spi_run($sformatf("R5 mode%0d W%0d FL%0d DIV%0d", m, cw[c], cf[c], cd[c]), cw[c], cf[c], cd[c], m / 2, m % 2, (c + m) % 2, 14);
    end
    $display("   SPI frames protocol-checked: %0d (last run)", mon_frames);

    // ================= R6 =================
    $display("R6: SPI + convst");
    spi_run("R6 convst w1",  14, 16, 2, 0, 0, 0, 10, 1, 1);
    spi_run("R6 convst w4",  16, 24, 2, 1, 1, 1, 10, 1, 4);
    spi_run("R6 convst w30", 12, 16, 3, 0, 1, 0, 10, 1, 30);

    // ================= R7 =================
    $display("R7: rate too fast -> MISSED");
    spi_run("R7 too fast", 16, 24, 4, 0, 0, 0, 12, 0, 4, 99, 1);
    reg_wr(12'h000, 32'h12); reg_rd(12'h010, rd); check(rd[2] === 1'b0, "R7 FLUSH clears MISSED");
    reg_rd(12'h014, rd); check(rd === 0, "R7 FLUSH clears SAMPLE_CNT");

    // ================= R8 =================
    $display("R8: EN dropped mid SPI frame");
    begin int n_before;
      W = 14; FL = 24; DIV = 5; CPOL = 1; CPHA = 0; OFF = 0;
      reg_wr(12'h004, 14); reg_wr(12'h008, 400); reg_wr(12'h00C, (5 << 8) | (24 << 2) | 1); reg_wr(12'h000, 32'h2);
      repeat (5) @(posedge clk_tb);
      exp_q.delete(); got_q.delete(); widx = 0; spi_slave_on = 1;
      reg_wr(12'h000, 32'h13);
      @(negedge cs_n); repeat (60) @(posedge clk_tb);
      reg_rd(12'h010, rd); check(rd[1] === 1'b1, "R8 STATUS.SPI_BUSY during a frame");
      n_before = got_q.size();
      reg_wr(12'h000, 32'h2);
      repeat (2) @(posedge clk_tb);
      check(cs_n === 1'b1, "R8 CS released after EN=0");
      check(sclk === 1'b1, "R8 SCLK back to CPOL=1 after EN=0");
      repeat (300) @(posedge clk_tb);
      check(got_q.size() == n_before, "R8 aborted frame produced no sample");
      reg_rd(12'h010, rd); check(rd[1] === 1'b0, "R8 SPI_BUSY clear after abort");
      reg_wr(12'h000, 32'h13);                                 // restart
      repeat (6 * 401) @(posedge clk_tb);
      @(posedge cs_n); reg_wr(12'h000, 32'h2); repeat (20) @(posedge clk_tb); spi_slave_on = 0;
      check(exp_q.size() >= 5, "R8 restart produced samples");
      cmp("R8 after restart");
    end

    // ================= R9 =================
    $display("R9: reset mid SPI frame");
    W = 16; FL = 16; DIV = 4; CPOL = 0; CPHA = 1; OFF = 1;
    reg_wr(12'h004, 16); reg_wr(12'h008, 300); reg_wr(12'h00C, (4 << 8) | (16 << 2) | 2); reg_wr(12'h01C, 9);
    reg_wr(12'h000, 32'h37);                                   // EN SPI offset convst
    spi_slave_on = 1;
    @(negedge cs_n); repeat (30) @(posedge clk_tb);
    rst_n = 0; repeat (2) @(posedge clk_tb);
    check(cs_n === 1'b1 && sclk === 1'b0 && convst === 1'b0 && smp_v === 1'b0, "R9 pins idle during reset");
    rst_n = 1; repeat (3) @(posedge clk_tb); spi_slave_on = 0;
    reg_rd(12'h000, rd); check(rd === 0, "R9 CTRL reset");
    reg_rd(12'h004, rd); check(rd === 14, "R9 WIDTH reset");
    reg_rd(12'h00C, rd); check(rd === ((2 << 8) | (16 << 2)), "R9 SPI_CFG reset");
    reg_rd(12'h014, rd); check(rd === 0, "R9 SAMPLE_CNT reset");
    spi_run("R9 clean run after reset", 14, 16, 2, 0, 0, 0, 10);

    // ================= R10 =================
    $display("R10: CR-2 FRAME_LEN shorter than WIDTH");
    spi_run("R10 W16 FL12 mode0", 16, 12, 2, 0, 0, 0, 12);
    reg_rd(12'h00C, rd); check(rd[6:2] === 12, $sformatf("R10 SPI_CFG.FRAME_LEN reads back 12 as written (got %0d)", rd[6:2]));
    spi_run("R10 W14 FL8 mode3 offset", 14, 8, 3, 1, 1, 1, 12);
    spi_run("R10 W10 FL9 mode1", 10, 9, 2, 0, 1, 0, 12);
    spi_run("R10 W16 FL15 mode2", 16, 15, 4, 1, 0, 1, 12);

    $display("------------------------------------------------------------");
    $display("checks = %0d, failures = %0d", checks, errors);
    if (errors == 0) $display("TEST PASSED  (adc_adapter corner tests)"); else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
  initial begin #(50_000_000); $display("TEST FAILED  watchdog (50 ms)"); $finish; end
endmodule
