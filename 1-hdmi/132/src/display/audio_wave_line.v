/*********************************************************************
 * audio_wave_line.v -- 40 S1: full-width waveform ribbon across the
 * middle of the screen (chain-tail overlay, video_clk 40 MHz domain).
 *
 * Insertion point: audio_spectrum -> [here] -> boot_intro -> encoder.
 * It is drawn AFTER the bars, so the ribbon overlaps the spectrum --
 * that interlock is what the user asked for (reference 002).  All seven
 * signals get the SAME 3-cycle latency (one more than the spectrum layer
 * because the buffer needs one extra pipeline step to expose both
 * endpoints of a segment -- see the timing note below).
 *
 * Frozen look (S1 preview variant E, plan card sections 1/3):
 *   low pass   y += (x - y) >> 6, with 42-S2 dead-zone fix: |x-y| < 64 -> y = x
 *              (zero exactly reachable; large-signal path bit-identical)
 *              [头部原写 >>4 是 39/40 时代旧式, 实际代码自 40 起即为 >>>6]
 *   decimate   one buffer entry every 2nd sample -> 800 pts = 33 ms
 *   gain       x3 (the preview calibrated 2.92 on MUSIC02; 3 is x+x+x
 *              with no multiplier, no automatic gain control)
 *   vertical   y = 350 + (v * 110) >>> 15, clamped to 0..599
 *   stroke     segment (x, x+1) drawn as a run of +-4 px (8 px nominal)
 *              in lavender E08CF0 at alpha 230, no background band
 *
 * Timing (the reason this layer costs 3 cycles and not 2):
 *   read address = (wr_ptr + hpos) mod 800, so x=0 is the OLDEST entry
 *   and x=799 the newest -- without that phase alignment the ribbon would
 *   slide half a screen per frame and read as a blur.
 *   cycle k   : hpos_in = x, address registered from it
 *   cycle k+1 : ram_q = entry[x]        (q1 = entry[x-1])
 *   cycle k+2 : ram_q = entry[x+1], q1 = entry[x]  -> both endpoints of
 *               the segment belong to the pixel held in rgb_p2
 *   cycle k+3 : output register
 *   x = 799 is deliberately not drawn (its next entry wraps to x = 0).
 *
 * WAVE_EN = 0 folds the module to a 0-cycle combinational pass-through,
 * which is how the EN=0 control bit proves RTL-level zero contribution.
 *********************************************************************/
`default_nettype none
module audio_wave_line #(
    parameter WAVE_EN = 1
) (
    input  wire                clk_pixel,
    input  wire                rst_n,
    input  wire                mode_audio,   // = ma_v2 (video-domain 2FF)
    input  wire                sig_live,     // = analyser band_live (any band alive)
    input  wire                samp_strobe,  // 48 kHz beat (= spec_stb in top)
    input  wire signed [15:0]  samp_l,
    input  wire signed [15:0]  samp_r,
    input  wire                hs_in,
    input  wire                vs_in,
    input  wire                de_in,
    input  wire [10:0]         hpos_in,
    input  wire [10:0]         vpos_in,
    input  wire [23:0]         rgb_in,
    output reg                 hs_out,
    output reg                 vs_out,
    output reg                 de_out,
    output reg  [10:0]         hpos_out,
    output reg  [10:0]         vpos_out,
    output reg  [23:0]         rgb_out
);
generate
if (WAVE_EN == 0) begin : g_pass
    always @* begin
        hs_out   = hs_in;
        vs_out   = vs_in;
        de_out   = de_in;
        hpos_out = hpos_in;
        vpos_out = vpos_in;
        rgb_out  = rgb_in;
    end
end else begin : g_full
    // W_CY MUST be signed.  `localparam [11:0]` is UNSIGNED, and in Verilog a
    // mixed-signedness expression is evaluated unsigned -- 350 + (-135) then
    // became 350 + 889 = 1239, which passes `> 599` and pinned the whole
    // ribbon to the bottom row.  Signed localparam + $signed() on the slice
    // keeps both the sum and the comparisons signed.
    // 40 S3: the ribbon sat too deep in the bars and swung too far.  One notch
    // apart (cy 350 -> 330) plus a smaller half-span (110 -> 90 px at full
    // scale): overlap with the spectrum (top 280) drops 180 -> 140 px.
    localparam signed [11:0] W_CY = 12'sd330;   // centre line
    localparam [24:0] W_SCL  = 25'd90;    // (v * 90) >>> 15
    localparam [10:0] W_HL   = 11'd4;     // half of the 8 px stroke
    localparam [7:0]  W_ALPHA= 8'd230;
    localparam [9:0]  W_LAST = 10'd799;

    // ---------------- write side: one-pole IIR + decimate by 2 ----------
    reg signed [15:0] lp;            // low-passed mono sample
    reg [9:0]         wr_ptr;        // next write position == oldest entry
    // 40 S2: the ribbon was judged "too fidgety" on the board, so this is the
    // preview's variant D instead of E -- tau 4 -> 6 (480 Hz -> ~120 Hz),
    // decimate 2 -> 4 (33 ms -> 66 ms window), plus the 2-point display-domain
    // box the D variant carries.
    reg [1:0]         phc;           // phase of the decimate by 4
    reg               we;
    reg [9:0]         wa;
    reg signed [17:0] wd;

    wire signed [16:0] lr_sum = samp_l + samp_r;
    wire signed [15:0] mono   = lr_sum[16:1];          // (L+R)>>1, arithmetic
    wire signed [16:0] dif    = {mono[15], mono} - {lp[15], lp};
    wire signed [16:0] shf    = dif >>> 6;             // tau = 64 samples (~120 Hz)
    wire signed [15:0] shf16  = shf[15:0];             // $signed: a bare
    wire signed [15:0] lp_iir = lp + shf16;            // part-select is unsigned
    // 42-S2 (方案卡 §六.2 R3): dead-zone fix.  With a pure IIR the update (dif>>>6)
    // truncates to 0 whenever |dif| < 64, so after silence lp froze up to +-63 LSB
    // short of the signal (resting baseline off the centre line, slow passages
    // under-tracked).  Small differences now assign directly: zero is exactly
    // reachable, the large-signal path (else branch) is bit-identical to baseline.
    wire small_dif = (dif < 17'sd64) && (dif > -17'sd64);
    wire signed [15:0] lp_nxt = small_dif ? mono : lp_iir;
    // Assigning a SIGNED narrower value to a wider signed wire sign-extends
    // correctly.  Writing `{lp_nxt[15], lp_nxt[15], lp_nxt}` instead makes the
    // RHS an UNSIGNED concatenation, so a negative value was ZERO-extended and
    // the amplitude became garbage (the stored value only survived by modular
    // luck; the read side did not -- see below).
    wire signed [18:0] lp_e   = lp_nxt;
    wire signed [18:0] wv_nxt = lp_e + lp_e + lp_e;    // x3 gain (<= 98301)
    // 2-point box on the stored points (preview variant D, post=2)
    reg  signed [18:0] wprev;
    wire signed [18:0] wv_box = (wv_nxt + wprev) >>> 1;

    (* ram_style = "bram" *) reg signed [17:0] wmem [0:799];
    always @(posedge clk_pixel) if (we) wmem[wa] <= wd;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            lp     <= 16'sd0;
            wr_ptr <= 10'd0;
            phc    <= 2'd0;
            we     <= 1'b0;
            wa     <= 10'd0;
            wd     <= 18'sd0;
            wprev  <= 19'sd0;
        end else begin
            we <= 1'b0;
            if (samp_strobe) begin
                lp <= lp_nxt;
                if (phc == 2'd3) begin
                    we    <= 1'b1;
                    wa    <= wr_ptr;
                    wd    <= wv_box[17:0];
                    wprev <= wv_nxt;
                    wr_ptr <= (wr_ptr == W_LAST) ? 10'd0 : (wr_ptr + 10'd1);
                end
                phc <= phc + 2'd1;
            end
        end
    end

    // ---------------- read side: phase-aligned circular read --------------
    wire [10:0] hpc   = (hpos_in <= 11'd799) ? hpos_in : 11'd0;
    wire [10:0] rsum  = {1'b0, wr_ptr} + hpc;   // <= 799 + 799 = 1598
    wire [9:0]  raddr = (rsum >= 11'd800) ? (rsum - 11'd800) : rsum[9:0];

    reg signed [17:0] ram_q, q1;
    // ---- stage 1 ----
    reg [23:0] rgb_p1;
    reg [10:0] hpos_p1, vpos_p1;
    reg        de_p1, hs_p1, vs_p1;
    // ---- stage 2 ----
    reg [23:0] rgb_p2;
    reg [10:0] hpos_p2, vpos_p2;
    reg        de_p2, hs_p2, vs_p2;

    // Same trap on the read side: a zero-extended negative buffer value added
    // a constant 2^18 into the multiply, and the low-12-bit slice then wrapped
    // (a fixed +880 in the pixel offset) -- the ribbon on the board was a
    // folded/aliased scribble rather than the real waveform.
    wire signed [18:0] va = q1;
    wire signed [18:0] vb = ram_q;
    wire signed [24:0] pa = va * 19'sd90;
    wire signed [24:0] pb = vb * 19'sd90;
    // $signed() around the part-select matters: a bare pa[24:15] is an
    // UNSIGNED slice, and `W_CY + unsigned_slice` would turn -331 into 19.
    wire signed [24:0] oa = pa >>> 15;
    wire signed [24:0] ob = pb >>> 15;
    wire signed [11:0] ya_s = W_CY + $signed(oa[11:0]);
    wire signed [11:0] yb_s = W_CY + $signed(ob[11:0]);
    wire [10:0] ya = ya_s[11] ? 11'd0 : ((ya_s > 12'sd599) ? 11'd599 : ya_s[10:0]);
    wire [10:0] yb = yb_s[11] ? 11'd0 : ((yb_s > 12'sd599) ? 11'd599 : yb_s[10:0]);
    wire [10:0] ylo = (ya < yb) ? ya : yb;
    wire [10:0] yhi = (ya < yb) ? yb : ya;
    wire [10:0] ylo4 = (ylo >= W_HL) ? (ylo - W_HL) : 11'd0;
    wire [10:0] yhi4 = (yhi <= 11'd595) ? (yhi + W_HL) : 11'd599;
    wire        on_w = de_p2 && (hpos_p2 <= 11'd798) &&
                       (vpos_p2 >= ylo4) && (vpos_p2 <= yhi4);

    // exact alpha blend over the incoming pixel (which already carries the
    // spectrum bars): div255(x) = (x + 1 + (x>>8)) >> 8
    wire [15:0] fw_r = {8'd0, 8'hE0} * {8'd0, W_ALPHA};
    wire [15:0] fw_g = {8'd0, 8'h8C} * {8'd0, W_ALPHA};
    wire [15:0] fw_b = {8'd0, 8'hF0} * {8'd0, W_ALPHA};
    wire [15:0] iw   = 16'd255 - {8'd0, W_ALPHA};
    wire [15:0] sr = fw_r + {8'd0, rgb_p2[23:16]} * iw;
    wire [15:0] sg = fw_g + {8'd0, rgb_p2[15:8]}  * iw;
    wire [15:0] sb = fw_b + {8'd0, rgb_p2[7:0]}   * iw;
    // Same trap as audio_spectrum: narrow to 8 bits FIRST.  A concatenation
    // operand is self-determined, so a 16-bit `>> 8` makes a 48-bit concat that
    // loses its top 24 bits -- the ribbon came out green-less magenta instead
    // of the intended E08CF0 lavender.
    wire [7:0]  wl_r = (sr + 16'd1 + {8'd0, sr[15:8]}) >> 8;
    wire [7:0]  wl_g = (sg + 16'd1 + {8'd0, sg[15:8]}) >> 8;
    wire [7:0]  wl_b = (sb + 16'd1 + {8'd0, sb[15:8]}) >> 8;
    wire [23:0] wcol = {wl_r, wl_g, wl_b};
    // 40 S3: sig_live gate.  Without it a silent scene left a permanent flat
    // lavender line across the middle: the ribbon was rendering a zero signal.
    // It now hides exactly when the bars do (same window-activity flag).
    wire [23:0] out_c = (mode_audio && sig_live && on_w) ? wcol : rgb_p2;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            ram_q   <= 18'sd0;
            q1      <= 18'sd0;
            rgb_p1  <= 24'd0;
            hpos_p1 <= 11'd0;
            vpos_p1 <= 11'd0;
            de_p1   <= 1'b0;
            hs_p1   <= 1'b0;
            vs_p1   <= 1'b0;
        end else begin
            ram_q   <= wmem[raddr];
            q1      <= ram_q;
            rgb_p1  <= rgb_in;
            hpos_p1 <= hpos_in;
            vpos_p1 <= vpos_in;
            de_p1   <= de_in;
            hs_p1   <= hs_in;
            vs_p1   <= vs_in;
        end
    end

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_p2  <= 24'd0;
            hpos_p2 <= 11'd0;
            vpos_p2 <= 11'd0;
            de_p2   <= 1'b0;
            hs_p2   <= 1'b0;
            vs_p2   <= 1'b0;
        end else begin
            rgb_p2  <= rgb_p1;
            hpos_p2 <= hpos_p1;
            vpos_p2 <= vpos_p1;
            de_p2   <= de_p1;
            hs_p2   <= hs_p1;
            vs_p2   <= vs_p1;
        end
    end

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_out  <= 24'd0;
            hs_out   <= 1'b0;
            vs_out   <= 1'b0;
            de_out   <= 1'b0;
            hpos_out <= 11'd0;
            vpos_out <= 11'd0;
        end else begin
            rgb_out  <= out_c;
            hs_out   <= hs_p2;
            vs_out   <= vs_p2;
            de_out   <= de_p2;
            hpos_out <= hpos_p2;
            vpos_out <= vpos_p2;
        end
    end
end
endgenerate

endmodule
`default_nettype wire
