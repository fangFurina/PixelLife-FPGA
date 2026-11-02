/*********************************************************************
 * audio_spectrum.v -- 40 S1: full-width semi-transparent spectrum layer
 * (chain-tail overlay, video_clk 40 MHz domain).
 *
 * Insertion point: osd_info -> [here] -> audio_wave_line -> boot_intro
 * -> hdmi_av_encoder.  Uniform-latency contract (as osd_subtitle / osd_info):
 * ALL 7 signals (rgb/hs/vs/de/hpos/vpos) go through the SAME 2 cycles.
 *
 * What changed vs the 39 layer (user 2026-09-11 opinions, plan card 1):
 *   - the opaque dark band is GONE: the layer paints only bars/caps and is
 *     otherwise a bit-exact pass-through, so the picture keeps showing
 *     through and the scrolling subtitle is no longer covered -- instead
 *     osd_subtitle is switched OFF in audio mode (its new en port).
 *   - bars sit on the LAST active line: base vpos 599 (was 583).
 *   - grow space 280..599 = 320 px (was 141).
 *   - 80 segments x 10 px, bar 7 px + 3 px gap (was 32 x 25, bar 21).
 *   - bars and caps are alpha blended over the incoming pixel (160/255 and
 *     235/255) using the exact integer div255, matching the frozen PC
 *     preview (_script_logs/spectrum_preview40.py, render_40()).
 *   - band/peak come from the analyser's display RAM by segment index
 *     (band_addr -> band_val/peak_val, 1-cycle BRAM read) instead of 64
 *     port wires + an 80:1 case mux -- S0 measured the mux at ~280 LUT.
 *     The BRAM read register IS the pipeline's first stage, so the 2-cycle
 *     latency contract is unchanged.
 *   - rainbow is the 39 formula spread over 80 hues, phase +1 every 5
 *     frames (unchanged colour language).
 *
 * Geometry (TB-asserted): seg = (hpos * 6554) >> 16, o = hpos - 10*seg,
 * bar iff o < 7, hpx = (band * 320) >> 8, ppx = (peak * 320) >> 8,
 * cap iff ppx-2 <= grow < ppx (2 px), draw iff de && 280 <= vpos <= 599.
 *
 * SPECTRUM_EN = 0 folds the module to a 0-cycle combinational pass-through
 * (the analyser is then constant-folded too, because its only consumer is
 * this layer), which is what the EN=0 control bit proves with the
 * elaborate + report_area SHA256 comparison.
 *********************************************************************/
`default_nettype none
module audio_spectrum #(
    parameter SPECTRUM_EN = 1
) (
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire        mode_audio,   // = ma_v2 (video-domain 2FF, quasi-static)
    output wire [6:0]  band_addr,    // segment index -> analyser display ram
    input  wire [8:0]  band_val,     // valid 1 cycle after band_addr
    input  wire [8:0]  peak_val,
    input  wire        hs_in,
    input  wire        vs_in,
    input  wire        de_in,
    input  wire [10:0] hpos_in,      // active 0..799, blanking 800..1055
    input  wire [10:0] vpos_in,      // active 0..599, blanking 600..627
    input  wire [23:0] rgb_in,
    output reg         hs_out,
    output reg         vs_out,
    output reg         de_out,
    output reg  [10:0] hpos_out,
    output reg  [10:0] vpos_out,
    output reg  [23:0] rgb_out
);
generate
if (SPECTRUM_EN == 0) begin : g_pass
    // control bit: 0 cycles, bit-exact pass-through
    assign band_addr = 7'd0;
    always @* begin
        hs_out   = hs_in;
        vs_out   = vs_in;
        de_out   = de_in;
        hpos_out = hpos_in;
        vpos_out = vpos_in;
        rgb_out  = rgb_in;
    end
end else begin : g_full
    localparam [10:0] V_BOT   = 11'd599;   // last active line = bar base
    localparam [10:0] V_TOP   = 11'd280;   // top of the grow space
    localparam [8:0]  CAP_H   = 9'd2;      // peak cap height in px
    // 40 S2: 160 -> 120.  160 was the S1 preview value, judged on a PC at a
    // different scale; on the real monitor over a bright wallpaper the user
    // asked for it lighter.  120/255 = 47% opaque.
    localparam [7:0]  ALPHA_B = 8'd120;    // bar   weight / 255
    localparam [7:0]  ALPHA_C = 8'd235;    // cap   weight / 255
    // seg = floor(hpos/10): 6554 = ceil(65536/10), exact for hpos <= 799
    // and it also covers the whole blanking range without wrapping
    // (hpos is used at FULL width -- the hpos[7:0] truncation bug that
    //  tiled the subtitle text into 256-px windows is the cautionary tale).
    wire [22:0] seg_big = hpos_in * 15'd6554;
    wire [6:0]  seg_q   = (seg_big[22:16] > 7'd79) ? 7'd79 : seg_big[22:16];
    assign band_addr = seg_q;

    wire [10:0] segx10 = ({4'd0, seg_q} << 3) + ({4'd0, seg_q} << 1);
    wire [10:0] o_w    = hpos_in - segx10;
    wire        on_bar = (o_w < 11'd7);
    wire [10:0] grow   = V_BOT - vpos_in;         // 0..319 when in region
    wire        in_region = de_in && (vpos_in >= V_TOP) && (vpos_in <= V_BOT);

    // ---- rainbow phase: +1 every 5th frame (39 colour language) ----
    reg [6:0] phase;
    reg [2:0] vs_cnt;
    reg       vs_p1, vs_p2;
    wire      vs_fall = vs_p1 & ~vs_p2;
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            vs_p1  <= 1'b0;
            vs_p2  <= 1'b0;
            vs_cnt <= 3'd0;
            phase  <= 7'd0;
        end else begin
            vs_p1 <= vs_in;
            vs_p2 <= vs_p1;
            if (vs_fall) begin
                if (vs_cnt == 3'd4) begin
                    vs_cnt <= 3'd0;
                    phase  <= (phase == 7'd79) ? 7'd0 : (phase + 7'd1);
                end else begin
                    vs_cnt <= vs_cnt + 3'd1;
                end
            end
        end
    end
    wire [7:0] rsum = {1'b0, seg_q} + {1'b0, phase};
    wire [6:0] ridx = (rsum >= 8'd80) ? (rsum - 8'd80) : rsum[6:0];

    reg [23:0] rbar;
    always @* begin
        case (ridx)
            7'd00: rbar = 24'hF04242;
            7'd01: rbar = 24'hF04F42;
            7'd02: rbar = 24'hF05C42;
            7'd03: rbar = 24'hF06942;
            7'd04: rbar = 24'hF07642;
            7'd05: rbar = 24'hF08342;
            7'd06: rbar = 24'hF09042;
            7'd07: rbar = 24'hF09D42;
            7'd08: rbar = 24'hF0AA42;
            7'd09: rbar = 24'hF0B742;
            7'd10: rbar = 24'hF0C442;
            7'd11: rbar = 24'hF0D142;
            7'd12: rbar = 24'hF0DE42;
            7'd13: rbar = 24'hF0EB42;
            7'd14: rbar = 24'hE7F042;
            7'd15: rbar = 24'hDAF042;
            7'd16: rbar = 24'hCDF042;
            7'd17: rbar = 24'hC0F042;
            7'd18: rbar = 24'hB3F042;
            7'd19: rbar = 24'hA6F042;
            7'd20: rbar = 24'h99F042;
            7'd21: rbar = 24'h8CF042;
            7'd22: rbar = 24'h7FF042;
            7'd23: rbar = 24'h72F042;
            7'd24: rbar = 24'h65F042;
            7'd25: rbar = 24'h58F042;
            7'd26: rbar = 24'h4BF042;
            7'd27: rbar = 24'h42F047;
            7'd28: rbar = 24'h42F054;
            7'd29: rbar = 24'h42F061;
            7'd30: rbar = 24'h42F06E;
            7'd31: rbar = 24'h42F07B;
            7'd32: rbar = 24'h42F088;
            7'd33: rbar = 24'h42F095;
            7'd34: rbar = 24'h42F0A2;
            7'd35: rbar = 24'h42F0AF;
            7'd36: rbar = 24'h42F0BC;
            7'd37: rbar = 24'h42F0C9;
            7'd38: rbar = 24'h42F0D6;
            7'd39: rbar = 24'h42F0E3;
            7'd40: rbar = 24'h42F0F0;
            7'd41: rbar = 24'h42E3F0;
            7'd42: rbar = 24'h42D6F0;
            7'd43: rbar = 24'h42C9F0;
            7'd44: rbar = 24'h42BCF0;
            7'd45: rbar = 24'h42AFF0;
            7'd46: rbar = 24'h42A2F0;
            7'd47: rbar = 24'h4295F0;
            7'd48: rbar = 24'h4288F0;
            7'd49: rbar = 24'h427BF0;
            7'd50: rbar = 24'h426EF0;
            7'd51: rbar = 24'h4261F0;
            7'd52: rbar = 24'h4254F0;
            7'd53: rbar = 24'h4247F0;
            7'd54: rbar = 24'h4B42F0;
            7'd55: rbar = 24'h5842F0;
            7'd56: rbar = 24'h6542F0;
            7'd57: rbar = 24'h7242F0;
            7'd58: rbar = 24'h7F42F0;
            7'd59: rbar = 24'h8C42F0;
            7'd60: rbar = 24'h9942F0;
            7'd61: rbar = 24'hA642F0;
            7'd62: rbar = 24'hB342F0;
            7'd63: rbar = 24'hC042F0;
            7'd64: rbar = 24'hCD42F0;
            7'd65: rbar = 24'hDA42F0;
            7'd66: rbar = 24'hE742F0;
            7'd67: rbar = 24'hF042EB;
            7'd68: rbar = 24'hF042DE;
            7'd69: rbar = 24'hF042D1;
            7'd70: rbar = 24'hF042C4;
            7'd71: rbar = 24'hF042B7;
            7'd72: rbar = 24'hF042AA;
            7'd73: rbar = 24'hF0429D;
            7'd74: rbar = 24'hF04290;
            7'd75: rbar = 24'hF04283;
            7'd76: rbar = 24'hF04276;
            7'd77: rbar = 24'hF04269;
            7'd78: rbar = 24'hF0425C;
            7'd79: rbar = 24'hF0424F;
            default: rbar = 24'hF0424F;
        endcase
    end

    // ---- stage 1 ----
    reg  [23:0] rgb_p1, rbar_p1;
    reg  [8:0]  grow_r;
    reg         onbar_p1, region_p1, de_p1, hs_p1, vs_q1;
    reg  [10:0] hpos_p1, vpos_p1;
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_p1    <= 24'd0;
            rbar_p1   <= 24'd0;
            grow_r    <= 9'd0;
            onbar_p1  <= 1'b0;
            region_p1 <= 1'b0;
            de_p1     <= 1'b0;
            hs_p1     <= 1'b0;
            vs_q1     <= 1'b0;
            hpos_p1   <= 11'd0;
            vpos_p1   <= 11'd0;
        end else begin
            rgb_p1    <= rgb_in;
            rbar_p1   <= rbar;
            grow_r    <= grow[8:0];
            onbar_p1  <= on_bar;
            region_p1 <= in_region;
            de_p1     <= de_in;
            hs_p1     <= hs_in;
            vs_q1     <= vs_in;
            hpos_p1   <= hpos_in;
            vpos_p1   <= vpos_in;
        end
    end

    // ---- stage 2: band_val / peak_val are valid NOW for band_addr one
    //      cycle ago, which is exactly the pixel held in rgb_p1 ----
    wire [17:0] hp_big = band_val * 9'd320;
    wire [17:0] pp_big = peak_val * 9'd320;
    wire [8:0]  hpx    = hp_big[16:8];
    wire [8:0]  ppx    = pp_big[16:8];
    wire [8:0]  cap_lo = (ppx >= CAP_H) ? (ppx - CAP_H) : 9'd0;
    wire        in_bar = onbar_p1 && (grow_r < hpx);
    wire        in_cap = (ppx != 9'd0) && (grow_r >= cap_lo) && (grow_r < ppx);
    wire        draw_w = region_p1 && (in_bar || in_cap);
    // peak >= band always (peak = max(band, peak-3)), so the cap rows
    // are strictly above the bar rows and a single select is exact.
    wire [23:0] sel_fg = in_cap ? 24'hF0F0F0 : rbar_p1;
    wire [7:0]  sel_a  = in_cap ? ALPHA_C   : ALPHA_B;
    // exact alpha blend fg*a/255 + bg*(255-a)/255, per channel.
    // div255(x) = (x + 1 + (x>>8)) >> 8 is exact for x < 65536.
    wire [15:0] fa_r = {8'd0, sel_fg[23:16]} * {8'd0, sel_a};
    wire [15:0] fa_g = {8'd0, sel_fg[15:8]}  * {8'd0, sel_a};
    wire [15:0] fa_b = {8'd0, sel_fg[7:0]}   * {8'd0, sel_a};
    wire [15:0] iw   = 16'd255 - {8'd0, sel_a};
    wire [15:0] fb_r = {8'd0, rgb_p1[23:16]} * iw;
    wire [15:0] fb_g = {8'd0, rgb_p1[15:8]}  * iw;
    wire [15:0] fb_b = {8'd0, rgb_p1[7:0]}   * iw;
    wire [15:0] sr = fa_r + fb_r;
    wire [15:0] sg = fa_g + fb_g;
    wire [15:0] sb = fa_b + fb_b;
    // !! The three results MUST be narrowed to 8 bits BEFORE the concatenation.
    // A concatenation operand is SELF-DETERMINED in Verilog: `expr >> 8` on a
    // 16-bit sum stays 16 bits wide, so the concatenation is 48 bits and only
    // its low 24 survive the assignment -- which silently dropped the RED
    // result and shifted GREEN into the red slot with green = 0.  On screen
    // that turned the whole rainbow into a magenta->blue ramp (real defect,
    // found on the board 2026-09-11).
    wire [7:0]  bl_r = (sr + 16'd1 + {8'd0, sr[15:8]}) >> 8;
    wire [7:0]  bl_g = (sg + 16'd1 + {8'd0, sg[15:8]}) >> 8;
    wire [7:0]  bl_b = (sb + 16'd1 + {8'd0, sb[15:8]}) >> 8;
    wire [23:0] sel_c = {bl_r, bl_g, bl_b};
    wire [23:0] mix_c = draw_w ? sel_c : rgb_p1;
    // image mode: bit-exact pass-through (subtitle owns the screen)
    wire [23:0] out_c = mode_audio ? mix_c : rgb_p1;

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
            hs_out   <= hs_p1;
            vs_out   <= vs_q1;
            de_out   <= de_p1;
            hpos_out <= hpos_p1;
            vpos_out <= vpos_p1;
        end
    end
end
endgenerate

endmodule
`default_nettype wire
