/////////////////////////////////////////////////////////////
// Created by: Synopsys DC Ultra(TM) in wire load mode
// Version   : T-2022.03-SP5
// Date      : Wed Dec  9 08:53:08 2026
/////////////////////////////////////////////////////////////


module ai_wbank_USE_MACRO1 ( clk_i, rst_ni, cpu_req_i, cpu_we_i, cpu_addr_i, 
        cpu_wdata_i, cpu_gnt_o, cpu_rvalid_o, cpu_rdata_o, eng_req_i, 
        eng_addr_i, eng_rdata_o );
  input [9:0] cpu_addr_i;
  input [31:0] cpu_wdata_i;
  output [31:0] cpu_rdata_o;
  input [9:0] eng_addr_i;
  output [31:0] eng_rdata_o;
  input clk_i, rst_ni, cpu_req_i, cpu_we_i, eng_req_i;
  output cpu_gnt_o, cpu_rvalid_o;
  wire   \u_sram/g_macro.bank_rdata[0][31] ,
         \u_sram/g_macro.bank_rdata[0][30] ,
         \u_sram/g_macro.bank_rdata[0][29] ,
         \u_sram/g_macro.bank_rdata[0][28] ,
         \u_sram/g_macro.bank_rdata[0][27] ,
         \u_sram/g_macro.bank_rdata[0][26] ,
         \u_sram/g_macro.bank_rdata[0][25] ,
         \u_sram/g_macro.bank_rdata[0][24] ,
         \u_sram/g_macro.bank_rdata[0][23] ,
         \u_sram/g_macro.bank_rdata[0][22] ,
         \u_sram/g_macro.bank_rdata[0][21] ,
         \u_sram/g_macro.bank_rdata[0][20] ,
         \u_sram/g_macro.bank_rdata[0][19] ,
         \u_sram/g_macro.bank_rdata[0][18] ,
         \u_sram/g_macro.bank_rdata[0][17] ,
         \u_sram/g_macro.bank_rdata[0][16] ,
         \u_sram/g_macro.bank_rdata[0][15] ,
         \u_sram/g_macro.bank_rdata[0][14] ,
         \u_sram/g_macro.bank_rdata[0][13] ,
         \u_sram/g_macro.bank_rdata[0][12] ,
         \u_sram/g_macro.bank_rdata[0][11] ,
         \u_sram/g_macro.bank_rdata[0][10] , \u_sram/g_macro.bank_rdata[0][9] ,
         \u_sram/g_macro.bank_rdata[0][8] , \u_sram/g_macro.bank_rdata[0][7] ,
         \u_sram/g_macro.bank_rdata[0][6] , \u_sram/g_macro.bank_rdata[0][5] ,
         \u_sram/g_macro.bank_rdata[0][4] , \u_sram/g_macro.bank_rdata[0][3] ,
         \u_sram/g_macro.bank_rdata[0][2] , \u_sram/g_macro.bank_rdata[0][1] ,
         \u_sram/g_macro.bank_rdata[0][0] , \u_sram/g_macro.bank_rdata[1][31] ,
         \u_sram/g_macro.bank_rdata[1][30] ,
         \u_sram/g_macro.bank_rdata[1][29] ,
         \u_sram/g_macro.bank_rdata[1][28] ,
         \u_sram/g_macro.bank_rdata[1][27] ,
         \u_sram/g_macro.bank_rdata[1][26] ,
         \u_sram/g_macro.bank_rdata[1][25] ,
         \u_sram/g_macro.bank_rdata[1][24] ,
         \u_sram/g_macro.bank_rdata[1][23] ,
         \u_sram/g_macro.bank_rdata[1][22] ,
         \u_sram/g_macro.bank_rdata[1][21] ,
         \u_sram/g_macro.bank_rdata[1][20] ,
         \u_sram/g_macro.bank_rdata[1][19] ,
         \u_sram/g_macro.bank_rdata[1][18] ,
         \u_sram/g_macro.bank_rdata[1][17] ,
         \u_sram/g_macro.bank_rdata[1][16] ,
         \u_sram/g_macro.bank_rdata[1][15] ,
         \u_sram/g_macro.bank_rdata[1][14] ,
         \u_sram/g_macro.bank_rdata[1][13] ,
         \u_sram/g_macro.bank_rdata[1][12] ,
         \u_sram/g_macro.bank_rdata[1][11] ,
         \u_sram/g_macro.bank_rdata[1][10] , \u_sram/g_macro.bank_rdata[1][9] ,
         \u_sram/g_macro.bank_rdata[1][8] , \u_sram/g_macro.bank_rdata[1][7] ,
         \u_sram/g_macro.bank_rdata[1][6] , \u_sram/g_macro.bank_rdata[1][5] ,
         \u_sram/g_macro.bank_rdata[1][4] , \u_sram/g_macro.bank_rdata[1][3] ,
         \u_sram/g_macro.bank_rdata[1][2] , \u_sram/g_macro.bank_rdata[1][1] ,
         \u_sram/g_macro.bank_rdata[1][0] , n7, n8, n9, n10, n11, n12, n13,
         n14, n15, n16, n17, n18, n19, n20, n21, n22, n23;
  wire   [9:0] addr;
  assign eng_rdata_o[31] = cpu_rdata_o[31];
  assign eng_rdata_o[30] = cpu_rdata_o[30];
  assign eng_rdata_o[29] = cpu_rdata_o[29];
  assign eng_rdata_o[28] = cpu_rdata_o[28];
  assign eng_rdata_o[27] = cpu_rdata_o[27];
  assign eng_rdata_o[26] = cpu_rdata_o[26];
  assign eng_rdata_o[25] = cpu_rdata_o[25];
  assign eng_rdata_o[24] = cpu_rdata_o[24];
  assign eng_rdata_o[23] = cpu_rdata_o[23];
  assign eng_rdata_o[22] = cpu_rdata_o[22];
  assign eng_rdata_o[21] = cpu_rdata_o[21];
  assign eng_rdata_o[20] = cpu_rdata_o[20];
  assign eng_rdata_o[19] = cpu_rdata_o[19];
  assign eng_rdata_o[18] = cpu_rdata_o[18];
  assign eng_rdata_o[17] = cpu_rdata_o[17];
  assign eng_rdata_o[16] = cpu_rdata_o[16];
  assign eng_rdata_o[15] = cpu_rdata_o[15];
  assign eng_rdata_o[14] = cpu_rdata_o[14];
  assign eng_rdata_o[13] = cpu_rdata_o[13];
  assign eng_rdata_o[12] = cpu_rdata_o[12];
  assign eng_rdata_o[11] = cpu_rdata_o[11];
  assign eng_rdata_o[10] = cpu_rdata_o[10];
  assign eng_rdata_o[9] = cpu_rdata_o[9];
  assign eng_rdata_o[8] = cpu_rdata_o[8];
  assign eng_rdata_o[7] = cpu_rdata_o[7];
  assign eng_rdata_o[6] = cpu_rdata_o[6];
  assign eng_rdata_o[5] = cpu_rdata_o[5];
  assign eng_rdata_o[4] = cpu_rdata_o[4];
  assign eng_rdata_o[3] = cpu_rdata_o[3];
  assign eng_rdata_o[2] = cpu_rdata_o[2];
  assign eng_rdata_o[1] = cpu_rdata_o[1];
  assign eng_rdata_o[0] = cpu_rdata_o[0];

  SRAM1RW512x32 \u_sram/g_macro.g_bank[1].u_sram  ( .I(cpu_wdata_i), .O({
        \u_sram/g_macro.bank_rdata[1][31] , \u_sram/g_macro.bank_rdata[1][30] , 
        \u_sram/g_macro.bank_rdata[1][29] , \u_sram/g_macro.bank_rdata[1][28] , 
        \u_sram/g_macro.bank_rdata[1][27] , \u_sram/g_macro.bank_rdata[1][26] , 
        \u_sram/g_macro.bank_rdata[1][25] , \u_sram/g_macro.bank_rdata[1][24] , 
        \u_sram/g_macro.bank_rdata[1][23] , \u_sram/g_macro.bank_rdata[1][22] , 
        \u_sram/g_macro.bank_rdata[1][21] , \u_sram/g_macro.bank_rdata[1][20] , 
        \u_sram/g_macro.bank_rdata[1][19] , \u_sram/g_macro.bank_rdata[1][18] , 
        \u_sram/g_macro.bank_rdata[1][17] , \u_sram/g_macro.bank_rdata[1][16] , 
        \u_sram/g_macro.bank_rdata[1][15] , \u_sram/g_macro.bank_rdata[1][14] , 
        \u_sram/g_macro.bank_rdata[1][13] , \u_sram/g_macro.bank_rdata[1][12] , 
        \u_sram/g_macro.bank_rdata[1][11] , \u_sram/g_macro.bank_rdata[1][10] , 
        \u_sram/g_macro.bank_rdata[1][9] , \u_sram/g_macro.bank_rdata[1][8] , 
        \u_sram/g_macro.bank_rdata[1][7] , \u_sram/g_macro.bank_rdata[1][6] , 
        \u_sram/g_macro.bank_rdata[1][5] , \u_sram/g_macro.bank_rdata[1][4] , 
        \u_sram/g_macro.bank_rdata[1][3] , \u_sram/g_macro.bank_rdata[1][2] , 
        \u_sram/g_macro.bank_rdata[1][1] , \u_sram/g_macro.bank_rdata[1][0] }), 
        .A(addr[8:0]), .CE(clk_i), .CSB(n9), .WEB(n10), .OEB(1'b0) );
  SRAM1RW512x32 \u_sram/g_macro.g_bank[0].u_sram  ( .I(cpu_wdata_i), .O({
        \u_sram/g_macro.bank_rdata[0][31] , \u_sram/g_macro.bank_rdata[0][30] , 
        \u_sram/g_macro.bank_rdata[0][29] , \u_sram/g_macro.bank_rdata[0][28] , 
        \u_sram/g_macro.bank_rdata[0][27] , \u_sram/g_macro.bank_rdata[0][26] , 
        \u_sram/g_macro.bank_rdata[0][25] , \u_sram/g_macro.bank_rdata[0][24] , 
        \u_sram/g_macro.bank_rdata[0][23] , \u_sram/g_macro.bank_rdata[0][22] , 
        \u_sram/g_macro.bank_rdata[0][21] , \u_sram/g_macro.bank_rdata[0][20] , 
        \u_sram/g_macro.bank_rdata[0][19] , \u_sram/g_macro.bank_rdata[0][18] , 
        \u_sram/g_macro.bank_rdata[0][17] , \u_sram/g_macro.bank_rdata[0][16] , 
        \u_sram/g_macro.bank_rdata[0][15] , \u_sram/g_macro.bank_rdata[0][14] , 
        \u_sram/g_macro.bank_rdata[0][13] , \u_sram/g_macro.bank_rdata[0][12] , 
        \u_sram/g_macro.bank_rdata[0][11] , \u_sram/g_macro.bank_rdata[0][10] , 
        \u_sram/g_macro.bank_rdata[0][9] , \u_sram/g_macro.bank_rdata[0][8] , 
        \u_sram/g_macro.bank_rdata[0][7] , \u_sram/g_macro.bank_rdata[0][6] , 
        \u_sram/g_macro.bank_rdata[0][5] , \u_sram/g_macro.bank_rdata[0][4] , 
        \u_sram/g_macro.bank_rdata[0][3] , \u_sram/g_macro.bank_rdata[0][2] , 
        \u_sram/g_macro.bank_rdata[0][1] , \u_sram/g_macro.bank_rdata[0][0] }), 
        .A(addr[8:0]), .CE(clk_i), .CSB(n8), .WEB(n10), .OEB(1'b0) );
  DFFARX1_RVT cpu_rvalid_o_reg ( .D(cpu_gnt_o), .CLK(clk_i), .RSTB(rst_ni), 
        .Q(cpu_rvalid_o) );
  DFFX2_RVT \u_sram/g_macro.bank_sel_q_reg[0]  ( .D(n7), .CLK(clk_i), .Q(n16), 
        .QN(n23) );
  INVX0_RVT U56 ( .A(n16), .Y(n11) );
  INVX0_RVT U57 ( .A(n11), .Y(n12) );
  INVX0_RVT U58 ( .A(n11), .Y(n13) );
  INVX0_RVT U59 ( .A(n11), .Y(n14) );
  INVX0_RVT U60 ( .A(n11), .Y(n15) );
  INVX0_RVT U61 ( .A(eng_req_i), .Y(n17) );
  INVX0_RVT U62 ( .A(n10), .Y(n20) );
  NAND2X0_RVT U63 ( .A1(cpu_we_i), .A2(n17), .Y(n10) );
  AND2X1_RVT U64 ( .A1(cpu_req_i), .A2(n17), .Y(cpu_gnt_o) );
  AO22X1_RVT U66 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][0] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][0] ), .Y(cpu_rdata_o[0]) );
  AO22X1_RVT U67 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][1] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][1] ), .Y(cpu_rdata_o[1]) );
  AO22X1_RVT U68 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][2] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][2] ), .Y(cpu_rdata_o[2]) );
  AO22X1_RVT U69 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][3] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][3] ), .Y(cpu_rdata_o[3]) );
  AO22X1_RVT U70 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][4] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][4] ), .Y(cpu_rdata_o[4]) );
  AO22X1_RVT U71 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][5] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][5] ), .Y(cpu_rdata_o[5]) );
  AO22X1_RVT U72 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][6] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][6] ), .Y(cpu_rdata_o[6]) );
  AO22X1_RVT U73 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][7] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][7] ), .Y(cpu_rdata_o[7]) );
  AO22X1_RVT U74 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][8] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][8] ), .Y(cpu_rdata_o[8]) );
  NBUFFX2_RVT U75 ( .A(n23), .Y(n22) );
  AO22X1_RVT U76 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][9] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][9] ), .Y(cpu_rdata_o[9]) );
  AO22X1_RVT U77 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][10] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][10] ), .Y(cpu_rdata_o[10]) );
  AO22X1_RVT U78 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][11] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][11] ), .Y(cpu_rdata_o[11]) );
  AO22X1_RVT U79 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][12] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][12] ), .Y(cpu_rdata_o[12]) );
  AO22X1_RVT U80 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][13] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][13] ), .Y(cpu_rdata_o[13]) );
  AO22X1_RVT U81 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][14] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][14] ), .Y(cpu_rdata_o[14]) );
  AO22X1_RVT U82 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][15] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][15] ), .Y(cpu_rdata_o[15]) );
  AO22X1_RVT U83 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][16] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][16] ), .Y(cpu_rdata_o[16]) );
  AO22X1_RVT U84 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][17] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][17] ), .Y(cpu_rdata_o[17]) );
  AO22X1_RVT U85 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][18] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][18] ), .Y(cpu_rdata_o[18]) );
  AO22X1_RVT U86 ( .A1(n15), .A2(\u_sram/g_macro.bank_rdata[1][19] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][19] ), .Y(cpu_rdata_o[19]) );
  AO22X1_RVT U87 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][20] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][20] ), .Y(cpu_rdata_o[20]) );
  AO22X1_RVT U88 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][21] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][21] ), .Y(cpu_rdata_o[21]) );
  AO22X1_RVT U89 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][22] ), .A3(n23), 
        .A4(\u_sram/g_macro.bank_rdata[0][22] ), .Y(cpu_rdata_o[22]) );
  AO22X1_RVT U90 ( .A1(n14), .A2(\u_sram/g_macro.bank_rdata[1][23] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][23] ), .Y(cpu_rdata_o[23]) );
  AO22X1_RVT U91 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][24] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][24] ), .Y(cpu_rdata_o[24]) );
  AO22X1_RVT U92 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][25] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][25] ), .Y(cpu_rdata_o[25]) );
  AO22X1_RVT U93 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][26] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][26] ), .Y(cpu_rdata_o[26]) );
  AO22X1_RVT U94 ( .A1(n13), .A2(\u_sram/g_macro.bank_rdata[1][27] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][27] ), .Y(cpu_rdata_o[27]) );
  AO22X1_RVT U95 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][28] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][28] ), .Y(cpu_rdata_o[28]) );
  AO22X1_RVT U96 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][29] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][29] ), .Y(cpu_rdata_o[29]) );
  AO22X1_RVT U97 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][30] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][30] ), .Y(cpu_rdata_o[30]) );
  AO22X1_RVT U98 ( .A1(n12), .A2(\u_sram/g_macro.bank_rdata[1][31] ), .A3(n22), 
        .A4(\u_sram/g_macro.bank_rdata[0][31] ), .Y(cpu_rdata_o[31]) );
  AO22X1_RVT U99 ( .A1(eng_req_i), .A2(eng_addr_i[0]), .A3(n17), .A4(
        cpu_addr_i[0]), .Y(addr[0]) );
  AO22X1_RVT U100 ( .A1(eng_req_i), .A2(eng_addr_i[1]), .A3(n17), .A4(
        cpu_addr_i[1]), .Y(addr[1]) );
  AO22X1_RVT U101 ( .A1(eng_req_i), .A2(eng_addr_i[2]), .A3(n17), .A4(
        cpu_addr_i[2]), .Y(addr[2]) );
  AO22X1_RVT U102 ( .A1(eng_req_i), .A2(eng_addr_i[3]), .A3(n17), .A4(
        cpu_addr_i[3]), .Y(addr[3]) );
  AO22X1_RVT U103 ( .A1(eng_req_i), .A2(eng_addr_i[4]), .A3(n17), .A4(
        cpu_addr_i[4]), .Y(addr[4]) );
  AO22X1_RVT U104 ( .A1(eng_req_i), .A2(eng_addr_i[5]), .A3(n17), .A4(
        cpu_addr_i[5]), .Y(addr[5]) );
  AO22X1_RVT U105 ( .A1(eng_req_i), .A2(eng_addr_i[6]), .A3(n17), .A4(
        cpu_addr_i[6]), .Y(addr[6]) );
  AO22X1_RVT U106 ( .A1(eng_req_i), .A2(eng_addr_i[7]), .A3(n17), .A4(
        cpu_addr_i[7]), .Y(addr[7]) );
  AO22X1_RVT U107 ( .A1(eng_req_i), .A2(eng_addr_i[8]), .A3(n17), .A4(
        cpu_addr_i[8]), .Y(addr[8]) );
  OR2X1_RVT U108 ( .A1(eng_req_i), .A2(cpu_req_i), .Y(n21) );
  AO22X1_RVT U109 ( .A1(eng_req_i), .A2(eng_addr_i[9]), .A3(n17), .A4(
        cpu_addr_i[9]), .Y(n19) );
  INVX0_RVT U110 ( .A(n19), .Y(n18) );
  NAND2X0_RVT U111 ( .A1(n21), .A2(n18), .Y(n8) );
  NAND2X0_RVT U112 ( .A1(n19), .A2(n21), .Y(n9) );
  OAI222X1_RVT U113 ( .A1(n22), .A2(n21), .A3(n22), .A4(n10), .A5(n20), .A6(n9), .Y(n7) );
endmodule

