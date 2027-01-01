// osd_subtitle.v -- scrolling CJK subtitle band overlay (project 14, extension 1)
// Inserted between video_delay output and hdmi_av_encoder input (40 MHz pixel domain).
// ALL outputs (rgb/hs/vs/de/hpos/vpos) are delayed by the SAME 2 cycles, so the
// downstream encoder timing assumptions stay untouched (data island included).
//
// Band   : vpos 552..583 (32 px tall), rendered as 50%-TRANSPARENT BLACK
//          (background >> 1; white glyphs on top stay opaque)
// Glyphs : vpos 560..575 (16 px, centered), WHITE, horizontally bolded (2px strokes)
// Scroll : whole-sentence marquee. Text width 240 px (15 slots x 16 px).
//          pos advances +SPEED per frame (at vs falling edge, blanking):
//            pos 0          : text fully off-screen (right side)
//            text slides right-to-left; the next pass enters as the tail exits.
//          LOOP = screen width + text width, with no extra idle frames.
//          98 environment line: 800 + 544 = 1344; legacy line: 800 + 240 = 1040.
// Layers : picture -> 50% black band -> white bold text
//
// 40 (S1) : new `en` port.  The bottom strip is now ARBITRATED by SW1
//   (mode_audio): image mode keeps the subtitle, audio mode turns it OFF and
//   the spectrum layer paints the bottom instead.  39 covered the strip with an
//   opaque dark band; the user asked for that band to go away (it hid the
//   picture), so the swap is done here at the source instead of by covering.
//   en=0 keeps the SAME 2-cycle 7-signal pipeline and makes the pixel path a
//   bit-exact pass-through (rgb_out = rgb_in delayed by 2) -- the scrolling
//   offset counter keeps running, nothing else changes.
module osd_subtitle #(
    parameter ENVIRONMENT=0,
    parameter SPEED = 1             // pixels per frame (1 = 60 px/s @ 60 fps)
)(
    input wire [33:0] environment, // valid, negative, tempBCD, humidityBCD (pixel domain)
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire        en,          // 1 = subtitle shown, 0 = pixel pass-through
    input  wire        hs_in,
    input  wire        vs_in,
    input  wire        de_in,
    input  wire [10:0] hpos_in,     // active 0..799, blanking 800..1055
    input  wire [10:0] vpos_in,     // active 0..599, blanking 600..627
    input  wire [23:0] rgb_in,
    output reg         hs_out,
    output reg         vs_out,
    output reg         de_out,
    output reg  [10:0] hpos_out,
    output reg  [10:0] vpos_out,
    output reg  [23:0] rgb_out
);
    localparam [11:0] SCROLL_END = (ENVIRONMENT?12'd1344:12'd1040); // 800 + text width
    localparam [11:0] LOOP_W = SCROLL_END; // wrap immediately after the tail exits
    localparam [10:0] BAND_V0    = 11'd552;    // band top (inclusive)
    localparam [10:0] BAND_V1    = 11'd584;    // band bottom (exclusive)
    localparam [10:0] GLYPH_V0   = 11'd560;    // glyph top
    localparam [23:0] TEXT_RGB   = 24'hFFFFFF; // white text

    // ---- rolling position: +SPEED per frame at vs falling edge (blanking) ----
    reg [33:0] env_sentence;
    reg [11:0] offset;                 // 0..LOOP_W-1; no extra gap
    reg        vs_p1, vs_p2;
    wire       vs_fall = vs_p1 & ~vs_p2;
    wire [11:0] offset_next = (offset >= LOOP_W - SPEED[11:0]) ? 12'd0 : (offset + SPEED[11:0]);
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            vs_p1  <= 1'b0;
            vs_p2  <= 1'b0;
            offset <= 12'd0;env_sentence<=0;
        end else begin
            vs_p1 <= vs_in;
            vs_p2 <= vs_p1;
            if (vs_fall)begin
                offset <= offset_next;
                // Snapshot immediately before environment suffix enters at right edge.
                if(ENVIRONMENT && offset<12'd256)env_sentence<=environment;
            end
        end
    end

    // ---- window / index (combinational, cycle 0) ----
    wire in_band  = de_in && (vpos_in >= BAND_V0) && (vpos_in < BAND_V1);
    wire in_glyph = de_in && (vpos_in >= GLYPH_V0) && (vpos_in < (GLYPH_V0 + 11'd16));
    wire [3:0] grow = vpos_in[3:0];            // valid when in_glyph (560 % 16 == 0)
    // text occupies dx = hpos + offset in [800, 1040); u = dx - 800 in [0,240)
    // FIX(v2.1): use FULL hpos width. hpos_in[7:0] wraps every 256 px, which
    // tiled the same text into ~3 parallel 256-px windows on the 800-px line.
    wire [11:0] dx  = hpos_in + offset;   // max 1055 + 1343 = 2398 < 4096
    wire in_text = (dx >= 12'd800) && (dx < SCROLL_END);
    wire [11:0] u12 = dx - 12'd800;            // valid when in_text
    wire [5:0] slot_idx = ENVIRONMENT ? u12[9:4] : {2'b0,u12[7:4]};
    reg [5:0] char_idx;
    always @* begin
     char_idx=6'd15;
     if(slot_idx<15)char_idx=slot_idx;
     else if(ENVIRONMENT)case(slot_idx)
      15:char_idx=34; // separator
      16:char_idx=26;17:char_idx=28; // 温度
      18:char_idx=env_sentence[32]?32:33; // -/+
      19:char_idx=env_sentence[33]?16+env_sentence[31:28]:32;
      20:char_idx=env_sentence[33]?16+env_sentence[27:24]:32;
      21:char_idx=env_sentence[33]?16+env_sentence[23:20]:32;
      22:char_idx=31;
      23:char_idx=env_sentence[33]?16+env_sentence[19:16]:32;
      24:char_idx=29;25:char_idx=15;
      26:char_idx=27;27:char_idx=28; // 湿度
      28:char_idx=env_sentence[33]?16+env_sentence[15:12]:32;
      29:char_idx=env_sentence[33]?16+env_sentence[11:8]:32;
      30:char_idx=env_sentence[33]?16+env_sentence[7:4]:32;
      31:char_idx=31;
      32:char_idx=env_sentence[33]?16+env_sentence[3:0]:32;
      33:char_idx=30;
      default:char_idx=15;
     endcase
    end
    wire [3:0] px       = u12[3:0];

    wire [15:0] glyph_line;
    font_rom u_font_rom (
        .char_idx (char_idx),
        .row      (grow),
        .glyph    (glyph_line)
    );

    // 50% black band: av_blend-style (c*BAND_ALPHA)>>8 per 8-bit channel, computed
    // from rgb_in ONE STAGE EARLY and registered (band_dim_p1), so the stage-2 mix
    // mux takes both RGB inputs straight from flops -- no combinational tap on the
    // rgb_p1 net (the p1-tap build made switching regress on board).
    // Constant ALPHA=9'd128 folds to a per-channel >>1; explicit 17-bit product
    // context avoids Verilog self-sizing truncation (same as av_blend).
    // NOTE: must be per-channel -- shifting the packed 24-bit rgb as a whole
    // leaks R[0]/G[0] into the next channel's MSB (garbled band colors).
    localparam [8:0] BAND_ALPHA = 9'd128;  // 0=opaque black, 128=50% black, 256=band off
    wire [16:0] band_r_n = rgb_in[23:16] * BAND_ALPHA;
    wire [16:0] band_g_n = rgb_in[15:8]  * BAND_ALPHA;
    wire [16:0] band_b_n = rgb_in[7:0]   * BAND_ALPHA;
    wire [23:0] band_dim_n = {band_r_n[15:8], band_g_n[15:8], band_b_n[15:8]};

    // ---- pipeline stage 1 ----
    reg [15:0] rom_p1;
    reg [23:0] rgb_p1;
    reg [23:0] band_dim_p1;
    reg        band_p1, glyph_p1, text_p1, de_p1, hs_p1, vs_q1;
    reg [3:0]  px_p1;
    reg [10:0] hpos_p1, vpos_p1;
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rom_p1   <= 16'd0;
            rgb_p1   <= 24'd0;
            band_dim_p1 <= 24'd0;
            band_p1  <= 1'b0;
            glyph_p1 <= 1'b0;
            text_p1  <= 1'b0;
            de_p1    <= 1'b0;
            hs_p1    <= 1'b0;
            vs_q1    <= 1'b0;
            px_p1    <= 4'd0;
            hpos_p1  <= 11'd0;
            vpos_p1  <= 11'd0;
        end else begin
            rom_p1   <= glyph_line;
            rgb_p1   <= rgb_in;
            band_dim_p1 <= band_dim_n;
            band_p1  <= in_band && en;
            glyph_p1 <= in_glyph;
            text_p1  <= in_text && en;
            de_p1    <= de_in;
            hs_p1    <= hs_in;
            vs_q1    <= vs_in;
            px_p1    <= px;
            hpos_p1  <= hpos_in;
            vpos_p1  <= vpos_in;
        end
    end

    // ---- pipeline stage 2: mix, then register all outputs (2-cycle latency total) ----
    // horizontal bold: OR with 1-px right neighbour -> 2 px strokes
    wire [15:0] bold_line = rom_p1 | {rom_p1[14:0], 1'b0};
    wire on_pix = glyph_p1 && text_p1 && bold_line[4'd15 - px_p1];
    // Gate both draw masks alongside the input pixel, including the dark band.
    wire [23:0] mix_rgb = on_pix ? TEXT_RGB :
                                (band_p1 ? band_dim_p1 : rgb_p1);
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_out  <= 24'd0;
            hs_out   <= 1'b0;
            vs_out   <= 1'b0;
            de_out   <= 1'b0;
            hpos_out <= 11'd0;
            vpos_out <= 11'd0;
        end else begin
            rgb_out  <= mix_rgb;
            hs_out   <= hs_p1;
            vs_out   <= vs_q1;
            de_out   <= de_p1;
            hpos_out <= hpos_p1;
            vpos_out <= vpos_p1;
        end
    end
endmodule

// Unified 800x600 HUD. All masks, RGB and timing have two-cycle latency.
// State inputs are frame-committed in top; coordinates always retain 11 bits.
// 101-a2-05: panels narrowed per user feedback; resolution digits now show the
// real BMP header size (imgw/imgh, frame-committed same as the picture).
module unified_hud #(parameter SHARED_FONT=0,parameter HELP_META=0,parameter CORNER_TOGGLE=0,parameter BRIGHT_20=0,parameter COMPACT=0,parameter COVERAGE=0)(output wire [10:0] shared_addr,input wire [15:0] shared_glyph,input wire clk_pixel,rst_n,en,hide_corners,
 input wire help_meta_active,input wire [7:0] help_meta_id,output wire [22:0] help_meta_word,
 input wire volume_show,volume_muted,input wire [1:0] volume_level,
 input wire [1:0] theme,input wire carousel_manual,brightness_auto,param_contrast,
 input wire [3+BRIGHT_20:0] bright_lvl,input wire [3:0] contrast_lvl,input wire [33:0] environment,
 input wire [15:0] imgw,imgh,   // 101-a2-05: BMP header size, frame-committed
 input wire hs_in,vs_in,de_in,input wire [10:0] hpos_in,vpos_in,input wire [23:0] rgb_in,
 output reg hs_out,vs_out,de_out,output reg [10:0] hpos_out,vpos_out,output reg [23:0] rgb_out);
 //125-a1-03: volume card shares the upper-right panel edges and palette.
 wire vol_on=(volume_show===1'b1);
 wire [8:0] vx=hpos_in[8:0];
 wire [7:0] vy=vpos_in[7:0];
 localparam [10:0] PANEL_BOTTOM=COMPACT ? 94:110, RIGHT_LEFT=COMPACT ? 538:521,
                    RIGHT_EDGE=COMPACT ? 782:783, VOL_TOP=COMPACT ? 102:122,
                    VOL_BOTTOM=COMPACT ? 156:195;
 localparam [8:0] SLIDER_START=COMPACT ? 40:28, VOL_END=COMPACT ? 212:252,
                  VOL_QUARTER=COMPACT ? 83:84, VOL_HALF=COMPACT ? 126:140,
                  VOL_THREE_QUARTERS=COMPACT ? 169:196;
 localparam [8:0] ICON_X=COMPACT ? 36:26, LABEL_X=COMPACT ? 68:74,
                  PERCENT_X=COMPACT ? 194:188;
 localparam [7:0] ICON_Y=COMPACT ? 103:130, LABEL_Y=COMPACT ? 109:134,
                  PERCENT_Y=COMPACT ? 100:126, VOL_TRACK_Y=COMPACT ? 139:172,
                  VOL_KNOB_Y=COMPACT ? 133:166;
 wire [1:0] volume_plate;
 wire vp=vol_on && volume_plate[0];
 // Preserve audio encoding: 0=100%,1=50%,2=25%,3=75%; mute overrides.
 wire [8:0] volume_stop=volume_muted ? SLIDER_START:volume_level==2 ? VOL_QUARTER:
                        volume_level==1 ? VOL_HALF:volume_level==3 ? VOL_THREE_QUARTERS:VOL_END;
 wire vt=vp && vx>=SLIDER_START && vx<VOL_END && vy>=VOL_TRACK_Y && vy<VOL_TRACK_Y+8'd4;
 wire [9:0] volume_delta={1'b0,vx}-{1'b0,volume_stop};
 wire vfilled=!volume_muted && volume_delta[9];
 wire vi=vp && vx>=ICON_X && vx<ICON_X+9'd32 && vy>=ICON_Y && vy<ICON_Y+8'd32;
 wire vl=vp && vx>=LABEL_X && vx<LABEL_X+9'd32 && vy>=LABEL_Y && vy<LABEL_Y+8'd16;
 wire vn=vp && vx>=PERCENT_X && vx<PERCENT_X+9'd64 && vy>=PERCENT_Y && vy<PERCENT_Y+8'd32;
 wire vk=vp && (volume_delta<10'd8 || volume_delta>=10'd1016) && vy>=VOL_KNOB_Y && vy<VOL_KNOB_Y+8'd16;
 wire [5:0] ix=vx[5:0]-ICON_X[5:0];wire [4:0] iy=vy[4:0]-ICON_Y[4:0];
 wire [4:0] label_x=vx[4:0]-LABEL_X[4:0];wire [3:0] label_y=vy[3:0]-LABEL_Y[3:0];
 wire [5:0] number_x=vx[5:0]-PERCENT_X[5:0];wire [4:0] number_y=vy[4:0]-PERCENT_Y[4:0];
 wire [3:0] knob_x={~volume_delta[3],volume_delta[2:0]};
 wire [3:0] knob_y=vy[3:0]-VOL_KNOB_Y[3:0];
 wire [1:0] icon_slot=volume_muted ? 2'd3:volume_level==2 ? 2'd0:volume_level==1 ? 2'd1:2'd2;
 wire [2:0] number_slot=volume_muted ? 3'd7:volume_level==2 ? 3'd3:volume_level==1 ? 3'd4:volume_level==3 ? 3'd5:3'd6;
 reg [9:0] va1;reg vh1,vh2,vwhite1,vwhite2;reg [3:0] vpx1,vpx2;
 wire [15:0] vbits;
 localparam [23:0] GOLD=24'hF1DBA9,WHITE=24'hF5F6EB,HINT=24'hD8E4DB,DARK=24'h243B30;
 wire [4:0] level=param_contrast ? {1'b0,contrast_lvl}:bright_lvl;
 wire [4:0] slider_step=BRIGHT_20 && !param_contrast ? level : {level[3:0],1'b0};
 wire [3:0] level_tens=level>=20 ? 4'd2 : level>=10 ? 4'd1 : 4'd0;
 wire [3:0] level_units=level>=20 ? 4'd0 : level>=10 ? level[3:0]-4'd10 : level[3:0];
 wire [15:0] w_bcd,h_bcd;wire size_valid;
 hud_size_bcd size_bcd(.clk(clk_pixel),.rst_n(rst_n),.width(imgw),.height(imgh),.width_bcd(w_bcd),.height_bcd(h_bcd),.valid(size_valid));
 // High-coordinate guards are shared; all local windows remain bounded.
 wire top_row=~|vpos_in[10:7];
 wire hud_pixel_en=en && de_in && (!CORNER_TOGGLE || !hide_corners || !top_row);wire [6:0] ty=vpos_in[6:0];
 wire left_region=~|hpos_in[10:9];wire right_region=hpos_in[10:9]==2'b01;
 wire [8:0] lx=hpos_in[8:0],rx=hpos_in[8:0];
 // 9px per brightness step; contrast retains its 18px pitch.
 wire [8:0] knob=SLIDER_START+{1'b0,slider_step,3'b0}+(COMPACT ? 9'd0:{4'b0,slider_step});
 //125 UI: fixed-coordinate rounded masks; no multipliers or new clocks.
 function rounded;input [10:0] x,y;input [10:0] l,t,r,b;input [4:0] radius;
 reg [4:0] dx_left,dx_right,dy;
 reg [4:0] inset;
 begin
 dx_left=x[4:0]-l[4:0];
 dx_right=r[4:0]-5'd1-x[4:0];
 if(y<t+11'd16)dy=y[4:0]-t[4:0];
 else if(y>=b-11'd16)dy=b[4:0]-5'd1-y[4:0];
 else dy=5'd31;
 case(radius)
 17:case(dy)0:inset=13;1:inset=10;2:inset=8;3:inset=7;4:inset=6;5:inset=5;6,7:inset=4;8,9:inset=3;10,11:inset=2;12,13:inset=1;default:inset=0;endcase
 default:case(dy)0:inset=10;1:inset=7;2:inset=6;3:inset=4;4:inset=3;5,6:inset=2;7,8:inset=1;default:inset=0;endcase
 endcase
 rounded=x>=l && x<r && y>=t && y<b && (x>=l+11'd16 || dx_left>=inset) && (x<r-11'd16 || dx_right>=inset);
 end endfunction
 // Both outlines use the same row distance. The inset of the inner
 // rectangle is the previous corner row plus its one-pixel offset.
 function [7:0] glass_row_insets;
 input [10:0] y, top, bottom;
 // The caller bounds the rectangle. Only its first and last ten
 // scanlines have non-default insets, so the distance fits four bits.
 reg [3:0] edge_row;
 begin
  edge_row=4'd15;
  if(y<top+11'd10) edge_row=y[3:0]-top[3:0];
  else if(y>=bottom-11'd10) edge_row=bottom[3:0]-4'd1-y[3:0];
  case(edge_row)
   0:glass_row_insets=8'hAF;
   1:glass_row_insets=8'h7B;
   2:glass_row_insets=8'h68;
   3:glass_row_insets=8'h47;
   4:glass_row_insets=8'h35;
   5:glass_row_insets=8'h24;
   6:glass_row_insets=8'h23;
   7:glass_row_insets=8'h13;
   8:glass_row_insets=8'h12;
   9:glass_row_insets=8'h02;
   default:glass_row_insets=8'h01;
  endcase
 end endfunction
 function [1:0] glass_masks;
 input [10:0] x,y,left,top,right,bottom;
 input [7:0] insets;
 reg outer,inner,inside_x;
 reg [3:0] dl,dr;
 begin
  inside_x=x>=left && x<right;
  dl=x[3:0]-left[3:0];
  dr=right[3:0]-4'd1-x[3:0];
  outer=inside_x && y>=top && y<bottom &&
        (x>=left+11'd16 || dl>=insets[7:4]) &&
        (x<right-11'd16 || dr>=insets[7:4]);
  // Only used when outer is true, so the outer bounds are already known.
  inner=y!=top && y!=bottom-11'd1 &&
        (x>=left+11'd16 || dl>=insets[3:0]) &&
        (x<right-11'd16 || dr>=insets[3:0]);
  glass_masks={outer && !inner,outer};
 end endfunction
 wire [7:0] corner_insets=glass_row_insets(vpos_in,18,PANEL_BOTTOM);
 wire [7:0] volume_insets=glass_row_insets(vpos_in,VOL_TOP,VOL_BOTTOM);
 wire [1:0] left_plate=glass_masks(hpos_in,vpos_in,18,18,COMPACT ? 318:354,PANEL_BOTTOM,corner_insets);
 wire [1:0] right_plate=glass_masks(hpos_in,vpos_in,RIGHT_LEFT,18,RIGHT_EDGE,PANEL_BOTTOM,corner_insets);
 assign volume_plate=glass_masks(hpos_in,vpos_in,RIGHT_LEFT,VOL_TOP,RIGHT_EDGE,VOL_BOTTOM,volume_insets);
 wire left_panel=left_plate[0], right_panel=right_plate[0];
 wire bottom_panel=vpos_in>=570 && vpos_in<600;
 // 127 bottom markers: solid4x12 rectangles aligned with the16px caption row.
 // Full-width coordinate guards prevent repeated markers outside the footer.
 wire marker_title=hpos_in>=(COVERAGE ? 131:140) && hpos_in<(COVERAGE ? 135:144);
 wire marker_temp=hpos_in>=(COVERAGE ? 303:280) && hpos_in<(COVERAGE ? 307:284);
 wire marker_hum=hpos_in>=(COVERAGE ? 487:504) && hpos_in<(COVERAGE ? 491:508);
 wire bottom_marker=vpos_in>=580 && vpos_in<592 && (marker_title || marker_temp || marker_hum);
 wire [23:0] marker_rgb=marker_title ? GOLD:marker_temp ? (COVERAGE ? 24'hB4DFA8:24'hA5DEAC):
                                      (COVERAGE ? 24'hA7DBE7:24'h9DDCEC);
 wire carousel_track=!COMPACT && rounded(hpos_in,vpos_in,30,61,342,99,17);
 wire capsule=carousel_manual ? rounded(hpos_in,vpos_in,32,COMPACT ? 57:63,COMPACT ? 122:183,COMPACT ? 85:97,COMPACT ? 13:17):
                                rounded(hpos_in,vpos_in,COMPACT ? 133:190,COMPACT ? 57:63,COMPACT ? 223:340,COMPACT ? 85:97,COMPACT ? 13:17);
 wire tab=param_contrast ? rounded(hpos_in,vpos_in,COMPACT ? 722:695,28,777,COMPACT ? 54:61,13):
                           rounded(hpos_in,vpos_in,COMPACT ? 551:533,28,COMPACT ? 667:688,COMPACT ? 54:61,COMPACT ? 13:17);
 localparam [10:0] SLIDER_Y=COMPACT ? 68:81;
 wire track=right_region && rx>=SLIDER_START && rx<212 && vpos_in>=SLIDER_Y && vpos_in<SLIDER_Y+11'd4;
 // The same signed horizontal distance drives fill, rim and center.
 wire [9:0] slider_delta={1'b0,rx}-{1'b0,knob};
 wire knob_mask=right_region && (slider_delta<=10'd6 || slider_delta>=10'd1018) &&
   vpos_in>=SLIDER_Y-11'd4 && vpos_in<SLIDER_Y+11'd9 &&
   ((vpos_in>=SLIDER_Y-11'd2 && vpos_in<SLIDER_Y+11'd7) ||
    slider_delta<=10'd3 || slider_delta>=10'd1021);
 wire divider=!COMPACT && top_row && hpos_in==194 && vpos_in>=31 && vpos_in<48;
 reg [10:0] x0,y0;reg [3:0] line;reg text_on;reg small_font;
 always @* begin x0=0;y0=0;line=0;text_on=0;small_font=0;
 if(COVERAGE)begin
  // Other themes retain their existing title glyphs via the shared font.
  x0=152;y0=578;
  text_on=theme!=2'd1 && hpos_in>=152 && hpos_in<248 && vpos_in>=578 && vpos_in<594;
 end else if(hpos_in>=31 && hpos_in<185 && vpos_in>=30 && vpos_in<46)begin x0=31;y0=30;line=1;text_on=1;end
 else if(hpos_in>=(COMPACT ? 220:208) && hpos_in<(COMPACT ? 312:300) && vpos_in>=(COMPACT ? 30:30) && vpos_in<(COMPACT ? 46:46))begin x0=COMPACT ? 220:208;y0=COMPACT ? 30:30;line=8;text_on=1;end
 else if(hpos_in>=(COMPACT ? 45:69) && hpos_in<(COMPACT ? 109:133) && vpos_in>=(COMPACT ? 63:70) && vpos_in<(COMPACT ? 79:86))begin x0=COMPACT ? 45:69;y0=COMPACT ? 63:70;line=2;text_on=1;end
 else if(hpos_in>=(COMPACT ? 146:220) && hpos_in<(COMPACT ? 210:284) && vpos_in>=(COMPACT ? 63:70) && vpos_in<(COMPACT ? 79:86))begin x0=COMPACT ? 146:220;y0=COMPACT ? 63:70;line=10;text_on=1;end
 else if(hpos_in>=(COMPACT ? 561:548) && hpos_in<(COMPACT ? 657:644) && vpos_in>=(COMPACT ? 33:36) && vpos_in<(COMPACT ? 49:52))begin x0=COMPACT ? 561:548;y0=COMPACT ? 33:36;line=4;text_on=1;end
 else if(hpos_in>=(COMPACT ? 727:709) && hpos_in<(COMPACT ? 775:757) && vpos_in>=(COMPACT ? 33:36) && vpos_in<(COMPACT ? 49:52))begin x0=COMPACT ? 727:709;y0=COMPACT ? 33:36;line=5;text_on=1;end
 else if(hpos_in>=(COMPACT ? 736:736) && hpos_in<(COMPACT ? 768:768) && vpos_in>=(COMPACT ? 58:72) && vpos_in<(COMPACT ? 82:96))begin x0=COMPACT ? 736:736;y0=COMPACT ? 58:72;line=6;text_on=1;end
 else if(hpos_in>=152 && hpos_in<648 && vpos_in>=578 && vpos_in<594)begin x0=152;y0=578;line=0;text_on=1;end
 end
 // Full11bit windows above gate every glyph. Inside a selected window,
 // max dx=495 and max dy=23; bounded local coordinates avoid unused carry bits.
 wire [8:0] qx=hpos_in[8:0]-x0[8:0];
 wire [4:0] qy=vpos_in[4:0]-y0[4:0];
 // Small hints use12px cells: bounded row mux instead of run-time division.
 reg [5:0] text_cell;reg [3:0] cell_px;
 
 always @* begin text_cell={1'b0,qx[8:4]};cell_px=qx[3:0];end
 reg [7:0] ch;reg [23:0] ink;
 function [7:0] digit;input [3:0] n;begin digit={4'b1000,n};end endfunction
 wire number_w=hpos_in>=89 && hpos_in<129;
 wire number_h=hpos_in>=145 && hpos_in<185;
 wire [5:0] nx=hpos_in[5:0]-(number_w ? 6'd25:6'd17);
 wire [1:0] nc=nx>=30 ? 3:nx>=20 ? 2:nx>=10 ? 1:0;
 wire [3:0] nbase={nc,3'b000}+{nc,1'b0};
 wire [3:0] npx=nx[3:0]-nbase+4'd3;
 wire [15:0] nbcd=number_w ? w_bcd:h_bcd;
 reg [3:0] nd;
 always @* case(nc)0:nd=nbcd[15:12];1:nd=nbcd[11:8];2:nd=nbcd[7:4];default:nd=nbcd[3:0];endcase
 wire nblank=nc==0 ? nbcd[15:12]==0:nc==1 ? nbcd[15:8]==0:nc==2 ? nbcd[15:4]==0:1'b0;
 always @* begin ch=0;ink=WHITE;
 if(COVERAGE)begin
  ink=GOLD;
  case(text_cell[2:0])
   0:ch=8'd42;
   1:ch=theme==0 ? 8'd44:8'd51;
   2:ch=theme==0 ? 8'd45:8'd52;
   3:ch=theme==0 ? 8'd46:8'd53;
   4:ch=theme==0 ? 8'd47:8'd45;
   5:ch=8'd43;
   default:ch=0;
  endcase
 end else begin
 case(line)
 1:begin ink=HINT;case(text_cell)0:ch=0;1:ch=0;2:ch=0;default:ch=0;endcase
 if(hpos_in>=129 && hpos_in<145)begin ch=14;ink=GOLD;end end
 8:begin case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=digit({2'd0,theme}+1'b1);4:ch=0;default:ch=0;endcase
 if(text_cell==3)ink=GOLD;end
 9:begin ink=HINT;case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=0;default:ch=0;endcase end
 2:begin ink=carousel_manual ? DARK:HINT;case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=0;default:ch=0;endcase end
 10:begin ink=carousel_manual ? HINT:DARK;case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=0;default:ch=0;endcase end
 3:begin ink=HINT;case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=0;default:ch=0;endcase end
 4:begin ink=param_contrast ? HINT:DARK;case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=brightness_auto ? 29:27;4:ch=0;5:ch=0;default:ch=0;endcase end
 5:begin ink=param_contrast ? DARK:HINT;case(text_cell)0:ch=0;1:ch=0;2:ch=0;default:ch=0;endcase end
 6:begin ink=GOLD;case(text_cell)0:ch=level_tens!=0 ? digit(level_tens):0;1:ch=digit(level_units);default:ch=0;endcase end
 11:begin ink=HINT;ch=!(((qx[8:1]==8'd6) && qx[0]) || ((qx[8:2]==7'd3) && qx[1]) || ((qx[8:5]==4'd0) && qx[4]) || ((qx[8:6]==3'd0) && qx[5]) || ((qx[8:7]==2'd0) && qx[6]) || ((qx[8:8]==1'd0) && qx[7]) || (qx[8]) || (qx==9'd12)) ? 8'd40:!(((qx[8:1]==8'd12) && qx[0]) || ((qx[8:2]==7'd6) && qx[1]) || ((qx[8:3]==6'd3) && qx[2]) || ((qx[8:6]==3'd0) && qx[5]) || ((qx[8:7]==2'd0) && qx[6]) || ((qx[8:8]==1'd0) && qx[7]) || (qx[8]) || (qx==9'd24)) ? digit(1):digit(0);end
 7:begin ink=HINT;case(text_cell)0:ch=0;1:ch=0;2:ch=0;3:ch=0;4:ch=0;5:ch=0;6:ch=0;7:ch=0;8:ch=0;default:ch=0;endcase end
 default:begin case(text_cell)
       0:ch=0;
      5:ch=0;
      6:ch=0;
      7:ch=0;
      8:ch=0;
      9:ch=0;
      10:ch=0;
      11:ch=0;
      16:ch=0;
      18:ch=0;
      19:ch=0;
      20:ch=0;
      21:ch=0;
      22:ch=0;
      23:ch=0;
      24:ch=0;
      28:ch=0;
      30:ch=0;
 1:ch=theme==0 ? 7'd44:theme==1 ? (COMPACT ? 7'd64:7'd48):7'd51;
 2:ch=theme==0 ? 7'd45:theme==1 ? (COMPACT ? 7'd65:7'd49):7'd52;
 3:ch=theme==0 ? 7'd46:theme==1 ? (COMPACT ? 7'd66:7'd47):7'd53;
 4:ch=theme==0 ? 7'd47:theme==1 ? (COMPACT ? 7'd67:7'd50):7'd45;
 12:ch=environment[33] ? (environment[32] ? 7'd57:0):7'd57;
 13:ch=environment[33] ? (environment[31:28]!=0 ? digit(environment[31:28]):0):7'd57;
 14:ch=environment[33] ? (environment[31:24]!=0 ? digit(environment[27:24]):0):7'd57;
 15:ch=environment[33] ? digit(environment[23:20]):7'd57;
 17:ch=environment[33] ? digit(environment[19:16]):7'd57;
 25:ch=environment[33] ? (environment[15:12]!=0 ? digit(environment[15:12]):0):7'd57;
 26:ch=environment[33] ? (environment[15:8]!=0 ? digit(environment[11:8]):0):7'd57;
 27:ch=environment[33] ? digit(environment[7:4]):7'd57;
 29:ch=environment[33] ? digit(environment[3:0]):7'd57;
 default:ch=0;endcase end
 endcase

 if(line==0)begin if(text_cell>=1 && text_cell<=4)ink=GOLD;else if(text_cell>=12 && text_cell<=19)ink=24'hA5DEAC;else if(text_cell>=25)ink=24'h9DDCEC;else ink=WHITE;end
 if(line==1 && (number_w || number_h))begin ch=!size_valid ? 57:nblank ? 0:digit(nd);ink=GOLD;end
 end
 end
 wire [7:0] static_char;
 hud_label_rom #(.HELP_META(HELP_META)) label_rom(.help_on(help_meta_active),.help_id(help_meta_id),.help_meta(help_meta_word),.clk(clk_pixel),.addr(COVERAGE ? 9'd0:{line,text_cell[4:0]}),.code(static_char),.volume_addr(va1),.volume_enable(vol_on),.volume_glyph(vbits));
 reg [7:0] dynamic_char1;reg [3:0] font_line1;
 reg [4:0] font_row1;reg small1,number1;
 wire [7:0] font_char=COVERAGE || dynamic_char1!=0 ? dynamic_char1:static_char;
 wire [6:0] slot=font_char[7] ? (font_char[3:0]<=9 ? 7'd1+{3'd0,font_char[3:0]}:0):font_char[6:0];
reg [3:0] small_slot;always @* case(slot)
7'd0:small_slot=4'd0;
7'd1:small_slot=4'd1;
7'd2:small_slot=4'd2;
7'd19:small_slot=4'd3;
7'd20:small_slot=4'd4;
7'd21:small_slot=4'd5;
7'd22:small_slot=4'd6;
7'd24:small_slot=4'd7;
7'd36:small_slot=4'd8;
7'd37:small_slot=4'd9;
7'd38:small_slot=4'd10;
7'd39:small_slot=4'd11;
7'd40:small_slot=4'd12;
7'd41:small_slot=4'd13;
default:small_slot=0;endcase
 wire [10:0] font_addr=font_line1==6 ? {2'b11,font_char[3:0],font_row1[4:0]}:
 number1 && font_char[7] ? {3'b101,font_char[3:0],font_row1[3:0]}:
 small1 ? {3'b100,small_slot,font_row1[3:0]}:{slot,font_row1[3:0]};
 wire [15:0] bits;
 assign shared_addr=font_addr;
 generate if(SHARED_FONT)begin assign bits=shared_glyph;end
 else begin hud_font font(.clk(clk_pixel),.addr(font_addr),.glyph(bits));end endgenerate
 wire [15:0] rain_title_glyph;
 wire rain_title1=COMPACT && !COVERAGE && dynamic_char1[7:2]==6'd16;
 reg rain_title2;
 generate if(COMPACT && !COVERAGE) begin : g_rain_title
   hud_rain_title_rom title_rom(.clk(clk_pixel),
       .addr({dynamic_char1[1:0],font_row1[3:0]}),.glyph(rain_title_glyph));
 end else begin : g_no_rain_title
   assign rain_title_glyph=16'd0;
 end endgenerate
 reg [23:0] fill2,ink2;reg [3:0] px2;reg text2,hs2,vs2,de2;reg [10:0] x2,y2;
 reg [23:0] fill1,ink1;reg [3:0] px1;reg text1,hs1,vs1,de1;reg [10:0] x1,y1;
 // 102-a1-02: corner plates retain 9/16 background, approx44% opacity.
 // Bounded 8bit shift-add channels; no DSP, no change to3cycle tuple latency.
 wire [7:0] dr={1'b0,rgb_in[23:17]}+{3'd0,rgb_in[23:19]}+8'd5;
 wire [7:0] dg={1'b0,rgb_in[15:9]}+{3'd0,rgb_in[15:11]}+8'd9;
 wire [7:0] db={1'b0,rgb_in[7:1]}+{3'd0,rgb_in[7:3]}+8'd7;
 wire [23:0] dim={dr,dg,db};
 // Unselected tracks retain1/4 background; selected gold capsules stay solid.
 wire [7:0] tr={2'd0,rgb_in[23:18]}+8'd34;
 wire [7:0] tg={2'd0,rgb_in[15:10]}+8'd43;
 wire [7:0] tb={2'd0,rgb_in[7:2]}+8'd38;
 wire [23:0] track_dim={tr,tg,tb};
 wire [23:0] bottom_dim;
 generate if(COVERAGE) begin : g_footer
   // Reuse the panel darkening arithmetic and blend the edge in
   // units of eight intensity steps. Low channel bits pass through.
   reg [2:0] lift;
   always @* begin
     case(vpos_in[4:0])
       5'd26: lift=3'd4;
       5'd27: lift=3'd2;
       5'd28: lift=3'd1;
       default: lift=3'd0;
     endcase
   end
   wire [4:0] footer_r=dr[7:3]+{2'd0,lift};
   wire [4:0] footer_g=dg[7:3]+{2'd0,lift};
   wire [4:0] footer_b=db[7:3]+{2'd0,lift}+5'd1;
   assign bottom_dim={footer_r,dr[2:0],footer_g,dg[2:0],footer_b,db[2:0]};
 end else begin : g_classic_footer
   assign bottom_dim=dim;
 end endgenerate
 // One-pixel glass rim. The top edge picks up a restrained reflection.
 wire [23:0] coverage_rgb;
 wire coverage_hit;
 generate if(COVERAGE) begin : g_coverage
   hud_coverage_overlay smooth_hud(
       .clk(clk_pixel),.rst_n(rst_n),.x(hpos_in),.y(vpos_in),
       .hud(hud_pixel_en),.volume(de_in && vp),
       .theme(theme),.carousel_manual(carousel_manual),.brightness_auto(brightness_auto),
       .contrast(param_contrast),.level_tens(level_tens),.level_units(level_units),
       .volume_level(volume_level),.muted(volume_muted),.env(environment),
       .size_valid(size_valid),.w_bcd(w_bcd),.h_bcd(h_bcd),
       .fill1(fill1),.fill2(fill2),.rgb(coverage_rgb),.hit(coverage_hit));
 end else begin : g_no_coverage
   assign coverage_rgb=24'd0;
   assign coverage_hit=1'b0;
 end endgenerate
 wire glass_left = left_plate[1];
 wire glass_right = right_plate[1];
 wire glass_volume = vol_on && volume_plate[1];
 wire [23:0] glass_edge = vpos_in<24 || (vp && vpos_in<VOL_TOP+11'd6) ? 24'hDCE8E4 : 24'hA9BCB7;
 always @(posedge clk_pixel or negedge rst_n)begin
 if(!rst_n)begin rain_title2<=0;va1<=0;vh1<=0;vh2<=0;vwhite1<=0;vwhite2<=0;vpx1<=0;vpx2<=0;dynamic_char1<=0;font_line1<=0;font_row1<=0;small1<=0;number1<=0;fill2<=0;ink2<=0;px2<=0;text2<=0;hs2<=0;vs2<=0;de2<=0;x2<=0;y2<=0;fill1<=0;ink1<=0;px1<=0;text1<=0;hs1<=0;vs1<=0;de1<=0;x1<=0;y1<=0;rgb_out<=0;hs_out<=0;vs_out<=0;de_out<=0;hpos_out<=0;vpos_out<=0;end
 else begin
 va1<=vk ? {6'b010010,knob_y}:vi ? {2'b00,icon_slot,ix[4],iy}:COVERAGE ? 10'd0:vl ? {5'b01000,label_x[4],label_y}:{number_slot,number_x[5:4],number_y};
 vh1<=de_in && (vi || vk || (!COVERAGE && (vl || vn)));vh2<=vh1;
 vwhite1<=vk || (!COVERAGE && vl);vwhite2<=vwhite1;
 vpx1<=vk ? knob_x:vi ? ix[3:0]:COVERAGE ? 4'd0:vl ? label_x[3:0]:number_x[3:0];vpx2<=vpx1;
 rain_title2<=rain_title1;
 dynamic_char1<=ch;font_line1<=line;font_row1<=qy;small1<=small_font;number1<=line==1 && (number_w || number_h);
 fill2<=fill1;ink2<=ink1;px2<=px1;text2<=text1;hs2<=hs1;vs2<=vs1;de2<=de1;x2<=x1;y2<=y1;
 fill1<=de_in && vp ? (vt ? (vfilled ? GOLD:24'h8DAA95):glass_volume ? glass_edge : dim):hud_pixel_en ? (knob_mask ? 24'hFBEFD2:(capsule || tab) ? 24'hE8CE99:carousel_track ? track_dim:divider ? 24'h596657:track ? ((slider_delta[9] || slider_delta==0) ? GOLD:24'h5D7062):(glass_left || glass_right) ? glass_edge:(left_panel || right_panel) ? dim:bottom_marker ? marker_rgb:bottom_panel ? bottom_dim:rgb_in):rgb_in;
 ink1<=ink;px1<=line==1 && (number_w || number_h) ? npx:line==1 && hpos_in>=129 && hpos_in<145 ? hpos_in[3:0]-4'd1:cell_px;text1<=hud_pixel_en && text_on && !(line==6 && ch==0);hs1<=hs_in;vs1<=vs_in;de1<=de_in;x1<=hpos_in;y1<=vpos_in;
 rgb_out<=coverage_hit ? coverage_rgb:vh2 && vbits[4'd15-vpx2] ? (vwhite2 ? WHITE:GOLD):text2 && (rain_title2 ? rain_title_glyph[4'd15-px2]:bits[4'd15-px2]) ? ink2:fill2;hs_out<=hs2;vs_out<=vs2;de_out<=de2;hpos_out<=x2;vpos_out<=y2;
 end end
endmodule


// Four native pixel glyphs for the Rain Alley caption.
// The data port is registered to match the shared HUD font read stage.
module hud_rain_title_rom(input wire clk,input wire [5:0] addr,
                          output wire [15:0] glyph);
    // Store low and high bytes in separate address ranges of a single BRAM9K.
    // Both read ports share the pixel clock and return the same glyph row.
    wire [8:0] lo,hi;
    assign glyph={hi[7:0],lo[7:0]};
    EG_PHY_BRAM #(
        .MODE("DP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),
        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
        .CSA0("1"),.CSA1("1"),.CSA2("1"),
        .CSB0("1"),.CSB1("1"),.CSB2("1"),
        .INIT_00(256'h00C06000009CB0E000F0A0C0C0C080000008180C0C2464046444067E0000F070),
        .INIT_01(256'h0000064242D2E2C2527A427242423E000000000C70303010507028A0F0101000),
        .INIT_02(256'h0003060445251D0D0C1F040F0C08000000000040424A4A434BC21F03031B0F00),
        .INIT_03(256'h00000464252414040123600206181101000020333935956720131C27301B0300),        .GSR("DISABLE")
    ) rom(
        .clka(clk),.addra({4'd0,addr,3'b111}),.doa(lo),
        .clkb(clk),.addrb({3'd0,1'b1,addr,3'b111}),.dob(hi),
        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b111),
        .cea(1'b1),.ceb(1'b1),.ocea(1'b1),.oceb(1'b1),
        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0)
    );
endmodule


// Main-screen text only. The RAM read and two candidate blends share the
// existing HUD pixel stages, so the RGB/HS/VS/DE tuple keeps its latency.
module hud_coverage_overlay(
    input wire clk,rst_n,hud,volume,
    input wire [10:0] x,y,
    input wire [1:0] theme,volume_level,
    input wire carousel_manual,brightness_auto,contrast,muted,size_valid,
    input wire [3:0] level_tens,level_units,
    input wire [33:0] env,
    input wire [15:0] w_bcd,h_bcd,
    input wire [23:0] fill1,fill2,
    output reg [23:0] rgb,output wire hit
);
    localparam [2:0] LABEL=0, SELECTED=1, GOLD=2, TEMP_INK=3, HUM_INK=4;
    localparam [3:0] DOT=10, DASH=11, PERCENT=12, TIMES=13, DEGREE=14, CELSIUS=15;
// BEGIN GENERATED HUD COVERAGE SPRITES
    localparam integer RES_X=31, RES_Y=29, RES_W=48, RES_H=18, RES_STRIDE=16, RES_BASE=1024;
    localparam integer PIC_X=220, PIC_Y=30, PIC_W=48, PIC_H=17, PIC_STRIDE=16, PIC_BASE=1312;
    localparam integer TAIL_X=286, TAIL_Y=30, TAIL_W=16, TAIL_H=17, TAIL_STRIDE=4, TAIL_BASE=1584;
    localparam integer MANUAL_X=45, MANUAL_Y=63, MANUAL_W=64, MANUAL_H=17, MANUAL_STRIDE=16, MANUAL_BASE=1664;
    localparam integer AUTO_X=147, AUTO_Y=63, AUTO_W=64, AUTO_H=17, AUTO_STRIDE=16, AUTO_BASE=1936;
    localparam integer LIGHT_X=562, LIGHT_Y=32, LIGHT_W=48, LIGHT_H=18, LIGHT_STRIDE=16, LIGHT_BASE=2208;
    localparam integer LIGHT_A_X=613, LIGHT_A_Y=32, LIGHT_A_W=41, LIGHT_A_H=18, LIGHT_A_STRIDE=16, LIGHT_A_BASE=2496;
    localparam integer LIGHT_M_X=613, LIGHT_M_Y=32, LIGHT_M_W=42, LIGHT_M_H=18, LIGHT_M_STRIDE=16, LIGHT_M_BASE=2784;
    localparam integer CONTRAST_X=726, CONTRAST_Y=33, CONTRAST_W=48, CONTRAST_H=17, CONTRAST_STRIDE=16, CONTRAST_BASE=3072;
    localparam integer VOLUME_X=581, VOLUME_Y=108, VOLUME_W=32, VOLUME_H=17, VOLUME_STRIDE=8, VOLUME_BASE=3344;
    localparam integer TEMP_X=316, TEMP_Y=577, TEMP_W=32, TEMP_H=17, TEMP_STRIDE=8, TEMP_BASE=3480;
    localparam integer HUM_X=500, HUM_Y=577, HUM_W=32, HUM_H=17, HUM_STRIDE=8, HUM_BASE=3616;
    localparam integer TITLE_X=145, TITLE_Y=575, TITLE_W=111, TITLE_H=22, TITLE_STRIDE=32, TITLE_BASE=3776;
// END GENERATED HUD COVERAGE SPRITES

    function contains_pixel;
        input [10:0] px,py;
        input integer l,t,w,h;
        begin contains_pixel=px>=l && px<l+w && py>=t && py<t+h;end
    endfunction
    function [27:0] sprite_layout;
        input integer l,t,stride,base;
        reg [2:0] shift;
        begin
            case(stride)
                4:shift=3'd2;
                8:shift=3'd3;
                16:shift=3'd4;
                default:shift=3'd5;
            endcase
            sprite_layout={base[12:0],l[6:0],t[4:0],shift};
        end
    endfunction

    wire [5:0] resolution_dx=x[5:0]-(x>=145 ? 6'd17:6'd25);
    wire [1:0] resolution_digit=resolution_dx>=30 ? 2'd3:
                                 resolution_dx>=20 ? 2'd2:resolution_dx>=10 ? 2'd1:2'd0;
    wire [15:0] resolution_bcd=x>=145 ? h_bcd:w_bcd;
    reg [3:0] dim_digit;
    reg dim_shown;
    always @* begin
        case(resolution_digit)
            0: begin dim_digit=resolution_bcd[15:12];dim_shown=resolution_bcd[15:12]!=0;end
            1: begin dim_digit=resolution_bcd[11:8];dim_shown=resolution_bcd[15:8]!=0;end
            2: begin dim_digit=resolution_bcd[7:4];dim_shown=resolution_bcd[15:4]!=0;end
            default: begin dim_digit=resolution_bcd[3:0];dim_shown=1'b1;end
        endcase
    end
    reg [11:0] volume_digits;
    always @* begin
        if(muted) volume_digits=12'h000;
        else case(volume_level)
            1: volume_digits=12'h050;
            2: volume_digits=12'h025;
            3: volume_digits=12'h075;
            default: volume_digits=12'h100;
        endcase
    end

    wire at_res=hud && contains_pixel(x,y,RES_X,RES_Y,RES_W,RES_H);
    wire at_pic=hud && contains_pixel(x,y,PIC_X,PIC_Y,PIC_W,PIC_H);
    wire at_tail=hud && contains_pixel(x,y,TAIL_X,TAIL_Y,TAIL_W,TAIL_H);
    wire at_manual=hud && contains_pixel(x,y,MANUAL_X,MANUAL_Y,MANUAL_W,MANUAL_H);
    wire at_auto=hud && contains_pixel(x,y,AUTO_X,AUTO_Y,AUTO_W,AUTO_H);
    wire at_light=hud && contains_pixel(x,y,LIGHT_X,LIGHT_Y,LIGHT_W,LIGHT_H);
    wire at_light_a=hud && brightness_auto && contains_pixel(x,y,LIGHT_A_X,LIGHT_A_Y,LIGHT_A_W,LIGHT_A_H);
    wire at_light_m=hud && !brightness_auto && contains_pixel(x,y,LIGHT_M_X,LIGHT_M_Y,LIGHT_M_W,LIGHT_M_H);
    wire at_contrast=hud && contains_pixel(x,y,CONTRAST_X,CONTRAST_Y,CONTRAST_W,CONTRAST_H);
    wire at_volume=volume && contains_pixel(x,y,VOLUME_X,VOLUME_Y,VOLUME_W,VOLUME_H);
    wire at_temp=hud && contains_pixel(x,y,TEMP_X,TEMP_Y,TEMP_W,TEMP_H);
    wire at_hum=hud && contains_pixel(x,y,HUM_X,HUM_Y,HUM_W,HUM_H);
    wire at_title=hud && theme==2'd1 && contains_pixel(x,y,TITLE_X,TITLE_Y,TITLE_W,TITLE_H);
    wire [27:0] layout=
        ({28{at_res}} & sprite_layout(RES_X,RES_Y,RES_STRIDE,RES_BASE)) |
        ({28{at_pic}} & sprite_layout(PIC_X,PIC_Y,PIC_STRIDE,PIC_BASE)) |
        ({28{at_tail}} & sprite_layout(TAIL_X,TAIL_Y,TAIL_STRIDE,TAIL_BASE)) |
        ({28{at_manual}} & sprite_layout(MANUAL_X,MANUAL_Y,MANUAL_STRIDE,MANUAL_BASE)) |
        ({28{at_auto}} & sprite_layout(AUTO_X,AUTO_Y,AUTO_STRIDE,AUTO_BASE)) |
        ({28{at_light}} & sprite_layout(LIGHT_X,LIGHT_Y,LIGHT_STRIDE,LIGHT_BASE)) |
        ({28{at_light_a}} & sprite_layout(LIGHT_A_X,LIGHT_A_Y,LIGHT_A_STRIDE,LIGHT_A_BASE)) |
        ({28{at_light_m}} & sprite_layout(LIGHT_M_X,LIGHT_M_Y,LIGHT_M_STRIDE,LIGHT_M_BASE)) |
        ({28{at_contrast}} & sprite_layout(CONTRAST_X,CONTRAST_Y,CONTRAST_STRIDE,CONTRAST_BASE)) |
        ({28{at_volume}} & sprite_layout(VOLUME_X,VOLUME_Y,VOLUME_STRIDE,VOLUME_BASE)) |
        ({28{at_temp}} & sprite_layout(TEMP_X,TEMP_Y,TEMP_STRIDE,TEMP_BASE)) |
        ({28{at_hum}} & sprite_layout(HUM_X,HUM_Y,HUM_STRIDE,HUM_BASE)) |
        ({28{at_title}} & sprite_layout(TITLE_X,TITLE_Y,TITLE_STRIDE,TITLE_BASE));
    wire draw=at_res || at_pic || at_tail || at_manual || at_auto || at_light || at_light_a || at_light_m || at_contrast || at_volume || at_temp || at_hum || at_title;
    wire selected_text=(at_manual && carousel_manual) || (at_auto && !carousel_manual) ||
                       ((at_light || at_light_a || at_light_m) && !contrast) ||
                       (at_contrast && contrast);
    wire [2:0] sprite_color=at_title ? GOLD:selected_text ? SELECTED:LABEL;
    reg [2:0] color;
    reg symbol,show_symbol;
    reg [3:0] symbol_id,symbol_origin,symbol_y;
    always @* begin
        color=sprite_color;
        symbol=1'b0;
        show_symbol=1'b1;
        symbol_id=4'd0;
        symbol_origin=4'd0;symbol_y=4'd0;
        if (volume && x>=726 && x<774 && y>=106 && y<122) begin
                color=GOLD;symbol=1'b1;
                symbol_y=y[3:0]-4'd10;
                if (x<738) begin symbol_origin=4'd6;symbol_id=volume_digits[11:8];show_symbol=volume_digits[11:8]!=0;end
                else if (x<750) begin symbol_origin=4'd2;symbol_id=volume_digits[7:4];show_symbol=volume_digits[11:4]!=0;end
                else if (x<762) begin symbol_origin=4'd14;symbol_id=volume_digits[3:0];end
                else begin symbol_origin=4'd10;symbol_id=PERCENT;end
        end else if (hud && x<320 && y>=30 && y<46) begin
                    color=GOLD;symbol=1'b1;symbol_y=y[3:0]-4'd14;
                    if ((x>=89 && x<129)||(x>=145 && x<185)) begin
                        symbol_origin=(x>=145 ? 4'd0:4'd8)+{resolution_digit,3'b000}+{resolution_digit,1'b0};
                        symbol_id=size_valid ? dim_digit:DASH;
                        show_symbol=size_valid ? dim_shown:resolution_digit==2'd3;
                    end else if (x>=131 && x<143) begin
                        symbol_origin=4'd3;symbol_id=TIMES;
                    end else if (x>=273 && x<285) begin
                        symbol_origin=4'd1;symbol_id={2'd0,theme}+4'd1;
                    end else show_symbol=1'b0;
        end else if (hud && x>=744 && x<768 && y>=62 && y<78) begin
                    color=GOLD;symbol=1'b1;symbol_y=y[3:0]-4'd14;
                    if(x<756) begin symbol_origin=4'd8;symbol_id=level_tens;show_symbol=level_tens!=0;end
                    else begin symbol_origin=4'd4;symbol_id=level_units;end
        end else if (hud && y>=577 && y<593) begin
                symbol=1'b1;symbol_y=y[3:0]-4'd1;
                if (x>=348 && x<433) begin
                    color=TEMP_INK;
                    if (x<360) begin symbol_origin=4'd12;symbol_id=env[32] ? DASH:env[31:28];show_symbol=env[33] && (env[32] || env[31:28]!=0);end
                    else if (x<372) begin symbol_origin=4'd8;symbol_id=env[33] ? env[27:24]:DASH;show_symbol=!env[33] || env[31:24]!=0;end
                    else if (x<384) begin symbol_origin=4'd4;symbol_id=env[33] ? env[23:20]:DASH;end
                    else if (x<391) begin symbol_origin=4'd13;symbol_id=DOT;end
                    else if (x<403) begin symbol_origin=4'd7;symbol_id=env[33] ? env[19:16]:DASH;end
                    else if (x>=411 && x<422) begin symbol_origin=4'd11;symbol_id=DEGREE;end
                    else if (x>=422 && x<433) begin symbol_origin=4'd6;symbol_id=CELSIUS;end
                    else show_symbol=1'b0;
                end else if (x>=532 && x<608) begin
                    color=HUM_INK;
                    if (x<544) begin symbol_origin=4'd4;symbol_id=env[15:12];show_symbol=env[33] && env[15:12]!=0;end
                    else if (x<556) begin symbol_origin=4'd0;symbol_id=env[33] ? env[11:8]:DASH;show_symbol=!env[33] || env[15:8]!=0;end
                    else if (x<568) begin symbol_origin=4'd12;symbol_id=env[33] ? env[7:4]:DASH;end
                    else if (x<575) begin symbol_origin=4'd5;symbol_id=DOT;end
                    else if (x<587) begin symbol_origin=4'd15;symbol_id=env[33] ? env[3:0]:DASH;end
                    else if (x>=595 && x<608) begin symbol_origin=4'd3;symbol_id=PERCENT;end
                    else show_symbol=1'b0;
                end else show_symbol=1'b0;
        end
    end
    wire [3:0] symbol_x=x[3:0]-symbol_origin;

    // Register the selected rectangle before the shared address arithmetic.
    // A power-of-two row stride lets the row and column group concatenate.
    reg [27:0] layout1;
    reg [6:0] pixel_x1;
    reg [4:0] pixel_y1;
    reg [11:0] number1;
    reg number_mode1;
    reg [1:0] lane2;
    reg draw1,draw2;
    reg [2:0] color1;
    reg [23:0] ink,ink2;
    reg signed [6:0] dr2,dg2,db2;
    wire [6:0] dx=pixel_x1-layout1[14:8];
    wire [4:0] dy=pixel_y1-layout1[7:3];
    reg [9:0] byte_offset;
    always @* begin
        case(layout1[2:0])
            2:byte_offset={3'd0,dy,dx[3:2]};
            3:byte_offset={2'd0,dy,dx[4:2]};
            4:byte_offset={1'd0,dy,dx[5:2]};
            default:byte_offset={dy,dx[6:2]};
        endcase
    end
    wire [12:0] sprite_addr=layout1[27:15]+{3'd0,byte_offset};
    wire [12:0] addr=number_mode1 ? {3'd0,number1[11:2]}:sprite_addr;
    wire [7:0] word;
    hud_coverage_rom coverage_rom(.clk(clk),.addr(addr),.word(word));
    always @* begin
        case(color1)
            SELECTED:ink=24'h243B30;
            GOLD:ink=24'hF1DBA9;
            TEMP_INK:ink=24'hB4DFA8;
            HUM_INK:ink=24'hA7DBE7;
            default:ink=24'hE2EDE5;
        endcase
    end
    function [5:0] mix_edge;
        input [5:0] bg;
        input signed [6:0] diff;
        input quarter;
        reg signed [6:0] weighted;
        begin
            weighted=quarter ? diff>>>2:diff>>>1;
            mix_edge=bg+weighted[5:0];
        end
    endfunction
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            layout1<=0;pixel_x1<=0;pixel_y1<=0;number1<=0;number_mode1<=0;
            lane2<=0;draw1<=0;draw2<=0;color1<=0;
            ink2<=0;dr2<=0;dg2<=0;db2<=0;
        end else begin
            layout1<=layout;pixel_x1<=x[6:0];pixel_y1<=y[4:0];
            number1<={symbol_id,symbol_y,symbol_x};number_mode1<=!draw && symbol && show_symbol;
            lane2<=number_mode1 ? number1[1:0]:dx[1:0];
            draw1<=draw || (symbol && show_symbol);
            draw2<=draw1;color1<=draw ? sprite_color:color;
            ink2<=ink;
            dr2<=$signed({1'b0,ink[23:18]})-$signed({1'b0,fill1[23:18]});
            dg2<=$signed({1'b0,ink[15:10]})-$signed({1'b0,fill1[15:10]});
            db2<=$signed({1'b0,ink[7:2]})-$signed({1'b0,fill1[7:2]});
        end
    end
    reg [1:0] coverage;
    always @* begin
        case(lane2)
            0:coverage=word[7:6];
            1:coverage=word[5:4];
            2:coverage=word[3:2];
            default:coverage=word[1:0];
        endcase
        rgb=coverage==2'd3 ? ink2:{
            mix_edge(fill2[23:18],dr2,coverage[0]),fill2[17:16],
            mix_edge(fill2[15:10],dg2,coverage[0]),fill2[9:8],
            mix_edge(fill2[7:2],db2,coverage[0]),fill2[1:0]};
    end
    assign hit=draw2 && coverage!=0;
endmodule

// BEGIN GENERATED HUD COVERAGE ROM
// Generated by _script_logs/make_hud_coverage.py. One byte stores four 2-bit pixels.
module hud_coverage_rom(input wire clk,input wire [12:0] addr,output reg [7:0] word);
    wire [2:0] bank=addr[12:10];
    reg [2:0] bank_q;
    wire [8:0] q0,q1,q2,q3,q4;
    always @(posedge clk) bank_q<=bank;
    always @* begin
        case(bank_q)
            3'd0: word=q0[7:0];
            3'd1: word=q1[7:0];
            3'd2: word=q2[7:0];
            3'd3: word=q3[7:0];
            3'd4: word=q4[7:0];
            default: word=8'd0;
        endcase
    end
    EG_PHY_BRAM #(
        .MODE("SP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),
        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
        .CSA0("1"),.CSA1("1"),.CSA2("1"),
        .INIT_00(256'h00FEFFBF00FE3FBE00FE0B7F00FD017F00FC823F00F8FF1F00F0FF0B0080FF01),
        .INIT_01(256'h000000000040FF0200E0FF0F00F4FF2F00FC823F00FD407F00BEE07F00BEFCBF),
        .INIT_02(256'h00003F0000003F0000003F090000BF2F0000FF3F0000FF0B0000BF0000000000),
        .INIT_03(256'h0000000000FCFF2F00FCFF2F00E8FF1A00003F0000003F0000003F0000003F00),
        .INIT_04(256'h00F00F0000F4070000F4030000F8030000F8070E00F4FF2F00E0FF1F0040FF02),
        .INIT_05(256'h0000000000FCFF2F00FCFF3F00FCFF2F0000F40B0000FD020040FF0000C03F00),
        .INIT_06(256'h00E0FF0300D0FF0300F00B0000F4030000F4030400F0FF1F00E0FF1F0040FF0B),
        .INIT_07(256'h000000000040FE2F00E0FF3F00F8FF2F00FC020000FC000000FC020000F8AF02),
        .INIT_08(256'h00E0C71F00E0E70B00E0FB0300E0FF0100E0FF0000E07F0000E02F0000000000),
        .INIT_09(256'h0000000000E0070000E0070000F55B5500FFFFFF00FFFFBF00F55B7F00E0473F),
        .INIT_0A(256'h00F4FF1F00E0FF1F0040FA1F0000C01F0000C01F00F4FF1F00F4FF1F00F4FF1F),
        .INIT_0B(256'h000000000000FE1F00D0FF2F00F4FF1F00F8070000FC010000FC020000FC5B05),
        .INIT_0C(256'h00F0FFFF00D0FFFF0000B9FE000000BE0000807F00D0FF2F00D0FF0B00D0BF01),
        .INIT_0D(256'h000000000000FE0700C0FF2F00F0FF7F00F407BF00F403FD00F403FD00F45BFE),
        .INIT_0E(256'h00C01F0000E00F0000F0070000F8030000FCFF3F00FCFF3F00FCFF3F00000000),
        .INIT_0F(256'h000000000000E00B0000F4070000FC030000FD010000FE0000007F0000803F00),
        .INIT_10(256'h00D0FF0300D0FF0F00F4E71F00FC813F00FC413F00F8EB2F00F4FF0F0090FF02),
        .INIT_11(256'h000000000080FF0600F4FF1F00FCEB3F00FC403F00FC403F00FCC72F00F4FF0F),
        .INIT_12(256'h00FCFF3F00FC967F00FC017F00FC017F00F8433F00F4FF3F00E0FF0F0040FF02),
        .INIT_13(256'h000000000000F92F0080FF2F00E0FF1F00F40B0000F8020000FCBA0100FCFF1F),
        .INIT_15(256'h000000000000B8000000FC000000B80000000000000000000000000000000000),
        .INIT_17(256'h000000000000FE020000FF030000000000000000000000000000000000000000),
        .INIT_18(256'h0000FF2F0080F73C00D0F32E00E0D00F00000000000000000000000000000000),
        .INIT_19(256'h0000000000C01F2C00E03E1F00F07C0B00E0FF030080FB01000074000000BD0B),
        .INIT_1B(256'h000000000080030B0080CF0B0000FE020000FC000000FE030080CF0F00800307),
        .INIT_1C(256'h0000FF0300408B07004047070040EF030000FD01000000000000000000000000),
        .INIT_1D(256'h0000000000000000000000000000000000000000000000000000000000006400),
        .INIT_1E(256'h0000D00300F0FE0100E07F000000000000000000000000000000000000000000),
        .INIT_1F(256'h0000000000E07F0000F0FE010000D0030000C0070000C0070000C0070000C003),
        .GSR("DISABLE")
    ) rom_0(
        .clka(clk),.addra({addr[9:0],3'b111}),.doa(q0),
        .clkb(1'b0),.addrb(13'd0),.dob(),
        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b000),
        .cea(bank==3'd0),.ceb(1'b0),.ocea(1'b1),.oceb(1'b0),
        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0)
    );
    EG_PHY_BRAM #(
        .MODE("SP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),
        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
        .CSA0("1"),.CSA1("1"),.CSA2("1"),
        .INIT_00(256'h0000000000C00B00C0D1010B003CBC00000000000040070040D1010B00383800),
        .INIT_01(256'h00000000FDFFFFBFFEFFF1FF000FE00000000000FDFFFFBFE9FAA16B002FF000),
        .INIT_02(256'h00000000F87C7D3E3CDFEF7CE001000F0000000034141F387CEFEA758007C003),
        .INIT_03(256'h0000000040E0AF02F9FBEEBF7F5555FD00000000E0F5FF0FB4D7DE3DFD00007F),
        .INIT_04(256'h00000000FDBFFE7FD4E57D5780ABBE0600000000D07D5F07FFFFFEFF89FFFF2B),
        .INIT_05(256'h0000000004C64310FEEFE2BF8002B800000000003DFFFFFDC0D02D0780017800),
        .INIT_06(256'h00000000FEFFFFFFC0C0070F4002F00000000000FEFFFFBFFEEFF3FF4002F400),
        .INIT_07(256'h0000000000C00300C0002F3D00AF870B0000000000C00300C0400F1F4003D001),
        .INIT_08(256'h0000000000C00300C00074700054013D0000000000C00300C000BCFC00FF077F),
        .INIT_09(256'h00000000A9BEAA0F003C800BF8FFFFFF00000000003C8007003C400650555555),
        .INIT_0A(256'h0000000040DFE0BA003C800B78A93EF000000000FEFFFF3F003C800BB855BEFA),
        .INIT_0B(256'h00000000F0FFFF7FFEFFFF0B78BCF8F70000000090DBF5F5013C800B78FEFFF0),
        .INIT_0C(256'h00000000F0AAAB0A0000800B78E01FF500000000F0555715FDFFFF0B78F46EFF),
        .INIT_0D(256'h00000000A040033D00FEFF0BF85BFDFF00000000F0FFFF2F0000800BF8FFFEF6),
        .INIT_0E(256'h00000000FCFFFF7F001F400F78A095F100000000F8FFFF7F00FFFF0B78F03FF4),
        .INIT_0F(256'h000000007800F702001F002F78FC5BF0000000007C007F00001F000F78A4FFF3),
        .INIT_10(256'h00000000E02F03FD011F00F8F8FFFFFF00000000F43FD37F001F007DF8BEAAFA),
        .INIT_11(256'hE0C2F300F8C0F32A74C0F37F00C053150000000000000350001E0070745555F5),
        .INIT_12(256'h40C3E30000C7E36A00CFE37FFDFF3F7DFEFF3F3C00D4F33E00FFF33F40DFF315),
        .INIT_13(256'h0000000000000000000000000080031A2DF4C73FFDFED325F4DED300C0C2D300),
        .INIT_14(256'hA0FA431FFDFF8F1F00FCFE3FFCFFFF2F00E0411F0000400F00BC000064550500),
        .INIT_15(256'hF0FFDFFFFDFA8A1FFDFFFF3F54F5AB1AF0FF471FFDFF8F1F54FDFF3FFCFFFF2F),
        .INIT_16(256'hFCFFFFFFFCF0FDFFBDFDABAAFCFFFF2FE00FFFFFFDF0FC1FFDFF010000E00200),
        .INIT_17(256'hFCFDFF2FFCF0806FBDFCFFFFA8FAAB1AFCFF5F1FFCF0FDFF7DFCFFFFFCFFFF2F),
        .INIT_18(256'hFCBDFFFFFDF0841FBDFCFD1FFFFFFFBFFCBCFFFFFDF0801FBDFCD81F00E00200),
        .INIT_19(256'hFFFFFF1FFCE0FE1FBDF82F7FFFFFFFBFFFFFFFFFFDF0FD1FBDF87F2FFFFFFFFF),
        .INIT_1A(256'hE0FF471FFCEADF2FFCFAFFBF00E0570054FF551FFCD0FB1FBDF0FFBF00E00200),
        .INIT_1B(256'hFD027FFFF43F2F01F8CF070000C0FF00FEDBFFFFF8BF7F0FFCFFEF3F00D0FF01),
        .INIT_1C(256'h540000380019000D00F00000000028002400296940150600504600000000AA00),
        .INIT_1D(256'hF4FEBF3C00BF547D01F0F0FF90AAFEAAFCFFBF3C003E001E00F0A0AA00007C00),
        .INIT_1E(256'hD07B9FFFF0C257BFF9FF1F00D05655F5F4757DFFC0F7F9FFA7FA5A55D0FFFFFF),
        .INIT_1F(256'hE9FFAB3C2E407EFB74F0F8FFD2ABAAFAFEFFFF3CFD405FBBB4F50500D00200F0),
        .GSR("DISABLE")
    ) rom_1(
        .clka(clk),.addra({addr[9:0],3'b111}),.doa(q1),
        .clkb(1'b0),.addrb(13'd0),.dob(),
        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b000),
        .cea(bank==3'd1),.ceb(1'b0),.ocea(1'b1),.oceb(1'b0),
        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0)
    );
    EG_PHY_BRAM #(
        .MODE("SP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),
        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
        .CSA0("1"),.CSA1("1"),.CSA2("1"),
        .INIT_00(256'hFF74FDBFE0C7F7FFB6F00078D00200F0E4BB5F3F84C057D7B5F0F8FFD3FFFFFF),
        .INIT_01(256'hF8FEBE7C00FD4307B4D0C2F3D0FFFFFFFDFFFFFF81EFF7FFB6E081F6D00200F0),
        .INIT_02(256'hF8FF7F3C3CC0FBFFB7C0F7DBD10200F07878743C24E0A71BB4D0E3D1D0FFFFFF),
        .INIT_03(256'hB8BD793CBCEA430BF02A7F54D1FFFFFF78B9793C3CC093EFF740FFFFD30200F0),
        .INIT_04(256'h740074F44055400740152400D00100E0F8FF7FFCF4FF420BE03F7C00D0FFFFFF),
        .INIT_05(256'h000000001500000055F95505AAEAAB6A000000000000000000B0000000C00300),
        .INIT_06(256'h00000000FC000080FFFFFF1FFFFFFF7F000000007F000080FFFFFF1FFFFFFFBF),
        .INIT_07(256'h00000000F0030040FFFFFF2FF0FFFF0700000000F4020000F567AF2FF0FFFF07),
        .INIT_08(256'h00000000D00B0000F0AB5F2FF0FFFF0700000000E0070040FFFFFF2FF0FFFF07),
        .INIT_09(256'h00000000C00F0000E0FF4F2FFFFFFF7F00000000C00F0000F0FF4F2FFAFFFF2B),
        .INIT_0A(256'h00000000C00F0000FCFFFF2F3FFF7F3E00000000C00F0000FCFFFF2FFFFFFF7F),
        .INIT_0B(256'h00000000E0070000E0EF07BF1F3FFD0000000000D00B0000F89B6F3F1DFFBF00),
        .INIT_0C(256'h00000000F8010040FFFFFFFFFF3FF0BF00000000F0030040E5FF17BFBF3FFC5B),
        .INIT_0D(256'h000000003F000000040050040000000400000000FD000000FF46FF3DFD1F803F),
        .INIT_0E(256'h0000000000008006801FFF2F00C01F000000000000000000801F000000C00F00),
        .INIT_0F(256'h000000000000F4C2FFFFFF3FFCFFFF7F000000000000F047955FFF3FFCFFFF7F),
        .INIT_10(256'h000000000000BDC0EFFFA666FC55557F000000000000FCC0FFFF0000FCFFFF7F),
        .INIT_11(256'h0000000000003FC04FDFFFBFFCFFFF7F0000000000007FC04FDFFFBFFCFFFF7F),
        .INIT_12(256'h0000000000403FC04F2FFE0FFC55557F0000000000003FC04F5FE91FFC56557F),
        .INIT_13(256'h0000000000003FC00FBF5F2FFCFFFF7F0000000000403FC04F2FFF1FFCFFFF7F),
        .INIT_14(256'h0000000000007E801FFEFFBFFCAAAA7F0000000000003FC00FFFBF7FFC55557F),
        .INIT_15(256'h000000000000FC41FFFA4315FCFFFF7F000000000000FD80FFFFFF3FFCFFFF7F),
        .INIT_16(256'h000000000000D00B0000000054000015000000000000F403FEF10100FC55557F),
        .INIT_17(256'h000000000000A001E0C7FF0BFFFFFF2F0000000000000000E007000059550100),
        .INIT_18(256'h000000000000BDF0FFFFFF0F95FEFB1F000000000000FC51E5D7FF4FFFFFFF2F),
        .INIT_19(256'h0000000000402FF0FBBFA959FFFFFF2F0000000000003FF0FF3F000000FC0100),
        .INIT_1A(256'h0000000000C00FF0D3F7FF2FFFFFFF1F0000000000C01FF0D3F7FF6FFFFFFF2F),
        .INIT_1B(256'h0000000000D00FF0D38BFF93AAFEABAA0000000000C00FF0D357FA0700FC0100),
        .INIT_1C(256'h0000000000C00FF0C3EFD7DBFFFFFFFF0000000000D00FF0D3CBFFD7FFFFFFFF),
        .INIT_1D(256'h0000000000801FE087FFFF2F00FC01000000000000C00FF0C3FFEF5F55FD5615),
        .INIT_1E(256'h0000000000007FD0BFFE500500F4FF000000000000403FE0FFFFFF0F00FCFF00),
        .INIT_1F(256'h000000000000F4020000000000000000000000000000FD807F7C000000E0FF00),
        .GSR("DISABLE")
    ) rom_2(
        .clka(clk),.addra({addr[9:0],3'b111}),.doa(q2),
        .clkb(1'b0),.addrb(13'd0),.dob(),
        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b000),
        .cea(bank==3'd2),.ceb(1'b0),.ocea(1'b1),.oceb(1'b0),
        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0)
    );
    EG_PHY_BRAM #(
        .MODE("SP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),
        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
        .CSA0("1"),.CSA1("1"),.CSA2("1"),
        .INIT_00(256'h0000000000F0010000F00118B80000000000000000D0010000E0000074000000),
        .INIT_01(256'h00000000FDBFFF3F2DF00118B955FD7F00000000FEFFFF2F04F001187400FC7F),
        .INIT_02(256'h00000000FDFFFF3FF0F2A95EFEAA193C00000000400B2D3DB4F00198FFFF1F14),
        .INIT_03(256'h0000000040AF2E3C40FF5519B8E0720F00000000E9AFBF3FD0FBFE1F7440242E),
        .INIT_04(256'h00000000405B2D3D00F00118B8BCF0020000000040FF2F3D00F80118B8F4F107),
        .INIT_05(256'h00000000D0AFBF3D0DF00118B814F00300000000E0FFFF3E00F00118783CF001),
        .INIT_06(256'h0000000000FD07780DF0FD1F78000E1F00000000404F1F3C0EF06D18B800EC0B),
        .INIT_07(256'h00000000FE9FFFFBF9FF002DF47F00B80000000050FE1BF05DF5D12FB4100D7D),
        .INIT_08(256'hD0FFFF0700C002004055550100400100000000006C01E4DBA01A0000D03F0010),
        .INIT_09(256'hD4FFFF1B69BFBE6AD0FFFF07000FB400D0FFFF07FCFFFF2FD0FFFF07FCFFFF3F),
        .INIT_0A(256'hD0ABAB0BF0FFFF0FD0FFFF0B90AAAA06D5FFFF5B55555555FFFFFFFFFFFFFFFF),
        .INIT_0B(256'hF8EBEB2FF000400FD0FFFF07F0FFFF0BD0FFFF0BF0AAAA0BD0FFFF0BF000400B),
        .INIT_0C(256'h0080000000000024FEFFFFBFF055550BFEFFFFFFF0FFFF0FF8FFFF3FF0AAAA0B),
        .INIT_0D(256'h40071E1EF4FF1F10FDFFFF1FF4AA9F07FEFFFF1FF4AA9F1F00D00100F4FF1F3E),
        .INIT_0E(256'h40FF1F1E60001D0140AB1F1EF4FF5F0FE9AFBF1FF4FF1F7FFDFFFF1FB4001EB8),
        .INIT_0F(256'h801F0F3C3CCF3C1EE0AFBF2D3CCF3C0FE0FFFF2EFCFF3F0F40571E1EFCFF3F05),
        .INIT_10(256'h6C01E4A755555528FE6FFFFBFFFFFF7E90FE1BB8BEEFBE3D00FD033C3CCF3C2D),
        .INIT_11(256'hFDFFFF1F7C559E07FEFFFF1FBCAA9F1F00D00100F8FF1F3D0080000000000014),
        .INIT_12(256'h40AB1F1EFCFF5F1FE9AFBF1F7C551E7FFDFFFF1F7C552EB840071E1EF8FF1F00),
        .INIT_13(256'hE0AFBF2D7CCB2D1FE0FFFF2E2ECB7C0F40571E1E0ECB740440FF1F1EB8DB1E01),
        .INIT_14(256'hFE6FFFFBFFFFFF7C90FE1BB8A9EF6A3C00FD033C90CB093D801F0F3CF4CB1F2E),
        .INIT_15(256'h0000000000000000000000000000000000000000000000006C01E4A755551524),
        .INIT_16(256'h0000000000B07800000000000000000000000000000000000000000000B43800),
        .INIT_17(256'h0000000000F47D000000040000000000000000002E0000000000000000F4BD00),
        .INIT_18(256'h0000000000BC3E0005801F1000800778740000402FF401000004000000F0F600),
        .INIT_19(256'h00000000007D2FC0FFDB0F7D00E0877EBD0000002FF8010040FF160000D0F702),
        .INIT_1A(256'h00000000006F0FD0FFFF533F00C0FB3EFC0000E07FB9000040FFFF6B00C0DB03),
        .INIT_1B(256'h0000000040CF0BC0037DF40F00C0FF7DF60200F0FFFF06000094FEFF0040DF0B),
        .INIT_1C(256'h00000000C0DB03C0933EB8000040EFFFD70B0050FDFF07000000BC190000AF0F),
        .INIT_1D(256'h00000000D0F302C0D3FFB6400214EFFFBF1E00FDBF7D0000F46F7D0000007E2F),
        .INIT_1E(256'h00000000F0F600C0E7FFB7E007FDEFEBBF1400FEFFFF2B00FDFFFF160000BC3E),
        .INIT_1F(256'h00000000F4BC00C0FFFFBEF002F8FFFFFA0100107EFE3F00FC95FEFF2F00F8BD),
        .GSR("DISABLE")
    ) rom_3(
        .clka(clk),.addra({addr[9:0],3'b111}),.doa(q3),
        .clkb(1'b0),.addrb(13'd0),.dob(),
        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b000),
        .cea(bank==3'd3),.ceb(1'b0),.ocea(1'b1),.oceb(1'b0),
        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0)
    );
    EG_PHY_BRAM #(
        .MODE("SP8K"),.DATA_WIDTH_A("9"),.DATA_WIDTH_B("9"),
        .REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
        .CSA0("1"),.CSA1("1"),.CSA2("1"),
        .INIT_00(256'h00000000BC3D00C0F7FFBFA400F0FFFDE70300802FF80500F8F47FD41F00F0FA),
        .INIT_01(256'h00000000BC3D00C0F3FFBF0D00F0F2AEC20B00F4FFFF0200F8FCBA7F0F00F0FA),
        .INIT_02(256'h00000000F4BC00C0D3FFB72C00D0F7FFD32F00FEFEFF0700F850F89F0B00F4BD),
        .INIT_03(256'h00000000F0F600C083FFB63C00D03FFEE37EE47F7CBC1F00F8F4BBAE0B00BC3E),
        .INIT_04(256'h00000000D0F302D0F3FFF17800C0AFEFE3F2FD1FF83FBD00F4FCF9AF0B007D2F),
        .INIT_05(256'h00000000C0DB03D0F7FDF7F401C0DFDFD7429401F47FF402F425F88A0B006F0F),
        .INIT_06(256'h0000000040CF0BD0137CFFF003E0BF6FEF0300E0003C800FF012B4C00B40DF0B),
        .INIT_07(256'h00000000006F0FD02B3CFDF143FEFA3FFD0300E0013C0004F03F748007C0DB03),
        .INIT_08(256'h00000000007D2FD03F3CF0F0D0FF903FE40700E0AF3F0000D01F004003D0F702),
        .INIT_09(256'h0000000000BC3EC00B14A00040150028C00300E0FF1F0000C00B000000F0F600),
        .INIT_0A(256'h0000000000F4BD40030000000000000080010040BA0200000001000000F4BD00),
        .INIT_0B(256'h0000000000B06800000000000000000000000000000000000000000000A43800),
        .GSR("DISABLE")
    ) rom_4(
        .clka(clk),.addra({addr[9:0],3'b111}),.doa(q4),
        .clkb(1'b0),.addrb(13'd0),.dob(),
        .dia(9'd0),.dib(9'd0),.csa(3'b111),.csb(3'b000),
        .cea(bank==3'd4),.ceb(1'b0),.ocea(1'b1),.oceb(1'b0),
        .wea(1'b0),.web(1'b0),.rsta(1'b0),.rstb(1'b0)
    );
endmodule
// END GENERATED HUD COVERAGE ROM

// 101-a3 compact native glyphs, one existing BRAM32K.
// Constant labels, addressed directly from ports,8 bits wide,1-cycle read.
module hud_label_rom #(parameter HELP_META=0)(input wire clk,input wire [8:0] addr,output wire [7:0] code,input wire [9:0] volume_addr,input wire volume_enable,output wire [15:0] volume_glyph,
 input wire help_on,input wire [7:0] help_id,output wire [22:0] help_meta);
wire [15:0] glyph;assign code=glyph[7:0];
assign help_meta={volume_glyph[6:0],glyph};
wire [10:0] read_a=(HELP_META && help_on) ? {2'b01,help_id,1'b0}:{2'd0,addr};
wire [10:0] read_b=(HELP_META && help_on) ? {2'b01,help_id,1'b1}:{1'b1,volume_addr};
EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),.REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
.INIT_00(256'h00000000000000000000001A0036000000000000002B0000000000000000002A),
.INIT_01(256'h0000003D00000038000000000000001A0037000000000000003C003B00000038),
.INIT_02(256'h0000000000000000000000000000000000000000000000000000000D000C000B),
.INIT_03(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_04(256'h00000000000000000000000000000000000000000000000000160015001C001B),
.INIT_05(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_06(256'h0000000000000000000000000000000000000000000000000016001500000017),
.INIT_07(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_08(256'h00000000000000000000000000000000000000000021001C00000020001A0019),
.INIT_09(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_0A(256'h0000000000000000000000000000000000000000000000000000001A001F001E),
.INIT_0B(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_0C(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_0D(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_0E(256'h0000000000000000000000000000002700260025002400290016001500000018),
.INIT_0F(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_10(256'h000000000000000000000000000000000000000000000012000000110010000F),
.INIT_11(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_12(256'h0000000000000000000000000000000000000000000000000016001500140013),
.INIT_13(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_14(256'h00000000000000000000000000000000000000000000000000230022001C001D),
.INIT_15(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_16(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_17(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_18(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_19(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_1A(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_1B(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_1C(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_1D(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_1E(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_1F(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_20(256'h0021A43B0022E83A0023503A0024203A0022141A00205C1B0024883A0024F418),
.INIT_21(256'h0049B84F003BC40F0046E42E0023B45B001FEC1B0021383B0020CC1B00227C3B),
.INIT_22(256'h00313C110043C42F0040402F00407C2F0042982F0040F42F00517D0D0046042E),
.INIT_23(256'h0029001200294C1200000000003600100033341100349C1100301C11002C7811),
.INIT_24(256'h004C284D000000000025A813000000000032A41100340C11002EF8320029E012),
.INIT_25(256'h004BA00B0044702F0043882F0044E82F003C040F003B440F004F584D004ACC2D),
.INIT_26(256'h003AC031003A7C3100345411002BE8110030F4110000000000277C130050180A),
.INIT_27(256'h002558130040003000396C31003574110030AC11002A78120000000000272C13),
.INIT_28(256'h000000000027CC130034E411003A38310028B412002B5811002E6C1100321DAF),
.INIT_29(256'h002FD41100496D4F0025F8130039B03100325C110038E8100029981200375031),
.INIT_2A(256'h0036C831002E24110044240200281C13002A2C120033C411002F8C11002B1011),
.INIT_2B(256'h00368431002D9432002DE01100496590002644130038201000286C1200392831),
.INIT_2C(256'h0032EC1100318411002F4411002B1011002FD41100514CAC0026DC130039F431),
.INIT_2D(256'h004E700B004D500B004F000B004E100B004C900B00000000004CF00B0050982A),
.INIT_2E(256'h00269013003214110038A410002D501100352C110031CC1100000000004FEC0A),
.INIT_2F(256'h004B6C0C0030641100386010002CC011002EB411002AC412002BA01100514CAD),
.INIT_30(256'h000B1069004F300B004C600B00337C11002D0811002C30110037D831002E2411),
.INIT_31(256'h00000000004E400B00513829004C000B000000000048380D0046400D00000000),
.INIT_32(256'h00000000000B10C6004F300B004C600B00000000004E400B00513829004ED00B),
.INIT_33(256'h0045D00D0047900D0042240E003B840F004A642D00506C2B0043102F003C440F),
.INIT_34(256'h004B002D003B840F004A642D0050646D003644100041A82F0049842E00486C2E),
.INIT_35(256'h0042D42F003CC40F0044B00E0041340E0045280D004DDC2C0050402B0041E80E),
.INIT_36(256'h0045280D004DDC2C004FB44D0046780D0047580D00494C2E004A982D0044342F),
.INIT_37(256'h004B342D0048DC2E004DAC2C0044040E0042600E003C840F0044B00E0041340E),
.INIT_38(256'h0049F42E004A2C2E0043500E0045600D0045980D0050BC4B0050E06C0007E0E8),
.INIT_39(256'h004F884D0048000D0041700E0051048D0047C80D0048A42E004D7C2C004BCC2C),
.INIT_3A(256'h0040BC0E0049142E004E9C2C005174890013782D0013440D0013AC2D004CBC2C),
.INIT_3B(256'h003798100051B40F0035BC1000371010003B080F0046A84F004D184D0047200D),
.INIT_3C(256'h00540C0F0053CC0F00538012005334120052E81200529C120052501200000000),
.INIT_3D(256'h00000000000000000000000000000000000000000000000000548C0F00544C0F),
.INIT_3E(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_3F(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_40(256'h7FF87FF87FF97FF87FF803F800F8007800180008000000000000000000000000),
.INIT_41(256'h0000000000000000000000080018007800F803F87FF87FF87FF97FF87FF87FF8),
.INIT_42(256'h6000C00080000000000000000000000000000000000000000000000000000000),
.INIT_43(256'h0000000000000000000000000000000000000000000000008000C00060006000),
.INIT_44(256'h7FF87FF87FF97FF87FF803F800F8007800180008000000000000000000000000),
.INIT_45(256'h0000000000000000000000080018007800F803F87FF87FF87FF97FF87FF87FF8),
.INIT_46(256'h6180C180830003000E000C000000000000000000000000000000000000000000),
.INIT_47(256'h0000000000000000000000000000000000000C000E0003008300C18061806180),
.INIT_48(256'h7FF87FF87FF97FF87FF803F800F8007800180008000000000000000000000000),
.INIT_49(256'h0000000000000000000000080018007800F803F87FF87FF87FF97FF87FF87FF8),
.INIT_4A(256'h6186C1868306030C0E0C0C180038007000E00000000000000000000000000000),
.INIT_4B(256'h00000000000000000000000000E0007000380C180E0C030C8306C18661866186),
.INIT_4C(256'h7FFF7FFE7FFC7FF87FF803F803F807780E181C08080000000000000000000000),
.INIT_4D(256'h0000000000000000000000080018007800F803F87FF87FF87FF87FF87FF97FFB),
.INIT_4E(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_4F(256'h00000000000000100038007000E001C003800F001C0038007000E000C0008000),
.INIT_50(256'h000000001FFC1FFC1FFC1FFC1FFC1FFC7FFF7FFF06383FFE3FFE01C001800000),
.INIT_51(256'h00000000FFFE03807FFC33983FF833983FF80000FFFE30183FF830183FF80000),
.INIT_52(256'h0000000003E007F00FF81FFC1FFC1FFC1FFC1FFC0FF807F003E0000000000000),
.INIT_53(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_54(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_55(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_56(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_57(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_58(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_59(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_5A(256'h000E00070007008700FF00FE007C000000000000000000000000000000000000),
.INIT_5B(256'h00000000000000000000000000000000000001FF01FF01FF00E000F0007C001E),
.INIT_5C(256'h0FF00FE00E010E010FF10FF00FF0000000000000000000000000000000000000),
.INIT_5D(256'h0000000000000000000000000000000000000FC00FF00CF00038003800380CF8),
.INIT_5E(256'h7300F9808CC08C608C60FC307818000000000000000000000000000000000000),
.INIT_5F(256'h000000000000000000000000000000000000607830FC18C618C60CC6067E033C),
.INIT_60(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_61(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_62(256'h00FF00FE00E000E000FF00FF00FF000000000000000000000000000000000000),
.INIT_63(256'h00000000000000000000000000000000000000FC00FF00CF00030003000300CF),
.INIT_64(256'h1C381C381C391E790F7107F003C0000000000000000000000000000000000000),
.INIT_65(256'h00000000000000000000000000000000000003C00FE00F709E789C389C389C38),
.INIT_66(256'h7300F9808CC08C608C60FC307818000000000000000000000000000000000000),
.INIT_67(256'h000000000000000000000000000000000000607830FC18C618C60CC6067E033C),
.INIT_68(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_69(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_6A(256'h001C000E0006000701FF01FF01FF000000000000000000000000000000000000),
.INIT_6B(256'h000000000000000000000000000000000000007000700070003800380038001C),
.INIT_6C(256'h0FF00FE00E010E018FF18FF08FF0000000000000000000000000000000000000),
.INIT_6D(256'h0000000000000000000000000000000000000FC00FF00CF00038003800380CF8),
.INIT_6E(256'h7300F9808CC08C608C60FC307818000000000000000000000000000000000000),
.INIT_6F(256'h000000000000000000000000000000000000607830FC18C618C60CC6067E033C),
.INIT_70(256'h00010001000D000F000F00030001000000000000000000000000000000000000),
.INIT_71(256'h0000000000000000000000000000000000000001000100010001000100010001),
.INIT_72(256'hC1C3C1C3C1C3C1E7C0F7C07FC03C000000000000000000000000000000000000),
.INIT_73(256'h000000000000000000000000000000000000C03CC0FEC0F7C1E7C1C3C1C3C1C3),
.INIT_74(256'h9C389C389C399E790F7107F003C0000000000000000000000000000000000000),
.INIT_75(256'h00000000000000000000000000000000000003C00FE00F709E789C389C389C38),
.INIT_76(256'h7300F9808CC08C608C60FC307818000000000000000000000000000000000000),
.INIT_77(256'h000000000000000000000000000000000000607830FC18C618C60CC6067E033C),
.INIT_78(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_79(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_7A(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_7B(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_7C(256'h1C381C381C391E790F7107F003C0000000000000000000000000000000000000),
.INIT_7D(256'h00000000000000000000000000000000000003C00FE00F701E781C381C381C38),
.INIT_7E(256'h7300F9808CC08C608C60FC307818000000000000000000000000000000000000),
.INIT_7F(256'h000000000000000000000000000000000000607830FC18C618C60CC6067E033C)) memory(
.clka(clk),.addra(read_a),.doa(glyph),.dia(16'd0),.bytea(1'b0),.bytewea(1'b0),.csa(1'b1),.wea(1'b0),.rsta(1'b0),.ocea(1'b1),
.clkb(clk),.addrb(read_b),.dob(volume_glyph),.dib(16'd0),.byteb(1'b0),.byteweb(1'b0),.csb(volume_enable || (HELP_META && help_on)),.web(1'b0),.rstb(1'b0),.oceb(1'b1));
endmodule


// Synchronous port-address case ROM: TD native inference,16-bit row.
module hud_font(input wire clk,input wire [10:0] addr,output reg [15:0] glyph);
always @(posedge clk)begin case(addr)
11'd18:glyph<=16'h03E0;
11'd19:glyph<=16'h07F0;
11'd20:glyph<=16'h0770;
11'd21:glyph<=16'h0E38;
11'd22:glyph<=16'h0E38;
11'd23:glyph<=16'h0E38;
11'd24:glyph<=16'h0E38;
11'd25:glyph<=16'h0E38;
11'd26:glyph<=16'h0E38;
11'd27:glyph<=16'h0770;
11'd28:glyph<=16'h07F0;
11'd29:glyph<=16'h03E0;
11'd34:glyph<=16'h01C0;
11'd35:glyph<=16'h07C0;
11'd36:glyph<=16'h0FC0;
11'd37:glyph<=16'h0DC0;
11'd38:glyph<=16'h01C0;
11'd39:glyph<=16'h01C0;
11'd40:glyph<=16'h01C0;
11'd41:glyph<=16'h01C0;
11'd42:glyph<=16'h01C0;
11'd43:glyph<=16'h01C0;
11'd44:glyph<=16'h01C0;
11'd45:glyph<=16'h01C0;
11'd50:glyph<=16'h03C0;
11'd51:glyph<=16'h07F0;
11'd52:glyph<=16'h0470;
11'd53:glyph<=16'h0070;
11'd54:glyph<=16'h0070;
11'd55:glyph<=16'h00E0;
11'd56:glyph<=16'h01E0;
11'd57:glyph<=16'h0380;
11'd58:glyph<=16'h0700;
11'd59:glyph<=16'h0E00;
11'd60:glyph<=16'h0FF0;
11'd61:glyph<=16'h0FF0;
11'd66:glyph<=16'h07C0;
11'd67:glyph<=16'h07F0;
11'd68:glyph<=16'h0470;
11'd69:glyph<=16'h0070;
11'd70:glyph<=16'h0070;
11'd71:glyph<=16'h03E0;
11'd72:glyph<=16'h03F0;
11'd73:glyph<=16'h0078;
11'd74:glyph<=16'h0038;
11'd75:glyph<=16'h0438;
11'd76:glyph<=16'h07F0;
11'd77:glyph<=16'h07E0;
11'd82:glyph<=16'h0060;
11'd83:glyph<=16'h00E0;
11'd84:glyph<=16'h01E0;
11'd85:glyph<=16'h01E0;
11'd86:glyph<=16'h0360;
11'd87:glyph<=16'h0660;
11'd88:glyph<=16'h0E60;
11'd89:glyph<=16'h1C60;
11'd90:glyph<=16'h1FF8;
11'd91:glyph<=16'h1FF8;
11'd92:glyph<=16'h0060;
11'd93:glyph<=16'h0060;
11'd98:glyph<=16'h07F8;
11'd99:glyph<=16'h07F8;
11'd100:glyph<=16'h0600;
11'd101:glyph<=16'h0600;
11'd102:glyph<=16'h07E0;
11'd103:glyph<=16'h07F0;
11'd104:glyph<=16'h0078;
11'd105:glyph<=16'h0038;
11'd106:glyph<=16'h0038;
11'd107:glyph<=16'h0078;
11'd108:glyph<=16'h07F0;
11'd109:glyph<=16'h03E0;
11'd114:glyph<=16'h01E0;
11'd115:glyph<=16'h03E0;
11'd116:glyph<=16'h0700;
11'd117:glyph<=16'h0E00;
11'd118:glyph<=16'h0EE0;
11'd119:glyph<=16'h0FF0;
11'd120:glyph<=16'h0E30;
11'd121:glyph<=16'h0E30;
11'd122:glyph<=16'h0E30;
11'd123:glyph<=16'h0F30;
11'd124:glyph<=16'h07E0;
11'd125:glyph<=16'h03C0;
11'd130:glyph<=16'h1FF0;
11'd131:glyph<=16'h1FF0;
11'd132:glyph<=16'h0060;
11'd133:glyph<=16'h00E0;
11'd134:glyph<=16'h00C0;
11'd135:glyph<=16'h01C0;
11'd136:glyph<=16'h0180;
11'd137:glyph<=16'h0380;
11'd138:glyph<=16'h0380;
11'd139:glyph<=16'h0700;
11'd140:glyph<=16'h0700;
11'd141:glyph<=16'h0700;
11'd146:glyph<=16'h03C0;
11'd147:glyph<=16'h07E0;
11'd148:glyph<=16'h0C30;
11'd149:glyph<=16'h0C30;
11'd150:glyph<=16'h0E70;
11'd151:glyph<=16'h07C0;
11'd152:glyph<=16'h07E0;
11'd153:glyph<=16'h0C30;
11'd154:glyph<=16'h0C30;
11'd155:glyph<=16'h0C30;
11'd156:glyph<=16'h07E0;
11'd157:glyph<=16'h03C0;
11'd162:glyph<=16'h03E0;
11'd163:glyph<=16'h07F0;
11'd164:glyph<=16'h0E70;
11'd165:glyph<=16'h0C38;
11'd166:glyph<=16'h0C38;
11'd167:glyph<=16'h0E78;
11'd168:glyph<=16'h07F8;
11'd169:glyph<=16'h03B8;
11'd170:glyph<=16'h0038;
11'd171:glyph<=16'h0470;
11'd172:glyph<=16'h07E0;
11'd173:glyph<=16'h07C0;
11'd176:glyph<=16'h0440;
11'd177:glyph<=16'h0C60;
11'd178:glyph<=16'h0820;
11'd179:glyph<=16'h1010;
11'd180:glyph<=16'h2008;
11'd181:glyph<=16'h6006;
11'd182:glyph<=16'h8003;
11'd183:glyph<=16'h3FF0;
11'd184:glyph<=16'h0410;
11'd185:glyph<=16'h0410;
11'd186:glyph<=16'h0810;
11'd187:glyph<=16'h1810;
11'd188:glyph<=16'h3010;
11'd189:glyph<=16'hC3E0;
11'd192:glyph<=16'h2090;
11'd193:glyph<=16'h1088;
11'd194:glyph<=16'h7CBF;
11'd195:glyph<=16'h0080;
11'd196:glyph<=16'h45A2;
11'd197:glyph<=16'h2D96;
11'd198:glyph<=16'h2994;
11'd199:glyph<=16'h7EFF;
11'd200:glyph<=16'h1288;
11'd201:glyph<=16'h1088;
11'd202:glyph<=16'h7CBF;
11'd203:glyph<=16'h1108;
11'd204:glyph<=16'h1108;
11'd205:glyph<=16'h2208;
11'd206:glyph<=16'h4408;
11'd208:glyph<=16'h0100;
11'd209:glyph<=16'h0080;
11'd210:glyph<=16'hFFFF;
11'd211:glyph<=16'h0180;
11'd212:glyph<=16'h4322;
11'd213:glyph<=16'h2244;
11'd214:glyph<=16'h1788;
11'd215:glyph<=16'h0928;
11'd216:glyph<=16'h3226;
11'd217:glyph<=16'hEFF3;
11'd218:glyph<=16'h8091;
11'd219:glyph<=16'h0080;
11'd220:glyph<=16'hFFFF;
11'd221:glyph<=16'h0080;
11'd222:glyph<=16'h0080;
11'd223:glyph<=16'h0080;
11'd227:glyph<=16'h0810;
11'd228:glyph<=16'h0660;
11'd229:glyph<=16'h03C0;
11'd230:glyph<=16'h0180;
11'd231:glyph<=16'h03C0;
11'd232:glyph<=16'h0660;
11'd233:glyph<=16'h0810;
11'd241:glyph<=16'h7FFE;
11'd242:glyph<=16'h4202;
11'd243:glyph<=16'h47F2;
11'd244:glyph<=16'h4C22;
11'd245:glyph<=16'h5242;
11'd246:glyph<=16'h4182;
11'd247:glyph<=16'h46F2;
11'd248:glyph<=16'h781E;
11'd249:glyph<=16'h47C2;
11'd250:glyph<=16'h4062;
11'd251:glyph<=16'h4F02;
11'd252:glyph<=16'h40F2;
11'd253:glyph<=16'h7FFE;
11'd254:glyph<=16'h4002;
11'd256:glyph<=16'h1020;
11'd257:glyph<=16'h1020;
11'd258:glyph<=16'h1020;
11'd259:glyph<=16'h1020;
11'd260:glyph<=16'h1FFF;
11'd261:glyph<=16'h1000;
11'd262:glyph<=16'h1000;
11'd263:glyph<=16'h1000;
11'd264:glyph<=16'h1FF0;
11'd265:glyph<=16'h1010;
11'd266:glyph<=16'h1010;
11'd267:glyph<=16'h3010;
11'd268:glyph<=16'h2010;
11'd269:glyph<=16'h2010;
11'd270:glyph<=16'h4010;
11'd272:glyph<=16'h2020;
11'd273:glyph<=16'h6060;
11'd274:glyph<=16'h7FFF;
11'd275:glyph<=16'hD090;
11'd276:glyph<=16'h8908;
11'd277:glyph<=16'h3FFC;
11'd278:glyph<=16'h0104;
11'd279:glyph<=16'h3FFC;
11'd280:glyph<=16'h6104;
11'd281:glyph<=16'h4100;
11'd282:glyph<=16'h7FFE;
11'd283:glyph<=16'h0302;
11'd284:glyph<=16'h0D02;
11'd285:glyph<=16'h313C;
11'd286:glyph<=16'hC100;
11'd288:glyph<=16'h0082;
11'd289:glyph<=16'h7C84;
11'd290:glyph<=16'h0498;
11'd291:glyph<=16'h04B0;
11'd292:glyph<=16'h7CC0;
11'd293:glyph<=16'h4080;
11'd294:glyph<=16'h43FF;
11'd295:glyph<=16'h40A0;
11'd296:glyph<=16'h7CA0;
11'd297:glyph<=16'h0490;
11'd298:glyph<=16'h0490;
11'd299:glyph<=16'h04A8;
11'd300:glyph<=16'h04EC;
11'd301:glyph<=16'h78C6;
11'd302:glyph<=16'h0080;
11'd307:glyph<=16'h0800;
11'd308:glyph<=16'h3000;
11'd309:glyph<=16'h7FFE;
11'd310:glyph<=16'h3000;
11'd311:glyph<=16'h0800;
11'd323:glyph<=16'h0010;
11'd324:glyph<=16'h000C;
11'd325:glyph<=16'h7FFE;
11'd326:glyph<=16'h000C;
11'd327:glyph<=16'h0010;
11'd336:glyph<=16'h8000;
11'd337:glyph<=16'h8FF8;
11'd338:glyph<=16'h8318;
11'd339:glyph<=16'h8218;
11'd340:glyph<=16'hF218;
11'd341:glyph<=16'h8210;
11'd342:glyph<=16'h8210;
11'd343:glyph<=16'h8210;
11'd344:glyph<=16'h8210;
11'd345:glyph<=16'h8A10;
11'd346:glyph<=16'hB610;
11'd347:glyph<=16'hC410;
11'd348:glyph<=16'h8C10;
11'd349:glyph<=16'h19E0;
11'd350:glyph<=16'h3000;
11'd352:glyph<=16'h2080;
11'd353:glyph<=16'h21F8;
11'd354:glyph<=16'hFA10;
11'd355:glyph<=16'h2420;
11'd356:glyph<=16'h27FC;
11'd357:glyph<=16'h2244;
11'd358:glyph<=16'h3A44;
11'd359:glyph<=16'h6244;
11'd360:glyph<=16'hA244;
11'd361:glyph<=16'h2FFE;
11'd362:glyph<=16'h20C0;
11'd363:glyph<=16'h20A0;
11'd364:glyph<=16'h2318;
11'd365:glyph<=16'hEC06;
11'd368:glyph<=16'h07E0;
11'd369:glyph<=16'h0C30;
11'd370:glyph<=16'h1008;
11'd371:glyph<=16'h2384;
11'd372:glyph<=16'h2444;
11'd373:glyph<=16'h4042;
11'd374:glyph<=16'h4042;
11'd375:glyph<=16'h4382;
11'd376:glyph<=16'h4042;
11'd377:glyph<=16'h4042;
11'd378:glyph<=16'h2444;
11'd379:glyph<=16'h2384;
11'd380:glyph<=16'h1008;
11'd381:glyph<=16'h0C30;
11'd382:glyph<=16'h07E0;
11'd384:glyph<=16'h07E0;
11'd385:glyph<=16'h0C30;
11'd386:glyph<=16'h1008;
11'd387:glyph<=16'h23E4;
11'd388:glyph<=16'h2204;
11'd389:glyph<=16'h4202;
11'd390:glyph<=16'h43C2;
11'd391:glyph<=16'h4062;
11'd392:glyph<=16'h4022;
11'd393:glyph<=16'h4022;
11'd394:glyph<=16'h2264;
11'd395:glyph<=16'h21C4;
11'd396:glyph<=16'h1008;
11'd397:glyph<=16'h0C30;
11'd398:glyph<=16'h07E0;
11'd400:glyph<=16'h0380;
11'd401:glyph<=16'h7FFE;
11'd403:glyph<=16'h1FF8;
11'd404:glyph<=16'h1818;
11'd405:glyph<=16'h1818;
11'd406:glyph<=16'h1FF8;
11'd408:glyph<=16'h7FFE;
11'd409:glyph<=16'h6006;
11'd410:glyph<=16'h6FE6;
11'd411:glyph<=16'h0C60;
11'd412:glyph<=16'h0C62;
11'd413:glyph<=16'h1863;
11'd414:glyph<=16'h603E;
11'd416:glyph<=16'h01C0;
11'd417:glyph<=16'h7FFF;
11'd418:glyph<=16'h6000;
11'd419:glyph<=16'h6618;
11'd420:glyph<=16'h6FFE;
11'd421:glyph<=16'h6618;
11'd422:glyph<=16'h6618;
11'd423:glyph<=16'h67F8;
11'd424:glyph<=16'h6000;
11'd425:glyph<=16'h6FFC;
11'd426:glyph<=16'h661C;
11'd427:glyph<=16'h63B8;
11'd428:glyph<=16'h61F0;
11'd429:glyph<=16'hE3F0;
11'd430:glyph<=16'hC73C;
11'd431:glyph<=16'h5806;
11'd432:glyph<=16'h003E;
11'd433:glyph<=16'h7FC0;
11'd434:glyph<=16'h01C0;
11'd435:glyph<=16'h01C0;
11'd436:glyph<=16'h01C0;
11'd437:glyph<=16'h7FFE;
11'd438:glyph<=16'h01C0;
11'd439:glyph<=16'h01C0;
11'd440:glyph<=16'h01C0;
11'd441:glyph<=16'h01C0;
11'd442:glyph<=16'hFFFF;
11'd443:glyph<=16'h01C0;
11'd444:glyph<=16'h01C0;
11'd445:glyph<=16'h0180;
11'd446:glyph<=16'h0180;
11'd447:glyph<=16'h0F00;
11'd448:glyph<=16'h7E60;
11'd449:glyph<=16'h0060;
11'd450:glyph<=16'h01FE;
11'd451:glyph<=16'h0066;
11'd452:glyph<=16'hFF66;
11'd453:glyph<=16'h3066;
11'd454:glyph<=16'h3066;
11'd455:glyph<=16'h3466;
11'd456:glyph<=16'h3666;
11'd457:glyph<=16'h76E6;
11'd458:glyph<=16'h66C6;
11'd459:glyph<=16'h67C6;
11'd460:glyph<=16'h7FC6;
11'd461:glyph<=16'h0386;
11'd462:glyph<=16'h01BC;
11'd464:glyph<=16'h0380;
11'd465:glyph<=16'h0380;
11'd466:glyph<=16'h3FFC;
11'd467:glyph<=16'h300C;
11'd468:glyph<=16'h300C;
11'd469:glyph<=16'h300C;
11'd470:glyph<=16'h3FFC;
11'd471:glyph<=16'h300C;
11'd472:glyph<=16'h300C;
11'd473:glyph<=16'h300C;
11'd474:glyph<=16'h3FFC;
11'd475:glyph<=16'h300C;
11'd476:glyph<=16'h300C;
11'd477:glyph<=16'h300C;
11'd478:glyph<=16'h3FFC;
11'd479:glyph<=16'h300C;
11'd480:glyph<=16'h000C;
11'd481:glyph<=16'hFE0C;
11'd482:glyph<=16'h060C;
11'd483:glyph<=16'h46FF;
11'd484:glyph<=16'h660C;
11'd485:glyph<=16'h7E8C;
11'd486:glyph<=16'h3DCC;
11'd487:glyph<=16'h1CCC;
11'd488:glyph<=16'h1CEC;
11'd489:glyph<=16'h1C6C;
11'd490:glyph<=16'h3E4C;
11'd491:glyph<=16'h370C;
11'd492:glyph<=16'h620C;
11'd493:glyph<=16'h600C;
11'd494:glyph<=16'h407C;
11'd496:glyph<=16'h70C0;
11'd497:glyph<=16'h70C0;
11'd498:glyph<=16'h70C0;
11'd499:glyph<=16'h70C0;
11'd500:glyph<=16'h70C6;
11'd501:glyph<=16'h70CE;
11'd502:glyph<=16'h7EF8;
11'd503:glyph<=16'h70F0;
11'd504:glyph<=16'h70C0;
11'd505:glyph<=16'h70C0;
11'd506:glyph<=16'h70C6;
11'd507:glyph<=16'h70C7;
11'd508:glyph<=16'h76C6;
11'd509:glyph<=16'h7EC6;
11'd510:glyph<=16'h707C;
11'd512:glyph<=16'h000C;
11'd513:glyph<=16'h0008;
11'd514:glyph<=16'h0010;
11'd515:glyph<=16'h0010;
11'd516:glyph<=16'h0020;
11'd517:glyph<=16'h0020;
11'd518:glyph<=16'h0020;
11'd519:glyph<=16'h0020;
11'd520:glyph<=16'h0020;
11'd521:glyph<=16'h0020;
11'd522:glyph<=16'h0020;
11'd523:glyph<=16'h0010;
11'd524:glyph<=16'h0010;
11'd525:glyph<=16'h0008;
11'd526:glyph<=16'h000C;
11'd528:glyph<=16'h2000;
11'd529:glyph<=16'h1000;
11'd530:glyph<=16'h1000;
11'd531:glyph<=16'h1800;
11'd532:glyph<=16'h0800;
11'd533:glyph<=16'h0800;
11'd534:glyph<=16'h0800;
11'd535:glyph<=16'h0800;
11'd536:glyph<=16'h0800;
11'd537:glyph<=16'h0800;
11'd538:glyph<=16'h0800;
11'd539:glyph<=16'h1000;
11'd540:glyph<=16'h1000;
11'd541:glyph<=16'h3000;
11'd542:glyph<=16'h2000;
11'd544:glyph<=16'h0830;
11'd545:glyph<=16'h1078;
11'd546:glyph<=16'h7E58;
11'd547:glyph<=16'h108C;
11'd548:glyph<=16'h2906;
11'd549:glyph<=16'h2A03;
11'd550:glyph<=16'h2880;
11'd551:glyph<=16'h4884;
11'd552:glyph<=16'h7E88;
11'd553:glyph<=16'h08B0;
11'd554:glyph<=16'h08C0;
11'd555:glyph<=16'h0E82;
11'd556:glyph<=16'h7882;
11'd557:glyph<=16'h0882;
11'd558:glyph<=16'h08FC;
11'd559:glyph<=16'h0800;
11'd560:glyph<=16'h201E;
11'd561:glyph<=16'h27F2;
11'd562:glyph<=16'h2224;
11'd563:glyph<=16'hF928;
11'd564:glyph<=16'h27FF;
11'd565:glyph<=16'h2070;
11'd566:glyph<=16'h29AC;
11'd567:glyph<=16'h3223;
11'd568:glyph<=16'h6FFE;
11'd569:glyph<=16'hA222;
11'd570:glyph<=16'h23FE;
11'd571:glyph<=16'h2222;
11'd572:glyph<=16'h2222;
11'd573:glyph<=16'h23FE;
11'd574:glyph<=16'hE202;
11'd577:glyph<=16'h0100;
11'd578:glyph<=16'h0380;
11'd579:glyph<=16'h0380;
11'd580:glyph<=16'h0540;
11'd581:glyph<=16'h0100;
11'd582:glyph<=16'h0100;
11'd583:glyph<=16'h0100;
11'd584:glyph<=16'h0100;
11'd585:glyph<=16'h0100;
11'd586:glyph<=16'h0100;
11'd587:glyph<=16'h0100;
11'd588:glyph<=16'h0100;
11'd589:glyph<=16'h0100;
11'd590:glyph<=16'h0100;
11'd593:glyph<=16'h0100;
11'd594:glyph<=16'h0100;
11'd595:glyph<=16'h0100;
11'd596:glyph<=16'h0100;
11'd597:glyph<=16'h0100;
11'd598:glyph<=16'h0100;
11'd599:glyph<=16'h0100;
11'd600:glyph<=16'h0100;
11'd601:glyph<=16'h0100;
11'd602:glyph<=16'h0100;
11'd603:glyph<=16'h0540;
11'd604:glyph<=16'h0380;
11'd605:glyph<=16'h0380;
11'd606:glyph<=16'h0100;
11'd609:glyph<=16'h4000;
11'd610:glyph<=16'h27FE;
11'd611:glyph<=16'h3402;
11'd612:glyph<=16'h1422;
11'd613:glyph<=16'h05FA;
11'd614:glyph<=16'hE422;
11'd615:glyph<=16'h25FA;
11'd616:glyph<=16'h2402;
11'd617:glyph<=16'h24F2;
11'd618:glyph<=16'h2C92;
11'd619:glyph<=16'h34F2;
11'd620:glyph<=16'h4882;
11'd621:glyph<=16'h0802;
11'd622:glyph<=16'h103E;
11'd624:glyph<=16'h0420;
11'd625:glyph<=16'h0420;
11'd626:glyph<=16'hFFFF;
11'd627:glyph<=16'h0420;
11'd628:glyph<=16'h0420;
11'd630:glyph<=16'h7FFC;
11'd631:glyph<=16'h0404;
11'd632:glyph<=16'h0404;
11'd633:glyph<=16'h0404;
11'd634:glyph<=16'h0404;
11'd635:glyph<=16'h0404;
11'd636:glyph<=16'h04F8;
11'd637:glyph<=16'h0400;
11'd638:glyph<=16'h0400;
11'd641:glyph<=16'h0060;
11'd642:glyph<=16'h00C0;
11'd643:glyph<=16'h00C0;
11'd644:glyph<=16'h00C0;
11'd645:glyph<=16'h0180;
11'd646:glyph<=16'h0180;
11'd647:glyph<=16'h0180;
11'd648:glyph<=16'h0300;
11'd649:glyph<=16'h0300;
11'd650:glyph<=16'h0300;
11'd651:glyph<=16'h0600;
11'd652:glyph<=16'h0600;
11'd653:glyph<=16'h0600;
11'd654:glyph<=16'h0C00;
11'd661:glyph<=16'h0180;
11'd662:glyph<=16'h0180;
11'd672:glyph<=16'h000A;
11'd673:glyph<=16'h0014;
11'd674:glyph<=16'h0014;
11'd675:glyph<=16'h0028;
11'd676:glyph<=16'h0028;
11'd677:glyph<=16'h0050;
11'd678:glyph<=16'h00A0;
11'd679:glyph<=16'h00A0;
11'd680:glyph<=16'h00A0;
11'd681:glyph<=16'h0050;
11'd682:glyph<=16'h0028;
11'd683:glyph<=16'h0028;
11'd684:glyph<=16'h0014;
11'd685:glyph<=16'h0014;
11'd686:glyph<=16'h000A;
11'd688:glyph<=16'h5000;
11'd689:glyph<=16'h2800;
11'd690:glyph<=16'h2800;
11'd691:glyph<=16'h1400;
11'd692:glyph<=16'h1400;
11'd693:glyph<=16'h0A00;
11'd694:glyph<=16'h0500;
11'd695:glyph<=16'h0500;
11'd696:glyph<=16'h0500;
11'd697:glyph<=16'h0A00;
11'd698:glyph<=16'h1400;
11'd699:glyph<=16'h1400;
11'd700:glyph<=16'h2800;
11'd701:glyph<=16'h2800;
11'd702:glyph<=16'h5000;
11'd705:glyph<=16'h1FF8;
11'd706:glyph<=16'h1008;
11'd707:glyph<=16'h1FF8;
11'd708:glyph<=16'h1008;
11'd709:glyph<=16'h1FF8;
11'd711:glyph<=16'h3FFC;
11'd712:glyph<=16'h2000;
11'd713:glyph<=16'h3FFC;
11'd714:glyph<=16'h2000;
11'd715:glyph<=16'h3FFE;
11'd716:glyph<=16'h68CC;
11'd717:glyph<=16'h4B70;
11'd718:glyph<=16'h8C0E;
11'd721:glyph<=16'h0080;
11'd722:glyph<=16'h2082;
11'd723:glyph<=16'h1084;
11'd724:glyph<=16'h0888;
11'd725:glyph<=16'h0490;
11'd726:glyph<=16'h0080;
11'd727:glyph<=16'h7FFF;
11'd728:glyph<=16'h0420;
11'd729:glyph<=16'h0420;
11'd730:glyph<=16'h0420;
11'd731:glyph<=16'h0821;
11'd732:glyph<=16'h0821;
11'd733:glyph<=16'h3021;
11'd734:glyph<=16'h603E;
11'd737:glyph<=16'h0080;
11'd738:glyph<=16'hFFFF;
11'd739:glyph<=16'h0080;
11'd740:glyph<=16'h7FFE;
11'd742:glyph<=16'h3FFC;
11'd743:glyph<=16'h2004;
11'd744:glyph<=16'h3FFC;
11'd745:glyph<=16'h0410;
11'd746:glyph<=16'hFFFF;
11'd747:glyph<=16'h2004;
11'd748:glyph<=16'h3FFC;
11'd749:glyph<=16'h6446;
11'd750:glyph<=16'hC223;
11'd753:glyph<=16'h1108;
11'd754:glyph<=16'h2548;
11'd755:glyph<=16'h6550;
11'd756:glyph<=16'hD7DF;
11'd757:glyph<=16'hB052;
11'd758:glyph<=16'h2032;
11'd759:glyph<=16'h67F2;
11'd760:glyph<=16'h6014;
11'd761:glyph<=16'hE78C;
11'd762:glyph<=16'hA48C;
11'd763:glyph<=16'h24AC;
11'd764:glyph<=16'h24CC;
11'd765:glyph<=16'h2492;
11'd766:glyph<=16'h2821;
11'd769:glyph<=16'hFFFE;
11'd770:glyph<=16'h0100;
11'd771:glyph<=16'h0100;
11'd772:glyph<=16'h7FFC;
11'd773:glyph<=16'h4104;
11'd774:glyph<=16'h5144;
11'd775:glyph<=16'h4924;
11'd776:glyph<=16'h4514;
11'd777:glyph<=16'h5144;
11'd778:glyph<=16'h4924;
11'd779:glyph<=16'h4514;
11'd780:glyph<=16'h4104;
11'd781:glyph<=16'h413C;
11'd785:glyph<=16'h0820;
11'd786:glyph<=16'h0820;
11'd787:glyph<=16'h7FFE;
11'd788:glyph<=16'h0820;
11'd789:glyph<=16'h0820;
11'd790:glyph<=16'hFFFE;
11'd791:glyph<=16'h0840;
11'd792:glyph<=16'h3FF0;
11'd793:glyph<=16'hD01E;
11'd794:glyph<=16'h1010;
11'd795:glyph<=16'h1FF0;
11'd796:glyph<=16'h1004;
11'd797:glyph<=16'h1004;
11'd798:glyph<=16'h0FF8;
11'd801:glyph<=16'h6400;
11'd802:glyph<=16'h36FE;
11'd803:glyph<=16'h1A02;
11'd804:glyph<=16'h0442;
11'd805:glyph<=16'h45FA;
11'd806:glyph<=16'h6442;
11'd807:glyph<=16'h25FA;
11'd808:glyph<=16'h05DA;
11'd809:glyph<=16'h256A;
11'd810:glyph<=16'h25FA;
11'd811:glyph<=16'h24F2;
11'd812:glyph<=16'h455A;
11'd813:glyph<=16'h4642;
11'd814:glyph<=16'h445E;
11'd817:glyph<=16'h0100;
11'd818:glyph<=16'h0080;
11'd819:glyph<=16'h7FFE;
11'd820:glyph<=16'h0480;
11'd821:glyph<=16'h0980;
11'd822:glyph<=16'h09FC;
11'd823:glyph<=16'h1304;
11'd824:glyph<=16'h3348;
11'd825:glyph<=16'h75A8;
11'd826:glyph<=16'h5090;
11'd827:glyph<=16'h1070;
11'd828:glyph<=16'h10F0;
11'd829:glyph<=16'h119C;
11'd830:glyph<=16'h1603;
11'd832:glyph<=16'h0100;
11'd833:glyph<=16'h0180;
11'd834:glyph<=16'h7FFE;
11'd835:glyph<=16'h4632;
11'd836:glyph<=16'h388E;
11'd837:glyph<=16'hC103;
11'd838:glyph<=16'h3FFC;
11'd839:glyph<=16'h2604;
11'd840:glyph<=16'h2FF4;
11'd841:glyph<=16'h3E24;
11'd842:glyph<=16'h21C4;
11'd843:glyph<=16'h3E74;
11'd844:glyph<=16'h2004;
11'd845:glyph<=16'h3FFC;
11'd846:glyph<=16'h2004;
11'd849:glyph<=16'h6040;
11'd850:glyph<=16'h3020;
11'd851:glyph<=16'h1FFE;
11'd852:glyph<=16'h00C0;
11'd853:glyph<=16'h4188;
11'd854:glyph<=16'h2304;
11'd855:glyph<=16'h17FE;
11'd856:glyph<=16'h0002;
11'd857:glyph<=16'h1248;
11'd858:glyph<=16'h1248;
11'd859:glyph<=16'h2249;
11'd860:glyph<=16'h2649;
11'd861:glyph<=16'h6C49;
11'd862:glyph<=16'h584E;
11'd864:glyph<=16'h6000;
11'd865:glyph<=16'h33FC;
11'd866:glyph<=16'h1A04;
11'd867:glyph<=16'h03FC;
11'd868:glyph<=16'h4204;
11'd869:glyph<=16'h63FC;
11'd870:glyph<=16'h2204;
11'd872:glyph<=16'h27FE;
11'd873:glyph<=16'h2492;
11'd874:glyph<=16'h2492;
11'd875:glyph<=16'h2492;
11'd876:glyph<=16'h4492;
11'd877:glyph<=16'h5FFF;
11'd878:glyph<=16'h4000;
11'd880:glyph<=16'h4000;
11'd881:glyph<=16'h23FE;
11'd882:glyph<=16'h1202;
11'd883:glyph<=16'h03FE;
11'd884:glyph<=16'h4202;
11'd885:glyph<=16'h23FE;
11'd886:glyph<=16'h1000;
11'd887:glyph<=16'h0489;
11'd888:glyph<=16'h2489;
11'd889:glyph<=16'h268A;
11'd890:glyph<=16'h228E;
11'd891:glyph<=16'h228C;
11'd892:glyph<=16'h4088;
11'd893:glyph<=16'h4FFF;
11'd894:glyph<=16'h4000;
11'd903:glyph<=16'h0180;
11'd904:glyph<=16'h0180;
11'd917:glyph<=16'h07C0;
11'd931:glyph<=16'h0100;
11'd932:glyph<=16'h0100;
11'd933:glyph<=16'h0100;
11'd934:glyph<=16'h0FE0;
11'd935:glyph<=16'h0100;
11'd936:glyph<=16'h0100;
11'd937:glyph<=16'h0100;
11'd946:glyph<=16'h0380;
11'd947:glyph<=16'h0440;
11'd948:glyph<=16'h0440;
11'd949:glyph<=16'h0380;
11'd962:glyph<=16'h01E0;
11'd963:glyph<=16'h0610;
11'd964:glyph<=16'h0C00;
11'd965:glyph<=16'h0C00;
11'd966:glyph<=16'h1800;
11'd967:glyph<=16'h1800;
11'd968:glyph<=16'h1800;
11'd969:glyph<=16'h1800;
11'd970:glyph<=16'h1800;
11'd971:glyph<=16'h0C00;
11'd972:glyph<=16'h0610;
11'd973:glyph<=16'h03E0;
11'd978:glyph<=16'h1C10;
11'd979:glyph<=16'h2220;
11'd980:glyph<=16'h2220;
11'd981:glyph<=16'h2240;
11'd982:glyph<=16'h2280;
11'd983:glyph<=16'h1C80;
11'd984:glyph<=16'h0138;
11'd985:glyph<=16'h0144;
11'd986:glyph<=16'h0244;
11'd987:glyph<=16'h0444;
11'd988:glyph<=16'h0444;
11'd989:glyph<=16'h0838;
11'd1043:glyph<=16'h0380;
11'd1044:glyph<=16'h02C0;
11'd1045:glyph<=16'h0440;
11'd1046:glyph<=16'h0440;
11'd1047:glyph<=16'h0440;
11'd1048:glyph<=16'h0440;
11'd1049:glyph<=16'h0440;
11'd1050:glyph<=16'h0680;
11'd1051:glyph<=16'h0380;
11'd1059:glyph<=16'h0100;
11'd1060:glyph<=16'h0700;
11'd1061:glyph<=16'h0100;
11'd1062:glyph<=16'h0100;
11'd1063:glyph<=16'h0100;
11'd1064:glyph<=16'h0100;
11'd1065:glyph<=16'h0100;
11'd1066:glyph<=16'h0100;
11'd1067:glyph<=16'h0100;
11'd1076:glyph<=16'h0800;
11'd1077:glyph<=16'h1000;
11'd1078:glyph<=16'h3FFC;
11'd1079:glyph<=16'h1000;
11'd1080:glyph<=16'h0800;
11'd1092:glyph<=16'h0010;
11'd1093:glyph<=16'h0008;
11'd1094:glyph<=16'h3FFC;
11'd1095:glyph<=16'h0008;
11'd1096:glyph<=16'h0010;
11'd1106:glyph<=16'h0800;
11'd1107:glyph<=16'h09F8;
11'd1108:glyph<=16'h0888;
11'd1109:glyph<=16'h1E88;
11'd1110:glyph<=16'h0888;
11'd1111:glyph<=16'h0888;
11'd1112:glyph<=16'h0888;
11'd1113:glyph<=16'h0A88;
11'd1114:glyph<=16'h0D08;
11'd1115:glyph<=16'h0B08;
11'd1116:glyph<=16'h0678;
11'd1122:glyph<=16'h0880;
11'd1123:glyph<=16'h09F0;
11'd1124:glyph<=16'h1D10;
11'd1125:glyph<=16'h0A20;
11'd1126:glyph<=16'h0BF8;
11'd1127:glyph<=16'h0D48;
11'd1128:glyph<=16'h1948;
11'd1129:glyph<=16'h0BFC;
11'd1130:glyph<=16'h0860;
11'd1131:glyph<=16'h0890;
11'd1132:glyph<=16'h1B0C;
11'd1138:glyph<=16'h07E0;
11'd1139:glyph<=16'h0C30;
11'd1140:glyph<=16'h13C8;
11'd1141:glyph<=16'h320C;
11'd1142:glyph<=16'h2204;
11'd1143:glyph<=16'h2384;
11'd1144:glyph<=16'h2044;
11'd1145:glyph<=16'h304C;
11'd1146:glyph<=16'h1388;
11'd1147:glyph<=16'h0C30;
11'd1148:glyph<=16'h07E0;
11'd1154:glyph<=16'h0100;
11'd1155:glyph<=16'h0380;
11'd1156:glyph<=16'h0540;
11'd1157:glyph<=16'h0100;
11'd1158:glyph<=16'h0100;
11'd1159:glyph<=16'h0100;
11'd1160:glyph<=16'h0100;
11'd1161:glyph<=16'h0100;
11'd1162:glyph<=16'h0100;
11'd1163:glyph<=16'h0100;
11'd1164:glyph<=16'h0100;
11'd1170:glyph<=16'h0100;
11'd1171:glyph<=16'h0100;
11'd1172:glyph<=16'h0100;
11'd1173:glyph<=16'h0100;
11'd1174:glyph<=16'h0100;
11'd1175:glyph<=16'h0100;
11'd1176:glyph<=16'h0100;
11'd1177:glyph<=16'h0100;
11'd1178:glyph<=16'h0540;
11'd1179:glyph<=16'h0380;
11'd1180:glyph<=16'h0100;
11'd1186:glyph<=16'h13F8;
11'd1187:glyph<=16'h0A48;
11'd1188:glyph<=16'h02E8;
11'd1189:glyph<=16'h3248;
11'd1190:glyph<=16'h13F8;
11'd1191:glyph<=16'h1208;
11'd1192:glyph<=16'h12E8;
11'd1193:glyph<=16'h16A8;
11'd1194:glyph<=16'h1EE8;
11'd1195:glyph<=16'h1488;
11'd1196:glyph<=16'h0838;
11'd1202:glyph<=16'h0440;
11'd1203:glyph<=16'h3FF8;
11'd1204:glyph<=16'h0440;
11'd1206:glyph<=16'h1FF0;
11'd1207:glyph<=16'h0410;
11'd1208:glyph<=16'h0410;
11'd1209:glyph<=16'h0410;
11'd1210:glyph<=16'h0410;
11'd1211:glyph<=16'h04E0;
11'd1212:glyph<=16'h0400;
11'd1218:glyph<=16'h0040;
11'd1219:glyph<=16'h0080;
11'd1220:glyph<=16'h0080;
11'd1221:glyph<=16'h0080;
11'd1222:glyph<=16'h0100;
11'd1223:glyph<=16'h0100;
11'd1224:glyph<=16'h0100;
11'd1225:glyph<=16'h0200;
11'd1226:glyph<=16'h0200;
11'd1227:glyph<=16'h0200;
11'd1228:glyph<=16'h0400;
11'd1237:glyph<=16'h0180;
11'd1238:glyph<=16'h0180;
11'd1282:glyph<=16'h0380;
11'd1283:glyph<=16'h07C0;
11'd1284:glyph<=16'h0EE0;
11'd1285:glyph<=16'h0C60;
11'd1286:glyph<=16'h0C60;
11'd1287:glyph<=16'h0C60;
11'd1288:glyph<=16'h0C60;
11'd1289:glyph<=16'h0C60;
11'd1290:glyph<=16'h0EE0;
11'd1291:glyph<=16'h07C0;
11'd1292:glyph<=16'h0380;
11'd1298:glyph<=16'h0180;
11'd1299:glyph<=16'h0780;
11'd1300:glyph<=16'h0580;
11'd1301:glyph<=16'h0180;
11'd1302:glyph<=16'h0180;
11'd1303:glyph<=16'h0180;
11'd1304:glyph<=16'h0180;
11'd1305:glyph<=16'h0180;
11'd1306:glyph<=16'h0180;
11'd1307:glyph<=16'h0180;
11'd1308:glyph<=16'h0180;
11'd1314:glyph<=16'h07C0;
11'd1315:glyph<=16'h0FE0;
11'd1316:glyph<=16'h0860;
11'd1317:glyph<=16'h0060;
11'd1318:glyph<=16'h0060;
11'd1319:glyph<=16'h00C0;
11'd1320:glyph<=16'h0380;
11'd1321:glyph<=16'h0700;
11'd1322:glyph<=16'h0E00;
11'd1323:glyph<=16'h0FE0;
11'd1324:glyph<=16'h0FE0;
11'd1330:glyph<=16'h0F80;
11'd1331:glyph<=16'h0FC0;
11'd1332:glyph<=16'h08C0;
11'd1333:glyph<=16'h00C0;
11'd1334:glyph<=16'h0780;
11'd1335:glyph<=16'h07C0;
11'd1336:glyph<=16'h00E0;
11'd1337:glyph<=16'h0060;
11'd1338:glyph<=16'h0860;
11'd1339:glyph<=16'h0FC0;
11'd1340:glyph<=16'h0F80;
11'd1346:glyph<=16'h00C0;
11'd1347:glyph<=16'h01C0;
11'd1348:glyph<=16'h01C0;
11'd1349:glyph<=16'h03C0;
11'd1350:glyph<=16'h06C0;
11'd1351:glyph<=16'h0CC0;
11'd1352:glyph<=16'h18C0;
11'd1353:glyph<=16'h1FF0;
11'd1354:glyph<=16'h1FF0;
11'd1355:glyph<=16'h00C0;
11'd1356:glyph<=16'h00C0;
11'd1362:glyph<=16'h0FE0;
11'd1363:glyph<=16'h0FE0;
11'd1364:glyph<=16'h0C00;
11'd1365:glyph<=16'h0C00;
11'd1366:glyph<=16'h0F80;
11'd1367:glyph<=16'h0FE0;
11'd1368:glyph<=16'h0060;
11'd1369:glyph<=16'h0060;
11'd1370:glyph<=16'h0060;
11'd1371:glyph<=16'h0FC0;
11'd1372:glyph<=16'h0780;
11'd1378:glyph<=16'h03C0;
11'd1379:glyph<=16'h07C0;
11'd1380:glyph<=16'h0600;
11'd1381:glyph<=16'h0C00;
11'd1382:glyph<=16'h0DC0;
11'd1383:glyph<=16'h0FE0;
11'd1384:glyph<=16'h0C60;
11'd1385:glyph<=16'h0C60;
11'd1386:glyph<=16'h0C60;
11'd1387:glyph<=16'h07C0;
11'd1388:glyph<=16'h0380;
11'd1394:glyph<=16'h1FE0;
11'd1395:glyph<=16'h1FE0;
11'd1396:glyph<=16'h00C0;
11'd1397:glyph<=16'h00C0;
11'd1398:glyph<=16'h0180;
11'd1399:glyph<=16'h0180;
11'd1400:glyph<=16'h0300;
11'd1401:glyph<=16'h0300;
11'd1402:glyph<=16'h0600;
11'd1403:glyph<=16'h0600;
11'd1404:glyph<=16'h0600;
11'd1410:glyph<=16'h07C0;
11'd1411:glyph<=16'h0FE0;
11'd1412:glyph<=16'h0C60;
11'd1413:glyph<=16'h0C60;
11'd1414:glyph<=16'h07C0;
11'd1415:glyph<=16'h07C0;
11'd1416:glyph<=16'h0C60;
11'd1417:glyph<=16'h0C60;
11'd1418:glyph<=16'h0C60;
11'd1419:glyph<=16'h0FE0;
11'd1420:glyph<=16'h07C0;
11'd1426:glyph<=16'h0380;
11'd1427:glyph<=16'h07C0;
11'd1428:glyph<=16'h0C60;
11'd1429:glyph<=16'h0C60;
11'd1430:glyph<=16'h0C60;
11'd1431:glyph<=16'h0FE0;
11'd1432:glyph<=16'h0760;
11'd1433:glyph<=16'h0060;
11'd1434:glyph<=16'h00C0;
11'd1435:glyph<=16'h07C0;
11'd1436:glyph<=16'h0780;
11'd1539:glyph<=16'h03E0;
11'd1540:glyph<=16'h0FF0;
11'd1541:glyph<=16'h1FF8;
11'd1542:glyph<=16'h1E38;
11'd1543:glyph<=16'h1C3C;
11'd1544:glyph<=16'h381C;
11'd1545:glyph<=16'h381C;
11'd1546:glyph<=16'h381C;
11'd1547:glyph<=16'h381C;
11'd1548:glyph<=16'h381C;
11'd1549:glyph<=16'h381C;
11'd1550:glyph<=16'h381C;
11'd1551:glyph<=16'h3C38;
11'd1552:glyph<=16'h1C38;
11'd1553:glyph<=16'h1FF8;
11'd1554:glyph<=16'h0FF0;
11'd1555:glyph<=16'h07C0;
11'd1571:glyph<=16'h01C0;
11'd1572:glyph<=16'h07C0;
11'd1573:glyph<=16'h1FC0;
11'd1574:glyph<=16'h1FC0;
11'd1575:glyph<=16'h19C0;
11'd1576:glyph<=16'h01C0;
11'd1577:glyph<=16'h01C0;
11'd1578:glyph<=16'h01C0;
11'd1579:glyph<=16'h01C0;
11'd1580:glyph<=16'h01C0;
11'd1581:glyph<=16'h01C0;
11'd1582:glyph<=16'h01C0;
11'd1583:glyph<=16'h01C0;
11'd1584:glyph<=16'h01C0;
11'd1585:glyph<=16'h01C0;
11'd1586:glyph<=16'h01C0;
11'd1587:glyph<=16'h01C0;
11'd1603:glyph<=16'h07C0;
11'd1604:glyph<=16'h1FF0;
11'd1605:glyph<=16'h1FF8;
11'd1606:glyph<=16'h1878;
11'd1607:glyph<=16'h0038;
11'd1608:glyph<=16'h0038;
11'd1609:glyph<=16'h0038;
11'd1610:glyph<=16'h0070;
11'd1611:glyph<=16'h00F0;
11'd1612:glyph<=16'h03E0;
11'd1613:glyph<=16'h07C0;
11'd1614:glyph<=16'h0F00;
11'd1615:glyph<=16'h1E00;
11'd1616:glyph<=16'h3C00;
11'd1617:glyph<=16'h3FF8;
11'd1618:glyph<=16'h3FF8;
11'd1619:glyph<=16'h3FF8;
11'd1635:glyph<=16'h0FC0;
11'd1636:glyph<=16'h1FE0;
11'd1637:glyph<=16'h1FF0;
11'd1638:glyph<=16'h10F0;
11'd1639:glyph<=16'h0070;
11'd1640:glyph<=16'h0070;
11'd1641:glyph<=16'h00E0;
11'd1642:glyph<=16'h0FE0;
11'd1643:glyph<=16'h0FC0;
11'd1644:glyph<=16'h0FF0;
11'd1645:glyph<=16'h0078;
11'd1646:glyph<=16'h0038;
11'd1647:glyph<=16'h0038;
11'd1648:glyph<=16'h2078;
11'd1649:glyph<=16'h3FF0;
11'd1650:glyph<=16'h3FE0;
11'd1651:glyph<=16'h1FC0;
11'd1667:glyph<=16'h0070;
11'd1668:glyph<=16'h00F0;
11'd1669:glyph<=16'h00F0;
11'd1670:glyph<=16'h01F0;
11'd1671:glyph<=16'h03F0;
11'd1672:glyph<=16'h0370;
11'd1673:glyph<=16'h0770;
11'd1674:glyph<=16'h0E70;
11'd1675:glyph<=16'h1C70;
11'd1676:glyph<=16'h3870;
11'd1677:glyph<=16'h7070;
11'd1678:glyph<=16'h7FFC;
11'd1679:glyph<=16'h7FFC;
11'd1680:glyph<=16'h7FFC;
11'd1681:glyph<=16'h0070;
11'd1682:glyph<=16'h0070;
11'd1683:glyph<=16'h0070;
11'd1699:glyph<=16'h0FF0;
11'd1700:glyph<=16'h1FF0;
11'd1701:glyph<=16'h1FF0;
11'd1702:glyph<=16'h1C00;
11'd1703:glyph<=16'h1C00;
11'd1704:glyph<=16'h1C00;
11'd1705:glyph<=16'h1FC0;
11'd1706:glyph<=16'h1FF0;
11'd1707:glyph<=16'h1FF0;
11'd1708:glyph<=16'h0078;
11'd1709:glyph<=16'h0038;
11'd1710:glyph<=16'h0038;
11'd1711:glyph<=16'h0038;
11'd1712:glyph<=16'h1078;
11'd1713:glyph<=16'h1FF0;
11'd1714:glyph<=16'h1FE0;
11'd1715:glyph<=16'h0FC0;
11'd1731:glyph<=16'h01F8;
11'd1732:glyph<=16'h07F8;
11'd1733:glyph<=16'h0FF8;
11'd1734:glyph<=16'h1E08;
11'd1735:glyph<=16'h1C00;
11'd1736:glyph<=16'h1800;
11'd1737:glyph<=16'h39E0;
11'd1738:glyph<=16'h3FF8;
11'd1739:glyph<=16'h3FF8;
11'd1740:glyph<=16'h3C3C;
11'd1741:glyph<=16'h381C;
11'd1742:glyph<=16'h381C;
11'd1743:glyph<=16'h381C;
11'd1744:glyph<=16'h1C3C;
11'd1745:glyph<=16'h1FF8;
11'd1746:glyph<=16'h0FF0;
11'd1747:glyph<=16'h03E0;
11'd1763:glyph<=16'h7FFC;
11'd1764:glyph<=16'h7FFC;
11'd1765:glyph<=16'h7FFC;
11'd1766:glyph<=16'h0038;
11'd1767:glyph<=16'h0078;
11'd1768:glyph<=16'h0070;
11'd1769:glyph<=16'h00F0;
11'd1770:glyph<=16'h01E0;
11'd1771:glyph<=16'h01C0;
11'd1772:glyph<=16'h03C0;
11'd1773:glyph<=16'h03C0;
11'd1774:glyph<=16'h0780;
11'd1775:glyph<=16'h0780;
11'd1776:glyph<=16'h0780;
11'd1777:glyph<=16'h0F00;
11'd1778:glyph<=16'h0F00;
11'd1779:glyph<=16'h0F00;
11'd1795:glyph<=16'h03C0;
11'd1796:glyph<=16'h0FF0;
11'd1797:glyph<=16'h1FF8;
11'd1798:glyph<=16'h1E78;
11'd1799:glyph<=16'h1C38;
11'd1800:glyph<=16'h1C38;
11'd1801:glyph<=16'h0E70;
11'd1802:glyph<=16'h07E0;
11'd1803:glyph<=16'h07F0;
11'd1804:glyph<=16'h1FF8;
11'd1805:glyph<=16'h381C;
11'd1806:glyph<=16'h381C;
11'd1807:glyph<=16'h381C;
11'd1808:glyph<=16'h3C3C;
11'd1809:glyph<=16'h1FF8;
11'd1810:glyph<=16'h1FF8;
11'd1811:glyph<=16'h07E0;
11'd1827:glyph<=16'h07C0;
11'd1828:glyph<=16'h0FE0;
11'd1829:glyph<=16'h1FF0;
11'd1830:glyph<=16'h3C70;
11'd1831:glyph<=16'h3838;
11'd1832:glyph<=16'h3838;
11'd1833:glyph<=16'h3838;
11'd1834:glyph<=16'h3C78;
11'd1835:glyph<=16'h1FF8;
11'd1836:glyph<=16'h1FF8;
11'd1837:glyph<=16'h07B8;
11'd1838:glyph<=16'h0038;
11'd1839:glyph<=16'h0070;
11'd1840:glyph<=16'h10F0;
11'd1841:glyph<=16'h1FE0;
11'd1842:glyph<=16'h1FC0;
11'd1843:glyph<=16'h1F80;
default:glyph<=16'd0;endcase end
endmodule

// Pixel-domain source dimensions change in blanking. Complete pair in20 clocks.
// Metadata changes restart conversion; stale digits are never marked valid.
module hud_size_bcd(input wire clk,rst_n,input wire [15:0] width,height,
 output reg [15:0] width_bcd,height_bcd,output wire valid);
 reg [15:0] saved_w,saved_h,w_result,bcd;
 reg [9:0] binary;reg [3:0] count;reg [1:0] phase;reg have;
 wire range_ok=width>=16'd1 && width<=16'd1023 && height>=16'd1 && height<=16'd1023;
 assign valid=have && range_ok && width==saved_w && height==saved_h;
 function [15:0] dabble;input [15:0] x;reg [15:0] a;begin
  a=x;
  if(x[3:0]>=5)a[3:0]=x[3:0]+4'd3;
  if(x[7:4]>=5)a[7:4]=x[7:4]+4'd3;
  if(x[11:8]>=5)a[11:8]=x[11:8]+4'd3;
  // 10-bit conversion cannot reach5 in the thousands nibble before any shift.
  dabble=a;
 end endfunction
 wire [15:0] adjusted=dabble(bcd);
 wire [15:0] next_bcd={adjusted[14:0],binary[9]};
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin saved_w<=0;saved_h<=0;w_result<=0;bcd<=0;binary<=0;count<=0;phase<=0;have<=0;width_bcd<=0;height_bcd<=0;end
  else if(width!=saved_w || height!=saved_h)begin
   saved_w<=width;saved_h<=height;have<=0;bcd<=0;binary<=width[9:0];count<=0;phase<=range_ok ? 2'd1:2'd0;
  end else if(phase!=0)begin
   bcd<=next_bcd;binary<={binary[8:0],1'b0};
   if(count==9)begin
    count<=0;
    if(phase==1)begin w_result<=next_bcd;bcd<=0;binary<=saved_h[9:0];phase<=2;end
    else begin width_bcd<=w_result;height_bcd<=next_bcd;have<=1;phase<=0;end
   end else count<=count+1'b1;
  end
 end
endmodule

//125: HUD native bold glyphs; 4096 capacity rows in two existing BRAM32K blocks.
// Only four1/2-row simple glyphs use logic; missing rows are returned as zero.
module shared_ui_font #(parameter INTERVAL=0)(input clk,help_on,hud_enable,pod_enable,input [10:0] hud_addr,pod_addr,input [12:0] help_addr,
 input [15:0] help_spill_word,
 input interval_on,input [10:0] interval_addr,
 output wire [15:0] hud_glyph,pod_glyph,help_glyph);
function [22:0] hud_meta;input [6:0] id;begin case(id)7'd0:hud_meta=23'h0F0000;7'd1:hud_meta=23'h02D001;7'd2:hud_meta=23'h02D00D;7'd3:hud_meta=23'h02D019;7'd4:hud_meta=23'h02D025;7'd5:hud_meta=23'h02D031;7'd6:hud_meta=23'h02D03D;7'd7:hud_meta=23'h02D049;7'd8:hud_meta=23'h02D055;7'd9:hud_meta=23'h02D061;7'd10:hud_meta=23'h02D06D;7'd11:hud_meta=23'h00E079;7'd12:hud_meta=23'h01E088;7'd13:hud_meta=23'h01E096;7'd14:hud_meta=23'h04A0A4;7'd15:hud_meta=23'h01E0AB;7'd16:hud_meta=23'h02D0B9;7'd17:hud_meta=23'h01E0C5;7'd18:hud_meta=23'h00E0D3;7'd19:hud_meta=23'h0370E2;7'd20:hud_meta=23'h0370E7;7'd21:hud_meta=23'h00E0EC;7'd22:hud_meta=23'h01E0FB;7'd23:hud_meta=23'h00E109;7'd24:hud_meta=23'h00E118;7'd25:hud_meta=23'h01E127;7'd26:hud_meta=23'h01E135;7'd27:hud_meta=23'h00D143;7'd28:hud_meta=23'h01D151;7'd29:hud_meta=23'h01E15E;7'd30:hud_meta=23'h00D16C;7'd31:hud_meta=23'h01D17A;7'd32:hud_meta=23'h01E187;7'd33:hud_meta=23'h01E195;7'd34:hud_meta=23'h01E1A3;7'd35:hud_meta=23'h01E1B1;7'd36:hud_meta=23'h01E1BF;7'd37:hud_meta=23'h01E1CD;7'd38:hud_meta=23'h01E1DB;7'd39:hud_meta=23'h00E1E9;7'd40:hud_meta=23'h01E1F8;7'd41:hud_meta=23'h356000;7'd42:hud_meta=23'h01E206;7'd43:hud_meta=23'h01E214;7'd44:hud_meta=23'h00E222;7'd45:hud_meta=23'h01D231;7'd46:hud_meta=23'h01E23E;7'd47:hud_meta=23'h01D24C;7'd48:hud_meta=23'h01E259;7'd49:hud_meta=23'h01E267;7'd50:hud_meta=23'h01E275;7'd51:hud_meta=23'h01D283;7'd52:hud_meta=23'h01D290;7'd53:hud_meta=23'h01E29D;7'd54:hud_meta=23'h01E2AB;7'd55:hud_meta=23'h01E2B9;7'd56:hud_meta=23'h478000;7'd57:hud_meta=23'h155000;7'd58:hud_meta=23'h0392C7;7'd59:hud_meta=23'h0252CE;7'd60:hud_meta=23'h02D2D2;7'd61:hud_meta=23'h02D2DE;7'd62:hud_meta=23'h0F0000;7'd63:hud_meta=23'h0F0000;7'd64:hud_meta=23'h0F0000;7'd65:hud_meta=23'h0F0000;7'd66:hud_meta=23'h0F0000;7'd67:hud_meta=23'h0F0000;7'd68:hud_meta=23'h0F0000;7'd69:hud_meta=23'h0F0000;7'd70:hud_meta=23'h0F0000;7'd71:hud_meta=23'h0F0000;7'd72:hud_meta=23'h0F0000;7'd73:hud_meta=23'h0F0000;7'd74:hud_meta=23'h0F0000;7'd75:hud_meta=23'h0F0000;7'd76:hud_meta=23'h0F0000;7'd77:hud_meta=23'h0F0000;7'd78:hud_meta=23'h0F0000;7'd79:hud_meta=23'h0F0000;7'd80:hud_meta=23'h02C2EA;7'd81:hud_meta=23'h02C2F5;7'd82:hud_meta=23'h02C300;7'd83:hud_meta=23'h02C30B;7'd84:hud_meta=23'h02C316;7'd85:hud_meta=23'h02C321;7'd86:hud_meta=23'h02C32C;7'd87:hud_meta=23'h02C337;7'd88:hud_meta=23'h02C342;7'd89:hud_meta=23'h02C34D;7'd90:hud_meta=23'h0F0000;7'd91:hud_meta=23'h0F0000;7'd92:hud_meta=23'h0F0000;7'd93:hud_meta=23'h0F0000;7'd94:hud_meta=23'h0F0000;7'd95:hud_meta=23'h0F0000;7'd96:hud_meta=23'h03F358;7'd97:hud_meta=23'h003365;7'd98:hud_meta=23'h03F369;7'd99:hud_meta=23'h003376;7'd100:hud_meta=23'h03F37A;7'd101:hud_meta=23'h003387;7'd102:hud_meta=23'h03F38B;7'd103:hud_meta=23'h003398;7'd104:hud_meta=23'h03F39C;7'd105:hud_meta=23'h0033A9;7'd106:hud_meta=23'h03F3AD;7'd107:hud_meta=23'h0033BA;7'd108:hud_meta=23'h03F3BE;7'd109:hud_meta=23'h0033CB;7'd110:hud_meta=23'h03F3CF;7'd111:hud_meta=23'h0033DC;7'd112:hud_meta=23'h03F3E0;7'd113:hud_meta=23'h0033ED;7'd114:hud_meta=23'h03F3F1;7'd115:hud_meta=23'h0033FE;7'd116:hud_meta=23'h0F0000;7'd117:hud_meta=23'h0F0000;7'd118:hud_meta=23'h0F0000;7'd119:hud_meta=23'h0F0000;7'd120:hud_meta=23'h0F0000;7'd121:hud_meta=23'h0F0000;7'd122:hud_meta=23'h0F0000;7'd123:hud_meta=23'h0F0000;7'd124:hud_meta=23'h0F0000;7'd125:hud_meta=23'h0F0000;7'd126:hud_meta=23'h0F0000;7'd127:hud_meta=23'h0F0000;default:hud_meta=23'h0F0000;endcase end endfunction
function [22:0] pod_meta;input [6:0] id;begin case(id)7'd0:pod_meta=23'h0F0000;7'd1:pod_meta=23'h02D453;7'd2:pod_meta=23'h02D499;7'd3:pod_meta=23'h02D474;7'd4:pod_meta=23'h02D7A1;7'd5:pod_meta=23'h02D764;7'd6:pod_meta=23'h02D4A5;7'd7:pod_meta=23'h02D77E;7'd8:pod_meta=23'h02D47F;7'd9:pod_meta=23'h02D45E;7'd10:pod_meta=23'h02D789;7'd11:pod_meta=23'h05D423;7'd12:pod_meta=23'h02D469;7'd13:pod_meta=23'h02D4B1;7'd14:pod_meta=23'h0274BD;7'd15:pod_meta=23'h01F755;7'd16:pod_meta=23'h01E4C3;7'd17:pod_meta=23'h01E4D1;7'd18:pod_meta=23'h02E4DF;7'd19:pod_meta=23'h02E4EC;7'd20:pod_meta=23'h01F4F9;7'd21:pod_meta=23'h0881EB;7'd22:pod_meta=23'h01F508;7'd23:pod_meta=23'h01E4D1;7'd24:pod_meta=23'h01F517;7'd25:pod_meta=23'h0CF526;7'd26:pod_meta=23'h01F755;7'd27:pod_meta=23'h01D795;7'd28:pod_meta=23'h01F7EC;7'd29:pod_meta=23'h02C74C;7'd30:pod_meta=23'h0F0000;7'd31:pod_meta=23'h0F0000;7'd32:pod_meta=23'h01F7AD;7'd33:pod_meta=23'h01F7CA;7'd34:pod_meta=23'h05B7E6;7'd35:pod_meta=23'h0F0000;7'd36:pod_meta=23'h05B402;7'd37:pod_meta=23'h0F0000;7'd38:pod_meta=23'h02E4EC;7'd39:pod_meta=23'h01F4F9;7'd40:pod_meta=23'h01E4D1;7'd41:pod_meta=23'h02E4DF;7'd42:pod_meta=23'h0F0000;7'd43:pod_meta=23'h0F0000;7'd44:pod_meta=23'h0F0000;7'd45:pod_meta=23'h0F0000;7'd46:pod_meta=23'h0F0000;7'd47:pod_meta=23'h02D469;7'd48:pod_meta=23'h02D4B1;7'd49:pod_meta=23'h0F0000;7'd50:pod_meta=23'h02F52A;7'd51:pod_meta=23'h01E7D8;7'd52:pod_meta=23'h01F755;7'd53:pod_meta=23'h01E4C3;7'd54:pod_meta=23'h0F0000;7'd55:pod_meta=23'h0F0000;7'd56:pod_meta=23'h0274BD;7'd57:pod_meta=23'h0F0000;7'd58:pod_meta=23'h01F538;7'd59:pod_meta=23'h02F547;7'd60:pod_meta=23'h0F0000;7'd61:pod_meta=23'h0F0000;7'd62:pod_meta=23'h01F755;7'd63:pod_meta=23'h01E4C3;7'd64:pod_meta=23'h02F42A;7'd65:pod_meta=23'h01F445;7'd66:pod_meta=23'h01F555;7'd67:pod_meta=23'h01F564;7'd68:pod_meta=23'h01E573;7'd69:pod_meta=23'h01F755;7'd70:pod_meta=23'h01E4C3;7'd71:pod_meta=23'h01F48A;7'd72:pod_meta=23'h01E581;7'd73:pod_meta=23'h01F416;7'd74:pod_meta=23'h00F58F;7'd75:pod_meta=23'h02E59F;7'd76:pod_meta=23'h0CF526;7'd77:pod_meta=23'h00E5AC;7'd78:pod_meta=23'h01F5BB;7'd79:pod_meta=23'h01F5CA;7'd80:pod_meta=23'h01F76F;7'd81:pod_meta=23'h0881EB;7'd82:pod_meta=23'h02F408;7'd83:pod_meta=23'h01F5D9;7'd84:pod_meta=23'h01E5E8;7'd85:pod_meta=23'h00F5F6;7'd86:pod_meta=23'h01F606;7'd87:pod_meta=23'h02F615;7'd88:pod_meta=23'h0CF526;7'd89:pod_meta=23'h01F623;7'd90:pod_meta=23'h01F623;7'd91:pod_meta=23'h01F7BB;7'd92:pod_meta=23'h02F632;7'd93:pod_meta=23'h01E640;7'd94:pod_meta=23'h02F64E;7'd95:pod_meta=23'h02F65C;7'd96:pod_meta=23'h02D469;7'd97:pod_meta=23'h02D4B1;7'd98:pod_meta=23'h01F66A;7'd99:pod_meta=23'h01F679;7'd100:pod_meta=23'h0F0000;7'd101:pod_meta=23'h0F0000;7'd102:pod_meta=23'h02D77E;7'd103:pod_meta=23'h02F688;7'd104:pod_meta=23'h01E437;7'd105:pod_meta=23'h01F755;7'd106:pod_meta=23'h01E4C3;7'd107:pod_meta=23'h02D696;7'd108:pod_meta=23'h01D6A2;7'd109:pod_meta=23'h01D6AF;7'd110:pod_meta=23'h01D6BC;7'd111:pod_meta=23'h02D6C9;7'd112:pod_meta=23'h02D499;7'd113:pod_meta=23'h02D4A5;7'd114:pod_meta=23'h02D6C9;7'd115:pod_meta=23'h01D6AF;7'd116:pod_meta=23'h01D6BC;7'd117:pod_meta=23'h0F0000;7'd118:pod_meta=23'h01D6D5;7'd119:pod_meta=23'h01D6E2;7'd120:pod_meta=23'h01E4D1;7'd121:pod_meta=23'h01D6EF;7'd122:pod_meta=23'h02D6FC;7'd123:pod_meta=23'h01D708;7'd124:pod_meta=23'h01D715;7'd125:pod_meta=23'h01D722;7'd126:pod_meta=23'h0F0000;7'd127:pod_meta=23'h0F0000;default:pod_meta=23'h0F0000;endcase end endfunction
function [22:0] interval_meta;input [6:0] id;begin case(id)7'd1:interval_meta=23'h02D453;7'd2:interval_meta=23'h02D499;7'd3:interval_meta=23'h02D474;7'd4:interval_meta=23'h02D7A1;7'd5:interval_meta=23'h02D764;7'd6:interval_meta=23'h02D4A5;7'd7:interval_meta=23'h02D77E;7'd8:interval_meta=23'h02D47F;7'd9:interval_meta=23'h02D45E;7'd10:interval_meta=23'h02D789;7'd12:interval_meta=23'h02D469;7'd13:interval_meta=23'h02D4B1;7'd14:interval_meta=23'h0274BD;7'd34:interval_meta=23'h01E72F;7'd35:interval_meta=23'h01F73D;7'd110:interval_meta=23'h01E1A3;7'd111:interval_meta=23'h01E1B1;default:interval_meta=23'h0F0000;endcase end endfunction

function [15:0] tiny_row;input [2:0] id;input [3:0] row;begin case({id,row})
7'd21:tiny_row=16'h07C0;
7'd40:tiny_row=16'hFFFF;
7'd53:tiny_row=16'h0180;
7'd54:tiny_row=16'h0180;
7'd71:tiny_row=16'h0180;
7'd72:tiny_row=16'h0180;
default:tiny_row=0;endcase end endfunction
wire [22:0] hm=hud_meta(hud_addr[10:4]);
wire [22:0] pm=pod_meta(pod_addr[10:4]);
wire interval_select=INTERVAL && interval_on;
wire [22:0] im=interval_meta(interval_addr[10:4]);
wire [22:0] bm=interval_select ? im:pm;
wire [3:0] br=interval_select ? interval_addr[3:0]:pod_addr[3:0];
wire [11:0] help_shared_addr=help_addr[11:0];
wire hv=hud_addr[3:0]>=hm[19:16] && hud_addr[3:0]<=hm[15:12];
wire interval_font=!help_on && interval_select && interval_addr[10:4]>=7'd112 && interval_addr[10:4]<=7'd122;
wire [6:0] interval_slot=interval_addr[10:4]+7'd5;
wire bv=help_on ? !help_addr[12]:interval_font || (br>=bm[19:16] && br<=bm[15:12]);
wire [3:0] hd=hud_addr[3:0]-hm[19:16],bd=br-bm[19:16];
wire [11:0] ha=hm[11:0]+{8'd0,hd},ba=help_on ? help_shared_addr:interval_font ? {1'b1,interval_slot,br}:bm[11:0]+{8'd0,bd};
wire [15:0] a0,a1,b0,b1;reg hb,bb,hf,bf,hvalid,bvalid,help_extra_d;reg [15:0] fa,fb;
always @(posedge clk)begin
 if(hud_enable)begin hb<=ha[11];hf<=hm[22:20]!=0;hvalid<=hv;fa<=tiny_row(hm[22:20],hud_addr[3:0]);end
 if(pod_enable || help_on)begin help_extra_d<=help_on && help_addr[12];bb<=ba[11];bf<=!help_on && bm[22:20]!=0;bvalid<=bv;fb<=tiny_row(bm[22:20],br);end
end
assign hud_glyph=!hvalid ? 16'd0:hf ? fa:hb ? a1:a0;
assign pod_glyph=!bvalid ? 16'd0:bf ? fb:bb ? b1:b0;assign help_glyph=help_extra_d ? help_spill_word:pod_glyph;
EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),.REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
.INIT_00(256'h0FC007C001C003E007F007700E380E380E380E380E380E38077007F003E00000),
.INIT_01(256'h01E000E000700070047007F003C001C001C001C001C001C001C001C001C00DC0),
.INIT_02(256'h07F004380038007803F003E000700070047007F007C00FF00FF00E0007000380),
.INIT_03(256'h060007F807F8006000601FF81FF81C600E600660036001E001E000E0006007E0),
.INIT_04(256'h0E300FF00EE00E00070003E001E003E007F0007800380038007807F007E00600),
.INIT_05(256'h0700070003800380018001C000C000E000601FF01FF003C007E00F300E300E30),
.INIT_06(256'h0E7007F003E003C007E00C300C300C3007E007C00E700C300C3007E003C00700),
.INIT_07(256'h3FFE780F3C1E1E1C0E380770022007C007E00470003803B807F80E780C380C38),
.INIT_08(256'h7FFF7FFF3DD627D23FFE7EFF18CC18CC008030F03CF81E180E18061807181FF8),
.INIT_09(256'h7FFF03B027F63BFE1FEC17EC3B243FFE7FFF01C0210C338C398C3CDE7EFF18CC),
.INIT_0A(256'h3BE63F7633F63FFE3FFE0610033003E001C001E00360063001C001C001C07FFF),
.INIT_0B(256'h1FF81FF81FFF1FFF1C301C301C303FFE3FFE37F637F6306633E63F9E363E33E6),
.INIT_0C(256'h0FC63FFE3FFE3FFC1FFE1FFE3FFE664C3EFC1FFF183020187018381818181818),
.INIT_0D(256'h0DFE0CDC3CD83CD831FF31FF3CC03CF00CF83CD83CCC00C60004001C30FE38C6),
.INIT_0E(256'h1EE618E619FE19FE0010000C7FFE000C0010080030007FFE3000080038023CF7),
.INIT_0F(256'h1BFE7F1C7DFC18FC18C0010003BC03BE19CE1CC61EC61EC61AC618C678E67EE6),
.INIT_10(256'h404240422444238410080C3007E033067F8F19DC18781FFF3FFF7F367F361BFE),
.INIT_11(256'h406243C24202220423E410080C3007E007E00C30100823842444404240424382),
.INIT_12(256'h3FFE3FFE00001FFC1C1C1FFC3FFE7FFF01C007E00C30100821C4226440224022),
.INIT_13(256'h339837FC37FC33F833F83FFE3FFE33183FFE3FFF00C0301C3C3E0E3307F337F6),
.INIT_14(256'h0FC001C000C07FFF7FFF00C000C03FFE3FFE00C03FC03FFE003C20067FBF71F8),
.INIT_15(256'h01800180019C3FDE7FC633E63266186618667F667F66006600FE3FFE3F600780),
.INIT_16(256'h37FF23FF7F0E7F0E380E3FFE3FFE380E3FFE3FFE380E3FFE3FFE380E3FFE3FFE),
.INIT_17(256'h30E03FF03FFC30EE30E630E0207C607C320E3B0E1F2E1E7E0CEE1ECE1ECE3E0E),
.INIT_18(256'h00180018001800180018001C000C000C0006007E38FE3FE73FE733E630E030E0),
.INIT_19(256'h1C000C000C000C000C000C000C001C001800180030000006000C000C001C0018),
.INIT_1A(256'h0CFE7EC67FC60CF67EF87EDC6DCC3DC231877ECE7F7C18781838300018001800),
.INIT_1B(256'h010033007B861BFE1B761BFE7BF67FFE1F371BFE19FC7FFF7DBC1BFE1BFE0C7C),
.INIT_1C(256'h0100010001000100010001000100010001000100010001000100054003800380),
.INIT_1D(256'h05FA1422340227FE400001000380038005400100010001000100010001000100),
.INIT_1E(256'h7FFC000004200420FFFF04200420103E0802488234F22C9224F2240225FAE422),
.INIT_1F(256'h030001800180018000C000C000C000600400040004F804040404040404040404),
.INIT_20(256'h0068005800D800D800580068002C00340016001A0C0006000600060003000300),
.INIT_21(256'h16001A000B000D0005800D800D000B001A00160034002C00001A00160034002C),
.INIT_22(256'h273F77FC36FC3FFE300037FE30003FFE00001FFC180C1FFC180C1FFC2C003400),
.INIT_23(256'h3FFE01C0303E3C7E1C670E67066206607FFF7FFF01C00DD83DDE19CC01C00006),
.INIT_24(256'h77FF37FF1988098C222233661FFC180C1FFC00007FFF0E381FFC180C1FFC01C0),
.INIT_25(256'h3DF631E63FFE3FFE01C07FFF7FFF1CD21EFF16FE37CC73CC73DE3FFE1FFE27FA),
.INIT_26(256'h7C1F3FFE1C1C0E387FFF06300E383FFE0630309C31DE31DE37FE31F637DE3FFE),
.INIT_27(256'h37FE3EF61FFE07FE17FE3FFE766607FE10663B06037E0FFC0C0E0C0E0FFC3C1A),
.INIT_28(256'h1B061FDF19FE18F03AF87FBC7BEC39FE1DFE0CC07FFF7FFF0180263E3666376E),
.INIT_29(256'h17FE3FFE20603FFE3FFE33F631E63F3633FE3FFE3FFE7C8F3E3F3FFF3FFF01C0),
.INIT_2A(256'h230C030C13FC3BFC33FC240E7E7E377B337B3B7B1378000013FE3FFE238E01CC),
.INIT_2B(256'h13FE3FFE2606070617FE3FFE27FE0FFF3FFF36D636D636D637FE07FE13FC33FC),
.INIT_2C(256'h044003800100010001000FE001000100010037FF37FF30D833DC3FDE16DA00D8),
.INIT_2D(256'h22201C1003E006100C00180018001800180018000C000C00061001E003800440),
.INIT_2E(256'h0C600C600C600EE007C003800838044404440244014401381C80228022402220),
.INIT_2F(256'h01800180018001800180018001800180058007800180038007C00EE00C600C60),
.INIT_30(256'h078000C008C00FC00F800FE00FE00E000700038000C00060006008600FE007C0),
.INIT_31(256'h00C01FF01FF018C00CC006C003C001C001C000C00F800FC00860006000E007C0),
.INIT_32(256'h0C00060007C003C007800FC00060006000600FE00F800C000C000FE00FE000C0),
.INIT_33(256'h0600030003000180018000C000C01FE01FE0038007C00C600C600C600FE00DC0),
.INIT_34(256'h0C6007C0038007C00FE00C600C600C6007C007C00C600C600FE007C006000600),
.INIT_35(256'h381C381C381C1C3C1E381FF80FF003E0078007C000C0006007600FE00C600C60),
.INIT_36(256'h01C001C019C01FC01FC007C001C007C00FF01FF81C383C38381C381C381C381C),
.INIT_37(256'h0038003818781FF81FF007C001C001C001C001C001C001C001C001C001C001C0),
.INIT_38(256'h007010F01FF01FE00FC03FF83FF83FF83C001E000F0007C003E000F000700038),
.INIT_39(256'h01F000F000F000701FC03FE03FF020780038003800780FF00FC00FE000E00070),
.INIT_3A(256'h1FF01FF00FF00070007000707FFC7FFC7FFC707038701C700E700770037003F0),
.INIT_3B(256'h07F801F80FC01FE01FF0107800380038003800781FF01FF01FC01C001C001C00),
.INIT_3C(256'h7FFC03E00FF01FF81C3C381C381C381C3C3C3FF83FF839E018001C001E080FF8),
.INIT_3D(256'h0F000F000F0007800780078003C003C001C001E000F00070007800387FFC7FFC),
.INIT_3E(256'h1FF81FF83C3C381C381C381C1FF807F007E00E701C381C381E781FF80FF003C0),
.INIT_3F(256'h1FE010F00070003807B81FF81FF83C783838383838383C701FF00FE007C007E0),
.INIT_40(256'h0000C0027FFE18180C30066003C0018001C001E001F001E001C001801F801FC0),
.INIT_41(256'h018001800180FFFF04200C3018187FFE0180010010040FF800F0042002007FFE),
.INIT_42(256'h6186618661867FFE018001800000000000000000000001800180018001807FFE),
.INIT_43(256'h30A010E0106004441644320663FE41000180018001800180018061867FFE6186),
.INIT_44(256'h00100010FFFF018001807FFEC59068903FFF3060102008024C06420C61182090),
.INIT_45(256'h037001E0037006300610041804180418041806180630037001E004300C107FFE),
.INIT_46(256'h18041804180C180C0C18077803E00730061804180610037001E0033006100630),
.INIT_47(256'h07F8060006000300018000E00030003000100030077003E00F780C18180C180C),
.INIT_48(256'h1FFC000040027FFE01800100018001800180008000C000400060002000300030),
.INIT_49(256'h00C000C000C000C003C001C000406000307E18630C43044004407FFE00000000),
.INIT_4A(256'h0670003000100030007003C0020002000200030003F000C000C000C000C000C0),
.INIT_4B(256'h03F0008000800C180C300C600CC00D800F000F000D800CC00C600C300C3007C0),
.INIT_4C(256'h4060606020602060206007FE20606060C060006017FE306040400120014001C0),
.INIT_4D(256'h18084478440C7C0C440C444C44CC448C448C7C0C440C47FF440C7C0C000C4FFF),
.INIT_4E(256'h166037FE2360636018021F0E19381860184018801980FFFF1A00198018601818),
.INIT_4F(256'h330731FC3070FC8C310433FE30000FFFD800341E2712211221922190EFFF0060),
.INIT_50(256'h61FC610061877E8C60CC60CC7CFC0600E0203020302037FF3020F0207BFE3820),
.INIT_51(256'h442247E24422442247E24002180233FE2000630361CEF0787E30604860CC7E84),
.INIT_52(256'h0C300C300C300C300C307FFE1000100010001800403E4002440247E244224422),
.INIT_53(256'h22CC2284E20403FE1200320023FC601E403030301830083008300C300C30FFFF),
.INIT_54(256'h67E6642664266426642667E6600660067FFE0FFFD8007B022DC6247C26382678),
.INIT_55(256'h3308F00877FF300010001FFFC820602033FE1020082060067FFE600660066426),
.INIT_56(256'h322633FEB226FFFE3E23392C30F837FFF928322C37FC301E3078300830883188),
.INIT_57(256'h46C66678223822382228326C3F4430C430C6FF7F004008601020E20623FE3226),
.INIT_58(256'h0C30818EC0DB5E7362312238236C23643F44204020403FFF0040004C00489D82),
.INIT_59(256'h7FFE300C3FFC300C300C300C300C3FFC018001807FFE01800DB00C30FFFF0C30),
.INIT_5A(256'h08601860306020601F800180008000800080008000800080008000E00038000E),
.INIT_5B(256'h7D8645FE458645867DFE27FF38603C6030603060306030603060F060007E0060),
.INIT_5C(256'h7BFF482049FE48204BFF7820418245E67DAC4598459C45B67DA345A645FE4586),
.INIT_5D(256'h0C600C600C600C600C600C600C60013C490279FE4902490279FE490249FE4800),
.INIT_5E(256'h68C208C0FFFE180618067E0618FE18004000603E306210631863086308600C60),
.INIT_5F(256'h300C300A3FF930083FF8300830083FF803000100CFFF5C007800687E6FC268C2),
.INIT_60(256'h08120813FF1308FF88187E38612C33061CFE180060F03C18070801C80078FFFC),
.INIT_61(256'h644C24803FFE221022102FFE221020063FFE20063FFE42F07E10421042107E10),
.INIT_62(256'h08040FFCC8046FFC38041FFC0C00FFFF02007FFE01007FC0007E4606479C6430),
.INIT_63(256'h400060FF33801C200C201C209620F2226226633C23303F201020102008040FFC),
.INIT_64(256'h20083FF8467C7E0642064202421242327E22426243C2428246C27E7E10401060),
.INIT_65(256'h20043FFC20043FFCC006482F686F644926C8238821882388228826C82C482828),
.INIT_66(256'h018001807FFE04600C3018106786399C0DB03FFC300C3FFC00007FFE01003FFC),
.INIT_67(256'h40C25FFA40424042080213FE20004006300E0C180620024003C001807FFE0180),
.INIT_68(256'h318C3FFC318C318C3FFC018001807FFE403E43C25042484244424242414240C2),
.INIT_69(256'h1B3019E01FF81FFC78D87CD87FF81FF818C018C03078300C300C300CFFFF318C),
.INIT_6A(256'h18C003F87FFC380036C837D031C037F876D876D807F837F837F820C01E081F38),
.INIT_6B(256'h2F9C2DB03CF07C6030C030C033F03FF83CDC36D872F073F031E037F83FF818C0),
.INIT_6C(256'h3E683F6C7F6C1B7839F07C600C6039F83FFC0C107D903D783C587C0868F02FF8),
.INIT_6D(256'h3F8837A83FA873287FE87FA835A8362837A81F8810081B001BC018E07C307E78),
.INIT_6E(256'h1800100038603C603C6034603060306073FC77FC006010603860306030303E38),
.INIT_6F(256'h37FC18C018C008C001E001F000383FD87FD800181FF81FF818001FF81FFC1800),
.INIT_70(256'h3FF830183FF830183FF830183FF8030010C014C81EDC16D813F071E071E037F8),
.INIT_71(256'h33603360307873F87FFC380033F87B187BF8331833F801882FEC3CF801980180),
.INIT_72(256'h0080220023FC3E3022FC3F3023FC37B036003FF83F881CF83E887FF8267877FC),
.INIT_73(256'h186030602060063E22323F322DFE2D32AD32EDFE6D327D3227FE231831087CFC),
.INIT_74(256'h034003007FFC7FFC04022606330C3988349830D0305030603060F06000600860),
.INIT_75(256'h0818001C1FFC08000C00FFFF040006007FFE03000300030803180330036003E0),
.INIT_76(256'h0020002000300FF8042006200320012000A000E000600060003000E001C00660),
.INIT_77(256'h019000F00F8301C27DA473A45598C89848987F98205A7F5A61627F7F61207F20),
.INIT_78(256'h03F80638061804100630077001E003300610061806180618073007E006000300),
.INIT_79(256'h06602E306E283E1C3E183E183E100E8001800380030003C00660003000100010),
.INIT_7A(256'h0C200460044007C00670003000100030006003C0006000300030026003C007E0),
.INIT_7B(256'h00001000300027FC600031F018100C100418041806183FF8C002600630181810),
.INIT_7C(256'hFD22C13241FE3C20202030200FFFD800741E261223122112211021102110EFFE),
.INIT_7D(256'h4C0065C325FE2486FCC4204830603020382034203020313231FEFD2231223122),
.INIT_7E(256'h1998318C21840180038007800F80078003800180C10665FE3D061906390649FE),
.INIT_7F(256'hFFFFFFFFFFFF03C003C000067FFE0006000600063FFE000600067FFE018009B0)) bank0(.clka(clk),.addra(ha[10:0]),.doa(a0),.dia(16'd0),.bytea(1'b0),.bytewea(1'b0),.csa(hud_enable && hv && hm[22:20]==0 && ha[11]==1'd0),.wea(1'b0),.rsta(1'b0),.ocea(1'b1),
.clkb(clk),.addrb(ba[10:0]),.dob(b0),.dib(16'd0),.byteb(1'b0),.byteweb(1'b0),.csb((pod_enable || help_on) && bv && (help_on || bm[22:20]==0) && ba[11]==1'd0),.web(1'b0),.rstb(1'b0),.oceb(1'b1));
EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),.REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
.INIT_00(256'hFFFFFFFF03C003C07FFE7FFE7FFE1E781C383C3C1C38FFFFFFFFFFFF03C003C0),
.INIT_01(256'hFDE8FDE0FDE0FDFF71FF71FF700370077003000F03CF03CF03DF03C003C0FFFF),
.INIT_02(256'hF3FF73FF7003700370037003700370FFF8FFFCFFFDE07FF07CF8707C703E701C),
.INIT_03(256'h7F007800783F787F787FFFF8FFF0FFFF78FF78FF78F078F078F08000F000F3FF),
.INIT_04(256'h0700C070F078F87FF87F787F78707870787F787F787FF870F878FE7FFF7F7F7F),
.INIT_05(256'h070F070FFF0FFF0FFF0F000F000FFF0FFF8FFF8F078F0380C200FF1FFF9FFF9F),
.INIT_06(256'h0783878387FF87FF07FF07FF070F070FFF0FFF0FFF0F070F070FFF0FFF0FFF0F),
.INIT_07(256'h0F030F030F8307FF07FF07FF07FF078307830783078307FF07FF07FF07FF0783),
.INIT_08(256'h3E007C003F8F178F078FFF8FFF8FFF8FC00FC00F800006010E031F039F038F03),
.INIT_09(256'h000EFF8FFF8FFF8FC00EC00EC00FC00FC01FFF1FFF3FFF000200071F0F9F1F1F),
.INIT_0A(256'hFFF3C0F3C0F3C0F0C0F0FFF0FFF0FFF0FFF0C0F3C0F3C0F3FFF0FFF0FFF0FFF0),
.INIT_0B(256'hFFFFFFFFFFFF03800380CFC0CFE1CFF1DFF1C0F0C0F0C0F0C0F0FFF0FFF0FFF1),
.INIT_0C(256'h3F807F80FF80E7804387FFFFFFFFFFFFE387E387E387FFFFFFFFFFFF038003C0),
.INIT_0D(256'hF9F980F980F9F079F078F078F03FF03FF03FF01EF018800FF07FFFFFFFFF3FF8),
.INIT_0E(256'hF8007079F07BF07BF07970787078F078F078F878F878FD7901F901F9FBF9F9F9),
.INIT_0F(256'hF000F000F000F000F000F000F000F000F000F000F000F00000000000F800F800),
.INIT_10(256'hFE7FFE7F0E780E78FE7FFE7FFE7F8000E000F000F000F000F000F000F000F000),
.INIT_11(256'hFE7F0E700E70FE7FFE7FFE7FE007F81FFE7F0FF0FFFFFFFFFFFF03C703C7FE7F),
.INIT_12(256'hFFF878007800FFE0FFF0FFF100C13BC179E170E0FFF8FFF0FFF00E70FE7FFE7F),
.INIT_13(256'h1F3F0E3F040000010001FFF9FFF8FFF80070FFF0FFF0FFF078F37863FFFBFFFB),
.INIT_14(256'h079F079C079C07BF07BF07BF1F981FBC1FBF1F9F000F0007000E038E07CE0F9F),
.INIT_15(256'h071E039E03DE01DE00FE00FE007E003E003E001E183F1CFF1FFF1FE0079F079F),
.INIT_16(256'h0C780FF80FF80FF801F80078001E001E001E001E3FFF3FFF3FFF3C1E1E1E0F1E),
.INIT_17(256'h01FF007F00780078007800780078007800780078007800780078007800780078),
.INIT_18(256'h07FF0F9F0F0F1E071E071E071F071F8F1FFF1FFE1E7C0E000F000F8007E303FF),
.INIT_19(256'h1E071E071F0F0F9F07FE03F807FC079E0F0F0F0F0F0F0F9F07FE03FC01F803FE),
.INIT_1A(256'h1E071E071E071E071E071E070F0F0F0F0F9F07FE03FC01F807FE0FFF1F0F1E07),
.INIT_1B(256'h1F071E071E071E071F0F0F9F0FFE07FC01F803FC07FE0F9F0F0F1F0F1E071E07),
.INIT_1C(256'h000F061F07FE07FE03F807E00FF80FFC0C3E000F000F000703F707FF0FFF1F8F),
.INIT_1D(256'h03F807F00FFC0FFE0C3F001F000F000F001F003E03FC03F803FC003E000F000F),
.INIT_1E(256'h1F000F000F8007E003F001F8007C003E001E000F000F000F080F0F3F0FFE0FFC),
.INIT_1F(256'h000F001F003F07FE07FC07F807800780078007C007FE07FE03FE1FFF1FFF1FFF),
.INIT_20(256'h003C003C001E001E000F000F1FFF1FFF1FFF03F007FC07FE063E001F000F000F),
.INIT_21(256'hC60E06FFFEFFFE06000603C003C003C003E001E001E001E000F000F000780078),
.INIT_22(256'h01FF01FF00073C073E070E07F607F6073607F607F6070607FE7FFE7FF600F606),
.INIT_23(256'hE000F1C0F9F038783838381F399F398039FF39FF1800187F1860B860F87FF800),
.INIT_24(256'h87008770877F877F8771877187718773877F077F07000700E7FFE7FF00380018),
.INIT_25(256'h038103810381038303FF03FF0380018003C01FFF1FFF00380030000107038703),
.INIT_26(256'h6070E7FFE7FF6000606160E16FFFEFFFE0610061081E1C3F1E3F0E030F030703),
.INIT_27(256'hB87FB87F38703870F87FF87F00700070C070E073E07760776070607060706070),
.INIT_28(256'hFFC0FFC0030003000300C000F001F80338033800B800B800BBFFBBFFB800B800),
.INIT_29(256'h0E0F0E071C003F003F0007000300030013003B003B0073007300E30043000780),
.INIT_2A(256'h031F031F03183FD83FD8031C031F3FDF3FD93B181B781B601C701C393FDD3FCF),
.INIT_2B(256'hC1DC000C270C67CEE7CEC31F81BF07D80FDC0E6EC746833F83BFE183E1830300),
.INIT_2C(256'hC303C03FC03F0103F783FF030603013FE3FFE70302030003003000386E78EFFC),
.INIT_2D(256'hC383C383CFFBCFFBC003C00FC00FC7F307F300030600077F077F070303038383),
.INIT_2E(256'h00F90FFE0FFF078301F11FFF1FFF0003C00CC01DC61ECFFEC7FFC737C777C363),
.INIT_2F(256'hE7F3C63FC63FE7F3E7F3000301F019F81E380F3B023900380FFE0FFF0F8303E3),
.INIT_30(256'h00FFFCFFFC03000300048FCDCFFEC636C637C63707F307F30633E633E63367F3),
.INIT_31(256'h001E000C1918FB9FFB9F19D8D9D8D9D8D8DFD8DFD8C0D8C0D8FFD8FFD8C0D8C0),
.INIT_32(256'h207C607CE00EC00E800E800ECFFFCFFFC00FE003E0FF66FF6600F600F7FF07FF),
.INIT_33(256'hF83FE038F038FC380038FC78FCF90CF9FC790C79FC38FC3B001BFE18FE1C000C),
.INIT_34(256'h0E330E3EFE3FFE7F00F000F1FE73FE730E330E33FE38FE1F801F00180E387E3F),
.INIT_35(256'hB81FBBFFBBFFB863B8E3B9FFB9FF38003818FBFFFBFF00180E30FE30FE300E33),
.INIT_36(256'h0070E070E7FF0FFF078003C0E1E0E0E1007300213803F903F9C339E33873B83F),
.INIT_37(256'h0030003000700FFF0FFF003000300030000F020F478FE7C0E1E080E000600070),
.INIT_38(256'h3FFF038703871FFF1FFF0030003018301C301E3307B703FE00FC00FC1FFF1FFF),
.INIT_39(256'h0E010FFF0FFF007000700E010FFF0FFF0E010FFF0FFF0E010FFF0FFF00003FFF),
.INIT_3A(256'hF8FF807F00700E010FFF0FFF0C000C000E010FFF0FFF0C000E010FFF0FFF0C00),
.INIT_3B(256'h007EF8C0F9F8DC3FDD0FC9DEC0FFC070D87FF8FFF8E030FF71E063FF03FFF9C0),
.INIT_3C(256'hE003F803FC311C3D1C3D1C3DEC7DEC7D0CFD1CFDFC7DFC7F00330033FE39FE7E),
.INIT_3D(256'h81CF81CF80C680FEF8DEF81E809E81DE83DE811EF81EF85880FF81DF00800001),
.INIT_3E(256'h80E880E0F8E0F8E080E083E083EF800FF800F84080E080E000C00190FDB9FD9D),
.INIT_3F(256'h07FF07FF07003FFF3FFF038003C01FFF1FFF00E000E000C0FCE0FCF080F880F8),
.INIT_40(256'h83E1C3F8DBF819F919FFF8EFF8E000E000E00006003F01FE07FE070F00070003),
.INIT_41(256'h0FFF0FFF01C701C700E300E300E300E800FC00EE00E700E300E3FCE1FCFF00FF),
.INIT_42(256'hCFDBCFDB833F033F03000E380E380F38071C071C1FFF1FFF038C038E038E03CE),
.INIT_43(256'h1FFF038F0380C738EF3FE33F633B433F033B033F8F3FCFB083FB233F733FE33F),
.INIT_44(256'h0387003006370637063107FF0FFF0E300E301FFE1FFF030F0FEE0FEE038F1FEE),
.INIT_45(256'h3E7C1FFE07C71FC31CE31FE33FE7163E3BFE1FFE0F8E1FFE1FFF0BE71FF61BA7),
.INIT_46(256'h863D363D3635F631F631F637F677F6F0F6F0F600F607F637F638C67006201808),
.INIT_47(256'h0CBD0F8F0FC70DCF0CDD3CE83CE000FF04FF0EE00EFF1CFF08039E20FE77863F),
.INIT_48(256'hFF00C300C300FF00FF00C300FF00FF0038001C000C00100011FF3BFF1F301E38),
.INIT_49(256'hCC3F8C3F0C301C7FFF7FFF780C1F0C0F0C07C000C000C000FFC0FFC0C000FF00),
.INIT_4A(256'h0E000E000E000E000E000E000E007063FCFFFC3E1C670C7B0C0ECC63EC7DCC0F),
.INIT_4B(256'hFFC0FFC01D801F801D004040E0E0E0F0F1C0FBC0BB809F001F001F000E000E00),
.INIT_4C(256'hFF9FFF8D300C0300C780F780FFC08EC08E808C00CC00EC00EC000C000C001C00),
.INIT_4D(256'h38007F81FFCBF01DB00E3F8E3F8D300DFF3FFF3F330CFFCD333FFF3EFF38301E),
.INIT_4E(256'hF8003800FF80FF8001C0FFC0FFC00000FF00FF008300FF00FF000000FFC0FFC0),
.INIT_4F(256'h607F60636063606360636077607FF07FFF63FF6360636077607F607F6000F000),
.INIT_50(256'hFF8F998EFF8EFF8E998E99BEFFBEFF808E02C707FF0E7F1C700C60636077607F),
.INIT_51(256'h38E318E318E398E098FFB8FFF807F80781FF81FF80009B889F8C998E998FFF8F),
.INIT_52(256'hCC30CC33CC38CCFDFCFDFC30C033C033C030F0C0F9F039FC381E380F38E738E7),
.INIT_53(256'hFF80FF800600FFC0FFC0E000E00006F60EFE1E373833B033E033E0F8FFFDFF7D),
.INIT_54(256'hE7000700C7FFE7FFE0000780FF80FC00FC008E00FF00FF000000FE00FE000600),
.INIT_55(256'hB0E7F1C7F8C00700E7FFF7FF4700E700E77FC77F87738773C773C773E77FE77F),
.INIT_56(256'h0001000CF89FF8EF98F1F8F398F7F8D7F8C618CFB8CFE3C4FBCEFC0EA047B0E7),
.INIT_57(256'h03803FC07CC00CC68CC6CCC7ECC76CC63CCFFEC7FFCF0CDF0CCF80CFBFCFBFC1),
.INIT_58(256'hFFF0F300EFE0FFE0E300EFE06300EFE0FFE0C360DFE0FFF06360EFE0FFE00300),
.INIT_59(256'h8060FFFF3FFF00600FFF9FFFDC631FFF1FFF9C639FFFDFFFC39C030E030C8FE0),
.INIT_5A(256'hE186E1FEE1FEE186E1C6E1CEF9EAF9EA39FE71FEE068C06883FF03FF00600060),
.INIT_5B(256'hC00CC3FFC30CC30CC3FF03FFFFFFF00003FF0380E3FFE38003FFC186C1FEE1FE),
.INIT_5C(256'hCC0D780C780CFFECFFED300D300CFFCCFFCDCE0387030603C000CFFFC00CC7FF),
.INIT_5D(256'h1FBF1DBF1D801DFF3DFF3DFF01FF0DCC0FC01DFF09FF000C00CC03CC878DCE0F),
.INIT_5E(256'hCCC0CCC0CCC0CCC0CCC0FFC0FFC0CC00CC000C00010303830BB01FBF1FBF1FB3),
.INIT_5F(256'hC6FF06FFF6EDF6ED06FF06FFE000EFFF0FFF078007C0F1C0D8C0D8C0D8C0CCC0),
.INIT_60(256'hFF0000001C001C00FFC0FFC01C001C00C000C7FFC7FFC600C67FC6FFC6EDC6ED),
.INIT_61(256'h870083000000FF80FF803800380030007E007F0007000700070007000700FF00),
.INIT_62(256'hF83FFE307C3F603FFF06FF0E6004FFC0FFC01C00CC00EE00EE00C600C700C700),
.INIT_63(256'hC1DCC09DFC1FFFFCC3FCC00006000E003EFF78FFE000C03FFF3FFF3018301C3F),
.INIT_64(256'hF01F70DCF0FC71DFF09F0100E180F1CC71CE70FC707C70787071F079F0FB01DD),
.INIT_65(256'h1801183FF873F87F0010FC3800BBF9FB01FBF1FB31FB31DBF1D8F1DFFFDF03DF),
.INIT_66(256'h3800FC00FC0006003EFFFEFFF038F03FB8381C3F1C38FC3FFC38003F1E011F7F),
.INIT_67(256'hFE00FE00C100E38073807700F600FE00FC00DF008700FF80FF80C380FF80FF80),
.INIT_68(256'hFE007E00FE00E600E700E700E200E000E000E000FE00FE000600060006000E00),
.INIT_69(256'h7E4E7EFFE7E1E661E063E67F067FFE70FE730073F873187F187FF873007FFE7F),
.INIT_6A(256'h0E7F3E7FF877E0779C771C771C771C771C771C77FC7FFC7F00030001FEFFFEFF),
.INIT_6B(256'hFF803B803B80FB80FB803B80FB80FB803B80FF80FF808000C000FFC0FFC00670),
.INIT_6C(256'h00070003000000000000001F081F9800F000FC0F6C0F6001000300010380FF80),
.INIT_6D(256'h01FFF980F9FF81FFC180E1FFF1FF7800FFFFFFFF006103FF03FF000C000C000F),
.INIT_6E(256'h0201C3FF020112011A011E010E0187FF020003000100C1801FFF00C0004001FF),
.INIT_6F(256'h0C67822480200FE107BE01C40FF8870CBFFF80608FFF00601FFF006000600201),
.INIT_70(256'hE78E61C3E261E6F763FFE3D6E0C607F6FFFEFB678377F371F367006F006011C1),
.INIT_71(256'h1FFF006000600FFF0FFF006000601BFD3FFF0E07070E039C01F800F00070E304),
.INIT_72(256'h023F02213E2007A00230062C1FA6122312201A800A4108233F960C1C040C1FFF),
.INIT_73(256'h0FE71FFF0F3C0C7E0CE70CC30DFF3DFF3C8301C704C70EE70CFF1C7F08000200),
.INIT_74(256'h371F378C318CFF8CFF8F300F0F8C0FCCECCFFCCFED8CED8CFFCF8FCF80000181),
.INIT_75(256'h0000303C303E360637F637F6363637F637F637F637F6300634060DFE0DFE0000),
.INIT_76(256'h00003104313E31363DFE3FFE377A37FE3FFE3C003DFE3DCE3DFE3DFE3FFE0000),
.INIT_77(256'h00000000198019E018307E387C3C393619B67FB27FB718B678347E300E300000),
.INIT_78(256'h0000000038007F000FC030F038F81CCC0CC400007FFF7FFF1CC01CFC1CFE00C0),
.INIT_79(256'h000027FE7FFF7D1C3B1C1B9C199C1FFF7FFF799C019C03FE1BFE399C319C0000),
.INIT_7A(256'h0000000003FE63FE7B8E3FFE3BFE33FE33FE33FE7FBE7F2233FE33FE308C0000),
.INIT_7B(256'h000020066F667F66337E337E3B661B661B661B661B661B667F667F7E187E1800),
.INIT_7C(256'h000008001C260DFF2DFF7D7F3FEC3FFC041E1DDE3FFA37FE77FF201E001E0000),
.INIT_7D(256'h0000000038003F001FC001F0007831DC31CA39C719CE0DCC0DD801D801C00000),
.INIT_7E(256'h0000000003427FE77FFE37BC3338333C3F3C3F7E3F663F6633667FFE7FFE0000),
.INIT_7F(256'h0000333C333E330633FE3BFE13FE03FE13FE3BFE70602164136E3A6620600000)) bank1(.clka(clk),.addra(ha[10:0]),.doa(a1),.dia(16'd0),.bytea(1'b0),.bytewea(1'b0),.csa(hud_enable && hv && hm[22:20]==0 && ha[11]==1'd1),.wea(1'b0),.rsta(1'b0),.ocea(1'b1),
.clkb(clk),.addrb(ba[10:0]),.dob(b1),.dib(16'd0),.byteb(1'b0),.byteweb(1'b0),.csb((pod_enable || help_on) && bv && (help_on || bm[22:20]==0) && ba[11]==1'd1),.web(1'b0),.rstb(1'b0),.oceb(1'b1));
endmodule
