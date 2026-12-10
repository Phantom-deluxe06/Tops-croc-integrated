// ============================================================================
// adc_adapter.sv - TOPS ADC adapter: parallel-CMOS or SPI ADC -> 16-bit samples
// ----------------------------------------------------------------------------
// Output contract to the DSP: sample_o (signed 16 bit, scaled to the 14-bit
// full scale the AI was trained on) + sample_valid_o (1-clock pulse).
//
// MODE 0 - parallel CMOS: data bus + sample strobe from the ADC. Strobe and
//          data are synchronised with 2 flops; the sample is taken on the
//          chosen strobe edge. Data must be stable from before the strobe edge
//          until >= 3 clocks after it. RATE_DIV is only used when CONVST_EN=1
//          (then the adapter pulses convst_o every RATE_DIV+1 clocks and the
//          ADC answers with the strobe). par_iq_i tags the channel of
//          interleaved I/Q ADCs; only samples with par_iq_i == IQ_SEL are kept
//          (single-channel ADC: tie par_iq_i low, IQ_SEL = 0).
// MODE 1 - SPI master: every RATE_DIV+1 clocks (optionally after a convst_o
//          pulse) one frame of FRAME_LEN bits is read MSB first. SCLK period
//          = 2*SCLK_DIV clocks. The first WIDTH bits are the sample.
// Sample conversion: offset binary -> two's complement (flip the MSB), sign
// extend, then align to 14 bits (<< if WIDTH<14, >>> if WIDTH>14).
// ============================================================================
module adc_adapter (
    input  logic        clk_i,
    input  logic        rst_ni,

    // ---- ADC pins ----
    input  logic [15:0] par_data_i,
    input  logic        par_strobe_i,
    input  logic        par_iq_i,
    output logic        convst_o,
    output logic        spi_sclk_o,
    output logic        spi_cs_n_o,
    input  logic        spi_miso_i,

    // ---- to the DSP ----
    output logic signed [15:0] sample_o,
    output logic        sample_valid_o,

    // ---- register port ----
    input  logic        reg_req_i,
    input  logic        reg_we_i,
    input  logic [31:0] reg_addr_i,
    input  logic [31:0] reg_wdata_i,
    output logic        reg_gnt_o,
    output logic        reg_rvalid_o,
    output logic [31:0] reg_rdata_o
);
  // ---- configuration registers ----
  logic        en_q, mode_q, fmt_q, iq_q, convst_en_q, fall_q;
  logic [4:0]  width_q;
  logic [15:0] rate_q;
  logic        cpol_q, cpha_q;
  logic [4:0]  flen_q;
  // CR-2: a frame shorter than the sample width cannot hold the sample; use max(FRAME_LEN, WIDTH).
  // SPI_CFG still reads back exactly what software wrote.
  logic [4:0]  eflen;
  assign eflen = (flen_q < width_q) ? width_q : flen_q;
  logic [7:0]  div_q;
  logic [7:0]  convw_q;
  logic [31:0] cnt_q;
  logic signed [15:0] last_q;
  logic        missed_q;
  logic        flush_pulse;

  // ---- input synchronisers ----
  logic [15:0] d1_q, d2_q;
  logic        s1_q, s2_q, s3_q, iq1_q, iq2_q, m1_q, m2_q;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      d1_q <= '0; d2_q <= '0; s1_q <= 1'b0; s2_q <= 1'b0; s3_q <= 1'b0;
      iq1_q <= 1'b0; iq2_q <= 1'b0; m1_q <= 1'b0; m2_q <= 1'b0;
    end else begin
      d1_q <= par_data_i; d2_q <= d1_q;
      s1_q <= par_strobe_i; s2_q <= s1_q; s3_q <= s2_q;
      iq1_q <= par_iq_i; iq2_q <= iq1_q;
      m1_q <= spi_miso_i; m2_q <= m1_q;
    end
  end
  logic par_edge;
  assign par_edge = fall_q ? (s3_q && !s2_q) : (!s3_q && s2_q);

  // ---- sample conversion (raw WIDTH-bit word -> aligned signed 16 bit) ----
  function automatic logic signed [15:0] convert(input logic [15:0] raw, input logic [4:0] w,
                                                 input logic offset);
    logic [31:0] v;
    logic signed [31:0] sv;
    logic [4:0] sh;
    v  = {16'd0, raw} & ((32'd1 << w) - 32'd1);
    if (offset) v = v ^ (32'd1 << (w - 5'd1));
    sv = $signed(v << (6'd32 - {1'b0, w})) >>> (6'd32 - {1'b0, w});
    if (w < 5'd14)      sv = sv <<< (5'd14 - w);
    else if (w > 5'd14) sv = sv >>> (w - 5'd14);
    convert = sv[15:0];
  endfunction

  // ---- SPI / convst engine ----
  typedef enum logic [2:0] {A_IDLE, A_CONV, A_CS, A_SHIFT, A_END} as_e;
  as_e as_q;
  logic [15:0] tick_q;
  logic [7:0]  dcnt_q, cwcnt_q;
  logic [5:0]  edge_q;
  logic [23:0] sh_q;
  logic        sclk_q;
  logic [1:0]  sdel_q;        // sampling edge, delayed 2 clocks (= synchroniser latency)
  logic        tick;
  assign tick = en_q && (tick_q == 16'd0);

  logic [15:0] raw_spi;
  always_comb begin
    raw_spi = 16'(sh_q >> (eflen - width_q));
  end

  assign spi_sclk_o = sclk_q;
  assign spi_cs_n_o = !(as_q == A_CS || as_q == A_SHIFT || as_q == A_END);
  assign convst_o   = (as_q == A_CONV) || (mode_q == 1'b0 && cwcnt_q != 8'd0);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      as_q <= A_IDLE; sdel_q <= '0; tick_q <= '0; dcnt_q <= '0; cwcnt_q <= '0; edge_q <= '0; sh_q <= '0;
      sclk_q <= 1'b0; sample_o <= '0; sample_valid_o <= 1'b0; cnt_q <= '0; last_q <= '0;
      missed_q <= 1'b0;
    end else begin
      sample_valid_o <= 1'b0;
      sdel_q <= {sdel_q[0], 1'b0};
      // MISO went through 2 flops, so read it 2 clocks after the SCLK sampling
      // edge: that is the value MISO had AT the edge (textbook SPI sample point)
      if (sdel_q[1]) sh_q <= {sh_q[22:0], m2_q};
      if (flush_pulse) begin cnt_q <= '0; missed_q <= 1'b0; end

      // sample-rate tick (SPI mode, or parallel mode with convst)
      if (!en_q) tick_q <= rate_q;
      else if (tick_q == 16'd0) tick_q <= rate_q; else tick_q <= tick_q - 16'd1;

      if (!en_q) begin
        as_q <= A_IDLE; sclk_q <= cpol_q; cwcnt_q <= '0;
      end else if (mode_q == 1'b0) begin
        // ---------------- parallel ----------------
        sclk_q <= cpol_q;
        if (convst_en_q) begin
          if (tick) cwcnt_q <= convw_q;
          else if (cwcnt_q != 8'd0) cwcnt_q <= cwcnt_q - 8'd1;
        end else cwcnt_q <= '0;
        if (par_edge && (iq2_q == iq_q)) begin
          sample_o       <= convert(d2_q, width_q, fmt_q);
          last_q         <= convert(d2_q, width_q, fmt_q);
          sample_valid_o <= 1'b1;
          cnt_q          <= cnt_q + 32'd1;
        end
      end else begin
        // ---------------- SPI ----------------
        case (as_q)
          A_IDLE: begin
            sclk_q <= cpol_q;
            if (tick) begin
              if (convst_en_q) begin cwcnt_q <= convw_q; as_q <= A_CONV; end
              else begin dcnt_q <= div_q; as_q <= A_CS; end
            end
          end
          A_CONV: begin                                // conversion-start pulse
            if (cwcnt_q <= 8'd1) begin dcnt_q <= div_q; as_q <= A_CS; end
            else cwcnt_q <= cwcnt_q - 8'd1;
            if (tick) missed_q <= 1'b1;
          end
          A_CS: begin                                  // CS low, setup time
            if (tick) missed_q <= 1'b1;
            if (dcnt_q <= 8'd1) begin
              dcnt_q <= div_q; edge_q <= '0; sh_q <= '0; as_q <= A_SHIFT;
            end else dcnt_q <= dcnt_q - 8'd1;
          end
          A_SHIFT: begin
            if (tick) missed_q <= 1'b1;
            if (dcnt_q <= 8'd1) begin
              dcnt_q <= div_q;
              sclk_q <= ~sclk_q;
              if (edge_q[0] == cpha_q) sdel_q[0] <= 1'b1;              // sampling edge
              if (edge_q == {eflen, 1'b0} - 6'd1) begin
                as_q <= A_END; dcnt_q <= div_q + 8'd1;                 // +1: last bit still in flight
              end
              else edge_q <= edge_q + 6'd1;
            end else dcnt_q <= dcnt_q - 8'd1;
          end
          A_END: begin                                 // hold CS one more half period
            if (tick) missed_q <= 1'b1;
            if (dcnt_q <= 8'd1) begin
              sample_o       <= convert(raw_spi, width_q, fmt_q);
              last_q         <= convert(raw_spi, width_q, fmt_q);
              sample_valid_o <= 1'b1;
              cnt_q          <= cnt_q + 32'd1;
              as_q           <= A_IDLE;
            end else dcnt_q <= dcnt_q - 8'd1;
          end
          default: as_q <= A_IDLE;
        endcase
      end
    end
  end

  // ---- register port ----
  logic wr_hit;
  assign reg_gnt_o   = reg_req_i;
  assign wr_hit      = reg_req_i && reg_we_i;
  assign flush_pulse = wr_hit && (reg_addr_i[11:0] == 12'h000) && reg_wdata_i[4];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      en_q <= 1'b0; mode_q <= 1'b0; fmt_q <= 1'b0; iq_q <= 1'b0; convst_en_q <= 1'b0; fall_q <= 1'b0;
      width_q <= 5'd14; rate_q <= 16'd99; cpol_q <= 1'b0; cpha_q <= 1'b0; flen_q <= 5'd16;
      div_q <= 8'd2; convw_q <= 8'd4; reg_rvalid_o <= 1'b0; reg_rdata_o <= '0;
    end else begin
      reg_rvalid_o <= reg_req_i;
      if (wr_hit) begin
        case (reg_addr_i[11:0])
          12'h000: begin
            en_q <= reg_wdata_i[0]; mode_q <= reg_wdata_i[1]; fmt_q <= reg_wdata_i[2];
            iq_q <= reg_wdata_i[3]; convst_en_q <= reg_wdata_i[5]; fall_q <= reg_wdata_i[6];
          end
          12'h004: width_q <= (reg_wdata_i[4:0] < 5'd8)  ? 5'd8  :
                              (reg_wdata_i[4:0] > 5'd16) ? 5'd16 : reg_wdata_i[4:0];
          12'h008: rate_q <= reg_wdata_i[15:0];
          12'h00C: begin
            cpol_q <= reg_wdata_i[0]; cpha_q <= reg_wdata_i[1];
            flen_q <= (reg_wdata_i[6:2] < 5'd8) ? 5'd8 : (reg_wdata_i[6:2] > 5'd24) ? 5'd24 : reg_wdata_i[6:2];
            div_q  <= (reg_wdata_i[15:8] < 8'd2) ? 8'd2 : reg_wdata_i[15:8];
          end
          12'h01C: convw_q <= (reg_wdata_i[7:0] == 8'd0) ? 8'd1 : reg_wdata_i[7:0];
          default: ;
        endcase
      end
      if (reg_req_i && !reg_we_i) begin
        case (reg_addr_i[11:0])
          12'h000: reg_rdata_o <= {25'd0, fall_q, convst_en_q, 1'b0, iq_q, fmt_q, mode_q, en_q};
          12'h004: reg_rdata_o <= {27'd0, width_q};
          12'h008: reg_rdata_o <= {16'd0, rate_q};
          12'h00C: reg_rdata_o <= {16'd0, div_q, 1'b0, flen_q, cpha_q, cpol_q};
          12'h010: reg_rdata_o <= {29'd0, missed_q, (as_q != A_IDLE), en_q};
          12'h014: reg_rdata_o <= cnt_q;
          12'h018: reg_rdata_o <= {{16{last_q[15]}}, last_q};
          12'h01C: reg_rdata_o <= {24'd0, convw_q};
          default: reg_rdata_o <= '0;
        endcase
      end
    end
  end
endmodule
