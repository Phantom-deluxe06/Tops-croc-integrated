// ============================================================================
// tops_obi_if.sv - OBI subordinate -> simple register port (shared by all blocks)
// ----------------------------------------------------------------------------
// WHY: every TOPS block (ADC adapter, DSP, AI-Acc, weight bank) needs to talk
// OBI to Croc. Writing the OBI handshake once, here, means the blocks only
// see a very simple port:
//
//     reg_req_o   : a request is waiting (stays high until reg_gnt_i)
//     reg_gnt_i   : the block accepts it this cycle
//     reg_rvalid_i: response ready (MUST come at least 1 cycle AFTER reg_gnt_i)
//     reg_rdata_i : read data, valid together with reg_rvalid_i
//
// Only ONE transaction is in flight at a time (config registers do not need
// speed). OBI 'gnt' never depends on 'req' combinationally (Croc: CombGnt=0).
// Word accesses only: byte enables are passed on, blocks may ignore them.
// ============================================================================
module tops_obi_if #(
    parameter type obi_req_t = logic,
    parameter type obi_rsp_t = logic,
    /// width of the OBI id field (Croc: croc_pkg::SbrObiCfg.IdWidth)
    parameter int unsigned IdWidth = 1
) (
    input  logic        clk_i,
    input  logic        rst_ni,

    // ---- OBI side (from Croc / user-domain demux) ----
    input  obi_req_t    obi_req_i,
    output obi_rsp_t    obi_rsp_o,

    // ---- register port (to the block) ----
    output logic        reg_req_o,
    output logic        reg_we_o,
    output logic [31:0] reg_addr_o,
    output logic [3:0]  reg_be_o,
    output logic [31:0] reg_wdata_o,
    input  logic        reg_gnt_i,
    input  logic        reg_rvalid_i,
    input  logic [31:0] reg_rdata_i
);

  // the request is parked here between the OBI grant and the block's grant
  logic        held_q;       // accepted from OBI, not yet granted by the block
  logic        wait_q;       // granted by the block, waiting for its response
  logic        we_q;
  logic [31:0] addr_q, wdata_q;
  logic [3:0]  be_q;
  logic [IdWidth-1:0] aid_q;

  wire obi_gnt = !held_q && !wait_q;           // depends on registers only

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      held_q  <= 1'b0;
      wait_q  <= 1'b0;
      we_q    <= 1'b0;
      addr_q  <= '0;
      wdata_q <= '0;
      be_q    <= '0;
      aid_q   <= '0;
    end else begin
      if (obi_req_i.req && obi_gnt) begin      // take the request
        held_q  <= 1'b1;
        we_q    <= obi_req_i.a.we;
        addr_q  <= obi_req_i.a.addr;
        wdata_q <= obi_req_i.a.wdata;
        be_q    <= obi_req_i.a.be;
        aid_q   <= obi_req_i.a.aid;
      end
      if (held_q && reg_gnt_i) begin           // block took it
        held_q <= 1'b0;
        wait_q <= 1'b1;
      end
      if (wait_q && reg_rvalid_i) wait_q <= 1'b0;   // response goes out now
    end
  end

  // ---- to the block ----
  assign reg_req_o   = held_q;
  assign reg_we_o    = we_q;
  assign reg_addr_o  = addr_q;
  assign reg_be_o    = be_q;
  assign reg_wdata_o = wdata_q;

  // ---- to OBI ----
  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = obi_gnt;
    obi_rsp_o.rvalid  = wait_q && reg_rvalid_i;
    obi_rsp_o.r.rdata = reg_rdata_i;
    obi_rsp_o.r.rid   = aid_q;
    obi_rsp_o.r.err   = 1'b0;
  end

endmodule
