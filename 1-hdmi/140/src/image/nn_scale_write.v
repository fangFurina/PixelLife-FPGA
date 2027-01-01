`timescale 1ns/1ps
/*********************************************************************
 * nn_scale_write - write-side scaling INTO THE FIXED 800x600 canvas,
 * RUNTIME source size (E3: 640x480 + 800x600 classes), with P3 switchable
 * NEAREST-NEIGHBOUR (default) / BILINEAR quality (bl_en, sampled at fstart).
 *
 * src_w/src_h come from the just-parsed BMP info header (bmp_read latches
 * img_width/img_height in the same cycle write_req rises, so both inputs
 * are stable when fstart fires one cycle later); they are sampled into
 * internal registers at fstart.  Supported envelope: 1:1 or upscale with
 * either axis <=2x -- 800x600 degenerates to identity, 640x480 is the 5/4
 * upscale.  bmp_read's size-class filter keeps everything else out.
 *
 * Mapping (both axes, floor), one Bresenham accumulator per axis:
 *      src = floor(tgt_index * src / tgt)
 * NN mode keeps the per-axis accumulators of the pre-P3 versions; for
 * 640x480 the emitted NN sequences are BIT-IDENTICAL to the hard-coded
 * 5/4 ancestor (tb_nn_scale regression guards this).
 *
 * P3 BILINEAR (bl_en high at fstart): classic 2-D bilinear, horizontal
 * first then vertical, per target pixel
 *      p = top + round(((bot-top)*b6 + 32)/64),  bot = row k+1 (clamped)
 *      h = p0  + round(((p1 -p0 )*a6 + 32)/64),  p1  = col sc+1 (clamped)
 * Weights come from the Bresenham PHASE HIGH BITS (no division):
 *      a6 = (acc_h *82)>>10  (phase acc_h/800),  b6 = (acc_vb*109)>>10
 * (acc_vb is a per-target-row vertical phase accumulator: += src_h per
 * emitted row, wrap at TGT_H advances the source-row window; a6/b6 stay
 * inside [0,63], so both blend coefficients sum to exactly 64 and every
 * result is bounded by min/max of its inputs -- no additive ringing and
 * no saturation clamp needed by construction).  The vertical phase makes
 * 1:1 (800x600) degenerate to pure pass-through (all phases 0).
 *
 * Storage: THREE source-line banks (P3 added the third) so the loader can
 * stream row k+2 while the bilinear emitter still reads rows k and k+1;
 * the loader is a non-pausable firehose, two banks cannot express the
 * lag-by-one emission.  Each bank is TWO 1024x24 simple-dual-port RAM
 * copies (write-identical, independent read addresses = sc / sc+1) mapped
 * to ERAM32K; the pre-P3 two banks were asynchronous LUT-RAM -- the move
 * to sync-read ERAM costs +1 pipeline stage on the read side (write FIFO
 * only cares about ORDER and COUNT, not latency) and removes the big
 * LUT-RAM footprint (slices are the tightest device resource).
 *
 * Write stream: out_en / out_data feed an SDRAM write FIFO, so absolute
 * pipeline latency is irrelevant -- only ORDER and COUNT matter; out_en
 * and out_data stay in lockstep through their aligned valid chains.
 * Exactly tgt_w*tgt_h (out_en, out_data) pairs are emitted per frame in
 * raster order, regardless of the source class or mode (A1: target size
 * is a runtime input; 62-a1 keeps the full canvas 800x600 tied in top,
 * the 400x300 thumbnail cell arrives with A3).
 *
 * 62-A1 DOWNSCALE (2026-09-20, card 62 A1): the per-output Bresenham steps
 * are now MULTI-WRAP (up to 4 unrolled wraps per step), so src_w/src_h may
 * exceed tgt_w/tgt_h (envelope: src <= 1023, tgt >= 300 on either axis).
 * When src <= tgt each step wraps at most once and the arithmetic reduces
 * to the previous single-step formulas bit-exactly (tb_nn_scale guards the
 * legacy sequences).  The vertical window k may jump several source rows
 * per target row; banks rotate by (jump mod 3) and the prefetch pause
 * generalizes to "rows_done < k_new+2".  Weights stay phase high bits with
 * constants per target class: a6=(acc*82)>>10 / b6=(acc*109)>>10 for the
 * 800x600 canvas, a6=(acc*164)>>10 / b6=(acc*218)>>10 for the 400x300 cell
 * (164=round(64*1024/400), 218=round(64*1024/300)); tgt4 sampled at fstart.
 * Quality note: downscale bilinear is phase-SAMPLED interpolation (no
 * pre-filter) -- box-average is the optional A3+ upgrade, deliberately
 * not in A1.
 *********************************************************************/
module nn_scale_write #(
  parameter W_SRC = 10,          // line-buffer depth = 2^W_SRC >= max src_w
  parameter H_SRC = 10,          //                     >= max src_h
  parameter TGT_W = 800,         // NN path + full-canvas default (BL uses runtime tgt)
  parameter TGT_H = 600,
  // 89-A3 L1: 1 = production BL-only build.  `bl` is sampled from bl_en at
  // fstart with an async-reset value of 0, so a tied-high bl_en alone lets
  // the reset-to-first-fstart window keep the whole NN emitter alive in the
  // netlist (constant propagation cannot cross the frame_active/bl register
  // correlation).  mode_bl folds the mode muxes/FSM gates to the BL side at
  // compile time; default 0 keeps NN testable bit-identically.
  parameter BL_ONLY = 0,
  // 90-A1 c2: unrolled conditional-subtract stages per multi-wrap step.
  // wraps = floor((acc + src)/tgt) with acc <= tgt-1, src <= 1023 (header
  // filter w,h in [1,1023]; W_SRC port width enforces the same).  For the
  // production targets tgt=800/600 this is <= floor(((tgt-1)+1023)/tgt) = 2
  // for EVERY admissible source, so production passes 2; the default 4 keeps
  // the 62-A1 cell envelope (tgt >= 300) fully general.
  parameter WRAP_MAX = 4
)(
  input  wire             clk,
  input  wire             rst,
  input  wire             fstart,     // frame-start pulse (rising edge)
  input  wire             bl_en,      // P3: 1 = bilinear, 0 = nearest (sampled at fstart)
  input  wire [W_SRC-1:0] src_w,      // runtime source width  (640 / 800 / <=1023)
  input  wire [H_SRC-1:0] src_h,      // runtime source height (480 / 600 / <=1023)
  input  wire [10:0]      tgt_w,      // 62-A1: runtime target width  (800 full / 400 cell)
  input  wire [10:0]      tgt_h,      // 62-A1: runtime target height (600 full / 300 cell)
  input  wire             src_en,     // source pixel valid (bmp_read)
  input  wire [23:0]      src_px,     // source pixel RGB
  output reg              out_en,     // target pixel valid -> write FIFO
  output reg  [31:0]      out_data    // target pixel {rgb,8'h00}
);
  localparam [10:0] TGTW_LAST = TGT_W-1;

  // ---- target size sampled at fstart (62-A1; minus-1 form + weight-class) --
  reg [10:0] tgt_w_q, tgt_h_q;      // full values (wrap subtrahends)
  reg [10:0] tgt_w_m1, tgt_h_m1;    // end-of-row / end-of-frame compares
  reg        tgt4;                  // 1 = 400x300 cell weight constants

  // ---- source size sampled at fstart (minus-1 form for compares) ----
  reg [W_SRC-1:0] src_w_m1;
  reg [H_SRC-1:0] src_h_m1;
  // ---- Bresenham phase accumulators (NN path, untouched discipline) ----
  reg [10:0] acc_h;               // 0..TGT_W-1 steady state (row restarts at 0)
  reg [10:0] acc_v;               // 0..TGT_H-1, carried across rows

  // ---- loader control (shared fill_col/src_row; bank bookkeeping per mode) --
  reg          wr_bank;           // NN: bank currently receiving source pixels
  reg [W_SRC-1:0] fill_col;
  reg [H_SRC-1:0] src_row;
  reg          frame_active;
  reg [1:0]    bank_ready;        // NN: per-bank "full source row waiting"
  reg [H_SRC-1:0] ready_row0, ready_row1;
  // BL loader: banks cycle 0->1->2->0 per source row; done-count drives
  // the emitter's window readiness.
  reg [1:0]    bl_wr_bk;
  reg [10:0]   bl_rows_done;

  // ---- NN emitter control (pre-P3 logic, bit-exact sequences) ----
  reg          rd_bank;
  reg [H_SRC-1:0] emit_src_row;
  reg          emitting;
  reg          tail;               // last pixel generated; stop next cycle
  reg [1:0]    rep_left;           // target rows left for current source row
  reg [10:0]   tx;
  reg [W_SRC-1:0] sc;              // source col for current tx
  reg          fetch;              // 1 while a target pixel is being generated
  reg          out_en_q;           // stage
  reg [23:0]   out_data_q;         // stage
  // (the sync line-RAM's internal output register replaces the old pix_cap
  //  stage one-for-one, so the original 2-register en chain is still exact)

  // ---- vertical repeat for the row about to be emitted (NN, unchanged):
  // repeat once more iff the NEXT target row still maps to this source row.
  wire rep2 = (acc_v + src_h_m1 < TGT_H - 1);

  // ================= P3 bilinear emitter state =================
  reg          bl;                 // mode sampled at fstart
  // 89-A3 L1: every mode-dependent read goes through mode_bl so a BL_ONLY
  // build folds them to constants (the `bl` register itself becomes
  // write-only and is pruned); non-BL_ONLY builds see mode_bl == bl exactly.
  wire         mode_bl = BL_ONLY ? 1'b1 : bl;
  reg          bl_active;          // BL frame running
  reg          bl_emitting, bl_tail, bl_fetch;
  reg [10:0]   bl_tx, bl_ty;
  reg [10:0]   bl_acc_h;           // horizontal Bresenham (BL discipline)
  reg [10:0]   bl_acc_vb;          // vertical phase, PER TARGET ROW
  reg [H_SRC-1:0] bl_k;            // window top source row
  reg [1:0]    top_bk, bot_bk;     // bank rotators (window k: k%3, (k+1)%3)
  reg [5:0]    b6_q;               // latched vertical weight for current row
  reg [5:0]    b6_p;               // b6 pipelined with px (row-boundary safety)
  reg [5:0]    b6_next;            // next row's weight, applied 2 edges after tail
  reg [1:0]    bl_load;            // delayed-apply counter for b6_next
  // read pipeline (sync RAM): px regs + weights + valid chain
  reg [23:0]   px00, px01, px10, px11;
  reg [5:0]    a6_q, a6_d;   // a6_d aligns the weight with the +1-stage RAM read
  reg [8:0]    h_tr, h_tg, h_tb, h_br, h_bg, h_bb;   // horizontal results
  reg [23:0]   bl_out_px;
  reg          v1, v2, v3;

  // vertical repeat for BL window advance happens at row end (see below)

  // ---- storage: 3 row banks with independent even and odd reads ----
  wire        ld_en  = frame_active && src_en;
  wire [1:0]  ld_bk  = mode_bl ? bl_wr_bk : {1'b0, wr_bank};
  wire        we0    = ld_en && (ld_bk == 2'd0);
  wire        we1    = ld_en && (ld_bk == 2'd1);
  wire        we2    = ld_en && (ld_bk == 2'd2);
  // NN reads one column. BL reads two adjacent columns, or repeats the
  // last column when clamped. In either case both banks share the row address.
  reg [W_SRC-1:0] sc_bl;
  wire [W_SRC-1:0] left_col = mode_bl ? sc_bl : sc;
  wire next_col = mode_bl && sc_bl != src_w_m1;
  wire left_odd = left_col[0];
  wire [8:0] odd_addr = left_col >> 1;
  wire [8:0] even_addr = odd_addr + (left_odd && next_col);
  reg left_odd_q, right_odd_q;
  always @(posedge clk) begin
    left_odd_q <= left_odd;
    right_odd_q <= left_odd ^ next_col;
  end

  wire [23:0] q0e, q1e, q2e, q0o, q1o, q2o;
  scale_line_ram u_b0(.clk(clk),.we(we0),.waddr(fill_col),.wdata(src_px),
                      .even_addr(even_addr),.odd_addr(odd_addr),.even_q(q0e),.odd_q(q0o));
  scale_line_ram u_b1(.clk(clk),.we(we1),.waddr(fill_col),.wdata(src_px),
                      .even_addr(even_addr),.odd_addr(odd_addr),.even_q(q1e),.odd_q(q1o));
  scale_line_ram u_b2(.clk(clk),.we(we2),.waddr(fill_col),.wdata(src_px),
                      .even_addr(even_addr),.odd_addr(odd_addr),.even_q(q2e),.odd_q(q2o));

  // Select two rows first, then restore left/right column order. This
  // shares the bank selection between the two interpolation taps.
  wire top0 = top_bk == 2'd0;
  wire top1 = top_bk == 2'd1;
  wire top2 = top_bk[1];
  wire bot0 = bot_bk == 2'd0;
  wire bot1 = bot_bk == 2'd1;
  wire bot2 = bot_bk[1];
  wire [23:0] top_even = ({24{top0}} & q0e) | ({24{top1}} & q1e) | ({24{top2}} & q2e);
  wire [23:0] top_odd  = ({24{top0}} & q0o) | ({24{top1}} & q1o) | ({24{top2}} & q2o);
  wire [23:0] bot_even = ({24{bot0}} & q0e) | ({24{bot1}} & q1e) | ({24{bot2}} & q2e);
  wire [23:0] bot_odd  = ({24{bot0}} & q0o) | ({24{bot1}} & q1o) | ({24{bot2}} & q2o);
  wire [23:0] qA_t = left_odd_q  ? top_odd : top_even;
  wire [23:0] qB_t = right_odd_q ? top_odd : top_even;
  wire [23:0] qA_b = left_odd_q  ? bot_odd : bot_even;
  wire [23:0] qB_b = right_odd_q ? bot_odd : bot_even;
  wire [23:0] qA_nn = left_odd_q ? (rd_bank ? q1o : q0o) :
                                  (rd_bank ? q1e : q0e);

  // ---- P3/62-A1 weights: phase high bits via constant multiply (LUT-folded) ----
  // a6 = (acc_h *82)>>10  (82  = round(64*1024/800), acc<=799 -> a6<=63)
  // b6 = (acc_vb*109)>>10 (109 = round(64*1024/600), acc<=599 -> b6<=63)
  // 62-A1 cell class (tgt4=1): a6=(acc*164)>>10 (164=round(64*1024/400),
  // acc<=399 -> 63), b6=(acc*218)>>10 (218=round(64*1024/300), acc<=299 -> 63).
  // Constant `*` folds to carry-logic exactly like these shift-adds; kept in
  // `*` form with the blend8 revert (board-green forensics 2026-09-07: the
  // r1 build with `*` multipliers was board-approved, the hand-rolled
  // SIGNED shift-add rewrite shipped green -- see nn_scale_write history).
  function [5:0] hw6; input [10:0] acc; input t4;
    reg [17:0] m;
    begin
      m = acc * 7'd82; // factor common multiply before selecting phase scale
      hw6 = t4 ? m[14:9] : m[15:10];
    end
  endfunction
  function [5:0] vw6; input [10:0] acc; input t4;
    reg [17:0] m;
    begin
      m = acc * 7'd109; // factor common multiply before selecting phase scale
      vw6 = t4 ? m[14:9] : m[15:10];
    end
  endfunction
  // 2-tap blend with 6-bit weight: p0 + round((p1-p0)*w/64).  Coefficients
  // sum to 64 -> result always inside [min(p0,p1), max(p0,p1)] (the +32
  // rounding can overshoot pure interpolation by <1 LSB, still inside the
  // input range), so no saturation clamp is required.  The 10x7 signed
  // multiply deliberately uses `*` (-> DSP): the equivalent AND-gated
  // signed shift-add tree was the prime suspect of the 2026-09-07
  // board-green incident (RTL-oracle-clean, silicon-wrong), while TD's
  // `*`->DSP path is the most board-proven arithmetic fabric in this
  // project (bright_contrast / osd_info / av_blend r1).  DSP budget
  // deviation (u_scale 0->~5) consciously accepted for correctness.
  function [7:0] blend8; input [7:0] p0; input [7:0] p1; input [5:0] w;
    reg signed [16:0] pr;
    reg signed [9:0]  r;
    begin
      pr = ($signed({2'b00, p1}) - $signed({2'b00, p0})) * $signed({1'b0, w}) + 17'sd32;
      r  = pr >>> 6;
      blend8 = p0 + r[7:0];
    end
  endfunction

  // ---- 62-A1 multi-wrap step helpers (unrolled x4; envelope-complete:
  //      pre-wrap sum < tgt + 1023, and (tgt-1+1023) < 5*300 <= 5*tgt,
  //      so at most 4 wraps per step for tgt >= 300, src <= 1023).
  //      When src <= tgt each step wraps <= 1 and hsumF/vsumF equal the
  //      legacy single-step values bit-exactly. ----
  // horizontal: source-column advance for the NEXT output pixel
  wire [10:0] hsum0 = bl_acc_h + {1'b0, src_w_m1} + 1'b1;
  wire [10:0] hsum1 = (hsum0 >= tgt_w_q) ? hsum0 - tgt_w_q : hsum0;
  wire [10:0] hsum2 = (hsum1 >= tgt_w_q) ? hsum1 - tgt_w_q : hsum1;
  // 90-A1 c2: stages 3/4 fold away when WRAP_MAX==2 (constant mux arms);
  // with wraps <= 2 the post-stage-2 value already satisfies < tgt, so the
  // folded chain is bit-exact for the whole proven production envelope.
  wire [10:0] hsum3 = (WRAP_MAX == 4) ? ((hsum2 >= tgt_w_q) ? hsum2 - tgt_w_q : hsum2) : hsum2;
  wire [10:0] hsumF = (WRAP_MAX == 4) ? ((hsum3 >= tgt_w_q) ? hsum3 - tgt_w_q : hsum3) : hsum2;
  wire [2:0]  hwrap = {2'b00,(hsum0 >= tgt_w_q)} + {2'b00,(hsum1 >= tgt_w_q)}
                    + ((WRAP_MAX == 4) ? {2'b00,(hsum2 >= tgt_w_q)} + {2'b00,(hsum3 >= tgt_w_q)}
                                       : 3'd0);
  // vertical: window-row advance for the NEXT target row
  wire [10:0] vsum0 = bl_acc_vb + {1'b0, src_h_m1} + 1'b1;
  wire [10:0] vsum1 = (vsum0 >= tgt_h_q) ? vsum0 - tgt_h_q : vsum0;
  wire [10:0] vsum2 = (vsum1 >= tgt_h_q) ? vsum1 - tgt_h_q : vsum1;
  wire [10:0] vsum3 = (WRAP_MAX == 4) ? ((vsum2 >= tgt_h_q) ? vsum2 - tgt_h_q : vsum2) : vsum2;
  wire [10:0] vsumF = (WRAP_MAX == 4) ? ((vsum3 >= tgt_h_q) ? vsum3 - tgt_h_q : vsum3) : vsum2;
  wire [2:0]  vwrap = {2'b00,(vsum0 >= tgt_h_q)} + {2'b00,(vsum1 >= tgt_h_q)}
                    + ((WRAP_MAX == 4) ? {2'b00,(vsum2 >= tgt_h_q)} + {2'b00,(vsum3 >= tgt_h_q)}
                                       : 3'd0);
  // window top for the next target row; mapping math bounds it <= src_h_m1
  // (floor(t*sh/th) < sh for t < th), so the 10-bit store cannot truncate.
  wire [10:0] bl_k_next = {1'b0, bl_k} + vwrap;
  // bank rotate by (jump mod 3): d = 0..4
  function [1:0] rot3; input [1:0] bk; input [2:0] d;
    begin
      case (d)
        3'd0, 3'd3: rot3 = bk;
        3'd1, 3'd4: rot3 = (bk == 2'd2) ? 2'd0 : (bk + 2'd1);
        default:    rot3 = (bk == 2'd0) ? 2'd2 : (bk - 2'd1); // d == 2
      endcase
    end
  endfunction

  // BL window readiness: window k needs source rows k and k+1 loaded; the
  // final clamp window (k == src_h_m1) needs only row src_h_m1.
  wire [10:0] bl_need = (bl_k == src_h_m1) ? {1'b0, src_h_m1} + 1'b1
                                           : {1'b0, bl_k} + 2'd2;
  wire bl_ready = (bl_rows_done >= bl_need);

  // ---- output final stage (mode-muxed; both branches keep en/data lockstep)
  wire        nn_oe = out_en_q;
  wire [31:0] nn_od = {out_data_q, 8'h00};
  wire        bl_oe = v3;
  wire [31:0] bl_od = {bl_out_px, 8'h00};

  always @(posedge clk or posedge rst) begin
    if (rst) begin
      wr_bank<=0; fill_col<=0; src_row<=0; frame_active<=0;
      bank_ready<=2'b00; ready_row0<=0; ready_row1<=0;
      rd_bank<=0; emit_src_row<=0; emitting<=0; tail<=0;
      rep_left<=0; tx<=0; sc<=0;
      acc_h<=0; acc_v<=0; src_w_m1<=0; src_h_m1<=0;
      tgt_w_q<=11'd800; tgt_h_q<=11'd600;
      tgt_w_m1<=TGTW_LAST; tgt_h_m1<=11'd599; tgt4<=1'b0;
      fetch<=0; out_en_q<=0; out_data_q<=0;
      out_en<=0; out_data<=0;
      bl<=0; bl_wr_bk<=0; bl_rows_done<=0;
      bl_active<=0; bl_emitting<=0; bl_tail<=0; bl_fetch<=0;
      bl_tx<=0; bl_ty<=0; bl_acc_h<=0; bl_acc_vb<=0;
      bl_k<=0; top_bk<=0; bot_bk<=0; b6_q<=0; b6_next<=0;
      sc_bl<=0; px00<=0; px01<=0; px10<=0; px11<=0; a6_q<=0; a6_d<=0; b6_p<=0;
      h_tr<=0; h_tg<=0; h_tb<=0; h_br<=0; h_bg<=0; h_bb<=0; bl_out_px<=0;
      v1<=0; v2<=0; v3<=0;
    end else begin
      // ---- final output stage (mode-muxed) ----
      out_en   <= mode_bl ? bl_oe : nn_oe;
      out_data <= mode_bl ? bl_od : nn_od;

      // ================= NN read pipeline ==============================
      // q is the RAM's own output register (mem[sc] one cycle after sc set),
      // i.e. the exact sync-RAM equivalent of the old combinational
      // rowdat->pix_cap pair; data chain q->out_data_q->out_data aligns with
      // fetch->out_en_q->out_en exactly as in the pre-P3 version.
      out_data_q<= qA_nn;
      fetch     <= 1'b0;            // default; emit block overrides below
      out_en_q  <= fetch;

      // ================= BL read/blend pipeline ========================
      px00 <= qA_t; px01 <= qB_t;   // top row taps (A=sc, B=sc+1)
      px10 <= qA_b; px11 <= qB_b;   // bot row taps (same address stream)
      b6_p <= b6_q;                 // row weight travels with the pixel taps
      a6_d <= hw6(bl_acc_h, tgt4);  // acc during the RAM-address cycle is one
      a6_q <= a6_d;               // pixel ahead of the data emerging here
      h_tr <= blend8(px00[23:16], px01[23:16], a6_q);
      h_tg <= blend8(px00[15:8],  px01[15:8],  a6_q);
      h_tb <= blend8(px00[7:0],   px01[7:0],   a6_q);
      h_br <= blend8(px10[23:16], px11[23:16], a6_q);
      h_bg <= blend8(px10[15:8],  px11[15:8],  a6_q);
      h_bb <= blend8(px10[7:0],   px11[7:0],   a6_q);
      bl_out_px[23:16] <= blend8(h_tr, h_br, b6_p);
      bl_out_px[15:8]  <= blend8(h_tg, h_bg, b6_p);
      bl_out_px[7:0]   <= blend8(h_tb, h_bb, b6_p);
      // delayed weight apply: the in-flight tail pixels must leave the
      // v-blend stage on the OLD row weight, so b6_q flips 2 edges after tail
      if (bl_load != 2'd0) begin
        bl_load <= bl_load - 1'b1;
        if (bl_load == 2'd1) b6_q <= b6_next;
      end
      v1 <= bl_fetch; v2 <= v1; v3 <= v2;

      // ---- frame reset (src size + mode sampled here: stable since header_ok)
      if (fstart) begin
        frame_active<=1; wr_bank<=0; fill_col<=0; src_row<=0;
        bank_ready<=2'b00; ready_row0<=0; ready_row1<=0;
        rd_bank<=0; emit_src_row<=0; emitting<=0; tail<=0;
        rep_left<=0; tx<=0; sc<=0; fetch<=0;
        acc_h<=0; acc_v<=0;
        src_w_m1<=src_w-1'b1; src_h_m1<=src_h-1'b1;
        tgt_w_q<=tgt_w; tgt_h_q<=tgt_h;
        tgt_w_m1<=tgt_w-1'b1; tgt_h_m1<=tgt_h-1'b1;
        tgt4<=(tgt_w==11'd400);               // 62-A1: cell weight class
        out_en_q<=0; out_data_q<=0; out_en<=0;
        bl<=bl_en;
        bl_wr_bk<=0; bl_rows_done<=0;
        bl_active<=bl_en; bl_emitting<=0; bl_tail<=0; bl_fetch<=0;
        bl_tx<=0; bl_ty<=0; bl_acc_h<=0; bl_acc_vb<=0; bl_load<=0;
        bl_k<=0; top_bk<=2'd0; bot_bk<=2'd1; b6_q<=0;
        sc_bl<=0; v1<=0; v2<=0; v3<=0;
      end

      // ---- LOAD: accept a source pixel into the next bank (always) ----
      if (frame_active && src_en) begin
        if (fill_col == src_w_m1) begin
          fill_col<=0;
          if (src_row != src_h_m1) src_row<=src_row+1'b1;
          if (mode_bl) begin
            bl_rows_done <= bl_rows_done + 1'b1;
            bl_wr_bk <= (bl_wr_bk==2'd2) ? 2'd0 : bl_wr_bk + 1'b1;
          end else begin
            if (wr_bank) begin bank_ready[1]<=1'b1; ready_row1<=src_row; end
            else         begin bank_ready[0]<=1'b1; ready_row0<=src_row; end
            wr_bank<=~wr_bank;
          end
        end else begin
          fill_col<=fill_col+1'b1;
        end
      end

      // ---- EMIT (NN, pre-P3 logic; read shifted +1 cycle by sync RAM) ----
      if (!mode_bl && emitting) begin
        if (!tail) begin
          fetch<=1'b1;
          if (tx==TGTW_LAST) begin
            // a target row just completed: advance the vertical phase once
            if (acc_v + src_h_m1 >= TGT_H - 1) acc_v <= acc_v + src_h_m1 + 1'b1 - TGT_H;
            else                               acc_v <= acc_v + src_h_m1 + 1'b1;
            if (rep_left==2'd1) begin
              tail<=1'b1;                       // emit this last px, then stop
              if (emit_src_row==src_h_m1) frame_active<=0;
            end else begin
              rep_left<=rep_left-1'b1;
              tx<=0; sc<=0; acc_h<=0;           // next target row, same source
            end
          end else begin
            tx<=tx+1'b1;
            // Bresenham: source advances iff phase + src_w overflows TGT_W
            if (acc_h + src_w_m1 >= TGT_W - 1) begin
              acc_h <= acc_h + src_w_m1 + 1'b1 - TGT_W;
              sc    <= sc + 1'b1;
            end else begin
              acc_h <= acc_h + src_w_m1 + 1'b1;
            end
          end
        end else begin
          // done a source row's target rows
          emitting<=0; tail<=0; fetch<=0;
        end
      end

      // ---- START emitting a freshly-filled bank (NN, when idle) ----
      if (!mode_bl && frame_active && !emitting) begin
        if (bank_ready[0]) begin
          bank_ready[0]<=1'b0;
          rd_bank<=1'b0;
          emit_src_row<=ready_row0;
          emitting<=1; tail<=0; tx<=0; sc<=0; acc_h<=0; fetch<=0;
          rep_left<=rep2?2'd2:2'd1;
        end else if (bank_ready[1]) begin
          bank_ready[1]<=1'b0;
          rd_bank<=1'b1;
          emit_src_row<=ready_row1;
          emitting<=1; tail<=0; tx<=0; sc<=0; acc_h<=0; fetch<=0;
          rep_left<=rep2?2'd2:2'd1;
        end
      end

      // ---- EMIT (BL, P3) ----
      if (mode_bl && bl_emitting) begin
        if (!bl_tail) begin
          bl_fetch<=1'b1;
          if (bl_tx==tgt_w_m1) begin
            bl_tail<=1'b1;
          end else begin
            bl_tx<=bl_tx+1'b1;
            // 62-A1: multi-wrap advance (== legacy single step when src<=tgt)
            bl_acc_h <= hsumF;
            sc_bl    <= sc_bl + hwrap;
          end
        end else begin
          // target row fetched completely: vertical phase / window advance
          bl_tail<=0; bl_fetch<=0;
          if (bl_ty == tgt_h_m1) begin
            bl_emitting<=0; bl_active<=0;      // frame complete
          end else begin
            bl_ty <= bl_ty + 1'b1;
            bl_tx<=0; sc_bl<=0; bl_acc_h<=0;   // restart raster for next row
            // 62-A1: window may jump several source rows (vwrap up to 4);
            // when vwrap<=1 this reduces to the legacy advance bit-exactly.
            bl_acc_vb <= vsumF;
            bl_k      <= bl_k_next[H_SRC-1:0];
            top_bk    <= rot3(top_bk, vwrap);
            bot_bk    <= rot3(bot_bk, vwrap);
            b6_next   <= (bl_k_next == {1'b0, src_h_m1}) ? 6'd0
                          : vw6(vsumF, tgt4);
            bl_load   <= 2'd2;
            if ((bl_k_next != {1'b0, src_h_m1}) &&
                (bl_rows_done < bl_k_next + 2'd2))
              bl_emitting <= 1'b0;             // wait for rows k'..k'+1 to land
          end
        end
      end

      // ---- START / RESUME emitting (BL) ----
      if (mode_bl && bl_active && !bl_emitting && bl_ready) begin
        bl_emitting<=1; bl_tail<=0; bl_tx<=0; sc_bl<=0; bl_acc_h<=0; bl_fetch<=0;
        b6_q <= (bl_k == src_h_m1) ? 6'd0 : vw6(bl_acc_vb, tgt4);
      end
    end
  end
endmodule

// Split the row by parity so each adjacent pixel can be read in one
// cycle. The 512-word depth lets TD use two BRAM9K blocks per half.
module scale_line_ram(
  input  wire        clk,
  input  wire        we,
  input  wire [9:0]  waddr,
  input  wire [23:0] wdata,
  input  wire [8:0]  even_addr,
  input  wire [8:0]  odd_addr,
  output reg  [23:0] even_q,
  output reg  [23:0] odd_q
);
  (* ram_style = "bram" *) reg [23:0] even_mem [0:511];
  (* ram_style = "bram" *) reg [23:0] odd_mem [0:511];

  always @(posedge clk) begin
    if (we && !waddr[0]) even_mem[waddr[9:1]] <= wdata;
    if (we &&  waddr[0]) odd_mem[waddr[9:1]] <= wdata;
  end

  always @(posedge clk) begin
    even_q <= even_mem[even_addr];
    odd_q <= odd_mem[odd_addr];
  end
endmodule
