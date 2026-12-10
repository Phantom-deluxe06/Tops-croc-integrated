// tb_tops_obi_if.sv - unit test of tops_obi_if with a dummy 16-register block.
// Writes 16 registers with different OBI ids, reads them back, checks data + rid.
module tb_if;
  import croc_pkg::*;
  logic clk=0, rst_n=0; always #5 clk=~clk;
  sbr_obi_req_t rq; sbr_obi_rsp_t rs;
  logic r_req,r_we; logic [31:0] r_addr,r_wd,r_rd; logic [3:0] r_be; logic r_gnt,r_rv;
  tops_obi_if #(.obi_req_t(sbr_obi_req_t), .obi_rsp_t(sbr_obi_rsp_t), .IdWidth(3)) dut (
    .clk_i(clk), .rst_ni(rst_n), .obi_req_i(rq), .obi_rsp_o(rs),
    .reg_req_o(r_req), .reg_we_o(r_we), .reg_addr_o(r_addr), .reg_be_o(r_be), .reg_wdata_o(r_wd),
    .reg_gnt_i(r_gnt), .reg_rvalid_i(r_rv), .reg_rdata_i(r_rd));
  // dummy block: 16 registers, gnt=req, rvalid one cycle later
  logic [31:0] mem [16];
  assign r_gnt = r_req;
  always @(posedge clk) begin
    r_rv <= r_req && r_gnt;
    if (r_req && r_gnt) begin
      if (r_we) mem[r_addr[5:2]] <= r_wd;
      r_rd <= mem[r_addr[5:2]];
    end
  end
  int errors=0, n=0;
  task automatic xfer(input logic we, input logic [31:0] a, input logic [31:0] wd, input logic [2:0] id, output logic [31:0] rd, output logic [2:0] rid);
    int t;
    rq.req <= 1; rq.a.we<=we; rq.a.addr<=a; rq.a.wdata<=wd; rq.a.be<=4'hF; rq.a.aid<=id;
    while(!rs.gnt) @(negedge clk); @(negedge clk);   // request held until gnt
    rq.req <= 0;
    t=0; while(!rs.rvalid) begin @(negedge clk); t++; if(t>20) begin $display("TIMEOUT"); errors++; break; end end
    rd = rs.r.rdata; rid = rs.r.rid;
    @(negedge clk);
  endtask
  logic [31:0] rd; logic [2:0] rid;
  initial begin
    rq='0; for(int i=0;i<16;i++) mem[i]='0;
    repeat(3) @(negedge clk); rst_n=1; repeat(2) @(negedge clk);
    for(int i=0;i<16;i++) begin xfer(1, 32'h2000_0000+4*i, 32'hA5A50000+i, i[2:0], rd, rid); if(rid!==i[2:0]) begin errors++; $display("bad rid on write %0d",i); end end
    for(int i=0;i<16;i++) begin xfer(0, 32'h2000_0000+4*i, 0, (7-i)&7, rd, rid);
       n++; if(rd!==32'hA5A50000+i) begin errors++; $display("rd mismatch %0d: %h",i,rd); end
       if(rid!==((7-i)&7)) begin errors++; $display("rid mismatch %0d",i); end end
    // gnt must not depend on req: check gnt while idle with req=0
    if(!rs.gnt) begin errors++; $display("gnt low while idle"); end
    $display("DONE reads=%0d errors=%0d", n, errors);
    if (errors == 0) $display("TEST PASSED  (tops_obi_if: 16 writes + 16 reads, ids, gnt)"); else $display("TEST FAILED  errors=%0d", errors);
    $finish;
  end
endmodule
