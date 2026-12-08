// ============================================================================
// tops_pkg.sv - TOPS user-domain address map and register offsets
// ----------------------------------------------------------------------------
// ONE source of truth for the RTL. Keep in step with docs/regmap.md and
// sw/tops_regs.h (same numbers, written by hand in all three places).
//
// Compile order: croc_pkg.sv, user_pkg.sv, then THIS file.
// Croc gives the whole range 0x2000_0000 .. 0x8000_0000 to the user domain;
// we use only the first 16 KB, as four 4 KB blocks.
// ============================================================================
package tops_pkg;

  // ---------------- base addresses (4 KB aligned) ----------------
  localparam logic [31:0] TOPS_BASE   = croc_pkg::UserBaseAddr;   // 0x2000_0000
  localparam logic [31:0] ADC_BASE    = TOPS_BASE + 32'h0000_0000;
  localparam logic [31:0] DSP_BASE    = TOPS_BASE + 32'h0000_1000;
  localparam logic [31:0] AI_BASE     = TOPS_BASE + 32'h0000_2000;
  localparam logic [31:0] WBANK_BASE  = TOPS_BASE + 32'h0000_3000;
  localparam logic [31:0] TOPS_END    = TOPS_BASE + 32'h0000_4000;

  // ---------------- internal demux outputs ----------------
  typedef enum bit [2:0] {
    TopsErr   = 0,   // anything outside the 4 blocks (inside the user range)
    TopsAdc   = 1,
    TopsDsp   = 2,
    TopsAi    = 3,
    TopsWbank = 4
  } tops_sbr_e;

  localparam int unsigned TOPS_NUM_SBR = 5;                       // 4 blocks + error

  localparam croc_pkg::addr_map_rule_t [3:0] TopsAddrMap = '{
    '{ idx: TopsAdc,   start_addr: ADC_BASE,   end_addr: DSP_BASE   },
    '{ idx: TopsDsp,   start_addr: DSP_BASE,   end_addr: AI_BASE    },
    '{ idx: TopsAi,    start_addr: AI_BASE,    end_addr: WBANK_BASE },
    '{ idx: TopsWbank, start_addr: WBANK_BASE, end_addr: TOPS_END   }
  };

  // ---------------- ADC adapter registers (byte offsets) ----------------
  localparam logic [11:0] ADC_CTRL        = 12'h000;
  localparam logic [11:0] ADC_WIDTH       = 12'h004;
  localparam logic [11:0] ADC_RATE_DIV    = 12'h008;
  localparam logic [11:0] ADC_SPI_CFG     = 12'h00C;
  localparam logic [11:0] ADC_STATUS      = 12'h010;
  localparam logic [11:0] ADC_SAMPLE_CNT  = 12'h014;
  localparam logic [11:0] ADC_LAST_SAMPLE = 12'h018;
  localparam logic [11:0] ADC_CONVST_W    = 12'h01C;
  // ADC_CTRL bits
  localparam int ADC_CTRL_EN          = 0;   // 1 = adapter running
  localparam int ADC_CTRL_MODE        = 1;   // 0 = parallel CMOS, 1 = SPI
  localparam int ADC_CTRL_FMT         = 2;   // 0 = two's complement, 1 = offset binary
  localparam int ADC_CTRL_IQ_SEL      = 3;   // 0 = I channel, 1 = Q channel
  localparam int ADC_CTRL_FLUSH       = 4;   // write 1: clear counter (self-clearing)
  localparam int ADC_CTRL_CONVST_EN   = 5;   // 1 = drive the conversion-start pin
  localparam int ADC_CTRL_STROBE_FALL = 6;   // parallel: 0 = rising edge of strobe, 1 = falling

  // ---------------- DSP registers ----------------
  localparam logic [11:0] DSP_CTRL        = 12'h000;
  localparam logic [11:0] DSP_STATUS      = 12'h004;
  localparam logic [11:0] DSP_FRAME_COUNT = 12'h008;
  localparam logic [11:0] DSP_AGC_SHIFT   = 12'h00C;
  localparam logic [11:0] DSP_PEAK        = 12'h010;
  localparam logic [11:0] DSP_FRAME_CYC   = 12'h014;
  localparam logic [11:0] DSP_BAND_SEL    = 12'h018;
  localparam logic [11:0] DSP_BAND_DATA   = 12'h01C;
  localparam int DSP_CTRL_EN     = 0;
  localparam int DSP_CTRL_CLEAR  = 1;        // self-clearing
  localparam int DSP_ST_BUSY     = 0;
  localparam int DSP_ST_COLLECT  = 1;
  localparam int DSP_ST_FRAMEDONE= 2;        // sticky, cleared by CLEAR

  // ---------------- AI accelerator registers ----------------
  localparam logic [11:0] AI_CTRL         = 12'h000;
  localparam logic [11:0] AI_STATUS       = 12'h004;
  localparam logic [11:0] AI_THRESHOLD    = 12'h008;
  localparam logic [11:0] AI_K_FRAMES     = 12'h00C;
  localparam logic [11:0] AI_RESULT       = 12'h010;
  localparam logic [11:0] AI_MARGIN       = 12'h014;
  localparam logic [11:0] AI_SCORE0       = 12'h018;   // SCORE0..SCORE4 at 0x18,0x1C,0x20,0x24,0x28
  localparam logic [11:0] AI_DECISION_CNT = 12'h02C;
  localparam int AI_CTRL_EN       = 0;
  localparam int AI_CTRL_CLEAR    = 1;       // self-clearing
  localparam int AI_CTRL_WLOADED  = 2;       // CPU sets this after loading the weight image
  localparam int AI_CTRL_IRQ_EN   = 3;
  localparam int AI_ST_BUSY       = 0;
  localparam int AI_ST_RESULT_VLD = 1;       // sticky, cleared by CLEAR
  localparam int AI_ST_IRQ        = 2;       // sticky, cleared by CLEAR
  localparam int AI_ST_WLOADED    = 3;

  // ---------------- weight bank ----------------
  localparam int WBANK_WORDS = 1024;         // 4 KB, image uses words 0..680

endpackage
