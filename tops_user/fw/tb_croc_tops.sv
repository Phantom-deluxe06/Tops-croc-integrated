// Copyright 2024 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51
//
// Authors:
// - Philippe Sauter <phsauter@iis.ee.ethz.ch>
// - Enrico Zelioli <ezelioli@iis.ee.ethz.ch>


module tb_croc_tops #(
  parameter int unsigned GpioCount = 32
);

  import tb_croc_pkg::*;

  // Signals fully controlled by the VIP
  // use VIP functions/tasks to manipulate these signals
  logic rst_n;
  logic sys_clk;
  logic ref_clk;

  logic jtag_tck;
  logic jtag_trst_n;
  logic jtag_tms;
  logic jtag_tdi;
  logic jtag_tdo;

  logic uart_rx;
  logic uart_tx;

  // Signals partially controlled by the VIP
  logic [GpioCount-1:0] gpio_in;
  logic [GpioCount-1:0] gpio_out;
  logic [GpioCount-1:0] gpio_out_en;

  // ---- TOPS ADC pins (parallel interface model below) ----
  logic [15:0] adc_par_data   = '0;
  logic        adc_par_strobe = 1'b0;
  logic        adc_convst, adc_sclk, adc_cs_n;

  // Signals controlled by the testbench

  /////////////////////////////
  //  Command Line Arguments //
  /////////////////////////////

  string binary_path;

  initial begin
    // $value$plusargs defines what to look for (here +binary=...)
    if ($value$plusargs("binary=%s", binary_path)) begin
      $display("Running program: %s", binary_path);
    end else begin
      $display("No binary path provided. Running helloworld.");
      binary_path = "../sw/bin/helloworld.hex";
    end
  end

  ////////////
  //  VIP   //
  ////////////
  // Verification IP
  // - drives clocks and resets
  // - provides helper tasks and functions for JTAG, namely:
  //   - jtag_load_hex: loads a hex file into the DUT's memory
  //   - jtag_write_reg32: write 32-bit value to DUT
  //   - jtag_read_reg32: read 32-bit value from DUT
  //   - jtag_halt / jtag_resume: control core execution
  //   - jtag_wait_for_eoc: wait for end of code execution (core writes non-zero to status register)
  // - prints UART output to console (you can also write via uart_write_byte)
  // - internal GPIO loopback for helloworld test

  croc_vip #(
    .GpioCount ( GpioCount )
  ) i_vip (
    .rst_no        ( rst_n       ),
    .sys_clk_o     ( sys_clk     ),
    .ref_clk_o     ( ref_clk     ),
    .jtag_tck_o    ( jtag_tck    ),
    .jtag_trst_no  ( jtag_trst_n ),
    .jtag_tms_o    ( jtag_tms    ),
    .jtag_tdi_o    ( jtag_tdi    ),
    .jtag_tdo_i    ( jtag_tdo    ),
    .uart_rx_o     ( uart_rx     ),
    .uart_tx_i     ( uart_tx     ),
    .gpio_out_en_i ( gpio_out_en ),
    .gpio_out_i    ( gpio_out    ),
    .gpio_in_o     ( gpio_in     )
  );

  ////////////
  //  DUT   //
  ////////////

  `ifdef TARGET_NETLIST_YOSYS
  \croc_soc$croc_chip.i_croc_soc i_croc_soc (
  `else
  croc_soc #(
    .GpioCount ( GpioCount )
  ) i_croc_soc (
  `endif
    .clk_i         ( sys_clk     ),
    .rst_ni        ( rst_n       ),
    .ref_clk_i     ( ref_clk     ),
    .testmode_i    ( 1'b0        ),
    .status_o      (             ),
    .jtag_tck_i    ( jtag_tck    ),
    .jtag_tdi_i    ( jtag_tdi    ),
    .jtag_tdo_o    ( jtag_tdo    ),
    .jtag_tms_i    ( jtag_tms    ),
    .jtag_trst_ni  ( jtag_trst_n ),
    .uart_rx_i     ( uart_rx     ),
    .uart_tx_o     ( uart_tx     ),
    .gpio_i        ( gpio_in     ),
    .gpio_o        ( gpio_out    ),
    .gpio_out_en_o ( gpio_out_en ),
    .tops_adc_par_data_i   ( adc_par_data   ),
    .tops_adc_par_strobe_i ( adc_par_strobe ),
    .tops_adc_par_iq_i     ( 1'b0           ),
    .tops_adc_convst_o     ( adc_convst     ),
    .tops_adc_spi_sclk_o   ( adc_sclk       ),
    .tops_adc_spi_cs_n_o   ( adc_cs_n       ),
    .tops_adc_spi_miso_i   ( 1'b0           )
  );

  // ---------------------------------------------------------------------------------------------
  // TOPS ADC model: once the firmware sets ADC.CTRL.EN, stream +tops_nsig signals (4 frames x 256
  // samples each) from +tops_adc=<tv_adc.mem>, one sample every 100 system clocks (parallel, 14 bit,
  // rising strobe). Actions 1 ns after the clock edge (no same-edge race).
  // ---------------------------------------------------------------------------------------------
  logic [15:0] tops_adc_mem [0:204799];
  initial begin
    int    nsig;
    string adc_path;
    if (!$value$plusargs("tops_nsig=%d", nsig)) nsig = 2;
    if (!$value$plusargs("tops_adc=%s", adc_path)) adc_path = "../tops_user/data/tv/tv_adc.mem";
    $readmemh(adc_path, tops_adc_mem);
    wait (i_croc_soc.i_user.i_tops.u_adc.en_q === 1'b1);
    $display("@%t | [TOPS ADC] firmware enabled the ADC: streaming %0d signals from %s", $time, nsig, adc_path);
    for (int n = 0; n < nsig * 1024; n++) begin
      @(posedge sys_clk); #1ns adc_par_data = tops_adc_mem[n];
      repeat (3) @(posedge sys_clk); #1ns adc_par_strobe = 1'b1;
      repeat (8) @(posedge sys_clk); #1ns adc_par_strobe = 1'b0;
      repeat (100 - 12) @(posedge sys_clk);
    end
    $display("@%t | [TOPS ADC] all %0d samples sent", $time, nsig * 1024);
  end
  // print each decision as the hardware makes it (debug aid; the firmware does the checking)
  logic tops_resvalid_d = 1'b0;
  always @(posedge sys_clk) tops_resvalid_d <= i_croc_soc.i_user.i_tops.u_ai.resvalid_q;
  always @(posedge sys_clk)
    if (i_croc_soc.i_user.i_tops.u_ai.resvalid_q && !tops_resvalid_d)
      $display("@%t | [TOPS] decision %0d: class %0d, margin %0d, irq to core", $time,
               i_croc_soc.i_user.i_tops.u_ai.deccnt_q, i_croc_soc.i_user.i_tops.u_ai.result_q,
               i_croc_soc.i_user.i_tops.u_ai.margin_q);

  /////////////////
  //  Testbench  //
  /////////////////

  logic [31:0] tb_data;

  initial begin
    $timeformat(-9, 0, "ns", 12); // 1: scale (ns=-9), 2: decimals, 3: suffix, 4: print-field width

    // wait for reset
    #ClkPeriodSys;

    #1us;
    if ($isunknown(jtag_tdo)) begin
      $fatal(1, "[JTAG] Output is unknown (X) after reset");
    end

    // init jtag
    i_vip.jtag_init();

    // write test value to sram
    i_vip.jtag_write_reg32(SramBaseAddr, 32'h1234_5678, 1'b1);

    // load binary to sram
    i_vip.jtag_load_hex(binary_path);

    // TOPS: the host also loads the weight image straight into the TOPS weight bank (0x2000_3000)
    begin
      string wpath;
      if ($value$plusargs("tops_weights=%s", wpath)) i_vip.jtag_load_hex(wpath);
      else $display("@%t | [TOPS] no +tops_weights given: weight bank not loaded (firmware check 1 will fail)", $time);
    end

    // wake core from WFI by writing to CLINT msip
    $display("@%t | [CORE] Waking core via CLINT msip", $time);
    i_vip.jtag_write_reg32(ClintBaseAddr, 32'h1);

    // halt core
    i_vip.jtag_halt();

    // resume core
    i_vip.jtag_resume();

    // wait for non-zero return value (written into core status register)
    $display("@%t | [CORE] Wait for end of code...", $time);
    i_vip.jtag_wait_for_eoc(tb_data);

    // finish simulation
    repeat(50) @(posedge sys_clk);
    $finish();
  end

  ////////////////
  //  Waveform  //
  ////////////////
  // start waveform dump at time 0, independent of stimuli
  initial begin
    `ifdef TRACE_WAVE
      $dumpfile("croc.vcd");
      $dumpvars(1, i_croc_soc);
    `endif
  end

  // flush waveform dump when simulation ends
  final begin
    `ifdef TRACE_WAVE
      $dumpflush;
    `endif
  end

endmodule
