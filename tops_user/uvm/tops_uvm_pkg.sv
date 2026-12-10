// =============================================================================
// tops_uvm_pkg.sv - UVM environment for the TOPS accelerator (tops_top)
// -----------------------------------------------------------------------------
//  obi agent   : driver (one transaction at a time), monitor (in-order responses), sequencer
//  adc agent   : drives the parallel ADC pins (14-bit two's complement, rising strobe)
//  tops_reg_model : RAL model of ADC / DSP / AI register blocks + weight bank (uvm_mem, 1024 words)
//  predictor   : explicit, fed by the OBI monitor (the mirror follows what really happened on the bus)
//  scoreboard  : every AI RESULT / MARGIN / SCORE read seen on the bus is compared with the golden model
//  tests       : tops_reg_reset_test, tops_reg_bitbash_test, tops_mem_walk_test, tops_classify_test, tops_all_test
// Timing rule (same as the plain testbenches): drivers act 1 ns after the rising edge, monitors sample on the
// falling edge -> no same-edge races in any simulator.
// =============================================================================
package tops_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam bit [31:0] TOPS_BASE = 32'h2000_0000;

  // ===========================================================================
  // golden data (filled by the top module from data/l2/s<SEED>/ and the weight image)
  // ===========================================================================
  class tops_golden extends uvm_object;
    `uvm_object_utils(tops_golden)
    int          ns;
    int          seed;
    bit [15:0]   adc  [$];     // ns * 1024 samples
    bit [31:0]   dec  [$];     // per signal: thr, class, margin, score0..4
    bit [31:0]   wimg [$];     // 681-word weight image
    function new(string name = "tops_golden"); super.new(name); endfunction
  endclass

  // ===========================================================================
  // OBI agent
  // ===========================================================================
  class obi_item extends uvm_sequence_item;
    `uvm_object_utils(obi_item)
    bit        we;
    bit [31:0] addr, wdata, rdata;
    bit        err;
    bit [2:0]  aid;
    function new(string name = "obi_item"); super.new(name); endfunction
    function string convert2string();
      return $sformatf("%s addr=%h %s=%h aid=%0d", we ? "WR" : "RD", addr, we ? "wdata" : "rdata", we ? wdata : rdata, aid);
    endfunction
  endclass

  class obi_driver extends uvm_driver #(obi_item);
    `uvm_component_utils(obi_driver)
    virtual obi_if vif;
    bit [2:0] aid_q;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db #(virtual obi_if)::get(this, "", "obi_vif", vif)) `uvm_fatal("NOVIF", "obi_vif not set")
    endfunction
    task tick(); @(posedge vif.clk); #1ns; endtask
    task run_phase(uvm_phase phase);
      vif.req = 0; vif.we = 0; vif.addr = 0; vif.wdata = 0; vif.be = 0; vif.aid = 0;
      wait (vif.rst_n === 1'b1);
      forever begin
        seq_item_port.get_next_item(req);
        drive(req);
        seq_item_port.item_done();
      end
    endtask
    task drive(obi_item it);
      tick();
      it.aid = aid_q; aid_q++;
      vif.req = 1; vif.we = it.we; vif.addr = it.addr; vif.wdata = it.wdata; vif.be = 4'hF; vif.aid = it.aid;
      do @(negedge vif.clk); while (!vif.gnt);          // gnt seen mid-cycle = accepted at the next edge
      tick(); vif.req = 0;
      do @(negedge vif.clk); while (!vif.rvalid);
      it.rdata = vif.rdata; it.err = vif.err;
      if (vif.rid !== it.aid) `uvm_error("OBI_DRV", $sformatf("rid %0d does not match aid %0d", vif.rid, it.aid))
    endtask
  endclass

  class obi_monitor extends uvm_monitor;
    `uvm_component_utils(obi_monitor)
    virtual obi_if vif;
    uvm_analysis_port #(obi_item) ap;
    obi_item pend [$];
    int n_txn;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db #(virtual obi_if)::get(this, "", "obi_vif", vif)) `uvm_fatal("NOVIF", "obi_vif not set")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(negedge vif.clk);
        if (vif.rst_n !== 1'b1) begin pend.delete(); continue; end
        if (vif.rvalid) begin
          if (pend.size() == 0) `uvm_error("OBI_MON", "response without an accepted request")
          else begin
            obi_item t = pend.pop_front();
            t.rdata = vif.rdata; t.err = vif.err;
            if (vif.rid !== t.aid) `uvm_error("OBI_MON", $sformatf("rid %0d, expected %0d", vif.rid, t.aid))
            if (vif.err) `uvm_error("OBI_MON", {"error response: ", t.convert2string()})
            n_txn++;
            ap.write(t);
          end
        end
        if (vif.req && vif.gnt) begin
          obi_item t = obi_item::type_id::create("t");
          t.we = vif.we; t.addr = vif.addr; t.wdata = vif.wdata; t.aid = vif.aid;
          pend.push_back(t);
        end
      end
    endtask
  endclass

  typedef uvm_sequencer #(obi_item) obi_sequencer;

  class obi_agent extends uvm_agent;
    `uvm_component_utils(obi_agent)
    obi_driver drv; obi_monitor mon; obi_sequencer sqr;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      mon = obi_monitor::type_id::create("mon", this);
      drv = obi_driver::type_id::create("drv", this);
      sqr = obi_sequencer::type_id::create("sqr", this);
    endfunction
    function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
  endclass

  class obi_reg_adapter extends uvm_reg_adapter;
    `uvm_object_utils(obi_reg_adapter)
    function new(string name = "obi_reg_adapter"); super.new(name); supports_byte_enable = 0; provides_responses = 0; endfunction
    function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
      obi_item it = obi_item::type_id::create("it");
      it.we = (rw.kind == UVM_WRITE); it.addr = rw.addr; it.wdata = rw.data;
      return it;
    endfunction
    function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
      obi_item it;
      if (!$cast(it, bus_item)) `uvm_fatal("ADAPTER", "not an obi_item")
      rw.kind = it.we ? UVM_WRITE : UVM_READ; rw.addr = it.addr;
      rw.data = it.we ? it.wdata : it.rdata; rw.status = it.err ? UVM_NOT_OK : UVM_IS_OK;
    endfunction
  endclass

  // ===========================================================================
  // ADC agent (parallel interface)
  // ===========================================================================
  class adc_item extends uvm_sequence_item;
    `uvm_object_utils(adc_item)
    bit [15:0] raw;
    int        period;          // clocks until the next sample (>= 40)
    function new(string name = "adc_item"); super.new(name); endfunction
  endclass

  class adc_driver extends uvm_driver #(adc_item);
    `uvm_component_utils(adc_driver)
    virtual adc_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db #(virtual adc_if)::get(this, "", "adc_vif", vif)) `uvm_fatal("NOVIF", "adc_vif not set")
    endfunction
    task tick(int n = 1); repeat (n) @(posedge vif.clk); #1ns; endtask
    task run_phase(uvm_phase phase);
      vif.par_data = 0; vif.par_strobe = 0; vif.par_iq = 0; vif.miso = 0;
      forever begin
        seq_item_port.get_next_item(req);
        tick(); vif.par_data = req.raw;
        tick(3); vif.par_strobe = 1;
        tick(8); vif.par_strobe = 0;
        tick(req.period - 12);
        seq_item_port.item_done();
      end
    endtask
  endclass

  typedef uvm_sequencer #(adc_item) adc_sequencer;

  class adc_agent extends uvm_agent;
    `uvm_component_utils(adc_agent)
    adc_driver drv; adc_sequencer sqr;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      drv = adc_driver::type_id::create("drv", this);
      sqr = adc_sequencer::type_id::create("sqr", this);
    endfunction
    function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
  endclass

  // streams the golden samples: mostly 1 MSPS, some faster (40..60 clocks) and slower (100..250) samples
  class adc_stream_seq extends uvm_sequence #(adc_item);
    `uvm_object_utils(adc_stream_seq)
    tops_golden g;
    function new(string name = "adc_stream_seq"); super.new(name); endfunction
    task body();
      for (int n = 0; n < g.ns * 1024; n++) begin
        int r;
        adc_item it = adc_item::type_id::create("it");
        start_item(it);
        it.raw = g.adc[n] & 16'h3FFF;              // 14-bit two's complement on the pins
        r = $urandom % 100;
        it.period = (r < 60) ? 100 : (r < 80) ? 40 + $urandom % 21 : 100 + $urandom % 151;
        finish_item(it);
      end
    endtask
  endclass

  // ===========================================================================
  // register model (docs/regmap.md)
  // ===========================================================================
  class tops_reg extends uvm_reg;
    `uvm_object_utils(tops_reg)
    function new(string name = "tops_reg"); super.new(name, 32, UVM_NO_COVERAGE); endfunction
  endclass

  class tops_sub_block extends uvm_reg_block;
    `uvm_object_utils(tops_sub_block)
    tops_reg regs [string];
    function new(string name = "tops_sub_block"); super.new(name, UVM_NO_COVERAGE); endfunction
    function tops_reg mk(string rname);
      tops_reg r = new(rname);
      r.configure(this, null, "");
      regs[rname] = r;
      return r;
    endfunction
    function void fld(tops_reg r, string fname, int unsigned size, int unsigned lsb, string acc, bit vol, uvm_reg_data_t rst);
      uvm_reg_field f = uvm_reg_field::type_id::create(fname);
      f.configure(r, size, lsb, acc, vol, rst, 1, 0, 0);
    endfunction
    function void place(tops_reg r, uvm_reg_addr_t off, string rights); default_map.add_reg(r, off, rights); endfunction
  endclass

  class adc_reg_block extends tops_sub_block;
    `uvm_object_utils(adc_reg_block)
    function new(string name = "adc_reg_block"); super.new(name); endfunction
    virtual function void build();
      tops_reg r;
      default_map = create_map("map", 0, 4, UVM_LITTLE_ENDIAN, 1);
      r = mk("CTRL");     fld(r, "EN", 1, 0, "RW", 0, 0); fld(r, "MODE", 1, 1, "RW", 0, 0); fld(r, "FMT", 1, 2, "RW", 0, 0);
                          fld(r, "IQ_SEL", 1, 3, "RW", 0, 0); fld(r, "FLUSH", 1, 4, "WO", 0, 0);
                          fld(r, "CONVST_EN", 1, 5, "RW", 0, 0); fld(r, "STROBE_FALL", 1, 6, "RW", 0, 0); place(r, 'h00, "RW");
      r = mk("WIDTH");    fld(r, "WIDTH", 5, 0, "RW", 0, 14);                                                place(r, 'h04, "RW");
      r = mk("RATE_DIV"); fld(r, "RATE_DIV", 16, 0, "RW", 0, 99);                                            place(r, 'h08, "RW");
      r = mk("SPI_CFG");  fld(r, "CPOL", 1, 0, "RW", 0, 0); fld(r, "CPHA", 1, 1, "RW", 0, 0);
                          fld(r, "FRAME_LEN", 5, 2, "RW", 0, 16); fld(r, "SCLK_DIV", 8, 8, "RW", 0, 2);      place(r, 'h0C, "RW");
      r = mk("STATUS");   fld(r, "ACTIVE", 1, 0, "RO", 1, 0); fld(r, "SPI_BUSY", 1, 1, "RO", 1, 0);
                          fld(r, "MISSED", 1, 2, "RO", 1, 0);                                                place(r, 'h10, "RO");
      r = mk("SAMPLE_CNT");  fld(r, "CNT", 32, 0, "RO", 1, 0);                                               place(r, 'h14, "RO");
      r = mk("LAST_SAMPLE"); fld(r, "VALUE", 32, 0, "RO", 1, 0);                                             place(r, 'h18, "RO");
      r = mk("CONVST_W"); fld(r, "WIDTH", 8, 0, "RW", 0, 4);                                                 place(r, 'h1C, "RW");
    endfunction
  endclass

  class dsp_reg_block extends tops_sub_block;
    `uvm_object_utils(dsp_reg_block)
    function new(string name = "dsp_reg_block"); super.new(name); endfunction
    virtual function void build();
      tops_reg r;
      default_map = create_map("map", 0, 4, UVM_LITTLE_ENDIAN, 1);
      r = mk("CTRL");        fld(r, "EN", 1, 0, "RW", 0, 0); fld(r, "CLEAR", 1, 1, "WO", 0, 0);  place(r, 'h00, "RW");
      r = mk("STATUS");      fld(r, "FLAGS", 5, 0, "RO", 1, 0);  place(r, 'h04, "RO");   // [4] FE_OVERRUN (CR-1)
      r = mk("FRAME_COUNT"); fld(r, "CNT", 32, 0, "RO", 1, 0);                                   place(r, 'h08, "RO");
      r = mk("AGC_SHIFT");   fld(r, "SHIFT", 4, 0, "RO", 1, 0);                                  place(r, 'h0C, "RO");
      r = mk("PEAK");        fld(r, "PEAK", 16, 0, "RO", 1, 0);                                  place(r, 'h10, "RO");
      r = mk("FRAME_CYC");   fld(r, "CYC", 32, 0, "RO", 1, 0);                                   place(r, 'h14, "RO");
      r = mk("BAND_SEL");    fld(r, "SEL", 5, 0, "RW", 0, 0);                                    place(r, 'h18, "RW");
      r = mk("BAND_DATA");   fld(r, "DATA", 7, 0, "RO", 1, 0);                                   place(r, 'h1C, "RO");
    endfunction
  endclass

  class ai_reg_block extends tops_sub_block;
    `uvm_object_utils(ai_reg_block)
    function new(string name = "ai_reg_block"); super.new(name); endfunction
    virtual function void build();
      tops_reg r;
      default_map = create_map("map", 0, 4, UVM_LITTLE_ENDIAN, 1);
      r = mk("CTRL");      fld(r, "EN", 1, 0, "RW", 0, 0); fld(r, "CLEAR", 1, 1, "WO", 0, 0);
                           fld(r, "W_LOADED", 1, 2, "RW", 0, 0); fld(r, "IRQ_EN", 1, 3, "RW", 0, 0); place(r, 'h00, "RW");
      r = mk("STATUS");    fld(r, "FLAGS", 5, 0, "RO", 1, 0);                                   place(r, 'h04, "RO");
      r = mk("THRESHOLD"); fld(r, "THR", 32, 0, "RW", 0, 256);                                  place(r, 'h08, "RW");
      r = mk("K_FRAMES");  fld(r, "K", 32, 0, "RO", 0, 4);                                      place(r, 'h0C, "RO");
      r = mk("RESULT");    fld(r, "CLASS", 3, 0, "RO", 1, 0);                                   place(r, 'h10, "RO");
      r = mk("MARGIN");    fld(r, "MARGIN", 32, 0, "RO", 1, 0);                                 place(r, 'h14, "RO");
      for (int c = 0; c < 5; c++) begin
        r = mk($sformatf("SCORE%0d", c)); fld(r, "SCORE", 32, 0, "RO", 1, 0);                   place(r, 'h18 + 4*c, "RO");
      end
      r = mk("DECISION_CNT"); fld(r, "CNT", 32, 0, "RO", 1, 0);                                 place(r, 'h2C, "RO");
    endfunction
  endclass

  class tops_reg_model extends uvm_reg_block;
    `uvm_object_utils(tops_reg_model)
    adc_reg_block adc; dsp_reg_block dsp; ai_reg_block ai;
    uvm_mem wbank;
    function new(string name = "tops_reg_model"); super.new(name, UVM_NO_COVERAGE); endfunction
    virtual function void build();
      default_map = create_map("map", TOPS_BASE, 4, UVM_LITTLE_ENDIAN, 1);
      adc = adc_reg_block::type_id::create("adc"); adc.configure(this, ""); adc.build(); default_map.add_submap(adc.default_map, 'h0000);
      dsp = dsp_reg_block::type_id::create("dsp"); dsp.configure(this, ""); dsp.build(); default_map.add_submap(dsp.default_map, 'h1000);
      ai  = ai_reg_block::type_id::create("ai");   ai.configure(this, "");  ai.build();  default_map.add_submap(ai.default_map,  'h2000);
      wbank = new("wbank", 1024, 32, "RW", UVM_NO_COVERAGE);
      wbank.configure(this, "");
      default_map.add_mem(wbank, 'h3000, "RW");
    endfunction
  endclass

  // ===========================================================================
  // scoreboard + functional coverage of the bus traffic and the decisions
  // ===========================================================================
  class tops_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(tops_scoreboard)
    uvm_analysis_imp #(obi_item, tops_scoreboard) imp;
    tops_golden g;
    int dec_idx = -1, n_dec = 0, n_cmp = 0, n_err = 0, exp_dec = -1;
    bit new_dec = 0;     // STATUS read with RESULT_VALID = 1: the next RESULT read starts a new decision
    bit in_dec  = 0;     // reads of RESULT / MARGIN / SCORE belong to decision dec_idx
    int cls_seen [6];
    int reg_rd_seen [int], reg_wr_seen [int];
    function new(string name, uvm_component parent); super.new(name, parent); imp = new("imp", this); endfunction
    function void cmp(string what, bit [31:0] got, bit [31:0] exp);
      n_cmp++;
      if (got !== exp) begin
        n_err++;
        `uvm_error("SCB", $sformatf("decision %0d %s: got %0d, golden %0d", dec_idx, what, $signed(got), $signed(exp)))
      end
    endfunction
    function void write(obi_item t);
      bit [31:0] off = t.addr - TOPS_BASE;
      if (off < 'h3000) begin if (t.we) reg_wr_seen[off]++; else reg_rd_seen[off]++; end
      if (t.we || g == null) return;
      // Decisions are recognised by the firmware protocol, not by address alone: register sequences
      // (e.g. UVM 1.2 uvm_reg_hw_reset_seq) also read RESULT / MARGIN / SCORE, and those reads must not count.
      if (off == 'h2004) begin
        if (t.rdata[1]) new_dec = 1; else in_dec = 0;
        return;
      end
      if (off == 'h2010) begin
        if (new_dec) begin dec_idx++; n_dec++; new_dec = 0; in_dec = 1; end
        if (in_dec && dec_idx < g.ns) begin cmp("RESULT", t.rdata, g.dec[dec_idx*8 + 1]); if (t.rdata < 6) cls_seen[t.rdata]++; end
      end
      else if (in_dec && dec_idx >= 0 && dec_idx < g.ns) begin
        if (off == 'h2014) cmp("MARGIN", t.rdata, g.dec[dec_idx*8 + 2]);
        else if (off >= 'h2018 && off <= 'h2028) cmp($sformatf("SCORE%0d", (off - 'h2018) / 4), t.rdata, g.dec[dec_idx*8 + 3 + (off - 'h2018) / 4]);
      end
    endfunction
    function void check_phase(uvm_phase phase);
      if (exp_dec >= 0 && n_dec != exp_dec) `uvm_error("SCB", $sformatf("%0d decisions read, expected %0d", n_dec, exp_dec))
    endfunction
    function void report_phase(uvm_phase phase);
      int regs_total = 28, regs_rd = 0;
      for (int a = 0; a < 'h20; a += 4) begin if (reg_rd_seen.exists(a)) regs_rd++; if (reg_rd_seen.exists('h1000 + a)) regs_rd++; end
      for (int a = 0; a < 'h30; a += 4) if (reg_rd_seen.exists('h2000 + a)) regs_rd++;
      `uvm_info("SCB", $sformatf("decisions checked %0d (%0d compares, %0d errors); classes R/F/P/J/N/U = %0d/%0d/%0d/%0d/%0d/%0d; registers read %0d of %0d",
                n_dec, n_cmp, n_err, cls_seen[0], cls_seen[1], cls_seen[2], cls_seen[3], cls_seen[4], cls_seen[5], regs_rd, regs_total), UVM_LOW)
    endfunction
  endclass

  // ===========================================================================
  // environment
  // ===========================================================================
  class tops_env extends uvm_env;
    `uvm_component_utils(tops_env)
    obi_agent obi; adc_agent adc; tops_scoreboard scb;
    tops_reg_model rm; obi_reg_adapter adapter; uvm_reg_predictor #(obi_item) pred;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      obi = obi_agent::type_id::create("obi", this);
      adc = adc_agent::type_id::create("adc", this);
      scb = tops_scoreboard::type_id::create("scb", this);
      pred = uvm_reg_predictor #(obi_item)::type_id::create("pred", this);
      rm = tops_reg_model::type_id::create("rm");
      rm.configure(null, "");
      rm.build();
      rm.lock_model();
      rm.reset();
      adapter = obi_reg_adapter::type_id::create("adapter");
    endfunction
    function void connect_phase(uvm_phase phase);
      rm.default_map.set_sequencer(obi.sqr, adapter);
      rm.default_map.set_auto_predict(0);
      pred.map = rm.default_map; pred.adapter = adapter;
      obi.mon.ap.connect(pred.bus_in);
      obi.mon.ap.connect(scb.imp);
    endfunction
  endclass

  // ===========================================================================
  // tests
  // ===========================================================================
  class tops_base_test extends uvm_test;
    `uvm_component_utils(tops_base_test)
    tops_env env; tops_golden g; virtual adc_if avif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      env = tops_env::type_id::create("env", this);
      if (!uvm_config_db #(tops_golden)::get(this, "", "golden", g)) `uvm_fatal("CFG", "golden data not set")
      if (!uvm_config_db #(virtual adc_if)::get(this, "", "adc_vif", avif)) `uvm_fatal("NOVIF", "adc_vif not set")
    endfunction
    function void connect_phase(uvm_phase phase); env.scb.g = g; endfunction
    task wait_reset(); wait (avif.rst_n === 1'b1); repeat (3) @(posedge avif.clk); endtask
    function void report_phase(uvm_phase phase);
      uvm_report_server rs = uvm_report_server::get_server();
      if (rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL) == 0)
        $display("TEST PASSED  (UVM %s)", get_type_name());
      else $display("TEST FAILED  (UVM %s: %0d UVM_ERROR)", get_type_name(), rs.get_severity_count(UVM_ERROR));
    endfunction
    // RAL helpers
    task wr(uvm_reg r, uvm_reg_data_t v);
      uvm_status_e st; r.write(st, v);
      if (st != UVM_IS_OK) `uvm_error("RAL", {"write failed: ", r.get_full_name()})
    endtask
    // write a unique value to every weight-bank word, then read all back: catches address aliasing,
    // which uvm_mem_single_walk_seq misses (it only re-reads the previous neighbour)
    task mem_unique();
      uvm_status_e st; uvm_reg_data_t v; int bad = 0;
      for (int i = 0; i < 1024; i++) env.rm.wbank.write(st, i, {i[15:0], ~i[15:0]} ^ 32'h5A5A_A5A5);
      for (int i = 0; i < 1024; i++) begin
        env.rm.wbank.read(st, i, v);
        if (v[31:0] !== ({i[15:0], ~i[15:0]} ^ 32'h5A5A_A5A5)) begin
          bad++; if (bad <= 5) `uvm_error("MEM", $sformatf("weight-bank word %0d read %h, wrote %h (address aliasing?)", i, v[31:0], {i[15:0], ~i[15:0]} ^ 32'h5A5A_A5A5))
        end
      end
      `uvm_info("MEM", $sformatf("unique-pattern pass over 1024 words: %0d bad", bad), UVM_LOW)
    endtask
    task rd(uvm_reg r, output uvm_reg_data_t v);
      uvm_status_e st; r.read(st, v);
      if (st != UVM_IS_OK) `uvm_error("RAL", {"read failed: ", r.get_full_name()})
    endtask
  endclass

  // every register: reset value after reset (RAL built-in sequence)
  class tops_reg_reset_test extends tops_base_test;
    `uvm_component_utils(tops_reg_reset_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      uvm_reg_hw_reset_seq seq = uvm_reg_hw_reset_seq::type_id::create("seq");
      phase.raise_objection(this);
      wait_reset();
      seq.model = env.rm; seq.start(null);
      begin uvm_status_e st; env.rm.mirror(st, UVM_CHECK); end   // read every register once, volatile ones included
      phase.drop_objection(this);
    endtask
  endclass

  // every bit of the plain RW registers written 1/0 and read back (registers with side effects or clamping excluded)
  class tops_reg_bitbash_test extends tops_base_test;
    `uvm_component_utils(tops_reg_bitbash_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      uvm_reg targets [$];
      phase.raise_objection(this);
      wait_reset();
      targets.push_back(env.rm.ai.regs["THRESHOLD"]);
      targets.push_back(env.rm.adc.regs["RATE_DIV"]);
      targets.push_back(env.rm.dsp.regs["BAND_SEL"]);
      foreach (targets[i]) begin
        uvm_reg_single_bit_bash_seq s = uvm_reg_single_bit_bash_seq::type_id::create("s");
        s.rg = targets[i]; s.start(null);
        `uvm_info("BITBASH", {"done: ", targets[i].get_full_name()}, UVM_LOW)
      end
      phase.drop_objection(this);
    endtask
  endclass

  // walking pattern over all 1024 weight-bank words
  class tops_mem_walk_test extends tops_base_test;
    `uvm_component_utils(tops_mem_walk_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      uvm_mem_single_walk_seq s = uvm_mem_single_walk_seq::type_id::create("s");
      phase.raise_objection(this);
      wait_reset();
      s.mem = env.rm.wbank; s.start(null);
      mem_unique();
      phase.drop_objection(this);
    endtask
  endclass

  // firmware-style run: load weights, configure, stream, interrupt-driven read-out, CLEAR, next threshold
  class tops_classify_test extends tops_base_test;
    `uvm_component_utils(tops_classify_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task classify();
      uvm_status_e st; uvm_reg_data_t v;
      adc_stream_seq aseq;
      env.scb.exp_dec = g.ns;
      `uvm_info("TEST", $sformatf("classify %0d signals (seed %0d)", g.ns, g.seed), UVM_LOW)
      foreach (g.wimg[i]) begin env.rm.wbank.write(st, i, g.wimg[i]); if (st != UVM_IS_OK) `uvm_error("RAL", "weight write failed") end
      env.rm.wbank.read(st, 5, v);
      if (v !== g.wimg[5]) `uvm_error("TEST", "weight read-back mismatch")
      wr(env.rm.ai.regs["THRESHOLD"], g.dec[0]);
      wr(env.rm.ai.regs["CTRL"], 'hD);                        // EN | W_LOADED | IRQ_EN
      wr(env.rm.dsp.regs["CTRL"], 'h1);
      wr(env.rm.adc.regs["WIDTH"], 14);
      wr(env.rm.adc.regs["CTRL"], 'h11);                      // EN | FLUSH, parallel, two's complement
      aseq = adc_stream_seq::type_id::create("aseq"); aseq.g = g;
      fork aseq.start(env.adc.sqr); join_none
      for (int s = 0; s < g.ns; s++) begin
        @(posedge avif.irq);
        rd(env.rm.ai.regs["STATUS"], v);
        if (v[1] !== 1'b1) `uvm_error("TEST", "IRQ without STATUS.RESULT_VALID")
        rd(env.rm.ai.regs["RESULT"], v);                       // checked by the scoreboard
        rd(env.rm.ai.regs["MARGIN"], v);
        for (int c = 0; c < 5; c++) rd(env.rm.ai.regs[$sformatf("SCORE%0d", c)], v);
        if (s + 1 < g.ns) wr(env.rm.ai.regs["THRESHOLD"], g.dec[(s+1)*8]);
        wr(env.rm.ai.regs["CTRL"], 'hF);                       // CLEAR (keeps EN | W_LOADED | IRQ_EN)
        @(negedge avif.clk);
        if (avif.irq !== 1'b0) `uvm_error("TEST", "irq still high after CLEAR")
      end
      wait fork;
      repeat (6000) @(posedge avif.clk);
      rd(env.rm.dsp.regs["FRAME_COUNT"], v);  if (v != g.ns*4) `uvm_error("TEST", $sformatf("FRAME_COUNT %0d, expected %0d", v, g.ns*4))
      rd(env.rm.dsp.regs["STATUS"], v);       if (v[3])  `uvm_error("TEST", "DSP OVERRUN")
                                              if (v[4])  `uvm_error("TEST", "feature-extractor overrun (DSP STATUS.FE_OVERRUN)")
      rd(env.rm.ai.regs["STATUS"], v);        if (v[4])  `uvm_error("TEST", "AI OVERRUN")
      rd(env.rm.ai.regs["DECISION_CNT"], v);  if (v != g.ns) `uvm_error("TEST", $sformatf("DECISION_CNT %0d, expected %0d", v, g.ns))
      rd(env.rm.adc.regs["SAMPLE_CNT"], v);   if (v != g.ns*1024) `uvm_error("TEST", $sformatf("SAMPLE_CNT %0d, expected %0d", v, g.ns*1024))
      env.rm.ai.regs["K_FRAMES"].mirror(st, UVM_CHECK);        // constant register still matches the model
      env.rm.ai.regs["CTRL"].mirror(st, UVM_CHECK);
    endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      wait_reset();
      classify();
      phase.drop_objection(this);
    endtask
  endclass

  // all of the above in one simulation: reset values, bit bash, memory walk, then classification
  class tops_all_test extends tops_classify_test;
    `uvm_component_utils(tops_all_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      uvm_reg_hw_reset_seq rs; uvm_mem_single_walk_seq ms; uvm_reg targets [$];
      phase.raise_objection(this);
      wait_reset();
      rs = uvm_reg_hw_reset_seq::type_id::create("rs"); rs.model = env.rm; rs.start(null);
      begin uvm_status_e st; env.rm.mirror(st, UVM_CHECK); end   // read every register once, volatile ones included
      targets.push_back(env.rm.ai.regs["THRESHOLD"]); targets.push_back(env.rm.adc.regs["RATE_DIV"]); targets.push_back(env.rm.dsp.regs["BAND_SEL"]);
      foreach (targets[i]) begin
        uvm_reg_single_bit_bash_seq bs = uvm_reg_single_bit_bash_seq::type_id::create("bs");
        bs.rg = targets[i]; bs.start(null);
      end
      wr(env.rm.ai.regs["THRESHOLD"], 256); wr(env.rm.adc.regs["RATE_DIV"], 99); wr(env.rm.dsp.regs["BAND_SEL"], 0);
      ms = uvm_mem_single_walk_seq::type_id::create("ms"); ms.mem = env.rm.wbank; ms.start(null);
      mem_unique();
      `uvm_info("TEST", "register reset / bit-bash / memory walk done, starting classification", UVM_LOW)
      classify();
      phase.drop_objection(this);
    endtask
  endclass
endpackage
