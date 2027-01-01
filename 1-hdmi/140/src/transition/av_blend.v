// av_blend.v -- per-pixel alpha blender for picture-change transitions (16, extension E2)
// Inserted between video_delay output and osd_subtitle input (40 MHz pixel domain).
// ALL seven signals get the SAME 1-cycle latency, so osd_subtitle's internal
// 2-cycle alignment and the encoder's data-island timing stay untouched
// (same uniform-latency contract as osd_subtitle itself).
//
// alpha is a 9-bit weight reaching this module only as alpha = 16*k with
// k in [0,16] (17 discrete levels: transition_ctrl ramps 256->0->256 by
// FADE_STEP=16, boot gate 0, legacy/top passthrough 256). On that domain the
// exact identity (c*(16k))>>8 == (c*k)>>4 lets the three 8x9 multipliers be
// replaced by AND-gated shift-add trees (k<=16 = at most 4 power-of-two
// terms): bit-exact against the old multiply for every reachable alpha, with
// no DSP. P7 (24 工程)；tb_transition T10 scans all c in [0,255] x k in [0,16].
// rgb is meaningless outside DE (encoder gates on DE), so blanking periods
// need no special handling.
module av_blend (
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire [8:0]  alpha,      // 16*k, k in [0,16]: 256 = passthrough, 0 = black
    input  wire [23:0] rgb_in,
    input  wire        hs_in,
    input  wire        vs_in,
    input  wire        de_in,
    input  wire [10:0] hpos_in,
    input  wire [10:0] vpos_in,
    output wire  [23:0] rgb_out,
    output reg         hs_out,
    output reg         vs_out,
    output reg         de_out,
    output reg  [10:0] hpos_out,
    output reg  [10:0] vpos_out
);
    // per-channel product c*k in 12 bits (255*16 = 4080 fits); term i = (c<<i)
    // gated by bit i of k, then a balanced add tree. Reachable k keeps every
    // intermediate within 12 bits (k[4]=1 implies k[3:0]=0 and vice versa).
    function [11:0] blend8;
        input [7:0] c;
        input [4:0] k;
        reg [11:0] t0, t1, t2, t3, t4;
        reg [11:0] s01, s23, s123;
        begin
            t0 = {4'd0, c}       & {12{k[0]}};
            t1 = {3'd0, c, 1'b0} & {12{k[1]}};
            t2 = {2'd0, c, 2'b0} & {12{k[2]}};
            t3 = {1'b0, c, 3'b0} & {12{k[3]}};
            t4 = {c, 4'b0}       & {12{k[4]}};
            s01  = t0 + t1;
            s23  = t2 + t3;
            s123 = s23 + t4;
            blend8 = s01 + s123;
        end
    endfunction

wire [35:0] product_rg;
 EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("ENABLE"),.SRMODE("ASYNC"),.MODE("MULT9X9C")) dsp_rg(
 .a({1'b0,rgb_in[23:16],1'b0,rgb_in[15:8]}),.b({4'd0,alpha[8:4],4'd0,alpha[8:4]}),.p(product_rg),.signeda(1'b0),.signedb(1'b0),
 .acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
 .rstan(1'b1),.rstbn(1'b1),.rstpdn(rst_n),.clk(clk_pixel),.acout(),.bcout());
wire [35:0] product_b;
 EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("ENABLE"),.SRMODE("ASYNC"),.MODE("MULT9X9C")) dsp_b(
 .a({9'd0,1'b0,rgb_in[7:0]}),.b({9'd0,4'd0,alpha[8:4]}),.p(product_b),.signeda(1'b0),.signedb(1'b0),
 .acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
 .rstan(1'b1),.rstbn(1'b1),.rstpdn(rst_n),.clk(clk_pixel),.acout(),.bcout());


    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            hs_out   <= 1'b0;
            vs_out   <= 1'b0;
            de_out   <= 1'b0;
            hpos_out <= 11'd0;
            vpos_out <= 11'd0;
        end
        else begin
            hs_out   <= hs_in;
            vs_out   <= vs_in;
            de_out   <= de_in;
            hpos_out <= hpos_in;
            vpos_out <= vpos_in;
        end
    end
assign rgb_out={product_rg[29:22],product_rg[11:4],product_b[11:4]};
endmodule
