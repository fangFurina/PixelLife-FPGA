// grid_mask.v -- scattered mosaic-cell mask for the GRID transition (16, v2.5.2)
// Chained between av_blend and osd_subtitle. Effect semantics (swap-first
// staggered reveal): the region swap happens FIRST (one full-black beat),
// then cells of the NEW picture light up in a SCATTERED 2D order, 20 cells
// per frame, until the whole picture is assembled. Unrevealed cells stay
// black. This is the closest achievable match to "tiles flip old->new one by
// one": showing OLD content in unrevealed tiles while reading the NEW region
// is impossible with the official single linear read burst (per-tile A/B
// address jumps cannot be expressed; see transition_ctrl header).
//
// Cell math: 40x40 cells, 20 cols x 15 rows = 300. HORIZONTAL progression
// (v2.5.3, user request): key = col_s*15 + row_s, so consecutive keys fill
// one vertical COLUMN of tiles before moving to the next column -- the
// reveal sweeps left-to-right (column order scrambled), instead of the
// v2.5.2 row-major order whose horizontal bands stacked vertically.
// col_s = (col*7) mod 20 and row_s = (row*7) mod 15 (7 coprime to both 20
// and 15 -> bijective; key is a permutation of 0..299, every cell lights
// exactly once per sweep). A cell is BLACK while active && key >= cnt;
// cnt 0->300 at 10 cells/frame (transition_ctrl GRID_STEP) = 30 frames,
// twice the v2.5.2 duration (speed halved per user request).
//
// Exact /40 division: x/40 = ((x>>3)*205)>>10 (proof: x=8y+r, r<8;
// y/5 = (y*205)>>10 exactly for y<133 since 5q*205=1025q and (5q+4)*205
// =1025q+820<1025(q+1); the r/40<0.2 remainder can never push a 0.8 fraction
// over 1.0). hpos<800 -> col<20, vpos<600 -> row<15 inside DE.
//
// ALL seven signals keep the SAME 2-cycle latency (osd_subtitle contract),
// so the subtitle band stays on top of the mask and encoder timing is
// untouched. rgb is only zeroed inside DE; col/row math outside DE could
// index past the cell array, and the encoder ignores rgb there anyway.
module grid_mask (
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire        active,        // 1 = mask in effect
    input  wire [8:0]  cnt,           // revealed-cell threshold, 0..300
    input  wire [23:0] rgb_in,
    input  wire        hs_in,
    input  wire        vs_in,
    input  wire        de_in,
    input  wire [10:0] hpos_in,
    input  wire [10:0] vpos_in,
    output reg  [23:0] rgb_out,
    output reg         hs_out,
    output reg         vs_out,
    output reg         de_out,
    output reg  [10:0] hpos_out,
    output reg  [10:0] vpos_out
);
    // ---- stage 1: capture stream + integer part of pos/8 ----
    reg [23:0] rgb_d1;
    reg        hs_d1, vs_d1, de_d1;
    reg [10:0] hpos_d1, vpos_d1;
    reg [7:0]  hx, vx;                 // hpos>>3, vpos>>3 (0..131 inside DE)
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_d1  <= 24'd0;
            hs_d1   <= 1'b0;
            vs_d1   <= 1'b0;
            de_d1   <= 1'b0;
            hpos_d1 <= 11'd0;
            vpos_d1 <= 11'd0;
            hx      <= 8'd0;
            vx      <= 8'd0;
        end
        else begin
            rgb_d1  <= rgb_in;
            hs_d1   <= hs_in;
            vs_d1   <= vs_in;
            de_d1   <= de_in;
            hpos_d1 <= hpos_in;
            vpos_d1 <= vpos_in;
            hx      <= hpos_in[10:3];
            vx      <= vpos_in[10:3];
        end
    end

    // ---- stage 2: exact /40 via *205>>10 ----
    reg [15:0] hm, vm;                 // hx*205, vx*205 (<= 26855)
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            hm <= 16'd0;
            vm <= 16'd0;
        end
        else begin
            hm <= hx * 8'd205;         // 8x8 -> 16bit, exact
            vm <= vx * 8'd205;
        end
    end

    wire [4:0] col = hm[15:10];        // = hpos_d1/40 (0..19 inside DE)
    wire [3:0] row = vm[14:10];        // = vpos_d1/40 (0..14 inside DE)

    // scattered strip order (v2.5.3): col_s = col*7 mod 20 (strip start
    // order), row_s = row*7 mod 15 (order inside each strip) -- both
    // bijective so key permutes 0..299.
    reg [3:0] row_s;
    always @* case (row)
        4'd0: row_s = 4'd0;  4'd1: row_s = 4'd7;  4'd2: row_s = 4'd14;
        4'd3: row_s = 4'd6;  4'd4: row_s = 4'd13; 4'd5: row_s = 4'd5;
        4'd6: row_s = 4'd12; 4'd7: row_s = 4'd4;  4'd8: row_s = 4'd11;
        4'd9: row_s = 4'd3;  4'd10: row_s = 4'd10; 4'd11: row_s = 4'd2;
        4'd12: row_s = 4'd9; 4'd13: row_s = 4'd1; 4'd14: row_s = 4'd8;
        default: row_s = 4'd0;
    endcase
    reg [4:0] col_s;
    always @* case (col)
        5'd0: col_s = 5'd0;  5'd1: col_s = 5'd7;  5'd2: col_s = 5'd14;
        5'd3: col_s = 5'd1;  5'd4: col_s = 5'd8;  5'd5: col_s = 5'd15;
        5'd6: col_s = 5'd2;  5'd7: col_s = 5'd9;  5'd8: col_s = 5'd16;
        5'd9: col_s = 5'd3;  5'd10: col_s = 5'd10; 5'd11: col_s = 5'd17;
        5'd12: col_s = 5'd4; 5'd13: col_s = 5'd11; 5'd14: col_s = 5'd18;
        5'd15: col_s = 5'd5; 5'd16: col_s = 5'd12; 5'd17: col_s = 5'd19;
        5'd18: col_s = 5'd6; 5'd19: col_s = 5'd13;
        default: col_s = 5'd0;
    endcase

    // column-major key: consecutive keys walk one vertical column before the
    // next -- horizontal reveal progression. col_s*15 <= 285, +row_s <= 299,
    // both fit the 9-bit assignment context (no silent truncation).
    wire [8:0] key = col_s * 5'd15 + {5'b0, row_s};
    wire cell_black = active & de_d1 & (key >= cnt);

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            rgb_out  <= 24'd0;
            hs_out   <= 1'b0;
            vs_out   <= 1'b0;
            de_out   <= 1'b0;
            hpos_out <= 11'd0;
            vpos_out <= 11'd0;
        end
        else begin
            hs_out   <= hs_d1;
            vs_out   <= vs_d1;
            de_out   <= de_d1;
            hpos_out <= hpos_d1;
            vpos_out <= vpos_d1;
            rgb_out  <= cell_black ? 24'd0 : rgb_d1;
        end
    end
endmodule
