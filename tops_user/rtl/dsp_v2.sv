// ============================================================================
// dsp_v2.sv - TOPS DSP engine v2: ping-pong buffered, 32 log-band output
// ----------------------------------------------------------------------------
// Spec (bit-exact): model/tops_dsp_model.py :: dsp_bands()
//   shift-AGC -> Hanning window -> 256-pt radix-2 DIT FFT (Q1.14 twiddles,
//   >>1 per stage) -> E = re^2+im^2 (32 b, DC forced 0) -> 4 bins summed
//   (34 b) -> lg4() -> 32 bands of 7 bits.
//
// WHY PING-PONG: samples arrive every 1 us and never stop. Two sample banks:
// while the DSP works on one, the other keeps collecting, so NO sample is
// ever lost (the DSP needs ~80 us of a 256 us frame).
//
//   collector --> bank0 / bank1 (256 x 16) --> in-place FFT --> bands
//                                   im_buf (256 x 16, shared) is the
//                                   imaginary part and the bit-reverse temp
//
// Streaming side outputs (smp_*): every accepted sample is forwarded so the
// feature extractor sees exactly the same 256-sample frames.
//
// Register port: tops_obi_if style (reg_gnt = reg_req, rvalid 1 cycle later).
// ============================================================================
module dsp_v2
  import dsp_rom_pkg::*;
(
    input  logic        clk_i,
    input  logic        rst_ni,

    // ---- samples from the ADC adapter ----
    input  logic signed [15:0] sample_i,
    input  logic        sample_valid_i,

    // ---- same samples, forwarded to the feature extractor ----
    output logic signed [15:0] smp_o,
    output logic        smp_valid_o,
    output logic        smp_first_o,       // first sample of a frame
    output logic        smp_last_o,        // 256th sample of a frame

    // ---- result: 32 bands x 7 bit, stable until the next frame_done ----
    output logic [32*7-1:0] bands_o,
    output logic        frame_done_o,      // 1-cycle pulse, bands_o is new

    // ---- CR-1: feature-extractor overrun made visible to software ----
    input  logic        fe_overrun_i,      // sticky overrun flag of feat_extract -> STATUS bit 4
    output logic        fe_clear_o,        // CTRL.CLEAR pulse, clears that flag

    // ---- register port ----
    input  logic        reg_req_i,
    input  logic        reg_we_i,
    input  logic [31:0] reg_addr_i,
    input  logic [31:0] reg_wdata_i,
    output logic        reg_gnt_o,
    output logic        reg_rvalid_o,
    output logic [31:0] reg_rdata_o
);

  // --------------------------------------------------------------------------
  // helper functions
  // --------------------------------------------------------------------------
  function automatic logic [7:0] bitrev8(input logic [7:0] v);
    for (int i = 0; i < 8; i++) bitrev8[i] = v[7-i];
  endfunction

  // leading-one position of a 17-bit magnitude (0 for 0)
  function automatic logic [4:0] msb17(input logic [16:0] v);
    msb17 = '0;
    for (int i = 0; i < 17; i++) if (v[i]) msb17 = i[4:0];
  endfunction

  // lg4(): 0 for 0, else min(127, 4*e + f + 1); e = leading one, f = next 2 bits
  function automatic logic [6:0] lg4(input logic [33:0] v);
    logic [5:0]  e;
    logic [1:0]  f;
    logic [33:0] t;
    logic [8:0]  r;
    e = '0;
    for (int i = 0; i < 34; i++) if (v[i]) e = i[5:0];
    if (e >= 6'd2) t = v >> (e - 6'd2);
    else           t = v << (6'd2 - e);
    f = t[1:0];
    r = {e, 2'b00} + {7'd0, f} + 9'd1;
    if (v == '0)       lg4 = 7'd0;
    else if (r > 9'd127) lg4 = 7'd127;
    else               lg4 = r[6:0];
  endfunction

  // --------------------------------------------------------------------------
  // registers / control
  // --------------------------------------------------------------------------
  logic en_q;
  logic clear_pulse;
  logic framedone_sticky_q, overrun_q;
  logic [31:0] frame_count_q, frame_cyc_q, frame_cyc_cnt_q;
  logic [4:0]  band_sel_q;

  // --------------------------------------------------------------------------
  // storage
  // --------------------------------------------------------------------------
  logic signed [15:0] bank [2][256];
  logic signed [15:0] im_buf [256];

  // --------------------------------------------------------------------------
  // collector: fills the bank that is not being processed
  // --------------------------------------------------------------------------
  logic        wr_bank_q;                 // bank currently collecting
  logic [8:0]  wr_idx_q;                  // 0..255
  logic        wr_active_q;               // 1 = writing samples into wr_bank_q
  logic [1:0]  full_q;                    // bank holds a complete unprocessed frame
  logic        first_pending_q;           // next accepted sample is first of frame
  logic [16:0] peak_q [2];                // max |x| per bank
  logic [16:0] abs_s;
  assign abs_s = sample_i[15] ? 17'(-$signed({sample_i[15], sample_i})) : {1'b0, sample_i};

  // ---- processor ----
  typedef enum logic [2:0] {P_IDLE, P_PREP, P_COPY, P_FFT, P_ENERGY, P_DONE} pstate_e;
  pstate_e pstate_q;
  logic        pb_q;                      // bank being processed
  logic [4:0]  shift_q;
  logic [8:0]  idx_q;                     // 0..255 for PREP/COPY/ENERGY
  logic [2:0]  stage_q;
  logic [6:0]  k_q;                       // butterfly 0..127
  logic        phase_q;
  logic        order_q;                   // which bank is older when both are full

  logic accept;
  assign accept = en_q && sample_valid_i && wr_active_q;

  // sample forwarding (combinational pass-through, extractor sees exactly accepted ones)
  assign smp_o       = sample_i;
  assign smp_valid_o = accept;
  assign smp_first_o = accept && first_pending_q;
  assign smp_last_o  = accept && (wr_idx_q == 9'd255);

  // --------------------------------------------------------------------------
  // butterfly operands (registered in phase 0)
  // --------------------------------------------------------------------------
  logic [8:0] a_idx, b_idx;
  logic [6:0] tw_idx;
  logic signed [15:0] c_w, s_w;
  logic signed [15:0] ar_q, ai_q, br_q, bi_q;
  logic signed [31:0] p1_q, p2_q, p3_q, p4_q;
  logic [8:0] half;
  logic [8:0] off, grp;

  always_comb begin
    half   = 9'd1 << stage_q;
    off    = {2'b00, k_q} & (half - 9'd1);
    grp    = {2'b00, k_q} >> stage_q;
    a_idx  = (grp << (stage_q + 1)) + off;
    b_idx  = a_idx + half;
    tw_idx = 7'((off << (3'd7 - stage_q)) & 9'h07F);
    c_w    = TW_COS[tw_idx];
    s_w    = TW_SIN[tw_idx];
  end

  // butterfly arithmetic (phase 1)
  logic signed [31:0] tr_full, ti_full;
  logic signed [15:0] tr, ti;
  logic signed [15:0] ar_h, ai_h, tr_h, ti_h;
  assign tr_full = (p1_q - p2_q) >>> 14;
  assign ti_full = (p3_q + p4_q) >>> 14;
  assign tr = tr_full[15:0];
  assign ti = ti_full[15:0];
  assign ar_h = ar_q >>> 1;
  assign ai_h = ai_q >>> 1;
  assign tr_h = tr >>> 1;
  assign ti_h = ti >>> 1;

  // PREP: shifted + windowed sample
  logic signed [31:0] xs, wprod;
  logic signed [15:0] wsmp;
  always_comb begin
    xs    = 32'($signed(bank[pb_q][idx_q[7:0]])) <<< shift_q;
    wprod = ($signed(xs[15:0]) * HANN[idx_q[7:0]]) >>> 15;
    wsmp  = wprod[15:0];
  end

  // ENERGY pipeline
  logic signed [15:0] e_re, e_im;
  logic [31:0] e_val_q;
  logic [6:0]  e_k_q;
  logic        e_v_q;
  logic [33:0] acc_q;
  logic [6:0]  band_q [32];
  logic [6:0]  band_out_q [32];
  always_comb begin
    e_re = bank[pb_q][idx_q[7:0]];
    e_im = im_buf[idx_q[7:0]];
  end

  // --------------------------------------------------------------------------
  // main sequential logic
  // --------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      wr_bank_q <= 1'b0;  wr_idx_q <= '0;  wr_active_q <= 1'b1;
      full_q <= '0;       first_pending_q <= 1'b1;
      peak_q[0] <= '0;    peak_q[1] <= '0;
      pstate_q <= P_IDLE; pb_q <= 1'b0;  shift_q <= '0;
      idx_q <= '0; stage_q <= '0; k_q <= '0; phase_q <= 1'b0; order_q <= 1'b0;
      framedone_sticky_q <= 1'b0; overrun_q <= 1'b0;
      frame_count_q <= '0; frame_cyc_q <= '0; frame_cyc_cnt_q <= '0;
      e_val_q <= '0; e_k_q <= '0; e_v_q <= 1'b0; acc_q <= '0;
      frame_done_o <= 1'b0;
      for (int i = 0; i < 32; i++) begin band_q[i] <= '0; band_out_q[i] <= '0; end
    end else begin
      frame_done_o <= 1'b0;

      if (clear_pulse) begin
        framedone_sticky_q <= 1'b0; overrun_q <= 1'b0; frame_count_q <= '0;
      end

      // ---------------- collector ----------------
      if (accept) begin
        bank[wr_bank_q][wr_idx_q[7:0]] <= sample_i;
        first_pending_q <= 1'b0;
        if (wr_idx_q == 9'd0 || abs_s > peak_q[wr_bank_q])
          peak_q[wr_bank_q] <= abs_s;
        if (wr_idx_q == 9'd255) begin
          full_q[wr_bank_q] <= 1'b1;
          wr_idx_q <= '0;
          first_pending_q <= 1'b1;
          // next bank free? (it is free if not full and not being processed)
          if (!full_q[~wr_bank_q] && !(pstate_q != P_IDLE && pb_q == ~wr_bank_q)) begin
            wr_bank_q <= ~wr_bank_q;
          end else begin
            wr_active_q <= 1'b0;     // overrun: no free bank, drop until one frees
            overrun_q   <= 1'b1;
          end
          order_q <= wr_bank_q;      // remember who finished last
        end else begin
          wr_idx_q <= wr_idx_q + 9'd1;
        end
      end
      // resume collecting once a bank is free again after an overrun
      if (!wr_active_q && !full_q[wr_bank_q] && !(pstate_q != P_IDLE && pb_q == wr_bank_q))
        wr_active_q <= 1'b1;
      if (!wr_active_q && full_q[wr_bank_q] && !full_q[~wr_bank_q] &&
          !(pstate_q != P_IDLE && pb_q == ~wr_bank_q)) begin
        wr_bank_q <= ~wr_bank_q; wr_active_q <= 1'b1;
      end

      // ---------------- processor ----------------
      if (pstate_q != P_IDLE) frame_cyc_cnt_q <= frame_cyc_cnt_q + 32'd1;

      case (pstate_q)
        P_IDLE: begin : idle_blk
          automatic logic sel;
          sel = (full_q == 2'b11) ? ~order_q : full_q[1];   // older frame first
          frame_cyc_cnt_q <= '0;
          if (full_q != 2'b00) begin
            pb_q     <= sel;
            shift_q  <= (peak_q[sel] == 17'd0) ? 5'd0 :
                        (msb17(peak_q[sel]) >= 5'd13) ? 5'd0 : (5'd13 - msb17(peak_q[sel]));
            idx_q    <= '0;
            pstate_q <= P_PREP;
          end
        end

        P_PREP: begin        // window + bit-reverse into im_buf
          im_buf[bitrev8(idx_q[7:0])] <= wsmp;
          if (idx_q == 9'd255) begin idx_q <= '0; pstate_q <= P_COPY; end
          else idx_q <= idx_q + 9'd1;
        end

        P_COPY: begin        // move back into the bank, clear imaginary
          bank[pb_q][idx_q[7:0]] <= im_buf[idx_q[7:0]];
          im_buf[idx_q[7:0]]     <= '0;
          if (idx_q == 9'd255) begin
            idx_q <= '0; stage_q <= '0; k_q <= '0; phase_q <= 1'b0; pstate_q <= P_FFT;
          end else idx_q <= idx_q + 9'd1;
        end

        P_FFT: begin
          if (!phase_q) begin
            ar_q <= bank[pb_q][a_idx[7:0]];  ai_q <= im_buf[a_idx[7:0]];
            br_q <= bank[pb_q][b_idx[7:0]];  bi_q <= im_buf[b_idx[7:0]];
            p1_q <= c_w * bank[pb_q][b_idx[7:0]];
            p2_q <= s_w * im_buf[b_idx[7:0]];
            p3_q <= c_w * im_buf[b_idx[7:0]];
            p4_q <= s_w * bank[pb_q][b_idx[7:0]];
            phase_q <= 1'b1;
          end else begin
            bank[pb_q][a_idx[7:0]] <= ar_h + tr_h;
            im_buf[a_idx[7:0]]     <= ai_h + ti_h;
            bank[pb_q][b_idx[7:0]] <= ar_h - tr_h;
            im_buf[b_idx[7:0]]     <= ai_h - ti_h;
            phase_q <= 1'b0;
            if (k_q == 7'd127) begin
              k_q <= '0;
              if (stage_q == 3'd7) begin idx_q <= '0; acc_q <= '0; e_v_q <= 1'b0; pstate_q <= P_ENERGY; end
              else stage_q <= stage_q + 3'd1;
            end else k_q <= k_q + 7'd1;
          end
        end

        P_ENERGY: begin      // idx 0..127 read, +1 cycle pipeline, +1 drain
          // stage A: register the bin energy
          if (idx_q < 9'd128) begin
            e_val_q <= (idx_q == 9'd0) ? 32'd0 :
                       32'(e_re * e_re) + 32'(e_im * e_im);
            e_k_q   <= idx_q[6:0];
            e_v_q   <= 1'b1;
            idx_q   <= idx_q + 9'd1;
          end else e_v_q <= 1'b0;
          // stage B: accumulate, every 4th bin store the band
          if (e_v_q) begin
            if (e_k_q[1:0] == 2'd3) begin
              band_q[e_k_q[6:2]] <= lg4(acc_q + {2'b00, e_val_q});
              acc_q <= '0;
            end else acc_q <= acc_q + {2'b00, e_val_q};
            if (e_k_q == 7'd127) pstate_q <= P_DONE;
          end
        end

        P_DONE: begin
          for (int i = 0; i < 32; i++) band_out_q[i] <= band_q[i];
          full_q[pb_q]       <= 1'b0;
          frame_done_o       <= 1'b1;
          framedone_sticky_q <= 1'b1;
          frame_count_q      <= frame_count_q + 32'd1;
          frame_cyc_q        <= frame_cyc_cnt_q;
          e_v_q              <= 1'b0;
          pstate_q           <= P_IDLE;
        end
        default: pstate_q <= P_IDLE;
      endcase
    end
  end

  always_comb begin
    for (int i = 0; i < 32; i++) bands_o[i*7 +: 7] = band_out_q[i];
  end

  // --------------------------------------------------------------------------
  // register port
  // --------------------------------------------------------------------------
  logic wr_hit;
  assign reg_gnt_o = reg_req_i;
  assign wr_hit    = reg_req_i && reg_we_i;
  assign clear_pulse = wr_hit && (reg_addr_i[11:0] == 12'h000) && reg_wdata_i[1];
  assign fe_clear_o  = clear_pulse;                // CR-1

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      en_q <= 1'b0; band_sel_q <= '0; reg_rvalid_o <= 1'b0; reg_rdata_o <= '0;
    end else begin
      reg_rvalid_o <= reg_req_i;
      if (wr_hit) begin
        if (reg_addr_i[11:0] == 12'h000) en_q <= reg_wdata_i[0];
        if (reg_addr_i[11:0] == 12'h018) band_sel_q <= reg_wdata_i[4:0];
      end
      if (reg_req_i && !reg_we_i) begin
        case (reg_addr_i[11:0])
          12'h000: reg_rdata_o <= {30'd0, 1'b0, en_q};
          12'h004: reg_rdata_o <= {27'd0, fe_overrun_i, overrun_q, framedone_sticky_q,
                                   (wr_active_q && en_q), (pstate_q != P_IDLE)};
          12'h008: reg_rdata_o <= frame_count_q;
          12'h00C: reg_rdata_o <= {27'd0, shift_q};
          12'h010: reg_rdata_o <= {15'd0, peak_q[pb_q]};
          12'h014: reg_rdata_o <= frame_cyc_q;
          12'h018: reg_rdata_o <= {27'd0, band_sel_q};
          12'h01C: reg_rdata_o <= {25'd0, band_out_q[band_sel_q]};
          default: reg_rdata_o <= '0;
        endcase
      end
    end
  end
endmodule
