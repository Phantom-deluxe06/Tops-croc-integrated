// ============================================================================
// ai_acc.sv - TOPS AI accelerator: 60-32-16-5 INT8 MLP + K-frame decision
// ----------------------------------------------------------------------------
// Spec (bit-exact): model/golden_model.py :: mlp(), decide()
//   acc = bias + sum(x * W)       x: 0..127 (7 bit), W: INT8, acc: INT32
//   hidden: h = clamp((acc + 64) >>> 7, 0, 127);  output: score = acc
//   4 frames: S[c] = sum of scores; class = argmax (strict '>', lowest index
//   wins ties); margin = best - second best; margin < THR -> class 5 UNKNOWN
//
// Inputs: 32 DSP bands + 28 extractor features (each arrives as its own
// "valid" pulse; the block pairs them up). Weights live in the weight bank
// (ai_wbank engine port): per neuron the bank holds ONE bias word and then
// whole words of 4 weights, laid out back to back in neuron order, so the
// engine just walks addresses upward. One word = 4 MACs per clock.
// ~700 clocks per frame.
// ============================================================================
module ai_acc (
    input  logic        clk_i,
    input  logic        rst_ni,

    // ---- from DSP and feature extractor ----
    input  logic [32*7-1:0] bands_i,
    input  logic        bands_valid_i,
    input  logic [28*7-1:0] feat_i,
    input  logic        feat_valid_i,

    // ---- weight bank engine port (data valid the cycle after the request) ----
    output logic        eng_req_o,
    output logic [9:0]  eng_addr_o,
    input  logic [31:0] eng_rdata_i,

    // ---- register port ----
    input  logic        reg_req_i,
    input  logic        reg_we_i,
    input  logic [31:0] reg_addr_i,
    input  logic [31:0] reg_wdata_i,
    output logic        reg_gnt_o,
    output logic        reg_rvalid_o,
    output logic [31:0] reg_rdata_o,

    output logic        irq_o
);
  // ---- network constants (see rtl_data/ai_acc_pkg.sv) ----
  localparam int B_OFF = 628;

  // ---- registers ----
  logic        en_q, wloaded_q, irqen_q;
  logic [31:0] thr_q;
  logic        clear_pulse;
  logic        resvalid_q, irq_q, overrun_q;
  logic [2:0]  result_q;
  logic signed [33:0] margin_q;
  logic signed [31:0] score_q [5];
  logic [31:0] deccnt_q;

  // ---- input pairing ----
  logic [32*7-1:0] bands_q;
  logic [28*7-1:0] feat_q;
  logic            b_have_q, f_have_q;

  // ---- activations ----
  logic [6:0] a_in [60];
  logic [6:0] h1 [32];
  logic [6:0] h2 [16];
  logic signed [31:0] logit [5];

  // ---- sequencer ----
  typedef enum logic [2:0] {Q_IDLE, Q_ISSUE, Q_GAP, Q_WAIT, Q_DEC, Q_FIN} qs_e;
  qs_e qs_q;
  logic [1:0]  layer_q;
  logic [5:0]  n_q;
  logic [4:0]  wi_q;               // 0 = bias, 1..wpn = weight words
  logic [9:0]  wptr_q;             // running weight word pointer
  logic [9:0]  bptr_q;             // running bias word pointer
  logic [1:0]  gap_q;
  logic [2:0]  frames_q;           // frames accumulated in the current decision

  // per-layer parameters
  logic [5:0] n_last;              // neurons - 1
  logic [4:0] wpn;                 // words per neuron
  always_comb begin
    case (layer_q)
      2'd0:    begin n_last = 6'd31; wpn = 5'd15; end
      2'd1:    begin n_last = 6'd15; wpn = 5'd8;  end
      default: begin n_last = 6'd4;  wpn = 5'd4;  end
    endcase
  end

  assign eng_req_o  = (qs_q == Q_ISSUE);
  assign eng_addr_o = (wi_q == 5'd0) ? bptr_q : wptr_q;

  // ---- stage 1: data arrives, tag says what it is ----
  logic       v1_q, bias1_q, last1_q;
  logic [1:0] layer1_q;
  logic [5:0] n1_q;
  logic [4:0] widx1_q;             // word index within neuron (0-based)
  // ---- stage 2: neuron finished ----
  logic       v2_q;
  logic [1:0] layer2_q;
  logic [5:0] n2_q;
  logic signed [31:0] acc_q;

  // activation select for the 4 MACs
  logic [6:0] ax [4];
  always_comb begin
    for (int k = 0; k < 4; k++) begin
      int idx;
      idx = int'(widx1_q) * 4 + k;
      case (layer1_q)
        2'd0:    ax[k] = a_in[idx[5:0] < 60 ? idx[5:0] : 6'd0];
        2'd1:    ax[k] = h1[idx[4:0]];
        default: ax[k] = h2[idx[3:0]];
      endcase
    end
  end

  logic signed [31:0] dot4, acc_d;
  always_comb begin
    dot4 = '0;
    for (int k = 0; k < 4; k++)
      dot4 = dot4 + 32'($signed({1'b0, ax[k]}) * $signed(eng_rdata_i[8*k +: 8]));
    acc_d = bias1_q ? $signed(eng_rdata_i) : (acc_q + dot4);
  end

  // neuron output (stage 2)
  logic signed [33:0] rq;
  logic [6:0] h_new;
  always_comb begin
    rq = 34'(acc_q) + 34'sd64;
    rq = rq >>> 7;
    h_new = (rq < 0) ? 7'd0 : (rq > 127) ? 7'd127 : rq[6:0];
  end

  // ---- decision (combinational on the 5 summed scores) ----
  logic signed [31:0] s_sum [5];
  logic [2:0]  best_i;
  logic signed [31:0] best_v, second_v;
  logic signed [33:0] margin_c;
  always_comb begin
    best_i = 3'd0; best_v = score_q[0];
    for (int c = 1; c < 5; c++) if (score_q[c] > best_v) begin best_v = score_q[c]; best_i = c[2:0]; end
    second_v = 32'sh8000_0000;
    for (int c = 0; c < 5; c++) if (c[2:0] != best_i && score_q[c] > second_v) second_v = score_q[c];
    margin_c = 34'(best_v) - 34'(second_v);
  end

  // ---- pairing -> start ----
  logic start;
  assign start = en_q && wloaded_q && b_have_q && f_have_q && (qs_q == Q_IDLE);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      qs_q <= Q_IDLE; layer_q <= '0; n_q <= '0; wi_q <= '0; wptr_q <= '0; bptr_q <= '0; gap_q <= '0;
      frames_q <= '0; v1_q <= 1'b0; bias1_q <= 1'b0; last1_q <= 1'b0; layer1_q <= '0; n1_q <= '0;
      widx1_q <= '0; v2_q <= 1'b0; layer2_q <= '0; n2_q <= '0; acc_q <= '0;
      b_have_q <= 1'b0; f_have_q <= 1'b0; bands_q <= '0; feat_q <= '0;
      resvalid_q <= 1'b0; irq_q <= 1'b0; overrun_q <= 1'b0; result_q <= '0; margin_q <= '0; deccnt_q <= '0;
      for (int i = 0; i < 60; i++) a_in[i] <= '0;
      for (int i = 0; i < 32; i++) h1[i] <= '0;
      for (int i = 0; i < 16; i++) h2[i] <= '0;
      for (int i = 0; i < 5; i++) begin logit[i] <= '0; score_q[i] <= '0; end
    end else begin
      // ---- pairing inputs ----
      if (bands_valid_i && en_q) begin
        if (b_have_q) overrun_q <= 1'b1;
        bands_q <= bands_i; b_have_q <= 1'b1;
      end
      if (feat_valid_i && en_q) begin
        if (f_have_q) overrun_q <= 1'b1;
        feat_q <= feat_i; f_have_q <= 1'b1;
      end

      if (clear_pulse) begin
        resvalid_q <= 1'b0; irq_q <= 1'b0; overrun_q <= 1'b0; frames_q <= '0;
        for (int i = 0; i < 5; i++) score_q[i] <= '0;
        b_have_q <= 1'b0; f_have_q <= 1'b0;
      end

      // ---- sequencer ----
      case (qs_q)
        Q_IDLE: if (start) begin
          for (int i = 0; i < 32; i++) a_in[i]    <= bands_q[i*7 +: 7];
          for (int i = 0; i < 28; i++) a_in[32+i] <= feat_q[i*7 +: 7];
          b_have_q <= 1'b0; f_have_q <= 1'b0;
          layer_q <= '0; n_q <= '0; wi_q <= '0; wptr_q <= 10'd0; bptr_q <= 10'(B_OFF);
          qs_q <= Q_ISSUE;
        end

        Q_ISSUE: begin
          // advance the address generator
          if (wi_q == 5'd0) bptr_q <= bptr_q + 10'd1; else wptr_q <= wptr_q + 10'd1;
          if (wi_q == wpn) begin                       // last word of this neuron
            wi_q <= '0;
            if (n_q == n_last) begin
              n_q <= '0;
              gap_q <= 2'd2;
              qs_q  <= (layer_q == 2'd2) ? Q_WAIT : Q_GAP;
            end else n_q <= n_q + 6'd1;
          end else wi_q <= wi_q + 5'd1;
        end

        Q_GAP: begin                                   // let the layer drain
          if (gap_q == 2'd0) begin layer_q <= layer_q + 2'd1; qs_q <= Q_ISSUE; end
          else gap_q <= gap_q - 2'd1;
        end

        Q_WAIT: begin                                  // last logits finalised
          if (gap_q == 2'd0) qs_q <= Q_DEC; else gap_q <= gap_q - 2'd1;
        end

        Q_DEC: begin
          // add this frame's logits to the running sums (first frame restarts the sum)
          for (int c = 0; c < 5; c++)
            score_q[c] <= ((frames_q == 3'd0) ? 32'sd0 : score_q[c]) + logit[c];
          if (frames_q == 3'd3) begin frames_q <= '0; qs_q <= Q_FIN; end
          else begin frames_q <= frames_q + 3'd1; qs_q <= Q_IDLE; end
        end

        Q_FIN: begin                                   // 4 frames summed: decide
          result_q   <= (margin_c < $signed({2'b00, thr_q})) ? 3'd5 : best_i;
          margin_q   <= margin_c;
          resvalid_q <= 1'b1;
          irq_q      <= 1'b1;
          deccnt_q   <= deccnt_q + 32'd1;
          qs_q       <= Q_IDLE;
        end
        default: qs_q <= Q_IDLE;
      endcase

      // ---- pipeline stage 1 tag ----
      v1_q    <= (qs_q == Q_ISSUE);
      bias1_q <= (wi_q == 5'd0);
      last1_q <= (wi_q == wpn);
      layer1_q<= layer_q;
      n1_q    <= n_q;
      widx1_q <= wi_q - 5'd1;

      // ---- stage 1 -> accumulate ----
      if (v1_q) acc_q <= acc_d;
      v2_q     <= v1_q && last1_q;
      layer2_q <= layer1_q;
      n2_q     <= n1_q;

      // ---- stage 2: neuron result ----
      if (v2_q) begin
        case (layer2_q)
          2'd0:    h1[n2_q[4:0]] <= h_new;
          2'd1:    h2[n2_q[3:0]] <= h_new;
          default: logit[n2_q[2:0]] <= acc_q;
        endcase
      end

    end
  end

  // ---- register port ----
  logic wr_hit;
  assign reg_gnt_o   = reg_req_i;
  assign wr_hit      = reg_req_i && reg_we_i;
  assign clear_pulse = wr_hit && (reg_addr_i[11:0] == 12'h000) && reg_wdata_i[1];
  assign irq_o       = irq_q && irqen_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      en_q <= 1'b0; wloaded_q <= 1'b0; irqen_q <= 1'b0; thr_q <= 32'd256;
      reg_rvalid_o <= 1'b0; reg_rdata_o <= '0;
    end else begin
      reg_rvalid_o <= reg_req_i;
      if (wr_hit) begin
        if (reg_addr_i[11:0] == 12'h000) begin
          en_q <= reg_wdata_i[0]; wloaded_q <= reg_wdata_i[2]; irqen_q <= reg_wdata_i[3];
        end
        if (reg_addr_i[11:0] == 12'h008) thr_q <= reg_wdata_i;
      end
      if (reg_req_i && !reg_we_i) begin
        case (reg_addr_i[11:0])
          12'h000: reg_rdata_o <= {28'd0, irqen_q, wloaded_q, 1'b0, en_q};
          12'h004: reg_rdata_o <= {27'd0, overrun_q, wloaded_q, irq_q, resvalid_q, (qs_q != Q_IDLE)};
          12'h008: reg_rdata_o <= thr_q;
          12'h00C: reg_rdata_o <= 32'd4;
          12'h010: reg_rdata_o <= {29'd0, result_q};
          12'h014: reg_rdata_o <= margin_q[31:0];
          12'h018: reg_rdata_o <= score_q[0];
          12'h01C: reg_rdata_o <= score_q[1];
          12'h020: reg_rdata_o <= score_q[2];
          12'h024: reg_rdata_o <= score_q[3];
          12'h028: reg_rdata_o <= score_q[4];
          12'h02C: reg_rdata_o <= deccnt_q;
          default: reg_rdata_o <= '0;
        endcase
      end
    end
  end
endmodule
