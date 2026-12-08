// ============================================================================
// tb_ai_wbank.sv - Phase 4.1 testbench for ai_wbank (+ ai_sram_1rw)
// ----------------------------------------------------------------------------
// What it checks:
//   T1  CPU writes the 681-word weight image (rtl_data/weights_packed.mem)
//   T2  CPU reads every word back           -> must equal the file
//   T3  engine reads every word             -> must equal the file
//   T4  engine and CPU request together     -> engine always wins,
//                                              CPU never granted while engine reads,
//                                              both still get correct data
//   T5  words 681..1023 written + read      -> whole 1024-word range works
// Runs identically with USE_MACRO=1 (SAED32 macro) and USE_MACRO=0 (flops).
// ============================================================================
`timescale 1ns/1ps

`ifndef USE_MACRO_DEF
  `define USE_MACRO_DEF 1
`endif

module tb_ai_wbank;

  localparam int  NUM_WORDS = 1024;
  localparam int  AW        = 10;
  localparam int  IMG_WORDS = 681;
  localparam bit  USE_MACRO = `USE_MACRO_DEF;

  logic          clk = 0, rst_ni = 0;
  logic          cpu_req = 0, cpu_we = 0;
  logic [AW-1:0] cpu_addr = 0;
  logic [31:0]   cpu_wdata = 0;
  logic          cpu_gnt, cpu_rvalid;
  logic [31:0]   cpu_rdata;
  logic          eng_req = 0;
  logic [AW-1:0] eng_addr = 0;
  logic [31:0]   eng_rdata;

  always #5 clk = ~clk;      // 100 MHz

  ai_wbank #(.USE_MACRO(USE_MACRO), .NUM_WORDS(NUM_WORDS)) dut (
    .clk_i(clk), .rst_ni(rst_ni),
    .cpu_req_i(cpu_req), .cpu_we_i(cpu_we), .cpu_addr_i(cpu_addr), .cpu_wdata_i(cpu_wdata),
    .cpu_gnt_o(cpu_gnt), .cpu_rvalid_o(cpu_rvalid), .cpu_rdata_o(cpu_rdata),
    .eng_req_i(eng_req), .eng_addr_i(eng_addr), .eng_rdata_o(eng_rdata)
  );

  logic [31:0] img [IMG_WORDS];
  string       wfile;
  int          errors = 0, checks = 0;

  // ---------------- helpers ----------------
  task automatic check(input string what, input int a, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      if (errors <= 10) $display("  ERROR %s addr=%0d got=%08h exp=%08h", what, a, got, exp);
    end
  endtask

  // CPU access, OBI style: hold req until gnt, response next cycle
  task automatic cpu_access(input bit we, input int a, input logic [31:0] wd, output logic [31:0] rd);
    cpu_req   <= 1'b1;
    cpu_we    <= we;
    cpu_addr  <= a[AW-1:0];
    cpu_wdata <= wd;
    do @(posedge clk); while (!cpu_gnt);
    cpu_req <= 1'b0;
    cpu_we  <= 1'b0;
    @(negedge clk);                       // sample the response mid-cycle
    if (!cpu_rvalid) begin errors++; $display("  ERROR no rvalid after grant, addr=%0d", a); end
    rd = cpu_rdata;
  endtask

  // ---------------- grant rule monitor (T4) ----------------
  always @(posedge clk) begin
    if (rst_ni && eng_req && cpu_gnt) begin
      errors++;
      $display("  ERROR CPU granted while engine reading @%0t", $time);
    end
  end

  // ---------------- main ----------------
  initial begin
    logic [31:0] rd;
    int          a;
    if (!$value$plusargs("WFILE=%s", wfile)) wfile = "rtl_data/weights_packed.mem";
    $readmemh(wfile, img);
    $display("=== tb_ai_wbank : USE_MACRO=%0d, image %s ===", USE_MACRO, wfile);
    if (img[0] === 32'hx) begin $display("FATAL: could not read %s", wfile); $finish; end

    repeat (3) @(posedge clk);
    rst_ni <= 1'b1;
    @(posedge clk);

    // T1: write image
    for (a = 0; a < IMG_WORDS; a++) cpu_access(1, a, img[a], rd);
    $display("T1 wrote %0d words", IMG_WORDS);

    // T2: CPU read-back
    for (a = 0; a < IMG_WORDS; a++) begin
      cpu_access(0, a, 0, rd);
      check("T2 cpu read", a, rd, img[a]);
    end
    $display("T2 CPU read-back done, errors so far = %0d", errors);

    // T3: engine streaming reads (one per cycle, like the MLP engine does)
    for (a = 0; a <= IMG_WORDS; a++) begin
      @(negedge clk);
      if (a > 0) check("T3 eng read", a - 1, eng_rdata, img[a - 1]);  // data of previous request
      eng_req  <= (a < IMG_WORDS);
      eng_addr <= a[AW-1:0];
    end
    @(negedge clk); eng_req <= 1'b0;
    $display("T3 engine read done, errors so far = %0d", errors);

    // T4: contention - engine reads a burst while the CPU keeps asking
    fork
      begin : eng_burst
        for (int i = 0; i <= 40; i++) begin
          @(negedge clk);
          if (i > 0) check("T4 eng read", 100 + i - 1, eng_rdata, img[100 + i - 1]);
          eng_req  <= (i < 40);
          eng_addr <= AW'(100 + i);
        end
      end
      begin : cpu_wait
        @(negedge clk); @(negedge clk);
        cpu_access(0, 500, 0, rd);      // must wait until the burst ends
        check("T4 cpu read", 500, rd, img[500]);
      end
    join
    $display("T4 contention done, errors so far = %0d", errors);

    // T5: the unused upper words also work (all macros addressed)
    for (a = IMG_WORDS; a < NUM_WORDS; a++) cpu_access(1, a, {a[15:0], ~a[15:0]}, rd);
    for (a = IMG_WORDS; a < NUM_WORDS; a++) begin
      cpu_access(0, a, 0, rd);
      check("T5 upper", a, rd, {a[15:0], ~a[15:0]});
    end
    // image must still be intact after the upper writes
    for (a = 0; a < IMG_WORDS; a += 37) begin
      cpu_access(0, a, 0, rd);
      check("T5 image intact", a, rd, img[a]);
    end

    $display("==================================================");
    if (errors == 0) $display("  TEST PASSED  (%0d checks, USE_MACRO=%0d)", checks, USE_MACRO);
    else             $display("  TEST FAILED  (%0d errors in %0d checks)", errors, checks);
    $display("==================================================");
    $finish;
  end

  // waveform dump for Verdi (VCS: add +define+FSDB and -kdb)
`ifdef FSDB
  initial begin
    $fsdbDumpfile("tb_ai_wbank.fsdb");
    $fsdbDumpvars(0, tb_ai_wbank, "+all");
  end
`endif

  initial begin #2_000_000; $display("FATAL: timeout"); $finish; end

endmodule
