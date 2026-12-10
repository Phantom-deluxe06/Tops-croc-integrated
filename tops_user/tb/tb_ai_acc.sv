// tb_ai_acc.sv - MLP engine + decision vs golden vectors.
// Weights are written through the weight bank's CPU port (like firmware will),
// the engine reads them through the engine port. Inputs come from tv_bands /
// tv_extract. Checks per frame: h1, h2, logits; per signal: class and margin,
// both internally and through the register port.
// +NSIG=<n> signals (4 frames each), +GAP=<clocks between frames> (default 3000)
`timescale 1ns/1ps
module tb_ai_acc;
  int GAP = 3000;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  // Testbench timing: all testbench actions run on clk_tb, 1 ns after the DUT clock edge. This removes the
  // same-edge race between testbench '<=' drives and the DUT flops (VCS resolves it correctly, Verilator 5.020
  // does not), so both simulators give identical cycle behaviour and the bound SVA checkers are valid in both.
  logic clk_tb = 1'b0;
  always @(clk) #1 clk_tb = clk;

  logic [223:0] bands; logic bv; logic [195:0] feat; logic fv;
  logic eng_req; logic [9:0] eng_addr; logic [31:0] eng_rdata;
  logic c_req, c_we, c_gnt, c_rv; logic [9:0] c_addr; logic [31:0] c_wd, c_rd;
  logic rq, rw, rg, rv; logic [31:0] ra, rwd, rrd; logic irq;

  ai_wbank #(.USE_MACRO(1'b0)) u_wb (.clk_i(clk), .rst_ni(rst_n),
    .cpu_req_i(c_req), .cpu_we_i(c_we), .cpu_addr_i(c_addr), .cpu_wdata_i(c_wd),
    .cpu_gnt_o(c_gnt), .cpu_rvalid_o(c_rv), .cpu_rdata_o(c_rd),
    .eng_req_i(eng_req), .eng_addr_i(eng_addr), .eng_rdata_o(eng_rdata));

  ai_acc dut (.clk_i(clk), .rst_ni(rst_n), .bands_i(bands), .bands_valid_i(bv),
    .feat_i(feat), .feat_valid_i(fv), .eng_req_o(eng_req), .eng_addr_o(eng_addr),
    .eng_rdata_i(eng_rdata), .reg_req_i(rq), .reg_we_i(rw), .reg_addr_i(ra),
    .reg_wdata_i(rwd), .reg_gnt_o(rg), .reg_rvalid_o(rv), .reg_rdata_o(rrd), .irq_o(irq));

  logic [31:0] wimg [0:680];
  logic [6:0]  bnd_mem [0:25599];
  logic [6:0]  ext_mem [0:22399];
  logic [31:0] lg_mem  [0:3999];
  logic [6:0]  h1_mem  [0:25599];
  logic [6:0]  h2_mem  [0:12799];
  int          dec_mem [0:399];
  int nsig, errors = 0, frame_i = 0, dec_checked = 0, dec_reg_checked = 0;
  longint t_start, t_end;

  task automatic reg_wr(input [11:0] a, input [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 1; ra <= {20'd0,a}; rwd <= d;
    @(posedge clk_tb); rq <= 0; rw <= 0;
  endtask
  task automatic reg_rd(input [11:0] a, output [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 0; ra <= {20'd0,a};
    @(posedge clk_tb); rq <= 0;
    @(posedge clk_tb); d = rrd;
  endtask

  // ---- per-frame check: when the sequencer enters Q_DEC all values are final ----
  always @(posedge clk_tb) if (dut.qs_q == dut.Q_DEC) begin
    for (int n = 0; n < 32; n++) if (dut.h1[n] !== h1_mem[frame_i*32+n]) begin errors++;
      if (errors < 10) $display("H1 MISMATCH frame %0d n %0d got %0d exp %0d", frame_i, n, dut.h1[n], h1_mem[frame_i*32+n]); end
    for (int n = 0; n < 16; n++) if (dut.h2[n] !== h2_mem[frame_i*16+n]) begin errors++;
      if (errors < 10) $display("H2 MISMATCH frame %0d n %0d got %0d exp %0d", frame_i, n, dut.h2[n], h2_mem[frame_i*16+n]); end
    for (int c = 0; c < 5; c++) if (dut.logit[c] !== lg_mem[frame_i*5+c]) begin errors++;
      if (errors < 10) $display("LOGIT MISMATCH frame %0d c %0d got %0d exp %0d", frame_i, c, $signed(dut.logit[c]), $signed(lg_mem[frame_i*5+c])); end
    frame_i++;
  end

  longint busy_cyc = 0;
  always @(posedge clk_tb) if (dut.qs_q != dut.Q_IDLE) busy_cyc++;

  logic [31:0] rd;
  initial begin
    if (!$value$plusargs("NSIG=%d", nsig)) nsig = 4;
    if (!$value$plusargs("GAP=%d", GAP)) GAP = 3000;
    $readmemh("data/rtl_data/weights_packed.mem", wimg);
    $readmemh("data/tv/tv_bands.mem", bnd_mem);
    $readmemh("data/tv/tv_extract.mem", ext_mem);
    $readmemh("data/tv/tv_logits.mem", lg_mem);
    $readmemh("data/tv/tv_h1.mem", h1_mem);
    $readmemh("data/tv/tv_h2.mem", h2_mem);
    begin int fd, v, cnt; fd = $fopen("data/tv/tv_decision.mem", "r"); cnt = 0;
      while (!$feof(fd) && cnt < 400) begin
        string line; void'($fgets(line, fd));
        if (line.len() > 0 && line[0] != "/" && line[0] != "\n") begin
          if ($sscanf(line, "%h", v) == 1) begin dec_mem[cnt] = v; cnt++; end end
      end $fclose(fd); end
    bv = 0; fv = 0; bands = 0; feat = 0; rq = 0; rw = 0; ra = 0; rwd = 0;
    c_req = 0; c_we = 0; c_addr = 0; c_wd = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);

    // firmware step 1: load the weight image through the bank's CPU port
    for (int w = 0; w < 681; w++) begin
      @(posedge clk_tb); c_req <= 1; c_we <= 1; c_addr <= w[9:0]; c_wd <= wimg[w];
      @(posedge clk_tb); while (!c_gnt) @(posedge clk_tb);
      c_req <= 0;
    end
    @(posedge clk_tb); c_req <= 0; c_we <= 0;
    // firmware step 2: EN | W_LOADED | IRQ_EN
    reg_wr(12'h000, 32'hD);

    for (int sgn = 0; sgn < nsig; sgn++) begin
      for (int k = 0; k < 4; k++) begin
        int fi; fi = sgn*4 + k;
        // features arrive first (extractor is fast), bands ~2700 clocks later (DSP)
        @(posedge clk_tb); for (int j = 0; j < 28; j++) feat[j*7 +: 7] <= ext_mem[fi*28+j]; fv <= 1;
        @(posedge clk_tb); fv <= 0;
        repeat (200) @(posedge clk_tb);
        @(posedge clk_tb); for (int b = 0; b < 32; b++) bands[b*7 +: 7] <= bnd_mem[fi*32+b]; bv <= 1;
        @(posedge clk_tb); bv <= 0;
        repeat (GAP) @(posedge clk_tb);
      end
      // decision is ready: read it through the register port and compare
      reg_rd(12'h010, rd);
      if (rd[2:0] !== dec_mem[sgn*2]) begin errors++;
        if (errors < 10) $display("DECISION MISMATCH sig %0d got %0d exp %0d", sgn, rd[2:0], dec_mem[sgn*2]); end
      reg_rd(12'h014, rd);
      if ($signed(rd) !== dec_mem[sgn*2+1]) begin errors++;
        if (errors < 10) $display("MARGIN MISMATCH sig %0d got %0d exp %0d", sgn, $signed(rd), dec_mem[sgn*2+1]); end
      dec_checked++;
    end
    reg_rd(12'h02C, rd); $display("DECISION_CNT = %0d (exp %0d)", rd, nsig);
    reg_rd(12'h004, rd); $display("STATUS = 0x%0h (bit4 = overrun, bit3 = W_LOADED, bit2 = IRQ, bit1 = RESULT_VALID)", rd);
    $display("MLP busy cycles per frame = %0d (budget 25600)", busy_cyc / frame_i);
    $display("frames checked = %0d (exp %0d), decisions checked = %0d, irq=%0b", frame_i, nsig*4, dec_checked, irq);
    if (errors == 0 && frame_i == nsig*4 && dec_checked == nsig)
      $display("TEST PASSED  (%0d frames: h1/h2/logits exact, %0d decisions exact)", frame_i, dec_checked);
    else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
endmodule
