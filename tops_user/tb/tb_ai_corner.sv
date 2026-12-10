// tb_ai_corner.sv - Level-1 directed corner tests for ai_acc + ai_wbank (self-checking).
// Data: model/gen_ai_corner.py.  Phases:
//  P0 register defaults / RO writes / THR            P1 weight bank: full read-back, unused words, patterns
//  P2 W_LOADED gating (pair waits, then runs)        P3 band/feature arrival orders (bands 1st, feat 1st, same cycle, mixed)
//  P4 next pair arrives while busy (held, no overrun) P5 overrun (2 band pulses) + CLEAR
//  P6 EN=0 ignores inputs                            P7 CLEAR mid-group (idle) and CLEAR while busy
//  P8 IRQ_EN gating of irq_o                         P9 decision logic with zero layer-2 weights: ties, margin==THR, extremes
//  P10 reset mid-compute, bank contents survive      P11 CPU hammering the weight bank during compute (engine must win)
`timescale 1ns/1ps
module tb_ai_corner;
  localparam int NV = 44, NDEC = 32;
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

  // ---------------- data ----------------
  logic [31:0] wimg [0:680];
  logic [6:0]  feat_mem [0:NV*60-1];
  logic [6:0]  h1_mem [0:NV*32-1];
  logic [6:0]  h2_mem [0:NV*16-1];
  logic [31:0] lg_mem [0:NV*5-1];
  logic [31:0] grp_mem [0:(NV/4)*2-1];
  logic [31:0] dec_mem [0:NDEC*13-1];

  int errors = 0, checks = 0;
  task automatic check(input bit ok, input string msg);
    checks++;
    if (!ok) begin errors++; if (errors <= 30) $display("  FAIL: %s", msg); end
  endtask

  // ---------------- bus tasks ----------------
  task automatic reg_wr(input [11:0] a, input [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 1; ra <= {20'd0,a}; rwd <= d;
    @(posedge clk_tb); rq <= 0; rw <= 0;
  endtask
  task automatic reg_rd(input [11:0] a, output [31:0] d);
    @(posedge clk_tb); rq <= 1; rw <= 0; ra <= {20'd0,a};
    @(posedge clk_tb); rq <= 0;
    @(posedge clk_tb); d = rrd;
  endtask
  // CPU port tasks drive and sample on the FALLING edge: gnt depends on registers only, so gnt seen high at a
  // negedge means the request is accepted at the next posedge (no race with the DUT's own clock edge).
  task automatic cpu_wr(input int w, input [31:0] d);
    @(negedge clk); c_req = 1; c_we = 1; c_addr = w[9:0]; c_wd = d;
    while (!c_gnt) @(negedge clk);
    @(negedge clk); c_req = 0; c_we = 0;
  endtask
  task automatic cpu_rd(input int w, output [31:0] d);
    @(negedge clk); c_req = 1; c_we = 0; c_addr = w[9:0];
    while (!c_gnt) @(negedge clk);
    @(negedge clk); c_req = 0; d = c_rd;
  endtask
  task automatic load_image; for (int w = 0; w < 681; w++) cpu_wr(w, wimg[w]); endtask

  // ---------------- expected decision (independent SV implementation) ----------------
  task automatic exp_dec(input int v0, input int v1, input int v2, input int v3, input longint unsigned thr,
                         output int cls, output longint margin, output longint sc [5]);
    int best; longint second;
    for (int c = 0; c < 5; c++)
      sc[c] = longint'($signed(lg_mem[v0*5+c])) + longint'($signed(lg_mem[v1*5+c])) +
              longint'($signed(lg_mem[v2*5+c])) + longint'($signed(lg_mem[v3*5+c]));
    best = 0; for (int c = 1; c < 5; c++) if (sc[c] > sc[best]) best = c;
    second = -64'sh7FFF_FFFF_FFFF;
    for (int c = 0; c < 5; c++) if (c != best && sc[c] > second) second = sc[c];
    margin = sc[best] - second;
    cls = (margin < longint'(thr)) ? 5 : best;
  endtask

  // ---------------- per-frame hierarchical check (Q_DEC = values final) ----------------
  int pq [$];  bit frame_chk = 0; int frames_seen = 0;
  always @(posedge clk_tb) if (dut.qs_q == dut.Q_DEC && frame_chk) begin
    if (pq.size() == 0) check(0, "frame processed that was never sent");
    else begin
      automatic int v = pq.pop_front();
      for (int n = 0; n < 32; n++) check(dut.h1[n] === h1_mem[v*32+n], $sformatf("vec %0d h1[%0d] got %0d exp %0d", v, n, dut.h1[n], h1_mem[v*32+n]));
      for (int n = 0; n < 16; n++) check(dut.h2[n] === h2_mem[v*16+n], $sformatf("vec %0d h2[%0d] got %0d exp %0d", v, n, dut.h2[n], h2_mem[v*16+n]));
      for (int c = 0; c < 5; c++)  check(dut.logit[c] === lg_mem[v*5+c], $sformatf("vec %0d logit[%0d] got %0d exp %0d", v, c, $signed(dut.logit[c]), $signed(lg_mem[v*5+c])));
      frames_seen++;
    end
  end
  // irq_o must never be high while IRQ_EN is low
  always @(posedge clk_tb) if (rst_n && irq && !dut.irqen_q) check(0, "irq_o high while IRQ_EN=0");

  // ---------------- input driving ----------------
  task automatic drive_b(input int v); @(posedge clk_tb); for (int b = 0; b < 32; b++) bands[b*7 +: 7] <= feat_mem[v*60 + b]; bv <= 1; @(posedge clk_tb); bv <= 0; endtask
  task automatic drive_f(input int v); @(posedge clk_tb); for (int j = 0; j < 28; j++) feat[j*7 +: 7] <= feat_mem[v*60 + 32 + j]; fv <= 1; @(posedge clk_tb); fv <= 0; endtask
  // mode 0: bands then features, 1: features then bands, 2: same cycle
  task automatic send_pair(input int v, input int mode, input bit expect_frame = 1);
    if (expect_frame) pq.push_back(v);
    case (mode)
      0: begin drive_b(v); repeat (40) @(posedge clk_tb); drive_f(v); end
      1: begin drive_f(v); repeat (40) @(posedge clk_tb); drive_b(v); end
      default: begin
        @(posedge clk_tb);
        for (int b = 0; b < 32; b++) bands[b*7 +: 7] <= feat_mem[v*60 + b];
        for (int j = 0; j < 28; j++) feat[j*7 +: 7] <= feat_mem[v*60 + 32 + j];
        bv <= 1; fv <= 1; @(posedge clk_tb); bv <= 0; fv <= 0;
      end
    endcase
  endtask
  task automatic wait_idle; repeat (1200) @(posedge clk_tb); endtask
  logic [31:0] rd;
  task automatic wait_result(output bit ok);
    int t; ok = 0;
    for (t = 0; t < 400 && !ok; t++) begin reg_rd(12'h004, rd); if (rd[1]) ok = 1; else repeat (20) @(posedge clk_tb); end
  endtask

  // read RESULT/MARGIN/SCOREs and compare with an expected decision
  task automatic check_dec(input string tag, input int cls, input longint margin, input longint sc [5]);
    reg_rd(12'h010, rd); check(rd === cls, $sformatf("%s RESULT got %0d exp %0d", tag, rd, cls));
    reg_rd(12'h014, rd); check(rd === margin[31:0], $sformatf("%s MARGIN got %0d exp %0d", tag, rd, margin[31:0]));
    for (int c = 0; c < 5; c++) begin
      reg_rd(12'h018 + 4*c, rd); check(longint'($signed(rd)) === sc[c], $sformatf("%s SCORE%0d got %0d exp %0d", tag, c, $signed(rd), sc[c]));
    end
  endtask
  // run 4 vectors with the given arrival modes, then check the decision
  task automatic run_group(input string tag, input int v0, input int v1, input int v2, input int v3,
                           input int m0, input int m1, input int m2, input int m3, input longint unsigned thr);
    bit ok; int cls; longint margin; longint sc [5];
    send_pair(v0, m0); wait_idle(); send_pair(v1, m1); wait_idle();
    send_pair(v2, m2); wait_idle(); send_pair(v3, m3); wait_idle();
    wait_result(ok); check(ok, {tag, ": RESULT_VALID never set"});
    exp_dec(v0, v1, v2, v3, thr, cls, margin, sc);
    check_dec(tag, cls, margin, sc);
  endtask

  // ---------------- CPU hammer for P11 ----------------
  bit hammer_on = 0; int hammer_n = 0, hammer_bad = 0;
  initial begin
    logic [31:0] d; int w;
    forever begin
      @(posedge clk_tb);
      if (hammer_on) begin
        w = $urandom % 681; cpu_rd(w, d);
        if (d !== wimg[w]) hammer_bad++;
        w = 900 + ($urandom % 100); cpu_wr(w, 32'hC0DE0000 + w); cpu_rd(w, d);
        if (d !== 32'hC0DE0000 + w) hammer_bad++;
        hammer_n++;
      end
    end
  end

  // ---------------- main ----------------
  longint dec_total = 0;
  initial begin
    $readmemh("data/rtl_data/weights_packed.mem", wimg);
    $readmemh("data/corner/ai_feat.mem", feat_mem);
    $readmemh("data/corner/ai_h1.mem", h1_mem);
    $readmemh("data/corner/ai_h2.mem", h2_mem);
    $readmemh("data/corner/ai_lg.mem", lg_mem);
    $readmemh("data/corner/ai_grp.mem", grp_mem);
    $readmemh("data/corner/ai_dec.mem", dec_mem);
    bv = 0; fv = 0; bands = 0; feat = 0; rq = 0; rw = 0; ra = 0; rwd = 0; c_req = 0; c_we = 0; c_addr = 0; c_wd = 0;
    repeat (5) @(posedge clk_tb); rst_n = 1; repeat (2) @(posedge clk_tb);

    // ===== P0 =====
    $display("P0: register defaults");
    reg_rd(12'h000, rd); check(rd === 0, "CTRL reset");
    reg_rd(12'h004, rd); check(rd === 0, "STATUS reset");
    reg_rd(12'h008, rd); check(rd === 256, "THRESHOLD reset = 256");
    reg_rd(12'h00C, rd); check(rd === 4, "K_FRAMES = 4");
    reg_rd(12'h02C, rd); check(rd === 0, "DECISION_CNT reset");
    reg_rd(12'h030, rd); check(rd === 0, "undefined 0x30 reads 0");
    reg_rd(12'hFFC, rd); check(rd === 0, "undefined 0xFFC reads 0");
    for (int a = 12'h00C; a <= 12'h02C; a += 4) reg_wr(a, 32'hFFFF_FFFF);       // RO regs (0x08 is RW, restored below)
    reg_wr(12'h008, 32'hDEAD_BEEF); reg_rd(12'h008, rd); check(rd === 32'hDEAD_BEEF, "THRESHOLD full 32-bit RW");
    reg_wr(12'h008, 32'd256);
    reg_rd(12'h00C, rd); check(rd === 4, "K_FRAMES write ignored");
    reg_rd(12'h010, rd); check(rd === 0, "RESULT write ignored");
    reg_rd(12'h02C, rd); check(rd === 0, "DECISION_CNT write ignored");
    reg_wr(12'h000, 32'hFFFF_FFFC); reg_rd(12'h000, rd); check(rd === 32'hC, "CTRL keeps W_LOADED|IRQ_EN only (EN=0, CLEAR reads 0)");
    reg_wr(12'h000, 32'h0);

    // ===== P1 =====
    $display("P1: weight bank");
    load_image();
    for (int w = 0; w < 681; w++) begin cpu_rd(w, rd); check(rd === wimg[w], $sformatf("bank word %0d got %h exp %h", w, rd, wimg[w])); end
    for (int w = 681; w < 1024; w++) cpu_wr(w, w * 32'h0101_0101 ^ 32'hA5A5_5A5A);
    for (int w = 681; w < 1024; w++) begin cpu_rd(w, rd); check(rd === (w * 32'h0101_0101 ^ 32'hA5A5_5A5A), $sformatf("unused word %0d", w)); end
    cpu_rd(5, rd); check(rd === wimg[5], "network words untouched by unused-area writes");

    // ===== P2 =====
    $display("P2: W_LOADED gating");
    frame_chk = 1;
    reg_wr(12'h000, 32'h9);                                   // EN | IRQ_EN, no W_LOADED
    reg_rd(12'h004, rd); check(rd[3] === 1'b0, "STATUS.W_LOADED reads 0");
    send_pair(0, 0); repeat (3000) @(posedge clk_tb);
    reg_rd(12'h004, rd); check(rd[0] === 1'b0 && rd[1] === 1'b0, "P2 no start without W_LOADED");
    check(frames_seen == 0, "P2 no frame computed without W_LOADED");
    reg_wr(12'h000, 32'hD);                                   // + W_LOADED : the waiting pair must now run
    wait_idle(); check(frames_seen == 1, $sformatf("P2 waiting pair ran after W_LOADED (frames_seen=%0d)", frames_seen));
    begin bit ok; int cls; longint margin; longint sc [5];
      send_pair(1, 0); wait_idle(); send_pair(2, 0); wait_idle(); send_pair(3, 0); wait_idle();
      wait_result(ok); check(ok, "P2 RESULT_VALID");
      exp_dec(0, 1, 2, 3, 256, cls, margin, sc); check_dec("P2 group0", cls, margin, sc);
      check(cls === grp_mem[0] && margin[31:0] === grp_mem[1], "SV expected decision matches the Python golden (group 0)");
    end

    // ===== P3 =====
    $display("P3: arrival orders");
    run_group("P3 bands-first", 4, 5, 6, 7, 0, 0, 0, 0, 256);
    run_group("P3 feat-first",  8, 9, 10, 11, 1, 1, 1, 1, 256);
    run_group("P3 same-cycle",  12, 13, 14, 15, 2, 2, 2, 2, 256);
    run_group("P3 mixed",       16, 17, 18, 19, 0, 1, 2, 0, 256);
    reg_rd(12'h02C, rd); check(rd === 5, $sformatf("DECISION_CNT = 5 got %0d", rd));
    for (int g = 1; g <= 4; g++) begin end   // (group decisions cross-checked against file below)
    begin int cls; longint margin; longint sc [5];
      for (int g = 1; g < NV/4; g++) begin
        exp_dec(g*4, g*4+1, g*4+2, g*4+3, 256, cls, margin, sc);
        check(cls === grp_mem[g*2] && margin[31:0] === grp_mem[g*2+1], $sformatf("SV model vs Python golden, group %0d", g));
      end
    end

    // ===== P4 =====
    $display("P4: pair arrives while busy");
    begin bit ok; int cls; longint margin; longint sc [5];
      send_pair(20, 2); repeat (100) @(posedge clk_tb);
      reg_rd(12'h004, rd); check(rd[0] === 1'b1, "P4 BUSY while computing");
      send_pair(21, 2);                                        // held until the first finishes
      wait_idle(); wait_idle();
      send_pair(22, 2); repeat (100) @(posedge clk_tb); send_pair(23, 2);
      wait_idle(); wait_idle();
      wait_result(ok); check(ok, "P4 RESULT_VALID");
      reg_rd(12'h004, rd); check(rd[4] === 1'b0, "P4 no overrun when only one pair waits");
      exp_dec(20, 21, 22, 23, 256, cls, margin, sc); check_dec("P4", cls, margin, sc);
    end

    // ===== P5 =====
    $display("P5: overrun + CLEAR");
    drive_b(24); repeat (10) @(posedge clk_tb); drive_b(25);      // two band pulses, no features
    repeat (10) @(posedge clk_tb); reg_rd(12'h004, rd); check(rd[4] === 1'b1, "P5 OVERRUN sticky set");
    reg_wr(12'h000, 32'hF);                                    // CLEAR (EN|W_LOADED|IRQ_EN kept)
    reg_rd(12'h004, rd); check(rd[4:1] === 4'b0100, $sformatf("P5 after CLEAR: overrun/irq/result cleared, W_LOADED kept (got %b)", rd[4:0]));
    reg_rd(12'h000, rd); check(rd === 32'hD, "P5 CTRL after CLEAR keeps EN|W_LOADED|IRQ_EN");
    reg_rd(12'h018, rd); check(rd === 0, "P5 SCORE0 zeroed by CLEAR");
    repeat (50) @(posedge clk_tb); reg_rd(12'h004, rd); check(rd[0] === 1'b0, "P5 CLEAR dropped the lone band pulse (nothing started)");
    drive_f(26); repeat (3000) @(posedge clk_tb); reg_rd(12'h004, rd); check(rd[0] === 1'b0, "P5 lone feature pulse after CLEAR does not start");
    reg_wr(12'h000, 32'hF);

    // ===== P6 =====
    $display("P6: EN=0");
    reg_wr(12'h000, 32'hC);                                    // W_LOADED | IRQ_EN, EN=0
    send_pair(27, 2, 0); repeat (2000) @(posedge clk_tb);
    reg_rd(12'h004, rd); check(rd[0] === 1'b0, "P6 EN=0: nothing starts");
    check(dut.b_have_q === 1'b0 && dut.f_have_q === 1'b0, "P6 EN=0: inputs not latched");
    reg_wr(12'h000, 32'hD);

    // ===== P7 =====
    $display("P7: CLEAR mid-group");
    begin bit ok; int cls; longint margin; longint sc [5];
      send_pair(28, 2); wait_idle(); send_pair(29, 2); wait_idle();
      reg_wr(12'h000, 32'hF);                                  // CLEAR while idle: partial sum forgotten
      reg_rd(12'h018, rd); check(rd === 0, "P7 sums cleared");
      run_group("P7 group after idle CLEAR", 30, 31, 32, 33, 2, 2, 2, 2, 256);
      send_pair(34, 2); repeat (100) @(posedge clk_tb);
      reg_wr(12'h000, 32'hF);                                  // CLEAR while BUSY: frame in flight is not aborted
      wait_idle(); send_pair(35, 2); wait_idle(); send_pair(36, 2); wait_idle(); send_pair(37, 2); wait_idle();
      wait_result(ok); check(ok, "P7 RESULT_VALID after CLEAR-while-busy");
      exp_dec(34, 35, 36, 37, 256, cls, margin, sc); check_dec("P7 busy-CLEAR group (in-flight frame counts)", cls, margin, sc);
    end

    // ===== P8 =====
    $display("P8: IRQ_EN gating");
    begin bit ok;
      reg_wr(12'h000, 32'hF); reg_wr(12'h000, 32'h5);          // EN|W_LOADED, IRQ_EN=0
      check(irq === 1'b0, "P8 irq low before decision");
      send_pair(38, 2); wait_idle(); send_pair(39, 2); wait_idle(); send_pair(40, 2); wait_idle(); send_pair(41, 2); wait_idle();
      wait_result(ok); check(ok, "P8 RESULT_VALID");
      reg_rd(12'h004, rd); check(rd[2] === 1'b1, "P8 STATUS.IRQ set");
      check(irq === 1'b0, "P8 irq_o stays low with IRQ_EN=0");
      reg_wr(12'h000, 32'hD); @(posedge clk_tb); @(posedge clk_tb); check(irq === 1'b1, "P8 irq_o rises when IRQ_EN set");
      reg_wr(12'h000, 32'hF); @(posedge clk_tb); check(irq === 1'b0, "P8 CLEAR drops irq_o");
      reg_rd(12'h004, rd); check(rd[2:1] === 2'b00, "P8 CLEAR drops IRQ and RESULT_VALID");
      reg_wr(12'h000, 32'hD);
    end
    frame_chk = 0; pq.delete();

    // ===== P9 =====
    $display("P9: decision logic (zero layer-2 weights), %0d cases", NDEC);
    for (int w = 608; w < 628; w++) cpu_wr(w, 32'd0);
    for (int k = 0; k < NDEC; k++) begin
      bit ok; int cls; longint margin; longint sc [5];
      for (int c = 0; c < 5; c++) cpu_wr(676 + c, dec_mem[k*13 + c]);
      reg_wr(12'h008, dec_mem[k*13 + 5]);
      reg_wr(12'h000, 32'hF);
      for (int f = 0; f < 4; f++) begin send_pair(k % NV, 2, 0); wait_idle(); end
      wait_result(ok); check(ok, $sformatf("P9 case %0d RESULT_VALID", k));
      reg_rd(12'h010, rd); check(rd === dec_mem[k*13+6], $sformatf("P9 case %0d RESULT got %0d exp %0d (thr=%0d b2=%0d,%0d,%0d,%0d,%0d)", k, rd, dec_mem[k*13+6], dec_mem[k*13+5], $signed(dec_mem[k*13]), $signed(dec_mem[k*13+1]), $signed(dec_mem[k*13+2]), $signed(dec_mem[k*13+3]), $signed(dec_mem[k*13+4])));
      reg_rd(12'h014, rd); check(rd === dec_mem[k*13+7], $sformatf("P9 case %0d MARGIN got %0d exp %0d", k, rd, dec_mem[k*13+7]));
      for (int c = 0; c < 5; c++) begin reg_rd(12'h018 + 4*c, rd); check(rd === dec_mem[k*13+8+c], $sformatf("P9 case %0d SCORE%0d got %0d exp %0d", k, c, $signed(rd), $signed(dec_mem[k*13+8+c]))); end
    end
    reg_wr(12'h008, 32'd256); reg_wr(12'h000, 32'hF);
    load_image();                                              // restore the real network
    reg_rd(12'h02C, rd); $display("   DECISION_CNT so far = %0d", rd);

    // ===== P10 =====
    $display("P10: reset mid-compute");
    frame_chk = 1; pq.delete();
    send_pair(40, 2, 0); repeat (150) @(posedge clk_tb);
    rst_n = 0; repeat (3) @(posedge clk_tb); rst_n = 1; repeat (3) @(posedge clk_tb); pq.delete();
    reg_rd(12'h000, rd); check(rd === 0, "P10 CTRL after reset");
    reg_rd(12'h004, rd); check(rd === 0, "P10 STATUS after reset");
    reg_rd(12'h008, rd); check(rd === 256, "P10 THRESHOLD after reset");
    reg_rd(12'h02C, rd); check(rd === 0, "P10 DECISION_CNT after reset");
    for (int w = 0; w < 681; w += 17) begin cpu_rd(w, rd); check(rd === wimg[w], $sformatf("P10 bank word %0d survived reset", w)); end
    begin bit ok; int cls; longint margin; longint sc [5];
      reg_wr(12'h000, 32'hD);
      run_group("P10 group after reset", 40, 41, 42, 43, 2, 2, 2, 2, 256);
      reg_rd(12'h02C, rd); check(rd === 1, "P10 DECISION_CNT = 1");
    end

    // ===== P11 =====
    $display("P11: CPU hammering the weight bank during compute");
    reg_wr(12'h000, 32'hF); hammer_on = 1;
    run_group("P11 compute under CPU traffic", 0, 1, 2, 3, 2, 2, 2, 2, 256);
    hammer_on = 0; repeat (50) @(posedge clk_tb);
    $display("   %0d hammer iterations, %0d bad", hammer_n, hammer_bad);
    check(hammer_n > 100, "P11 hammer actually ran");
    check(hammer_bad == 0, "P11 CPU reads/writes were correct while the engine was running");

    $display("------------------------------------------------------------");
    $display("checks = %0d, failures = %0d, frames checked internally = %0d", checks, errors, frames_seen);
    if (errors == 0) $display("TEST PASSED  (ai_acc + ai_wbank corner tests)"); else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
  initial begin #(30_000_000); $display("TEST FAILED  watchdog (30 ms)"); $finish; end
endmodule
