// tops_ifs.sv - interfaces used by the TOPS UVM environment
interface obi_if (input logic clk, input logic rst_n);
  logic        req, gnt, we, rvalid, err;
  logic [31:0] addr, wdata, rdata;
  logic [3:0]  be;
  logic [2:0]  aid, rid;
endinterface

interface adc_if (input logic clk, input logic rst_n);
  logic [15:0] par_data;
  logic        par_strobe, par_iq, convst, sclk, cs_n, miso;
  logic        irq;              // AI decision interrupt (observed by the test)
endinterface
