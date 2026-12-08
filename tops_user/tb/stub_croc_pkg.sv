package croc_pkg;
  localparam bit [31:0] UserBaseAddr = 32'h2000_0000;
  typedef struct packed { logic [4:0] idx; logic [31:0] start_addr; logic [31:0] end_addr; } addr_map_rule_t;
  localparam int IdW = 3;
  typedef struct packed { logic [31:0] addr; logic we; logic [3:0] be; logic [31:0] wdata; logic [IdW-1:0] aid; logic a_optional; } sbr_obi_a_chan_t;
  typedef struct packed { sbr_obi_a_chan_t a; logic req; } sbr_obi_req_t;
  typedef struct packed { logic [31:0] rdata; logic [IdW-1:0] rid; logic err; logic r_optional; } sbr_obi_r_chan_t;
  typedef struct packed { sbr_obi_r_chan_t r; logic gnt; logic rvalid; } sbr_obi_rsp_t;
endpackage
