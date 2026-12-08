/* tops_regs.h - TOPS register map for firmware. Keep in step with rtl/tops_pkg.sv */
#ifndef TOPS_REGS_H
#define TOPS_REGS_H
#include <stdint.h>

#define TOPS_BASE    0x20000000u
#define ADC_BASE     (TOPS_BASE + 0x0000u)
#define DSP_BASE     (TOPS_BASE + 0x1000u)
#define AI_BASE      (TOPS_BASE + 0x2000u)
#define WBANK_BASE   (TOPS_BASE + 0x3000u)
#define REG32(a)     (*(volatile uint32_t *)(a))

/* ADC adapter */
#define ADC_CTRL        REG32(ADC_BASE + 0x00)
#define ADC_WIDTH       REG32(ADC_BASE + 0x04)
#define ADC_RATE_DIV    REG32(ADC_BASE + 0x08)
#define ADC_SPI_CFG     REG32(ADC_BASE + 0x0C)
#define ADC_STATUS      REG32(ADC_BASE + 0x10)
#define ADC_SAMPLE_CNT  REG32(ADC_BASE + 0x14)
#define ADC_LAST_SAMPLE REG32(ADC_BASE + 0x18)
#define ADC_CONVST_W    REG32(ADC_BASE + 0x1C)
#define ADC_CTRL_EN          (1u << 0)
#define ADC_CTRL_MODE_SPI    (1u << 1)
#define ADC_CTRL_FMT_OFFSET  (1u << 2)
#define ADC_CTRL_IQ_Q        (1u << 3)
#define ADC_CTRL_FLUSH       (1u << 4)
#define ADC_CTRL_CONVST_EN   (1u << 5)
#define ADC_CTRL_STROBE_FALL (1u << 6)

/* DSP */
#define DSP_CTRL        REG32(DSP_BASE + 0x00)
#define DSP_STATUS      REG32(DSP_BASE + 0x04)
#define DSP_FRAME_COUNT REG32(DSP_BASE + 0x08)
#define DSP_AGC_SHIFT   REG32(DSP_BASE + 0x0C)
#define DSP_PEAK        REG32(DSP_BASE + 0x10)
#define DSP_FRAME_CYC   REG32(DSP_BASE + 0x14)
#define DSP_BAND_SEL    REG32(DSP_BASE + 0x18)
#define DSP_BAND_DATA   REG32(DSP_BASE + 0x1C)
#define DSP_CTRL_EN     (1u << 0)
#define DSP_CTRL_CLEAR  (1u << 1)

/* AI accelerator */
#define AI_CTRL         REG32(AI_BASE + 0x00)
#define AI_STATUS       REG32(AI_BASE + 0x04)
#define AI_THRESHOLD    REG32(AI_BASE + 0x08)
#define AI_K_FRAMES     REG32(AI_BASE + 0x0C)
#define AI_RESULT       REG32(AI_BASE + 0x10)
#define AI_MARGIN       REG32(AI_BASE + 0x14)
#define AI_SCORE(c)     REG32(AI_BASE + 0x18 + 4u * (c))
#define AI_DECISION_CNT REG32(AI_BASE + 0x2C)
#define AI_CTRL_EN       (1u << 0)
#define AI_CTRL_CLEAR    (1u << 1)
#define AI_CTRL_WLOADED  (1u << 2)
#define AI_CTRL_IRQ_EN   (1u << 3)
#define AI_ST_BUSY       (1u << 0)
#define AI_ST_RESULT_VLD (1u << 1)
#define AI_ST_IRQ        (1u << 2)
#define AI_ST_WLOADED    (1u << 3)

/* AI weight bank: word i at WBANK_BASE + 4*i */
#define WBANK_WORD(i)   REG32(WBANK_BASE + 4u * (i))

enum { CLS_RADAR, CLS_FSK, CLS_PSK, CLS_JAMMER, CLS_NOISE, CLS_UNKNOWN };
#endif
