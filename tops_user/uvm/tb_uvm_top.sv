// tb_uvm_top.sv - top module for the TOPS UVM environment. +UVM_TESTNAME=<test> +SEED=<n> +NSIG=<n>
`timescale 1ns/1ps
module tb_uvm_top;
  import uvm_pkg::*;
  import tops_uvm_pkg::*;
  import croc_pkg::*;

  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  initial begin repeat (5) @(posedge clk); #1 rst_n = 1; end

  obi_if obi (clk, rst_n);
  adc_if adc (clk, rst_n);

  sbr_obi_req_t req; sbr_obi_rsp_t rsp;
  always_comb begin
    req = '0;
    req.req = obi.req; req.a.addr = obi.addr; req.a.we = obi.we; req.a.be = obi.be;
    req.a.wdata = obi.wdata; req.a.aid = obi.aid;
  end
  assign obi.gnt = rsp.gnt;  assign obi.rvalid = rsp.rvalid; assign obi.rdata = rsp.r.rdata;
  assign obi.rid = rsp.r.rid; assign obi.err = rsp.r.err;

  tops_top #(.obi_req_t(sbr_obi_req_t), .obi_rsp_t(sbr_obi_rsp_t), .IdWidth(IdW), .WBANK_USE_MACRO(1'b0)) dut (
    .clk_i(clk), .rst_ni(rst_n), .obi_req_i(req), .obi_rsp_o(rsp),
    .adc_par_data_i(adc.par_data), .adc_par_strobe_i(adc.par_strobe), .adc_par_iq_i(adc.par_iq),
    .adc_convst_o(adc.convst), .adc_spi_sclk_o(adc.sclk), .adc_spi_cs_n_o(adc.cs_n), .adc_spi_miso_i(adc.miso),
    .irq_o(adc.irq));

  // ---- golden data ----
  localparam int MAXS = 400;
  logic [15:0] adc_mem [0:MAXS*1024-1];
  logic [31:0] dec_mem [0:MAXS*8-1];
  logic [31:0] wimg    [0:680];
  initial begin
    tops_golden g;
    int seed, nsig, total, fd;
    string dir;
    g = new("golden");
    if (!$value$plusargs("SEED=%d", seed)) seed = 1;
    dir = $sformatf("data/l2/s%0d", seed);
    fd = $fopen({dir, "/meta.txt"}, "r");
    if (fd == 0) $fatal(1, "cannot open %s/meta.txt", dir);
    void'($fscanf(fd, "%d", total)); $fclose(fd);
    if (!$value$plusargs("NSIG=%d", nsig) || nsig > total) nsig = (total < 20) ? total : 20;
    $readmemh({dir, "/adc.mem"}, adc_mem);
    $readmemh({dir, "/dec.mem"}, dec_mem);
    $readmemh("data/rtl_data/weights_packed.mem", wimg);
    g.ns = nsig; g.seed = seed;
    for (int i = 0; i < nsig*1024; i++) g.adc.push_back(adc_mem[i]);
    for (int i = 0; i < nsig*8; i++)    g.dec.push_back(dec_mem[i]);
    for (int i = 0; i < 681; i++)       g.wimg.push_back(wimg[i]);
    void'($urandom(seed));
    uvm_config_db #(tops_golden)::set(null, "*", "golden", g);
    uvm_config_db #(virtual obi_if)::set(null, "*", "obi_vif", obi);
    uvm_config_db #(virtual adc_if)::set(null, "*", "adc_vif", adc);
    run_test();
  end
  initial begin #(64'd2_000_000_000); $display("TEST FAILED  watchdog (2 s)"); $finish; end
endmodule
