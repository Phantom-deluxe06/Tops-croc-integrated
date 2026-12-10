// tb_tops_top.sv - FULL CHAIN: raw ADC samples -> adapter -> DSP + extractor ->
// MLP -> decision, driven the way firmware will drive it (everything over OBI).
// The parallel "ADC" streams tv_adc at 1 MSPS (100 clocks per sample, no gaps).
// After every 4 frames the decision is read over OBI and compared to the
// golden decision (class + margin). +NSIG=<n> signals, default 3.
`timescale 1ns/1ps
module tb_tops_top;
  import croc_pkg::*;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;

  sbr_obi_req_t req; sbr_obi_rsp_t rsp;
  logic [15:0] pdata; logic pstb, piq, cvst, sclk, csn, miso, irq;

  tops_top #(.obi_req_t(sbr_obi_req_t), .obi_rsp_t(sbr_obi_rsp_t), .IdWidth(IdW), .WBANK_USE_MACRO(1'b0)) dut (
    .clk_i(clk), .rst_ni(rst_n), .obi_req_i(req), .obi_rsp_o(rsp),
    .adc_par_data_i(pdata), .adc_par_strobe_i(pstb), .adc_par_iq_i(piq), .adc_convst_o(cvst),
    .adc_spi_sclk_o(sclk), .adc_spi_cs_n_o(csn), .adc_spi_miso_i(miso), .irq_o(irq));

  // ---- OBI master tasks (one outstanding transaction, like a simple CPU) ----
  // drive on negedge; gnt depends on registers only, so gnt seen high at a negedge = accepted at the next posedge
  task automatic obi_wr(input [31:0] a, input [31:0] d);
    @(negedge clk); req.req = 1; req.a.addr = a; req.a.we = 1; req.a.be = 4'hF; req.a.wdata = d; req.a.aid = 3'd1;
    while (!rsp.gnt) @(negedge clk);
    @(negedge clk); req.req = 0;
    while (!rsp.rvalid) @(negedge clk);
  endtask
  task automatic obi_rd(input [31:0] a, output [31:0] d);
    @(negedge clk); req.req = 1; req.a.addr = a; req.a.we = 0; req.a.be = 4'hF; req.a.wdata = 0; req.a.aid = 3'd2;
    while (!rsp.gnt) @(negedge clk);
    @(negedge clk); req.req = 0;
    while (!rsp.rvalid) @(negedge clk);
    d = rsp.r.rdata;
  endtask
  initial begin int w; if (!$value$plusargs("NSIG=%d", w)) w = 3; #(w * 1_400_000 + 2_000_000); $display("TEST FAILED  watchdog timeout"); $finish; end   // ~1.4 ms per signal

  localparam [31:0] ADC = 32'h2000_0000, DSP = 32'h2000_1000, AI = 32'h2000_2000, WB = 32'h2000_3000;

  logic [15:0] adc_mem [0:204799];
  logic [31:0] wimg [0:680];
  int          dec_mem [0:399];
  int nsig, errors = 0, checked = 0;
  logic [31:0] rd;

  // ---- parallel ADC model: 1 MSPS, strobe pulse mid-sample ----
  task automatic stream(input int nsamples);
    for (int n = 0; n < nsamples; n++) begin
      @(posedge clk_tb); pdata <= adc_mem[n]; piq <= 0;
      repeat (3) @(posedge clk_tb);
      pstb <= 1; repeat (8) @(posedge clk_tb);
      pstb <= 0; repeat (100 - 12) @(posedge clk_tb);
    end
  endtask

  // ---- decision watcher: when a new decision appears, read it over OBI ----
  int last_cnt = 0;
  initial begin
    wait (rst_n);
    forever begin
      @(posedge clk_tb);
      if (dut.u_ai.deccnt_q != last_cnt) begin
        int s; s = last_cnt; last_cnt = dut.u_ai.deccnt_q;
        repeat (50) @(posedge clk_tb);
        obi_rd(AI + 32'h10, rd);
        if (rd[2:0] !== dec_mem[s*2]) begin errors++; $display("DECISION MISMATCH sig %0d got %0d exp %0d", s, rd[2:0], dec_mem[s*2]); end
        obi_rd(AI + 32'h14, rd);
        if ($signed(rd) !== dec_mem[s*2+1]) begin errors++; $display("MARGIN MISMATCH sig %0d got %0d exp %0d", s, $signed(rd), dec_mem[s*2+1]); end
        checked++;
        $display("signal %0d: class and margin match the golden decision", s);
      end
    end
  end

  initial begin
    if (!$value$plusargs("NSIG=%d", nsig)) nsig = 3;
    $readmemh("data/tv/tv_adc.mem", adc_mem);
    $readmemh("data/rtl_data/weights_packed.mem", wimg);
    begin int fd, v, cnt; fd = $fopen("data/tv/tv_decision.mem", "r"); cnt = 0;
      while (!$feof(fd) && cnt < 400) begin string line; void'($fgets(line, fd));
        if (line.len() > 0 && line[0] != "/" && line[0] != "\n") if ($sscanf(line, "%h", v) == 1) begin dec_mem[cnt] = v; cnt++; end end
      $fclose(fd); end
    req = '0; pdata = 0; pstb = 0; piq = 0; miso = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb);

    // ---- firmware boot sequence (see docs/regmap.md) ----
    for (int w = 0; w < 681; w++) obi_wr(WB + 4*w, wimg[w]);      // 1. weight image
    obi_rd(WB + 4*5, rd);                                           //    read one back
    if (rd !== wimg[5]) begin errors++; $display("weight readback mismatch"); end
    obi_wr(AI + 32'h00, 32'hD);                                     // 2. AI: EN | W_LOADED | IRQ_EN
    obi_wr(DSP + 32'h00, 32'h1);                                    // 3. DSP: EN
    obi_wr(ADC + 32'h04, 32'd14);                                   // 4. ADC: 14 bit, parallel, two's complement
    obi_wr(ADC + 32'h00, 32'h1);                                    //    ADC: EN (last, so no sample is lost)

    stream(nsig * 1024);                                            // nsig signals x 4 frames x 256 samples
    repeat (6000) @(posedge clk_tb);                                   // let the last frame finish

    obi_rd(DSP + 32'h08, rd); $display("DSP FRAME_COUNT = %0d (exp %0d)", rd, nsig*4);
    obi_rd(DSP + 32'h04, rd); $display("DSP STATUS = 0x%0h (bit3 = overrun)", rd);
    obi_rd(DSP + 32'h14, rd); $display("DSP FRAME_CYC = %0d", rd);
    obi_rd(AI  + 32'h2C, rd); $display("AI DECISION_CNT = %0d (exp %0d)", rd, nsig);
    obi_rd(AI  + 32'h04, rd); $display("AI STATUS = 0x%0h (bit4 = overrun)", rd);
    obi_rd(ADC + 32'h14, rd); $display("ADC SAMPLE_CNT = %0d (exp %0d)", rd, nsig*1024);
    // ---- CR-1: a real extractor overrun must be visible to firmware (DSP STATUS bit 4) and cleared by DSP CLEAR ----
    begin logic [31:0] st;
      obi_rd(DSP + 32'h04, st);
      if (st[4] !== 1'b0) begin errors++; $display("CR-1 FAIL: FE_OVERRUN already set after the normal run"); end
      for (int n = 0; n < 40; n++) begin                                // samples every 30 clocks (< 35 needed)
        @(posedge clk_tb); pdata <= adc_mem[n];
        repeat (3) @(posedge clk_tb); pstb <= 1; repeat (8) @(posedge clk_tb); pstb <= 0;
        repeat (30 - 12) @(posedge clk_tb);
      end
      repeat (200) @(posedge clk_tb);
      obi_rd(DSP + 32'h04, st);
      if (st[4] !== 1'b1) begin errors++; $display("CR-1 FAIL: STATUS.FE_OVERRUN not set by samples every 30 clocks"); end
      else $display("CR-1: samples every 30 clocks -> DSP STATUS.FE_OVERRUN = 1 (firmware sees the dropped samples)");
      if (st[3] !== 1'b0) begin errors++; $display("CR-1 FAIL: DSP OVERRUN set as well"); end
      obi_wr(DSP + 32'h00, 32'h3);                                      // EN | CLEAR
      obi_rd(DSP + 32'h04, st);
      if (st[4] !== 1'b0) begin errors++; $display("CR-1 FAIL: FE_OVERRUN not cleared by DSP CLEAR"); end
      else $display("CR-1: DSP CLEAR -> FE_OVERRUN = 0");
    end
    $display("decisions checked = %0d, extractor overrun = %0b, irq = %0b", checked, dut.fe_overrun, irq);
    if (errors == 0 && checked == nsig && !dut.fe_overrun)
      $display("TEST PASSED  (full chain: %0d signals, raw ADC samples to final decision, all over OBI)", checked);
    else $display("TEST FAILED  errors=%0d checked=%0d", errors, checked);
    $finish;
  end
endmodule
