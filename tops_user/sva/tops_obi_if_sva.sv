`timescale 1ns/1ps
// tops_obi_if_sva.sv - OBI subordinate protocol + register-port handshake (bound, RTL unchanged)
module tops_obi_if_sva #(parameter int IdWidth = 1) (
  input logic clk_i, rst_ni,
  input logic obi_req, obi_gnt, obi_rvalid, input logic [IdWidth-1:0] obi_aid, obi_rid,
  input logic reg_req_o, reg_gnt_i, reg_we_o, input logic [31:0] reg_addr_o, reg_wdata_o
);
  int unsigned outstanding;
  logic [IdWidth-1:0] exp_rid;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) begin outstanding <= 0; exp_rid <= '0; end
    else begin
      outstanding <= outstanding + ((obi_req && obi_gnt) ? 1 : 0) - (obi_rvalid ? 1 : 0);
      if (obi_req && obi_gnt) exp_rid <= obi_aid;
    end

  a_one_outstanding: assert property (@(posedge clk_i) disable iff (!rst_ni) outstanding <= 1)
                     else $error("SVA FAIL tops_obi_if: more than one outstanding OBI transaction");
  a_rvalid_needs_txn: assert property (@(posedge clk_i) disable iff (!rst_ni) obi_rvalid |-> outstanding == 1)
                     else $error("SVA FAIL tops_obi_if: rvalid without an accepted request");
  a_rid_matches:     assert property (@(posedge clk_i) disable iff (!rst_ni) obi_rvalid |-> obi_rid == exp_rid)
                     else $error("SVA FAIL tops_obi_if: rid does not match the accepted aid");
  a_no_gnt_when_busy: assert property (@(posedge clk_i) disable iff (!rst_ni) outstanding != 0 && !obi_rvalid |-> !obi_gnt)
                     else $error("SVA FAIL tops_obi_if: granted a second request while one is open");
  a_reg_req_held:    assert property (@(posedge clk_i) disable iff (!rst_ni)
                       reg_req_o && !reg_gnt_i |=> reg_req_o && $stable(reg_addr_o) && $stable(reg_we_o) && $stable(reg_wdata_o))
                     else $error("SVA FAIL tops_obi_if: register request changed or dropped before grant");
  c_txn: cover property (@(posedge clk_i) disable iff (!rst_ni) obi_rvalid);
endmodule

bind tops_obi_if tops_obi_if_sva #(.IdWidth(IdWidth)) u_tops_obi_if_sva (
  .clk_i, .rst_ni, .obi_req(obi_req_i.req), .obi_gnt(obi_rsp_o.gnt), .obi_rvalid(obi_rsp_o.rvalid),
  .obi_aid(obi_req_i.a.aid), .obi_rid(obi_rsp_o.r.rid),
  .reg_req_o, .reg_gnt_i, .reg_we_o, .reg_addr_o, .reg_wdata_o);
