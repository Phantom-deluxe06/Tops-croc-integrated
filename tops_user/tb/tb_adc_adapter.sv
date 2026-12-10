// tb_adc_adapter.sv - ADC adapter: parallel and SPI modes, all 4 SPI modes,
// widths 12/14/16, offset binary, falling strobe, I/Q select, convst, and the
// "rate too fast for the SPI frame" error flag. Samples come from tv_adc.
`timescale 1ns/1ps
module tb_adc_adapter;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;

  logic [15:0] par_data; logic par_strobe, par_iq, convst, sclk, cs_n, miso;
  logic signed [15:0] smp; logic smp_v;
  logic rq, rw, rg, rv; logic [31:0] ra, rwd, rrd;

  adc_adapter dut (.clk_i(clk), .rst_ni(rst_n), .par_data_i(par_data), .par_strobe_i(par_strobe),
    .par_iq_i(par_iq), .convst_o(convst), .spi_sclk_o(sclk), .spi_cs_n_o(cs_n), .spi_miso_i(miso),
    .sample_o(smp), .sample_valid_o(smp_v), .reg_req_i(rq), .reg_we_i(rw), .reg_addr_i(ra),
    .reg_wdata_i(rwd), .reg_gnt_o(rg), .reg_rvalid_o(rv), .reg_rdata_o(rrd));

  logic [15:0] adc_mem [0:204799];
  localparam int NS = 40;
  int errors = 0, tests = 0;

  // ---- expected / raw words for the current test ----
  int  W, FL, CPOL, CPHA;
  bit  OFFSET;
  int  exp_q [$];
  int  got_q [$];
  always @(posedge clk_tb) if (smp_v) got_q.push_back($signed(smp));

  function automatic int rawword(input int v);       // v = 14-bit signed truth
    int r;
    if (W >= 14) r = v <<< (W - 14); else r = v >>> (14 - W);
    r = r & ((1 << W) - 1);
    if (OFFSET) r = r ^ (1 << (W - 1));
    return r;
  endfunction
  function automatic int expected(input int v);
    return (W >= 14) ? v : ((v >>> (14 - W)) <<< (14 - W));
  endfunction

  task automatic reg_wr(input [11:0] a, input [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 1; ra <= {20'd0,a}; rwd <= d;
    @(posedge clk_tb); rq <= 0; rw <= 0;
  endtask
  task automatic reg_rd(input [11:0] a, output [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 0; ra <= {20'd0,a};
    @(posedge clk_tb); rq <= 0;
    @(posedge clk_tb); d = rrd;
  endtask

  // ---- SPI slave model: shifts out the next frame at every CS fall ----
  int spi_idx = 0, ec = 0;
  logic [23:0] frame;
  always @(negedge cs_n) begin
    int vv; vv = $signed(adc_mem[spi_idx]);
    frame = 24'(rawword(vv)) << (FL - W);
    spi_idx++; ec = 0;
    if (CPHA == 0) miso = frame[FL-1];
  end
  always @(sclk) if (!cs_n) begin
    if (CPHA == 0 && (ec % 2) == 1) begin
      int k; k = (ec + 1) / 2; if (k < FL) miso = frame[FL-1-k];
    end
    if (CPHA == 1 && (ec % 2) == 0) begin
      int k; k = ec / 2; if (k < FL) miso = frame[FL-1-k];
    end
    ec++;
  end

  // ---- parallel ADC model ----
  task automatic par_sample(input int v, input bit iq, input bit use_convst, input bit fall);
    if (use_convst) begin @(posedge convst); repeat (10) @(posedge clk_tb); end
    par_data <= 16'(rawword(v)); par_iq <= iq;
    repeat (3) @(posedge clk_tb);
    par_strobe <= ~fall; repeat (8) @(posedge clk_tb);
    par_strobe <= fall;  repeat (5) @(posedge clk_tb);
  endtask

  task automatic check(input string name, input bit exp_sets_missed);
    int bad; bad = 0;
    if (got_q.size() != exp_q.size()) begin
      bad++; $display("[%s] count: got %0d exp %0d", name, got_q.size(), exp_q.size());
    end else for (int i = 0; i < exp_q.size(); i++)
      if (got_q[i] != exp_q[i]) begin
        bad++; if (bad < 5) $display("[%s] sample %0d: got %0d exp %0d", name, i, got_q[i], exp_q[i]);
      end
    errors += bad; tests++;
    $display("%s %s", bad == 0 ? "PASS" : "FAIL", name);
  endtask

  task automatic cfg(input int mode, input int fmt, input int w, input int fl, input int cpol, input int cpha,
                     input int div, input int rate, input int iq, input int cst, input int fall);
    reg_wr(12'h000, 32'h0);
    reg_wr(12'h000, 32'h10);                              // FLUSH
    W = w; FL = fl; CPOL = cpol; CPHA = cpha; OFFSET = (fmt == 1);
    reg_wr(12'h004, w); reg_wr(12'h008, rate);
    reg_wr(12'h00C, (div << 8) | (fl << 2) | (cpha << 1) | cpol);
    got_q.delete(); exp_q.delete(); spi_idx = 0;
    sclk_init(cpol);
    par_strobe = (fall != 0);                             // idle level of the strobe
    repeat (6) @(posedge clk_tb);
  endtask
  task automatic sclk_init(input int cpol); endtask

  // convst pulse-width monitor (active only while cw_exp != 0)
  int cw_exp = 0, cw_cnt = 0;
  always @(posedge clk_tb) begin
    if (convst) cw_cnt++;
    else begin
      if (cw_cnt != 0 && cw_exp != 0 && cw_cnt != cw_exp) begin errors++; $display("convst width %0d != %0d", cw_cnt, cw_exp); end
      cw_cnt = 0;
    end
  end

  logic [31:0] rd;
  initial begin
    $readmemh("data/tv/tv_adc.mem", adc_mem);
    par_data = 0; par_strobe = 0; par_iq = 0; miso = 0; rq = 0; rw = 0; ra = 0; rwd = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);

    // ---------- parallel tests ----------
    cfg(0, 0, 14, 16, 0, 0, 2, 99, 0, 0, 0);
    reg_wr(12'h000, 32'h1);                                // EN, parallel, two's complement
    for (int i = 0; i < NS; i++) begin par_sample($signed(adc_mem[i]), 0, 0, 0); exp_q.push_back(expected($signed(adc_mem[i]))); end
    repeat (10) @(posedge clk_tb); check("parallel W14 twos rising", 0);

    cfg(0, 1, 12, 16, 0, 0, 2, 99, 0, 0, 1);
    reg_wr(12'h000, 32'h1 | 32'h4 | 32'h40);               // EN | FMT offset | STROBE_FALL
    for (int i = 0; i < NS; i++) begin par_sample($signed(adc_mem[i]), 0, 0, 1); exp_q.push_back(expected($signed(adc_mem[i]))); end
    repeat (10) @(posedge clk_tb); check("parallel W12 offset falling", 0);

    cfg(0, 0, 16, 16, 0, 0, 2, 99, 1, 0, 0);
    reg_wr(12'h000, 32'h1 | 32'h8);                        // EN | IQ_SEL=1 (keep Q)
    for (int i = 0; i < NS; i++) begin
      par_sample(12345 % 8000, 0, 0, 0);                   // I sample (must be dropped)
      par_sample($signed(adc_mem[i]), 1, 0, 0); exp_q.push_back(expected($signed(adc_mem[i])));
    end
    repeat (10) @(posedge clk_tb); check("parallel W16 I/Q select Q", 0);

    cfg(0, 0, 14, 16, 0, 0, 2, 99, 0, 1, 0);
    reg_wr(12'h01C, 6);                                    // CONVST_W = 6
    reg_wr(12'h000, 32'h1 | 32'h20);                       // EN | CONVST_EN
    cw_exp = 6;
    for (int i = 0; i < NS; i++) begin par_sample($signed(adc_mem[i]), 0, 1, 0); exp_q.push_back(expected($signed(adc_mem[i]))); end
    cw_exp = 0;
    repeat (10) @(posedge clk_tb); check("parallel convst (width 6)", 0);

    // ---------- SPI tests ----------
    for (int m = 0; m < 4; m++) begin
      string nm; nm = $sformatf("spi mode cpol=%0d cpha=%0d W14 FL16 DIV2", m[1], m[0]);
      cfg(1, 0, 14, 16, m[1], m[0], 2, 99, 0, 0, 0);
      reg_wr(12'h000, 32'h3);                              // EN | SPI
      for (int i = 0; i < NS; i++) exp_q.push_back(expected($signed(adc_mem[i])));
      repeat (NS * 100 + 200) @(posedge clk_tb);
      reg_wr(12'h000, 32'h0);
      // the adapter may have started one more frame than NS: compare the first NS
      while (got_q.size() > exp_q.size()) void'(got_q.pop_back());
      check(nm, 0);
    end

    cfg(1, 1, 16, 24, 0, 1, 3, 199, 0, 0, 0);
    reg_wr(12'h000, 32'h3 | 32'h4);                        // SPI, offset binary
    for (int i = 0; i < NS; i++) exp_q.push_back(expected($signed(adc_mem[i])));
    repeat (NS * 200 + 300) @(posedge clk_tb); reg_wr(12'h000, 32'h0);
    while (got_q.size() > exp_q.size()) void'(got_q.pop_back());
    check("spi W16 FL24 DIV3 offset cpha1", 0);

    cfg(1, 0, 12, 16, 1, 0, 4, 149, 0, 0, 0);
    reg_wr(12'h000, 32'h3);
    for (int i = 0; i < NS; i++) exp_q.push_back(expected($signed(adc_mem[i])));
    repeat (NS * 150 + 300) @(posedge clk_tb); reg_wr(12'h000, 32'h0);
    while (got_q.size() > exp_q.size()) void'(got_q.pop_back());
    check("spi W12 FL16 DIV4 cpol1", 0);

    // SPI with conversion-start pulse before each frame
    cfg(1, 0, 14, 16, 0, 0, 2, 119, 0, 1, 0);
    reg_wr(12'h01C, 5); reg_wr(12'h000, 32'h3 | 32'h20);
    for (int i = 0; i < NS; i++) exp_q.push_back(expected($signed(adc_mem[i])));
    repeat (NS * 120 + 300) @(posedge clk_tb); reg_wr(12'h000, 32'h0);
    while (got_q.size() > exp_q.size()) void'(got_q.pop_back());
    check("spi + convst", 0);

    // rate too fast: frame needs 16*2*4+... clocks but tick every 40 -> missed flag
    cfg(1, 0, 14, 16, 0, 0, 4, 39, 0, 0, 0);
    reg_wr(12'h000, 32'h3);
    repeat (600) @(posedge clk_tb);
    reg_rd(12'h010, rd);
    reg_wr(12'h000, 32'h0);
    if (!rd[2]) begin errors++; $display("FAIL missed-tick flag not set (STATUS=0x%0h)", rd); end
    else $display("PASS rate-too-fast sets STATUS.missed");
    tests++;

    // counters / debug registers
    cfg(0, 0, 14, 16, 0, 0, 2, 99, 0, 0, 0);
    reg_wr(12'h000, 32'h1);
    for (int i = 0; i < 10; i++) par_sample($signed(adc_mem[i]), 0, 0, 0);
    repeat (10) @(posedge clk_tb);
    reg_rd(12'h014, rd); if (rd != 10) begin errors++; $display("FAIL SAMPLE_CNT=%0d exp 10", rd); end else $display("PASS SAMPLE_CNT = 10");
    reg_rd(12'h018, rd); if ($signed(rd) != expected($signed(adc_mem[9]))) begin errors++; $display("FAIL LAST_SAMPLE"); end else $display("PASS LAST_SAMPLE");
    tests += 2;

    if (errors == 0) $display("TEST PASSED  (%0d checks)", tests);
    else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
endmodule
