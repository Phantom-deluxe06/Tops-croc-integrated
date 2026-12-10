// ============================================================================
// feat_extract.sv - TOPS feature extractor (streaming), 28 features x 7 bit
// ----------------------------------------------------------------------------
// Spec (bit-exact): model/feat_extract_model.py :: extract()
//   A) 10 time features   (bursts, envelope jumps, zero-crossing changes)
//   B) 17-bin instantaneous-frequency histogram + 1 phase-jump count
//      (31-tap Hilbert FIR, phase step z[n]*conj(z[n-1]), angle -> sector)
//
// It watches the SAME sample stream the DSP forwards (smp_*). No frame buffer:
// everything is updated sample by sample. One sample needs ~35 clock cycles
// (serial multiply-accumulate), so the sample period must be >= 40 clocks
// (1 MSPS needs a clock >= 40 MHz). If a sample arrives while the block is
// still busy it is dropped and OVERRUN is set.
// ============================================================================
module feat_extract (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic signed [15:0] smp_i,
    input  logic        smp_valid_i,
    input  logic        smp_first_i,
    input  logic        smp_last_i,
    output logic [28*7-1:0] feat_o,       // feature j at [j*7 +: 7]
    output logic        done_o,           // 1-cycle pulse, feat_o is new
    output logic        overrun_o,        // sticky: a sample arrived while busy and was dropped
    input  logic        clear_i           // CR-1: clears overrun_o (DSP CTRL.CLEAR); a drop in the same cycle wins
);
  localparam int HT = 31;
  // Hilbert coefficients, Q15 (only even indices are non-zero)
  localparam logic signed [15:0] HC [16] = '{
    -16'sd111, -16'sd192, -16'sd440, -16'sd922, -16'sd1753, -16'sd3213, -16'sd6343, -16'sd20651,
     16'sd20651, 16'sd6343, 16'sd3213, 16'sd1753, 16'sd922, 16'sd440, 16'sd192, 16'sd111};
  localparam logic [9:0] TAN_T [7] = '{10'd25, 10'd53, 10'd86, 10'd128, 10'd192, 10'd309, 10'd643};

  // lg4 for up to 40-bit values: 0 -> 0, else min(127, 4e+f+1)
  function automatic logic [6:0] lg4(input logic [39:0] v);
    logic [5:0] e; logic [39:0] t; logic [1:0] f; logic [9:0] r;
    e = '0;
    for (int i = 0; i < 40; i++) if (v[i]) e = i[5:0];
    if (e >= 6'd2) t = v >> (e - 6'd2); else t = v << (6'd2 - e);
    f = t[1:0];
    r = {e, 2'b00} + {8'd0, f} + 10'd1;
    if (v == '0) lg4 = 7'd0; else if (r > 10'd127) lg4 = 7'd127; else lg4 = r[6:0];
  endfunction

  typedef enum logic [3:0] {S_IDLE, S_TIME, S_FIR, S_Q, S_PH, S_RE, S_ABS, S_CMP, S_BIN, S_END, S_FINAL} st_e;
  st_e st_q;

  // ---- sample capture / delay line ----
  logic signed [15:0] x_q;
  logic signed [15:0] dl [HT];          // dl[0] = newest
  logic [8:0]  n_q;                     // sample index in frame
  logic        last_q;

  // ---- time-feature state ----
  logic        neg_prev_q;
  logic [35:0] be_blk_q;                // 16-sample energy
  logic [16:0] am_blk_q;
  logic [4:0]  zc16_blk_q;
  logic [3:0]  zc8_blk_q;
  logic [39:0] be_max_q, be_min_q, be_sum_q;
  logic [16:0] am_max_q, am_min_q, am_prev_q;
  logic [19:0] am_dsum_q;
  logic [8:0]  zc16_max_q, zc16_min_q, zc16_sum_q, zc16_prev_q, zc16_dsum_q;
  logic [8:0]  zc8_max_q, zc8_min_q, zc8_prev_q, zc8_dsum_q;

  logic signed [15:0] xs;
  logic [16:0] xabs;
  logic        flip;
  logic [31:0] xsq;
  logic [35:0] be_new;
  logic [16:0] am_new;
  logic [4:0]  zc16_new;
  logic [3:0]  zc8_new;
  always_comb begin
    xs   = x_q;
    xabs = x_q[15] ? 17'(-$signed({x_q[15], x_q})) : {1'b0, x_q};
    flip = (n_q != 9'd0) && (x_q[15] != neg_prev_q);
    // |x| can be 32768 (17 bit); x^2 = 2^30 fits in 32 bit
    xsq  = 32'(xabs) * 32'(xabs);
    be_new   = be_blk_q + 36'(xsq);
    am_new   = (xabs > am_blk_q) ? xabs : am_blk_q;
    zc16_new = zc16_blk_q + 5'(flip);
    zc8_new  = zc8_blk_q + 4'(flip);
  end

  // ---- Hilbert FIR ----
  logic [4:0]  j_q;
  logic signed [39:0] acc_q;
  logic signed [15:0] fir_x;
  logic signed [31:0] fir_p;
  assign fir_x = dl[{j_q[3:0], 1'b0}];
  assign fir_p = HC[j_q[3:0]] * fir_x;

  logic signed [19:0] i_cur_q, q_cur_q, i_prev_q, q_prev_q;
  logic signed [19:0] q_new, i_new;
  assign q_new = 20'(acc_q >>> 15);
  assign i_new = 20'(dl[15]);
  logic signed [39:0] pp_q [4];
  logic [2:0]  ph_q;
  logic signed [19:0] ma, mb;
  logic signed [39:0] mp;
  always_comb begin
    case (ph_q[1:0])
      2'd0: begin ma = i_cur_q; mb = i_prev_q; end   // I1*I0
      2'd1: begin ma = q_cur_q; mb = q_prev_q; end   // Q1*Q0
      2'd2: begin ma = q_cur_q; mb = i_prev_q; end   // Q1*I0
      default: begin ma = i_cur_q; mb = q_prev_q; end // I1*Q0
    endcase
    mp = ma * mb;
  end

  logic signed [40:0] re_q, im_q;
  logic [40:0] ar_q, ai_q;
  logic [2:0]  k_q;
  logic [3:0]  s_q;
  logic [51:0] lhs, rhs;
  always_comb begin
    lhs = {11'd0, ai_q} << 7;                      // 128*ai
    rhs = 52'(ar_q) * 52'(TAN_T[k_q]);
  end

  logic [4:0]  b_cur;
  always_comb begin
    if (im_q[40])             b_cur = 5'd16;
    else if (!re_q[40])       b_cur = {1'b0, s_q};
    else                      b_cur = 5'd15 - {1'b0, s_q};
  end

  logic [7:0] hist_q [17];
  logic [7:0] jumps_q;
  logic [4:0] bprev_q;
  logic       bprev_v_q;
  logic       neg_p, neg_c, jmp;
  logic [4:0] bdiff;
  always_comb begin
    neg_p = (bprev_q == 5'd16);
    neg_c = (b_cur == 5'd16);
    bdiff = (b_cur > bprev_q) ? (b_cur - bprev_q) : (bprev_q - b_cur);
    jmp   = bprev_v_q && ((neg_p != neg_c) || (!neg_p && !neg_c && (bdiff >= 5'd2)));
  end

  // ---- final features ----
  logic [6:0] t [10];
  logic [6:0] lg_bmax, lg_bmin, lg_amax, lg_amin;
  always_comb begin
    lg_bmax = lg4(be_max_q); lg_bmin = lg4(be_min_q);
    lg_amax = lg4({23'd0, am_max_q}); lg_amin = lg4({23'd0, am_min_q});
    t[0] = (lg_bmax > lg_bmin) ? (lg_bmax - lg_bmin) : 7'd0;
    t[1] = lg_bmax;
    t[2] = 7'(zc16_max_q - zc16_min_q);
    t[3] = (zc16_sum_q[8:1] > 8'd127) ? 7'd127 : zc16_sum_q[7:1];
    t[4] = (zc16_dsum_q[8:1] > 8'd127) ? 7'd127 : zc16_dsum_q[7:1];
    t[5] = lg4(be_sum_q);
    t[6] = (lg_amax > lg_amin) ? (lg_amax - lg_amin) : 7'd0;
    t[7] = lg4({20'd0, am_dsum_q});
    t[8] = 7'(zc8_max_q - zc8_min_q);
    t[9] = (zc8_dsum_q[8:1] > 8'd127) ? 7'd127 : zc8_dsum_q[7:1];
  end

  logic blk16_end, blk8_end;
  assign blk16_end = (n_q[3:0] == 4'd15);
  assign blk8_end  = (n_q[2:0] == 3'd7);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      st_q <= S_IDLE; x_q <= '0; n_q <= '0; last_q <= 1'b0; done_o <= 1'b0; overrun_o <= 1'b0;
      neg_prev_q <= 1'b0; be_blk_q <= '0; am_blk_q <= '0; zc16_blk_q <= '0; zc8_blk_q <= '0;
      be_max_q <= '0; be_min_q <= '1; be_sum_q <= '0;
      am_max_q <= '0; am_min_q <= '1; am_prev_q <= '0; am_dsum_q <= '0;
      zc16_max_q <= '0; zc16_min_q <= '1; zc16_sum_q <= '0; zc16_prev_q <= '0; zc16_dsum_q <= '0;
      zc8_max_q <= '0; zc8_min_q <= '1; zc8_prev_q <= '0; zc8_dsum_q <= '0;
      j_q <= '0; acc_q <= '0; i_cur_q <= '0; q_cur_q <= '0; i_prev_q <= '0; q_prev_q <= '0;
      ph_q <= '0; re_q <= '0; im_q <= '0; ar_q <= '0; ai_q <= '0; k_q <= '0; s_q <= '0;
      jumps_q <= '0; bprev_q <= '0; bprev_v_q <= 1'b0; feat_o <= '0;
      for (int i = 0; i < HT; i++) dl[i] <= '0;
      for (int i = 0; i < 4; i++) pp_q[i] <= '0;
      for (int i = 0; i < 17; i++) hist_q[i] <= '0;
    end else begin
      done_o <= 1'b0;
      if (clear_i) overrun_o <= 1'b0;                  // CR-1 (a set below in the same cycle overrides)

      // ---------------- sample capture ----------------
      if (smp_valid_i) begin
        if (st_q != S_IDLE) overrun_o <= 1'b1;        // dropped
        else begin
          x_q <= smp_i;
          dl[0] <= smp_i;
          for (int i = 1; i < HT; i++) dl[i] <= dl[i-1];
          last_q <= smp_last_i;
          if (smp_first_i) begin
            n_q <= '0;
            // frame init
            be_blk_q <= '0; am_blk_q <= '0; zc16_blk_q <= '0; zc8_blk_q <= '0;
            be_max_q <= '0; be_min_q <= '1; be_sum_q <= '0;
            am_max_q <= '0; am_min_q <= '1; am_prev_q <= '0; am_dsum_q <= '0;
            zc16_max_q <= '0; zc16_min_q <= '1; zc16_sum_q <= '0; zc16_prev_q <= '0; zc16_dsum_q <= '0;
            zc8_max_q <= '0; zc8_min_q <= '1; zc8_prev_q <= '0; zc8_dsum_q <= '0;
            jumps_q <= '0; bprev_v_q <= 1'b0;
            for (int i = 0; i < 17; i++) hist_q[i] <= '0;
          end else n_q <= n_q + 9'd1;
          st_q <= S_TIME;
        end
      end

      case (st_q)
        S_TIME: begin
          neg_prev_q <= x_q[15];
          if (blk16_end) begin
            be_blk_q <= '0; am_blk_q <= '0; zc16_blk_q <= '0;
            be_sum_q <= be_sum_q + 40'(be_new);
            if (40'(be_new) > be_max_q) be_max_q <= 40'(be_new);
            if (40'(be_new) < be_min_q) be_min_q <= 40'(be_new);
            if (am_new > am_max_q) am_max_q <= am_new;
            if (am_new < am_min_q) am_min_q <= am_new;
            if (n_q[7:4] != 4'd0)
              am_dsum_q <= am_dsum_q + 20'((am_new > am_prev_q) ? (am_new - am_prev_q) : (am_prev_q - am_new));
            am_prev_q <= am_new;
            zc16_sum_q <= zc16_sum_q + 9'(zc16_new);
            if (9'(zc16_new) > zc16_max_q) zc16_max_q <= 9'(zc16_new);
            if (9'(zc16_new) < zc16_min_q) zc16_min_q <= 9'(zc16_new);
            if (n_q[7:4] != 4'd0)
              zc16_dsum_q <= zc16_dsum_q + ((9'(zc16_new) > zc16_prev_q) ? (9'(zc16_new) - zc16_prev_q) : (zc16_prev_q - 9'(zc16_new)));
            zc16_prev_q <= 9'(zc16_new);
          end else begin
            be_blk_q <= be_new; am_blk_q <= am_new; zc16_blk_q <= zc16_new;
          end
          if (blk8_end) begin
            zc8_blk_q <= '0;
            if (9'(zc8_new) > zc8_max_q) zc8_max_q <= 9'(zc8_new);
            if (9'(zc8_new) < zc8_min_q) zc8_min_q <= 9'(zc8_new);
            if (n_q[7:3] != 5'd0)
              zc8_dsum_q <= zc8_dsum_q + ((9'(zc8_new) > zc8_prev_q) ? (9'(zc8_new) - zc8_prev_q) : (zc8_prev_q - 9'(zc8_new)));
            zc8_prev_q <= 9'(zc8_new);
          end else zc8_blk_q <= zc8_new;

          if (n_q >= 9'd30) begin j_q <= '0; acc_q <= '0; st_q <= S_FIR; end
          else st_q <= S_END;
        end

        S_FIR: begin
          acc_q <= acc_q + 40'(fir_p);
          if (j_q == 5'd15) st_q <= S_Q; else j_q <= j_q + 5'd1;
        end

        S_Q: begin
          if (n_q == 9'd30) begin               // first z[n]: becomes z[n-1] for the next sample
            q_prev_q <= q_new; i_prev_q <= i_new;
            st_q <= S_END;
          end else begin
            q_cur_q <= q_new; i_cur_q <= i_new;
            ph_q <= '0; st_q <= S_PH;
          end
        end

        S_PH: begin
          pp_q[ph_q[1:0]] <= mp;
          if (ph_q[1:0] == 2'd3) st_q <= S_RE; else ph_q <= ph_q + 3'd1;
        end

        S_RE: begin
          re_q <= 41'(pp_q[0]) + 41'(pp_q[1]);
          im_q <= 41'(pp_q[2]) - 41'(pp_q[3]);
          st_q <= S_ABS;
        end

        S_ABS: begin
          ar_q <= re_q[40] ? 41'(-re_q) : 41'(re_q);
          ai_q <= im_q[40] ? 41'(-im_q) : 41'(im_q);
          k_q <= '0; s_q <= '0;
          st_q <= S_CMP;
        end

        S_CMP: begin                            // 7 compares: 128*|im| >= tan_k * |re|
          if (lhs >= rhs) s_q <= s_q + 4'd1;
          if (k_q == 3'd6) st_q <= S_BIN; else k_q <= k_q + 3'd1;
        end

        S_BIN: begin
          hist_q[b_cur] <= hist_q[b_cur] + 8'd1;
          if (jmp) jumps_q <= jumps_q + 8'd1;
          bprev_q <= b_cur; bprev_v_q <= 1'b1;
          i_prev_q <= i_cur_q; q_prev_q <= q_cur_q;
          st_q <= S_END;
        end

        S_END: st_q <= last_q ? S_FINAL : S_IDLE;

        S_FINAL: begin
          for (int i = 0; i < 10; i++) feat_o[i*7 +: 7] <= t[i];
          for (int i = 0; i < 17; i++) feat_o[(10+i)*7 +: 7] <= hist_q[i][7:1];
          feat_o[27*7 +: 7] <= jumps_q[7:1];
          done_o <= 1'b1;
          st_q <= S_IDLE;
        end
        default: ;
      endcase
    end
  end
endmodule
