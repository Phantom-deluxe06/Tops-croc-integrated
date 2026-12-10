// tb_l2_random.sv - Level-2 constrained-random full-chain test (tops_top), self-checking + functional coverage.
// Stimulus: data/l2/s<SEED>/ from model/gen_l2_random.py (fresh signals + stress signals, random threshold per signal).
// Plusargs: +SEED=<n> (data set and SV random seed, default 1)  +ADCMODE=<0..3>  +NSIG=<n> (default: all in the set)
//   ADCMODE 0: parallel 14 bit two's complement, rising strobe, random sample period 40..250 clocks, random gaps
//           1: parallel 16 bit offset binary, falling strobe, random sample period, random gaps
//           2: SPI 14 bit, frame 16, SCLK_DIV 2, mode 0, 1 MSPS
//           3: SPI 16 bit offset binary, frame 24, SCLK_DIV 3, mode 3, 0.5 MSPS
// Checked: every ADC sample, every band vector + AGC shift, every feature vector (internal monitors);
// every decision: RESULT, MARGIN, SCORE0..4 over OBI; random background OBI traffic in back-to-back bursts
// (weight-bank reads vs image, undefined offsets = 0, FRAME_COUNT / DECISION_CNT monotonic, rid = aid);
// final counters and all overrun / missed flags.  Coverage report at the end.
`timescale 1ns/1ps
module tb_l2_random;
  import croc_pkg::*;
  localparam int MAXS = 400;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  logic clk_tb = 1'b0;                       // testbench acts 1 ns after the DUT edge (no same-edge races)
  always @(clk) #1 clk_tb = clk;

  sbr_obi_req_t req; sbr_obi_rsp_t rsp;
  logic [15:0] pdata; logic pstb, piq, cvst, sclk, csn, miso, irq;
  tops_top #(.obi_req_t(sbr_obi_req_t), .obi_rsp_t(sbr_obi_rsp_t), .IdWidth(IdW), .WBANK_USE_MACRO(1'b0)) dut (
    .clk_i(clk), .rst_ni(rst_n), .obi_req_i(req), .obi_rsp_o(rsp),
    .adc_par_data_i(pdata), .adc_par_strobe_i(pstb), .adc_par_iq_i(piq), .adc_convst_o(cvst),
    .adc_spi_sclk_o(sclk), .adc_spi_cs_n_o(csn), .adc_spi_miso_i(miso), .irq_o(irq));

  localparam [31:0] ADC = 32'h2000_0000, DSP = 32'h2000_1000, AI = 32'h2000_2000, WB = 32'h2000_3000;

  logic [15:0] adc_mem   [0:MAXS*1024-1];
  logic [6:0]  band_mem  [0:MAXS*128-1];
  logic [6:0]  ext_mem   [0:MAXS*112-1];
  logic [3:0]  shift_mem [0:MAXS*4-1];
  logic [31:0] dec_mem   [0:MAXS*8-1];
  logic [31:0] wimg      [0:680];
  int NS, SEED, MODE;

  int errors = 0, checks = 0;
  task automatic check(input bit ok, input string msg);
    checks++;
    if (!ok) begin errors++; if (errors <= 30) $display("  FAIL @%0t: %s", $time, msg); end
  endtask

  // =====================================================================================
  // coverage (plain counters: portable to every simulator)
  // =====================================================================================
  int cov_cls [6], cov_thr [5], cov_known, cov_unknown, cov_near, cov_shift [14], cov_per [4], cov_gap, cov_b2b;
  int cov_dsp_st [6], cov_fe_st [11], cov_ai_st [6], cov_smp_while_busy, cov_wb_conflict;
  bit cov_rd [int];
  always @(posedge clk_tb) if (rst_n) begin
    cov_dsp_st[dut.u_dsp.pstate_q]++; cov_fe_st[dut.u_fe.st_q]++; cov_ai_st[dut.u_ai.qs_q]++;
    if (dut.adc_smp_v && dut.u_dsp.pstate_q != 0) cov_smp_while_busy++;
    if (dut.wb_req && dut.eng_req) cov_wb_conflict++;
  end

  // =====================================================================================
  // OBI master: pipelined issue (next request may be driven before the previous response),
  // in-order response checker
  // =====================================================================================
  typedef enum {K_WRITE, K_ANY, K_ZERO, K_WB, K_FC, K_DC, K_KEEP} kind_e;
  typedef struct { kind_e kind; int idx; logic [2:0] aid; logic [31:0] addr; } pend_t;
  pend_t pend [$];
  logic [2:0]  next_aid = 0;
  logic [31:0] keep_rdata;
  longint unsigned last_fc = 0, last_dc = 0;

  always @(negedge clk) if (rst_n && rsp.rvalid) begin
    pend_t p;
    if (pend.size() == 0) check(0, "OBI response without a request");
    else begin
      p = pend.pop_front();
      check(rsp.r.rid === p.aid, $sformatf("OBI rid %0d exp %0d (addr %h)", rsp.r.rid, p.aid, p.addr));
      check(rsp.r.err === 1'b0, "OBI err set");
      case (p.kind)
        K_ZERO: check(rsp.r.rdata === 32'd0, $sformatf("undefined register %h read %h", p.addr, rsp.r.rdata));
        K_WB:   check(rsp.r.rdata === wimg[p.idx], $sformatf("weight word %0d read %h exp %h", p.idx, rsp.r.rdata, wimg[p.idx]));
        K_FC: begin check(rsp.r.rdata >= last_fc, "FRAME_COUNT went backwards"); last_fc = rsp.r.rdata; end
        K_DC: begin check(rsp.r.rdata >= last_dc, "DECISION_CNT went backwards"); last_dc = rsp.r.rdata; end
        K_KEEP: keep_rdata = rsp.r.rdata;
        default: ;
      endcase
    end
  end

  // call at a falling edge; returns one falling edge after acceptance with req still high
  task automatic obi_issue(input logic we, input [31:0] a, input [31:0] d, input kind_e k, input int idx);
    pend_t p;
    if (pend.size() != 0) cov_b2b++;                 // a request driven while the previous one is still open
    if (!we && (dut.u_dsp.pstate_q != 0 || dut.u_ai.qs_q != 0 || dut.u_fe.st_q != 0))
      cov_rd[int'(a[13:0])] = 1;
    req.req = 1; req.a.we = we; req.a.addr = a; req.a.be = 4'hF; req.a.wdata = d; req.a.aid = next_aid;
    while (!rsp.gnt) @(negedge clk);
    p.kind = k; p.idx = idx; p.aid = next_aid; p.addr = a; pend.push_back(p);
    next_aid++;
    @(negedge clk);
  endtask
  task automatic obi_drain; req.req = 0; while (pend.size() != 0) @(negedge clk); endtask
  task automatic obi_rd(input [31:0] a, output [31:0] d);
    @(negedge clk); obi_issue(0, a, 0, K_KEEP, 0); obi_drain(); d = keep_rdata;
  endtask
  task automatic obi_wr(input [31:0] a, input [31:0] d);
    @(negedge clk); obi_issue(1, a, d, K_WRITE, 0); obi_drain();
  endtask

  task automatic bg_burst;
    int n; n = 1 + $urandom % 4;
    @(negedge clk);
    for (int i = 0; i < n; i++) begin
      int r; r = $urandom % 100;
      if (r < 25)      begin int w; w = $urandom % 681; obi_issue(0, WB + 4*w, 0, K_WB, w); end
      else if (r < 35) obi_issue(0, DSP + 32'h008, 0, K_FC, 0);
      else if (r < 45) obi_issue(0, AI + 32'h02C, 0, K_DC, 0);
      else if (r < 55) begin
        logic [31:0] ua [4] = '{DSP + 32'h020, DSP + 32'hFFC, AI + 32'h030, ADC + 32'h020};
        obi_issue(0, ua[$urandom % 4], 0, K_ZERO, 0);
      end
      else if (r < 68) obi_issue(1, DSP + 32'h018, $urandom % 32, K_WRITE, 0);    // BAND_SEL (harmless)
      else if (r < 82) obi_issue(0, DSP + 4*($urandom % 8), 0, K_ANY, 0);
      else if (r < 93) obi_issue(0, AI + 4*($urandom % 12), 0, K_ANY, 0);
      else             obi_issue(0, ADC + 4*($urandom % 8), 0, K_ANY, 0);
    end
    obi_drain();
  endtask

  // =====================================================================================
  // internal monitors: ADC samples, bands (+ AGC shift), features
  // =====================================================================================
  int n_smp = 0, n_band = 0, n_feat = 0;
  always @(posedge clk_tb) if (rst_n) begin
    if (dut.adc_smp_v) begin
      if (n_smp < NS*1024)
        check($signed(dut.adc_smp) == $signed(adc_mem[n_smp]), $sformatf("ADC sample %0d got %0d exp %0d", n_smp, $signed(dut.adc_smp), $signed(adc_mem[n_smp])));
      n_smp++;
    end
    if (dut.bands_v) begin
      if (n_band < NS*4) begin
        for (int b = 0; b < 32; b++)
          check(dut.bands[b*7 +: 7] === band_mem[n_band*32 + b], $sformatf("frame %0d band %0d got %0d exp %0d", n_band, b, dut.bands[b*7+:7], band_mem[n_band*32+b]));
        check(dut.u_dsp.shift_q === shift_mem[n_band], $sformatf("frame %0d AGC shift got %0d exp %0d", n_band, dut.u_dsp.shift_q, shift_mem[n_band]));
        cov_shift[shift_mem[n_band]]++;
      end else check(0, "extra frame");
      n_band++;
    end
    if (dut.feats_v) begin
      if (n_feat < NS*4)
        for (int j = 0; j < 28; j++)
          check(dut.feats[j*7 +: 7] === ext_mem[n_feat*28 + j], $sformatf("frame %0d feature %0d got %0d exp %0d", n_feat, j, dut.feats[j*7+:7], ext_mem[n_feat*28+j]));
      n_feat++;
    end
  end

  // =====================================================================================
  // ADC models
  // =====================================================================================
  int W, FL, CPHA, OFFS, FALL;
  function automatic logic [15:0] rawword(input int n);
    int v; logic [31:0] r;
    v = $signed(adc_mem[n]);
    r = (W == 16) ? (v <<< 2) : v;
    r = r & ((32'd1 << W) - 1);
    if (OFFS) r = r ^ (32'd1 << (W - 1));
    return r[15:0];
  endfunction
  // SPI slave: next sample at every CS fall, junk in the trailing bits, garbage outside CS
  bit spi_on = 0; int spi_n = 0, ec = 0; logic [23:0] frame;
  always @(negedge csn) if (spi_on) begin
    frame = (24'(rawword(spi_n < NS*1024 ? spi_n : 0)) << (FL - W)) | (24'($urandom) & ((24'd1 << (FL - W)) - 24'd1));
    spi_n++; ec = 0;
    if (CPHA == 0) miso = frame[FL-1];
  end
  always @(sclk) if (!csn && spi_on) begin
    if (CPHA == 0 && (ec % 2) == 1) begin int k; k = (ec + 1) / 2; if (k < FL) miso = frame[FL-1-k]; end
    if (CPHA == 1 && (ec % 2) == 0) begin int k; k = ec / 2;       if (k < FL) miso = frame[FL-1-k]; end
    ec++;
  end
  always @(posedge csn) if (spi_on) miso = $urandom;

  bit stream_done = 0;
  task automatic par_stream;
    for (int s = 0; s < NS; s++) begin
      if (s > 0 && ($urandom % 5) == 0) begin cov_gap++; repeat (1000 + $urandom % 29000) @(posedge clk_tb); end
      for (int i = 0; i < 1024; i++) begin
        int r, per; r = $urandom % 100;
        if (r < 50) begin per = 100; cov_per[2]++; end
        else if (r < 70) begin per = 40 + $urandom % 10; cov_per[0]++; end
        else if (r < 80) begin per = 50 + $urandom % 50; cov_per[1]++; end
        else begin per = 100 + $urandom % 151; cov_per[3]++; end
        pdata <= rawword(s*1024 + i);
        repeat (3) @(posedge clk_tb); pstb <= !FALL;
        repeat (8) @(posedge clk_tb); pstb <= FALL;
        repeat (per - 11) @(posedge clk_tb);
      end
    end
    stream_done = 1;
  endtask

  // =====================================================================================
  // main
  // =====================================================================================
  int dec_seen = 0;
  logic [31:0] rd;
  initial begin
    string dir; int fd, total;
    if (!$value$plusargs("SEED=%d", SEED)) SEED = 1;
    if (!$value$plusargs("ADCMODE=%d", MODE)) MODE = 0;
    void'($urandom(SEED * 7919 + MODE));
    dir = $sformatf("data/l2/s%0d", SEED);
    fd = $fopen({dir, "/meta.txt"}, "r");
    if (fd == 0) begin $display("TEST FAILED  cannot open %s/meta.txt (run model/gen_l2_random.py --seed %0d)", dir, SEED); $finish; end
    void'($fscanf(fd, "%d", total)); $fclose(fd);
    if (!$value$plusargs("NSIG=%d", NS) || NS > total) NS = total;
    $readmemh({dir, "/adc.mem"}, adc_mem);   $readmemh({dir, "/bands.mem"}, band_mem);
    $readmemh({dir, "/extract.mem"}, ext_mem); $readmemh({dir, "/shift.mem"}, shift_mem);
    $readmemh({dir, "/dec.mem"}, dec_mem);   $readmemh("data/rtl_data/weights_packed.mem", wimg);
    case (MODE)
      0: begin W = 14; OFFS = 0; FALL = 0; end
      1: begin W = 16; OFFS = 1; FALL = 1; end
      2: begin W = 14; OFFS = 0; FL = 16; CPHA = 0; end
      default: begin W = 16; OFFS = 1; FL = 24; CPHA = 1; end
    endcase
    $display("L2 random: seed %0d, ADC mode %0d, %0d signals (%0d frames)", SEED, MODE, NS, NS*4);
    req = '0; pdata = 0; pstb = FALL; piq = 0; miso = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb);

    // ---- firmware boot ----
    @(negedge clk);
    for (int w = 0; w < 681; w++) begin obi_issue(1, WB + 4*w, wimg[w], K_WRITE, 0); end   // back-to-back burst
    obi_drain();
    obi_wr(AI + 32'h008, dec_mem[0]);                       // threshold of signal 0
    obi_wr(AI + 32'h000, 32'hD);                            // EN | W_LOADED | IRQ_EN
    obi_wr(DSP + 32'h000, 32'h1);
    obi_wr(ADC + 32'h004, W);
    if (MODE < 2) obi_wr(ADC + 32'h000, 32'h11 | (OFFS << 2) | (FALL << 6));
    else begin
      obi_wr(ADC + 32'h008, (MODE == 2) ? 99 : 199);
      obi_wr(ADC + 32'h00C, (MODE == 2) ? ((2 << 8) | (16 << 2)) : ((3 << 8) | (24 << 2) | 3));
      spi_on = 1;
      obi_wr(ADC + 32'h000, 32'h13 | (OFFS << 2));
    end

    fork
      // SPI: stream is finished once the adapter has DELIVERED the last sample (not when its SPI frame starts)
      begin if (MODE < 2) par_stream(); else begin wait (n_smp >= NS*1024); stream_done = 1; end end
    join_none
    begin : bus
        while (dec_seen < NS) begin
          if (stream_done && MODE >= 2 && spi_on) begin obi_wr(ADC + 32'h000, 32'h2); spi_on = 0; end   // stop the SPI ADC
          if (dut.u_ai.deccnt_q != dec_seen) begin
            int s; s = dec_seen; dec_seen++;
            obi_rd(AI + 32'h010, rd); check(rd === dec_mem[s*8+1], $sformatf("signal %0d RESULT %0d exp %0d (thr %0d)", s, rd, dec_mem[s*8+1], dec_mem[s*8]));
            obi_rd(AI + 32'h014, rd); check(rd === dec_mem[s*8+2], $sformatf("signal %0d MARGIN %0d exp %0d", s, rd, dec_mem[s*8+2]));
            for (int c = 0; c < 5; c++) begin
              obi_rd(AI + 32'h018 + 4*c, rd); check(rd === dec_mem[s*8+3+c], $sformatf("signal %0d SCORE%0d %0d exp %0d", s, c, $signed(rd), $signed(dec_mem[s*8+3+c])));
            end
            if (s + 1 < NS) obi_wr(AI + 32'h008, dec_mem[(s+1)*8]);        // next signal's threshold
            check(irq === 1'b1, "irq_o high after a decision");
            begin int thr, m, cl; thr = dec_mem[s*8]; cl = dec_mem[s*8+1]; m = dec_mem[s*8+2];
              cov_cls[cl]++;
              cov_thr[(thr == 0) ? 0 : (thr < 256) ? 1 : (thr == 256) ? 2 : (thr <= 1000) ? 3 : 4]++;
              if (m < thr) cov_unknown++; else cov_known++;
              if (thr > 0 && m >= thr - 64 && m <= thr + 64) cov_near++;
            end
          end
          else if (($urandom % 3) == 0) bg_burst();
          else begin int wt; wt = 1 + $urandom % 300; for (int k = 0; k < wt; k++) @(negedge clk); end
        end
    end
    repeat (200) @(negedge clk);

    // ---- final state ----
    obi_rd(DSP + 32'h008, rd); check(rd === NS*4, $sformatf("DSP FRAME_COUNT %0d exp %0d", rd, NS*4));
    obi_rd(DSP + 32'h004, rd); check(rd[3] === 1'b0, "DSP OVERRUN set"); check(rd[4] === 1'b0, "DSP STATUS.FE_OVERRUN set (CR-1)");
    obi_rd(AI  + 32'h004, rd); check(rd[4] === 1'b0, "AI OVERRUN set");
    obi_rd(AI  + 32'h02C, rd); check(rd === NS, $sformatf("AI DECISION_CNT %0d exp %0d", rd, NS));
    obi_rd(ADC + 32'h010, rd); check(rd[2] === 1'b0, "ADC MISSED set");
    obi_rd(ADC + 32'h014, rd); check(MODE < 2 ? rd === NS*1024 : rd >= NS*1024, $sformatf("ADC SAMPLE_CNT %0d exp %0d", rd, NS*1024));
    check(dut.fe_overrun === 1'b0, "feature-extractor overrun");
    check(n_band == NS*4 && n_feat == NS*4, $sformatf("frames %0d / features %0d exp %0d", n_band, n_feat, NS*4));
    check(n_smp >= NS*1024, $sformatf("ADC samples %0d exp %0d", n_smp, NS*1024));

    // ---- coverage report ----
    begin
      int hit = 0, goal = 0; string holes = "";
      int regs [$];
      for (int i = 0; i < 8; i++)  regs.push_back(32'h1000 + 4*i);   // DSP
      for (int i = 0; i < 12; i++) regs.push_back(32'h2000 + 4*i);   // AI
      for (int i = 0; i < 8; i++)  regs.push_back(32'h0000 + 4*i);   // ADC
      `define COV(cond, name) begin goal++; if (cond) hit++; else holes = {holes, " ", name}; end
      for (int c = 0; c < 6; c++) `COV(cov_cls[c] > 0, $sformatf("class%0d", c))
      for (int t = 0; t < 5; t++) `COV(cov_thr[t] > 0, $sformatf("thr_bucket%0d", t))
      `COV(cov_known > 0, "margin>=thr") `COV(cov_unknown > 0, "margin<thr") `COV(cov_near > 0, "margin_near_thr")
      for (int k = 0; k <= 8; k++) `COV(cov_shift[k] > 0, $sformatf("agc_shift%0d", k))
      if (MODE < 2) begin for (int p = 0; p < 4; p++) `COV(cov_per[p] > 0, $sformatf("period_bucket%0d", p)) `COV(cov_gap > 0, "signal_gap") end
      `COV(cov_b2b > 0, "obi_back_to_back")
      foreach (regs[i]) `COV(cov_rd.exists(regs[i]), $sformatf("rd_busy_%h", regs[i][13:0]))
      for (int i = 0; i < 6; i++)  `COV(cov_dsp_st[i] > 0, $sformatf("dsp_state%0d", i))
      for (int i = 0; i < 11; i++) `COV(cov_fe_st[i] > 0, $sformatf("fe_state%0d", i))
      for (int i = 0; i < 6; i++)  `COV(cov_ai_st[i] > 0, $sformatf("ai_state%0d", i))
      `COV(cov_smp_while_busy > 0, "sample_during_dsp_compute") `COV(cov_wb_conflict > 0, "cpu_vs_engine_weight_read")
      $display("------------------------------------------------------------");
      $display("decided classes R/F/P/J/N/U = %0d/%0d/%0d/%0d/%0d/%0d, back-to-back OBI = %0d, CPU-vs-engine conflicts = %0d cycles",
               cov_cls[0], cov_cls[1], cov_cls[2], cov_cls[3], cov_cls[4], cov_cls[5], cov_b2b, cov_wb_conflict);
      $display("AGC shifts seen: %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d (0..13)", cov_shift[0], cov_shift[1], cov_shift[2],
               cov_shift[3], cov_shift[4], cov_shift[5], cov_shift[6], cov_shift[7], cov_shift[8], cov_shift[9], cov_shift[10], cov_shift[11], cov_shift[12], cov_shift[13]);
      $display("COVERAGE %0d / %0d bins = %0d%%", hit, goal, (100 * hit) / goal);
      if (holes != "") $display("coverage holes:%s", holes);
    end
    $display("checks = %0d, failures = %0d", checks, errors);
    if (errors == 0) $display("TEST PASSED  (L2 random: seed %0d, ADC mode %0d, %0d signals, %0d decisions)", SEED, MODE, NS, dec_seen);
    else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
  initial begin int ns; if (!$value$plusargs("NSIG=%d", ns)) ns = 400; #(64'(ns) * 4_000_000 + 10_000_000); $display("TEST FAILED  watchdog"); $finish; end
endmodule
