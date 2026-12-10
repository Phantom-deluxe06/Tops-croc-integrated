// test_tops.c - TOPS firmware test on Croc's RISC-V core (Level 5).
// The host loads the weight image over JTAG straight into the TOPS weight bank (0x2000_3000), next to the
// program, like Croc loads programs; the 4 KiB Croc SRAM cannot hold program + 2.7 KB of weights.
// The firmware verifies that image (checksum), configures AI / DSP / ADC, then takes one interrupt per
// decision (Croc fast IRQ 20 = user-domain interrupt 0), read RESULT and MARGIN in the handler and CLEAR.
// The testbench streams the golden ADC samples into the ADC pins once ADC.CTRL.EN is set.
// main() returns 0 on success; a non-zero value tells which check failed (the testbench prints it).
#include <stdint.h>
#include "uart.h"
#include "print.h"
#include "util.h"
#include "config.h"
#include "tops_fw_data.h"

#define TOPS_BASE 0x20000000u
#define TOPS_ADC  (TOPS_BASE + 0x0000u)
#define TOPS_DSP  (TOPS_BASE + 0x1000u)
#define TOPS_AI   (TOPS_BASE + 0x2000u)
#define TOPS_WB   (TOPS_BASE + 0x3000u)
#define IRQ_TOPS  20                         // fast IRQ 16 + user-domain interrupt 0

#define AI_CTRL_EN       0x1u
#define AI_CTRL_CLEAR    0x2u
#define AI_CTRL_WLOADED  0x4u
#define AI_CTRL_IRQEN    0x8u
#define AI_ST_RESVALID   0x2u

static volatile uint32_t n_irq = 0, n_dec = 0;
static volatile uint32_t got_class[TOPS_NSIG], got_margin[TOPS_NSIG];

// called by the bootrom trap handler with the interrupt id
void croc_interrupt_handler(uint32_t cause) {
    if (cause != IRQ_TOPS) return;
    n_irq++;
    if (*reg32(TOPS_AI, 0x04) & AI_ST_RESVALID) {           // a new decision is waiting
        if (n_dec < TOPS_NSIG) {
            got_class[n_dec]  = *reg32(TOPS_AI, 0x10);
            got_margin[n_dec] = *reg32(TOPS_AI, 0x14);
        }
        n_dec++;
    }
    // CLEAR drops RESULT_VALID and the interrupt; EN, W_LOADED and IRQ_EN stay set
    *reg32(TOPS_AI, 0x00) = AI_CTRL_EN | AI_CTRL_WLOADED | AI_CTRL_IRQEN | AI_CTRL_CLEAR;
}

int main() {
    uint32_t v;
    uart_init();
    printf("TOPS firmware test: %x signals\n", TOPS_NSIG);

    // 1. verify the weight image the host loaded (checksum over all 681 words, first and last word)
    uint32_t csum = 0;
    for (uint32_t i = 0; i < TOPS_NWEIGHTS; i++) csum += *reg32(TOPS_WB, 4 * i) ^ (i * 0x9E3779B1u);
    CHECK_ASSERT(1, csum == TOPS_WCHECK && *reg32(TOPS_WB, 0) == tops_w_first && *reg32(TOPS_WB, 4 * 680) == tops_w_last);
    CHECK_ASSERT(2, *reg32(TOPS_AI, 0x0C) == 4);            // K_FRAMES constant
    printf("weights verified\n");

    // 2. configure: threshold, AI (EN | W_LOADED | IRQ_EN), DSP (EN), ADC (14 bit parallel), interrupt
    *reg32(TOPS_AI, 0x08) = 256;
    *reg32(TOPS_AI, 0x00) = AI_CTRL_EN | AI_CTRL_WLOADED | AI_CTRL_IRQEN;
    *reg32(TOPS_DSP, 0x00) = 0x1;
    *reg32(TOPS_ADC, 0x04) = 14;
    set_interrupt_enable(1, IRQ_TOPS);
    set_global_irq_enable(1);
    *reg32(TOPS_ADC, 0x00) = 0x11;                           // EN | FLUSH  (the ADC starts last)
    printf("running\n");

    // 3. wait for the decisions (taken in the interrupt handler)
    for (volatile uint32_t t = 0; n_dec < TOPS_NSIG && t < 150000u * TOPS_NSIG; t++) ;   // ~4x the time a signal needs
    set_global_irq_enable(0);
    CHECK_ASSERT(3, n_dec == TOPS_NSIG);

    // 4. compare with the golden model
    int bad = 0;
    for (int s = 0; s < TOPS_NSIG; s++) {
        int ok = (got_class[s] == tops_exp_class[s]) && (got_margin[s] == tops_exp_margin[s]);
        printf("signal %x: class %x margin %x  (expected %x %x) ", s, got_class[s], got_margin[s],
               tops_exp_class[s], tops_exp_margin[s]);
        if (ok) printf("OK\n"); else printf("MISMATCH\n");   // (Croc's printf has no %s)
        if (!ok) bad++;
    }
    CHECK_ASSERT(4, bad == 0);

    // 5. final status: frames, decisions, no overrun anywhere (incl. CR-1 FE_OVERRUN)
    v = *reg32(TOPS_DSP, 0x08); CHECK_ASSERT(5, v == 4 * TOPS_NSIG);
    v = *reg32(TOPS_DSP, 0x04); CHECK_ASSERT(6, (v & 0x18) == 0);          // DSP OVERRUN, FE_OVERRUN
    v = *reg32(TOPS_AI, 0x04);  CHECK_ASSERT(7, (v & 0x10) == 0);          // AI OVERRUN
    v = *reg32(TOPS_AI, 0x2C);  CHECK_ASSERT(8, v == TOPS_NSIG);           // DECISION_CNT
    CHECK_ASSERT(9, n_irq >= TOPS_NSIG);

    printf("TOPS firmware test PASSED (%x decisions, %x interrupts)\n", n_dec, n_irq);
    uart_write_flush();
    return 0;
}
