`timescale 1ns/1ps
// 131-a1-02: native-pixel remote layout; four-cycle complete AV with PREDECODE=1.
// Static text reuses existing two font BRAMs and unused boot-palette words.
module remote_help_overlay #(parameter FONT_SHARED=1,parameter PREDECODE=0,parameter META_SHARED=0,parameter SHARED_LOCAL_FONT=0,parameter APPROVED_LAYOUT=0,parameter SHOW_COLOR_KEY=1)(
 input wire clk,rst_n,active,input wire [82:0] av_in,output reg [82:0] av_out,
 output wire [12:0] help_font_addr,input wire [15:0] help_font_glyph,
 output wire [7:0] help_text_id,input wire [22:0] help_text_meta,
 output wire local_font_read,output wire [9:0] local_font_addr,
 input wire [15:0] local_font_row);
wire [10:0] x=av_in[55:45],y=av_in[44:34];
localparam [4:0] BG=5'd0;
localparam [4:0] FRAME=5'd5;
localparam [4:0] BORDER=5'd7;
localparam [4:0] SYMBOL_BORDER=5'd8;
localparam [4:0] IDLE=5'd1;
localparam [4:0] CARD=5'd3;
localparam [4:0] DPAD=5'd2;
localparam [4:0] BUTTON=5'd4;
localparam [4:0] CORAL=5'd14;
localparam [4:0] BLUE=5'd10;
localparam [4:0] PILL_BORDER=5'd9;
localparam [4:0] PILL=5'd6;
function help_lt;input [10:0] v,k;begin help_lt=(!v[10] & k[10]) | ((v[10]==k[10]) & !v[9] & k[9]) | ((v[10]==k[10]) & (v[9]==k[9]) & !v[8] & k[8]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & !v[7] & k[7]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & !v[6] & k[6]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & (v[6]==k[6]) & !v[5] & k[5]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & (v[6]==k[6]) & (v[5]==k[5]) & !v[4] & k[4]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & (v[6]==k[6]) & (v[5]==k[5]) & (v[4]==k[4]) & !v[3] & k[3]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & (v[6]==k[6]) & (v[5]==k[5]) & (v[4]==k[4]) & (v[3]==k[3]) & !v[2] & k[2]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & (v[6]==k[6]) & (v[5]==k[5]) & (v[4]==k[4]) & (v[3]==k[3]) & (v[2]==k[2]) & !v[1] & k[1]) | ((v[10]==k[10]) & (v[9]==k[9]) & (v[8]==k[8]) & (v[7]==k[7]) & (v[6]==k[6]) & (v[5]==k[5]) & (v[4]==k[4]) & (v[3]==k[3]) & (v[2]==k[2]) & (v[1]==k[1]) & !v[0] & k[0]);end endfunction
function [9:0] rr18;input [4:0] y;begin case(y)
5'd0:rr18=10'd479;
5'd1:rr18=10'd366;
5'd2:rr18=10'd299;
5'd3:rr18=10'd265;
5'd4:rr18=10'd232;
5'd5:rr18=10'd199;
5'd6:rr18=10'd166;
5'd7:rr18=10'd133;
5'd8:rr18=10'd100;
5'd9:rr18=10'd67;
5'd10:rr18=10'd67;
5'd11:rr18=10'd34;
5'd12:rr18=10'd34;
5'd13:rr18=10'd34;
5'd14:rr18=10'd1;
5'd15:rr18=10'd1;
5'd16:rr18=10'd1;
5'd17:rr18=10'd1;
5'd18:rr18=10'd1;
default:rr18=10'd1;endcase end endfunction
function [9:0] rr9;input [4:0] y;begin case(y)
5'd0:rr9=10'd255;
5'd1:rr9=10'd167;
5'd2:rr9=10'd101;
5'd3:rr9=10'd67;
5'd4:rr9=10'd67;
5'd5:rr9=10'd34;
5'd6:rr9=10'd34;
5'd7:rr9=10'd1;
5'd8:rr9=10'd1;
5'd9:rr9=10'd1;
default:rr9=10'd1;endcase end endfunction
function [9:0] rr10;input [4:0] y;begin case(y)
5'd0:rr10=10'd255;
5'd1:rr10=10'd167;
5'd2:rr10=10'd133;
5'd3:rr10=10'd100;
5'd4:rr10=10'd67;
5'd5:rr10=10'd34;
5'd6:rr10=10'd34;
5'd7:rr10=10'd1;
5'd8:rr10=10'd1;
5'd9:rr10=10'd1;
5'd10:rr10=10'd1;
default:rr10=10'd1;endcase end endfunction
function [9:0] rr7;input [4:0] y;begin case(y)
5'd0:rr7=10'd191;
5'd1:rr7=10'd101;
5'd2:rr7=10'd67;
5'd3:rr7=10'd34;
5'd4:rr7=10'd34;
5'd5:rr7=10'd1;
5'd6:rr7=10'd1;
5'd7:rr7=10'd1;
default:rr7=10'd1;endcase end endfunction
function [11:0] circle_span;input [4:0] y;begin case(y)
5'd0:circle_span=12'd1493;
5'd1:circle_span=12'd1493;
5'd2:circle_span=12'd1493;
5'd3:circle_span=12'd1493;
5'd4:circle_span=12'd1493;
5'd5:circle_span=12'd1428;
5'd6:circle_span=12'd1428;
5'd7:circle_span=12'd1428;
5'd8:circle_span=12'd1427;
5'd9:circle_span=12'd1363;
5'd10:circle_span=12'd1363;
5'd11:circle_span=12'd1298;
5'd12:circle_span=12'd1297;
5'd13:circle_span=12'd1233;
5'd14:circle_span=12'd1168;
5'd15:circle_span=12'd1103;
5'd16:circle_span=12'd1102;
5'd17:circle_span=12'd1037;
5'd18:circle_span=12'd907;
5'd19:circle_span=12'd842;
5'd20:circle_span=12'd775;
5'd21:circle_span=12'd644;
5'd22:circle_span=12'd575;
5'd23:circle_span=12'd319;
default:circle_span=0;endcase end endfunction
function [3:0] triangle_half;input [3:0] y;begin case(y)
4'd0:triangle_half=4'd0;
4'd1:triangle_half=4'd1;
4'd2:triangle_half=4'd1;
4'd3:triangle_half=4'd2;
4'd4:triangle_half=4'd2;
4'd5:triangle_half=4'd3;
4'd6:triangle_half=4'd3;
4'd7:triangle_half=4'd4;
4'd8:triangle_half=4'd5;
4'd9:triangle_half=4'd5;
4'd10:triangle_half=4'd6;
4'd11:triangle_half=4'd6;
4'd12:triangle_half=4'd7;
4'd13:triangle_half=4'd7;
4'd14:triangle_half=4'd8;
default:triangle_half=0;endcase end endfunction
function [3:0] triangle_side;input right;input [3:0] n;begin case({right,n})
5'd0:triangle_side=4'd0;
5'd1:triangle_side=4'd0;
5'd2:triangle_side=4'd1;
5'd3:triangle_side=4'd1;
5'd4:triangle_side=4'd2;
5'd5:triangle_side=4'd3;
5'd6:triangle_side=4'd3;
5'd7:triangle_side=4'd4;
5'd8:triangle_side=4'd4;
5'd9:triangle_side=4'd5;
5'd10:triangle_side=4'd5;
5'd11:triangle_side=4'd6;
5'd12:triangle_side=4'd7;
5'd13:triangle_side=4'd7;
5'd14:triangle_side=4'd8;
5'd16:triangle_side=4'd0;
5'd17:triangle_side=4'd0;
5'd18:triangle_side=4'd1;
5'd19:triangle_side=4'd1;
5'd20:triangle_side=4'd2;
5'd21:triangle_side=4'd3;
5'd22:triangle_side=4'd3;
5'd23:triangle_side=4'd4;
5'd24:triangle_side=4'd4;
5'd25:triangle_side=4'd5;
5'd26:triangle_side=4'd5;
5'd27:triangle_side=4'd6;
5'd28:triangle_side=4'd7;
5'd29:triangle_side=4'd7;
5'd30:triangle_side=4'd8;
default:triangle_side=0;endcase end endfunction
function [22:0] tile_meta;input [7:0] k;begin case(k)
8'd0:tile_meta=23'd2421784;
8'd1:tile_meta=23'd2394170;
8'd2:tile_meta=23'd2120731;
8'd3:tile_meta=23'd2233370;
8'd4:tile_meta=23'd2367546;
8'd5:tile_meta=23'd2314298;
8'd6:tile_meta=23'd2287674;
8'd7:tile_meta=23'd2204731;
8'd8:tile_meta=23'd2260027;
8'd9:tile_meta=23'd2149403;
8'd10:tile_meta=23'd2177083;
8'd11:tile_meta=23'd2092059;
8'd12:tile_meta=23'd2339931;
8'd13:tile_meta=23'd4645934;
8'd14:tile_meta=23'd3916815;
8'd15:tile_meta=23'd4831311;
8'd16:tile_meta=23'd4588590;
8'd17:tile_meta=23'd5340429;
8'd18:tile_meta=23'd4256815;
8'd19:tile_meta=23'd4364335;
8'd20:tile_meta=23'd4226095;
8'd21:tile_meta=23'd4210735;
8'd22:tile_meta=23'd4441135;
8'd23:tile_meta=23'd3226641;
8'd24:tile_meta=23'd2914321;
8'd25:tile_meta=23'd3152913;
8'd26:tile_meta=23'd3447825;
8'd27:tile_meta=23'd3355665;
8'd28:tile_meta=23'd3538960;
8'd29:tile_meta=23'd0;
8'd30:tile_meta=23'd2706450;
8'd31:tile_meta=23'd2686994;
8'd32:tile_meta=23'd2744338;
8'd33:tile_meta=23'd3078194;
8'd34:tile_meta=23'd3410961;
8'd35:tile_meta=23'd3318801;
8'd36:tile_meta=23'd0;
8'd37:tile_meta=23'd2467859;
8'd38:tile_meta=23'd0;
8'd39:tile_meta=23'd4991053;
8'd40:tile_meta=23'd4901933;
8'd41:tile_meta=23'd5199949;
8'd42:tile_meta=23'd3884047;
8'd43:tile_meta=23'd3933199;
8'd44:tile_meta=23'd4515887;
8'd45:tile_meta=23'd4425775;
8'd46:tile_meta=23'd4485167;
8'd47:tile_meta=23'd4956171;
8'd48:tile_meta=23'd5249034;
8'd49:tile_meta=23'd2587667;
8'd50:tile_meta=23'd0;
8'd51:tile_meta=23'd3208209;
8'd52:tile_meta=23'd2877457;
8'd53:tile_meta=23'd3429393;
8'd54:tile_meta=23'd3832881;
8'd55:tile_meta=23'd3850289;
8'd56:tile_meta=23'd2567187;
8'd57:tile_meta=23'd0;
8'd58:tile_meta=23'd2783250;
8'd59:tile_meta=23'd3189777;
8'd60:tile_meta=23'd3503121;
8'd61:tile_meta=23'd3763249;
8'd62:tile_meta=23'd4194352;
8'd63:tile_meta=23'd2447379;
8'd64:tile_meta=23'd3284399;
8'd65:tile_meta=23'd3042321;
8'd66:tile_meta=23'd2840593;
8'd67:tile_meta=23'd2667538;
8'd68:tile_meta=23'd3815473;
8'd69:tile_meta=23'd3466257;
8'd70:tile_meta=23'd2608147;
8'd71:tile_meta=23'd0;
8'd72:tile_meta=23'd3625009;
8'd73:tile_meta=23'd2725906;
8'd74:tile_meta=23'd3729424;
8'd75:tile_meta=23'd3300369;
8'd76:tile_meta=23'd3780657;
8'd77:tile_meta=23'd2488339;
8'd78:tile_meta=23'd4812111;
8'd79:tile_meta=23'd3134481;
8'd80:tile_meta=23'd2822161;
8'd81:tile_meta=23'd3116049;
8'd82:tile_meta=23'd3392529;
8'd83:tile_meta=23'd2763794;
8'd84:tile_meta=23'd2628627;
8'd85:tile_meta=23'd4465666;
8'd86:tile_meta=23'd3023889;
8'd87:tile_meta=23'd3590193;
8'd88:tile_meta=23'd3745841;
8'd89:tile_meta=23'd2649106;
8'd90:tile_meta=23'd3678224;
8'd91:tile_meta=23'd2507795;
8'd92:tile_meta=23'd4810128;
8'd93:tile_meta=23'd3006481;
8'd94:tile_meta=23'd2987058;
8'd95:tile_meta=23'd3572785;
8'd96:tile_meta=23'd3798065;
8'd97:tile_meta=23'd2546707;
8'd98:tile_meta=23'd5328044;
8'd99:tile_meta=23'd3134481;
8'd100:tile_meta=23'd2822161;
8'd101:tile_meta=23'd3097617;
8'd102:tile_meta=23'd3245073;
8'd103:tile_meta=23'd3337233;
8'd104:tile_meta=23'd5281834;
8'd105:tile_meta=23'd5042187;
8'd106:tile_meta=23'd0;
8'd107:tile_meta=23'd5017611;
8'd108:tile_meta=23'd5115915;
8'd109:tile_meta=23'd5177355;
8'd110:tile_meta=23'd5066763;
8'd111:tile_meta=23'd5140491;
8'd112:tile_meta=23'd5237770;
8'd113:tile_meta=23'd0;
8'd114:tile_meta=23'd3263505;
8'd115:tile_meta=23'd3484689;
8'd116:tile_meta=23'd2969617;
8'd117:tile_meta=23'd3712016;
8'd118:tile_meta=23'd3281937;
8'd119:tile_meta=23'd2527251;
8'd120:tile_meta=23'd5328045;
8'd121:tile_meta=23'd2859025;
8'd122:tile_meta=23'd2802706;
8'd123:tile_meta=23'd3060753;
8'd124:tile_meta=23'd2932753;
8'd125:tile_meta=23'd3694608;
8'd126:tile_meta=23'd3171345;
8'd127:tile_meta=23'd4942860;
8'd128:tile_meta=23'd3023889;
8'd129:tile_meta=23'd3659825;
8'd130:tile_meta=23'd2895889;
8'd131:tile_meta=23'd2951185;
8'd132:tile_meta=23'd3374097;
8'd133:tile_meta=23'd5005323;
8'd134:tile_meta=23'd5189643;
8'd135:tile_meta=23'd725097;
8'd136:tile_meta=23'd0;
8'd137:tile_meta=23'd4603917;
8'd138:tile_meta=23'd4732941;
8'd139:tile_meta=23'd0;
8'd140:tile_meta=23'd4980747;
8'd141:tile_meta=23'd5322793;
8'd142:tile_meta=23'd5128203;
8'd143:tile_meta=23'd0;
8'd144:tile_meta=23'd5165067;
8'd145:tile_meta=23'd5322793;
8'd146:tile_meta=23'd5128203;
8'd147:tile_meta=23'd0;
8'd148:tile_meta=23'd5005323;
8'd149:tile_meta=23'd5189643;
8'd150:tile_meta=23'd725190;
8'd151:tile_meta=23'd0;
8'd152:tile_meta=23'd3949583;
8'd153:tile_meta=23'd4395055;
8'd154:tile_meta=23'd5270571;
8'd155:tile_meta=23'd4875309;
8'd156:tile_meta=23'd3900431;
8'd157:tile_meta=23'd4334606;
8'd158:tile_meta=23'd4689933;
8'd159:tile_meta=23'd4575245;
8'd160:tile_meta=23'd4746286;
8'd161:tile_meta=23'd4817966;
8'd162:tile_meta=23'd4302895;
8'd163:tile_meta=23'd3556368;
8'd164:tile_meta=23'd5268589;
8'd165:tile_meta=23'd4875309;
8'd166:tile_meta=23'd3900431;
8'd167:tile_meta=23'd4915245;
8'd168:tile_meta=23'd4319246;
8'd169:tile_meta=23'd5259307;
8'd170:tile_meta=23'd5102636;
8'd171:tile_meta=23'd4532237;
8'd172:tile_meta=23'd4273166;
8'd173:tile_meta=23'd4501518;
8'd174:tile_meta=23'd3982351;
8'd175:tile_meta=23'd4379695;
8'd176:tile_meta=23'd4469807;
8'd177:tile_meta=23'd4888621;
8'd178:tile_meta=23'd4803630;
8'd179:tile_meta=23'd4675597;
8'd180:tile_meta=23'd4618253;
8'd181:tile_meta=23'd5223501;
8'd182:tile_meta=23'd5102636;
8'd183:tile_meta=23'd4532237;
8'd184:tile_meta=23'd4273166;
8'd185:tile_meta=23'd4501518;
8'd186:tile_meta=23'd3965967;
8'd187:tile_meta=23'd4349966;
8'd188:tile_meta=23'd4457486;
8'd189:tile_meta=23'd5090348;
8'd190:tile_meta=23'd4774958;
8'd191:tile_meta=23'd4928557;
8'd192:tile_meta=23'd516328;
8'd193:tile_meta=23'd5300332;
8'd194:tile_meta=23'd5291083;
8'd195:tile_meta=23'd4560909;
8'd196:tile_meta=23'd4546573;
8'd197:tile_meta=23'd4411406;
8'd198:tile_meta=23'd4860974;
8'd199:tile_meta=23'd4846638;
8'd200:tile_meta=23'd4967468;
8'd201:tile_meta=23'd5078060;
8'd202:tile_meta=23'd4760622;
8'd203:tile_meta=23'd4704269;
8'd204:tile_meta=23'd5309581;
8'd205:tile_meta=23'd4288526;
8'd206:tile_meta=23'd4718605;
8'd207:tile_meta=23'd5212237;
8'd208:tile_meta=23'd5028908;
8'd209:tile_meta=23'd1289261;
8'd210:tile_meta=23'd1262605;
8'd211:tile_meta=23'd1275949;
8'd212:tile_meta=23'd5338249;
8'd213:tile_meta=23'd5151788;
8'd214:tile_meta=23'd4789294;
8'd215:tile_meta=23'd4242446;
8'd216:tile_meta=23'd4661261;
8'd217:tile_meta=23'd5052493;
8'd218:tile_meta=23'd4630607;
8'd219:tile_meta=23'd3868687;
8'd220:tile_meta=23'd3608592;
8'd221:tile_meta=23'd3521552;
8'd222:tile_meta=23'd5354511;
8'd223:tile_meta=23'd3643408;
8'd224:tile_meta=23'd0;
8'd225:tile_meta=23'd5394450;
8'd226:tile_meta=23'd5413906;
8'd227:tile_meta=23'd5433362;
8'd228:tile_meta=23'd5452818;
8'd229:tile_meta=23'd5472274;
8'd230:tile_meta=23'd5491727;
8'd231:tile_meta=23'd5508111;
8'd232:tile_meta=23'd5524495;
8'd233:tile_meta=23'd5540879;
default:tile_meta=0;endcase end endfunction
function [23:0] palette;input [4:0] k;begin case(k)
5'd0:palette=24'h0C1714;
5'd1:palette=24'h13221D;
5'd2:palette=24'h13241E;
5'd3:palette=24'h172822;
5'd4:palette=24'h253B32;
5'd5:palette=24'h253D32;
5'd6:palette=24'h2B3C2F;
5'd7:palette=24'h30483D;
5'd8:palette=24'h685044;
5'd9:palette=24'h6B7050;
5'd10:palette=24'h9ACDE5;
5'd11:palette=24'h9DDBC0;
5'd12:palette=24'hA5B5AA;
5'd13:palette=24'hB1C4B6;
5'd14:palette=24'hD8917F;
5'd15:palette=24'hF0D39A;
5'd16:palette=24'hF0F3E9;
default:palette=0;endcase end endfunction

reg [4:0] fill,ink;reg [7:0] text_line;reg [4:0] text_col,text_y;reg [3:0] text_x;
reg [10:0] dx,dy,ny,rx,ry,ax,ay,text_left,text_top;reg [10:0] cx,cy;
wire [5:0] cpx=x[5:0]-cx[5:0],cnx=-cpx;
wire [5:0] cpy=y[5:0]-cy[5:0],cny=-cpy;
wire [5:0] up_row=cpy+6'd9,down_row=cny+6'd9,left_row=cpx+6'd9,right_row=cnx+6'd9;
wire [10:0] text_dx=x-text_left,text_dy=y-text_top;
wire [7:0] card_left=(help_lt(x,11'd188)) ? 8'd40:(help_lt(x,11'd336)) ? 8'd188:8'd80;
wire [6:0] card_top=(help_lt(y,11'd247)) ? 7'd41:(help_lt(y,11'd325)) ? 7'd119:(help_lt(y,11'd431)) ? 7'd69:7'd47;
wire [7:0] card_dx=x[7:0]-card_left,card_nx=card_dx<69 ? card_dx:8'd137-card_dx;
wire [6:0] card_dy=y[6:0]-card_top,card_ny=card_dy<34 ? card_dy:7'd67-card_dy;
// Only distances up to 31 affect the corner tables. Saturate the
// straight portions before computing the five-bit distance.
function [4:0] help_edge;
 input [10:0] pos, first, last;
 begin
  help_edge=pos<first+11'd31 ? pos[4:0]-first[4:0] :
            pos>last-11'd31 ? last[4:0]-pos[4:0] : 5'd31;
 end
endfunction
wire [4:0] frame_nx=help_edge(x,11'd20,11'd779),frame_ny=help_edge(y,11'd20,11'd579);
wire [4:0] dpad_nx=help_edge(x,11'd498,11'd760),dpad_ny=help_edge(y,11'd169,11'd498);
wire [4:0] pill_nx=help_edge(x,11'd590,11'd760),pill_ny=y<551 ? y[4:0]-5'd22 : 5'd24-y[4:0];
wire [3:0] approved_up=y[3:0]-4'd4, approved_down=4'd8-y[3:0];
wire [3:0] approved_left=x[3:0]-4'd5, approved_right=4'd5-x[3:0];
reg [9:0] span;reg [11:0] circ;
reg [1:0] keycol,keyrow;reg hit,isok;reg [2:0] arrow;
// Disjoint text rectangles share a parallel one-hot descriptor decode.
wire text_hit_0=APPROVED_LAYOUT ? (x>=11'd298 && x<11'd502 && y>=11'd39 && y<11'd67):(!help_lt(x,11'd300) && help_lt(x,11'd504) && !help_lt(y,11'd39) && help_lt(y,11'd67));
wire text_hit_1=APPROVED_LAYOUT ? (x>=11'd337 && x<11'd497 && y>=11'd77 && y<11'd93):(!help_lt(x,11'd322) && help_lt(x,11'd482) && !help_lt(y,11'd82) && help_lt(y,11'd98));
wire text_hit_2=APPROVED_LAYOUT ? (x>=11'd40 && x<11'd138 && y>=11'd122 && y<11'd140):(!help_lt(x,11'd38) && help_lt(x,11'd136) && !help_lt(y,11'd135) && help_lt(y,11'd153));
wire text_hit_3=APPROVED_LAYOUT ? (x>=11'd498 && x<11'd596 && y>=11'd122 && y<11'd141):(!help_lt(x,11'd496) && help_lt(x,11'd594) && !help_lt(y,11'd135) && help_lt(y,11'd154));
wire text_hit_4=APPROVED_LAYOUT ? (x>=11'd97 && x<11'd121 && y>=11'd162 && y<11'd182):(!help_lt(x,11'd99) && help_lt(x,11'd123) && !help_lt(y,11'd178) && help_lt(y,11'd198));
wire text_hit_5=APPROVED_LAYOUT ? (x>=11'd244 && x<11'd268 && y>=11'd162 && y<11'd182):(!help_lt(x,11'd247) && help_lt(x,11'd271) && !help_lt(y,11'd178) && help_lt(y,11'd198));
wire text_hit_6=APPROVED_LAYOUT ? (x>=11'd391 && x<11'd415 && y>=11'd162 && y<11'd182):(!help_lt(x,11'd395) && help_lt(x,11'd419) && !help_lt(y,11'd178) && help_lt(y,11'd198));
wire text_hit_7=APPROVED_LAYOUT ? (x>=11'd51 && x<11'd174 && y>=11'd189 && y<11'd205):(!help_lt(x,11'd50) && help_lt(x,11'd173) && !help_lt(y,11'd212) && help_lt(y,11'd228));
wire text_hit_8=APPROVED_LAYOUT ? (x>=11'd144 && x<11'd173 && y>=11'd163 && y<11'd175):(!help_lt(x,11'd144) && help_lt(x,11'd173) && !help_lt(y,11'd180) && help_lt(y,11'd192));
wire text_hit_9=APPROVED_LAYOUT ? (x>=11'd609 && x<11'd659 && y>=11'd167 && y<11'd179):(!help_lt(x,11'd606) && help_lt(x,11'd656) && !help_lt(y,11'd180) && help_lt(y,11'd192));
wire text_hit_10=APPROVED_LAYOUT ? (x>=11'd216 && x<11'd296 && y>=11'd189 && y<11'd207):(!help_lt(x,11'd219) && help_lt(x,11'd299) && !help_lt(y,11'd212) && help_lt(y,11'd230));
wire text_hit_11=APPROVED_LAYOUT ? (x>=11'd371 && x<11'd451 && y>=11'd189 && y<11'd208):(!help_lt(x,11'd367) && help_lt(x,11'd447) && !help_lt(y,11'd212) && help_lt(y,11'd231));
wire text_hit_12=APPROVED_LAYOUT ? (x>=11'd97 && x<11'd121 && y>=11'd238 && y<11'd258):(!help_lt(x,11'd99) && help_lt(x,11'd123) && !help_lt(y,11'd256) && help_lt(y,11'd276));
wire text_hit_13=APPROVED_LAYOUT ? (x>=11'd244 && x<11'd268 && y>=11'd238 && y<11'd258):(!help_lt(x,11'd247) && help_lt(x,11'd271) && !help_lt(y,11'd256) && help_lt(y,11'd276));
wire text_hit_14=APPROVED_LAYOUT ? (x>=11'd391 && x<11'd415 && y>=11'd238 && y<11'd258):(!help_lt(x,11'd395) && help_lt(x,11'd419) && !help_lt(y,11'd256) && help_lt(y,11'd276));
wire text_hit_15=APPROVED_LAYOUT ? (x>=11'd78 && x<11'd158 && y>=11'd266 && y<11'd285):(!help_lt(x,11'd71) && help_lt(x,11'd151) && !help_lt(y,11'd290) && help_lt(y,11'd309));
wire text_hit_16=APPROVED_LAYOUT ? (x>=11'd224 && x<11'd304 && y>=11'd266 && y<11'd285):(!help_lt(x,11'd219) && help_lt(x,11'd299) && !help_lt(y,11'd290) && help_lt(y,11'd309));
wire text_hit_17=APPROVED_LAYOUT ? (x>=11'd370 && x<11'd450 && y>=11'd266 && y<11'd285):(!help_lt(x,11'd367) && help_lt(x,11'd447) && !help_lt(y,11'd290) && help_lt(y,11'd309));
wire text_hit_18=APPROVED_LAYOUT ? (x>=11'd97 && x<11'd121 && y>=11'd314 && y<11'd334):(!help_lt(x,11'd99) && help_lt(x,11'd123) && !help_lt(y,11'd334) && help_lt(y,11'd354));
wire text_hit_19=APPROVED_LAYOUT ? (x>=11'd244 && x<11'd268 && y>=11'd314 && y<11'd334):(!help_lt(x,11'd247) && help_lt(x,11'd271) && !help_lt(y,11'd334) && help_lt(y,11'd354));
wire text_hit_20=SHOW_COLOR_KEY && (APPROVED_LAYOUT ? (x>=11'd391 && x<11'd415 && y>=11'd314 && y<11'd334):(!help_lt(x,11'd395) && help_lt(x,11'd419) && !help_lt(y,11'd334) && help_lt(y,11'd354)));
wire text_hit_21=APPROVED_LAYOUT ? (x>=11'd78 && x<11'd158 && y>=11'd342 && y<11'd361):(!help_lt(x,11'd71) && help_lt(x,11'd151) && !help_lt(y,11'd368) && help_lt(y,11'd387));
wire text_hit_22=APPROVED_LAYOUT ? (x>=11'd224 && x<11'd304 && y>=11'd342 && y<11'd361):(!help_lt(x,11'd217) && help_lt(x,11'd297) && !help_lt(y,11'd368) && help_lt(y,11'd387));
wire text_hit_23=SHOW_COLOR_KEY && (APPROVED_LAYOUT ? (x>=11'd376 && x<11'd440 && y>=11'd342 && y<11'd361):(!help_lt(x,11'd373) && help_lt(x,11'd437) && !help_lt(y,11'd368) && help_lt(y,11'd387)));
wire text_hit_24=APPROVED_LAYOUT ? (x>=11'd40 && x<11'd118 && y>=11'd385 && y<11'd397):(!help_lt(x,11'd38) && help_lt(x,11'd116) && !help_lt(y,11'd408) && help_lt(y,11'd420));
wire text_hit_25=APPROVED_LAYOUT ? (x>=11'd98 && x<11'd119 && y>=11'd419 && y<11'd430):(!help_lt(x,11'd100) && help_lt(x,11'd121) && !help_lt(y,11'd440) && help_lt(y,11'd451));
wire text_hit_26=APPROVED_LAYOUT ? (x>=11'd78 && x<11'd158 && y>=11'd444 && y<11'd462):(!help_lt(x,11'd71) && help_lt(x,11'd151) && !help_lt(y,11'd474) && help_lt(y,11'd492));
wire text_hit_27=APPROVED_LAYOUT ? (x>=11'd370 && x<11'd450 && y>=11'd444 && y<11'd462):(!help_lt(x,11'd367) && help_lt(x,11'd447) && !help_lt(y,11'd474) && help_lt(y,11'd492));
wire text_hit_28=APPROVED_LAYOUT ? (x>=11'd244 && x<11'd268 && y>=11'd419 && y<11'd439):(!help_lt(x,11'd247) && help_lt(x,11'd271) && !help_lt(y,11'd440) && help_lt(y,11'd460));
wire text_hit_29=APPROVED_LAYOUT ? (x>=11'd224 && x<11'd304 && y>=11'd444 && y<11'd463):(!help_lt(x,11'd219) && help_lt(x,11'd299) && !help_lt(y,11'd474) && help_lt(y,11'd493));
wire text_hit_30=APPROVED_LAYOUT ? (x>=11'd390 && x<11'd415 && y>=11'd419 && y<11'd437):(!help_lt(x,11'd394) && help_lt(x,11'd419) && !help_lt(y,11'd440) && help_lt(y,11'd458));
wire text_hit_31=APPROVED_LAYOUT ? (x>=11'd615 && x<11'd650 && y>=11'd244 && y<11'd258):(!help_lt(x,11'd614) && help_lt(x,11'd649) && !help_lt(y,11'd272) && help_lt(y,11'd286));
wire text_hit_32=APPROVED_LAYOUT ? (x>=11'd539 && x<11'd589 && y>=11'd281 && y<11'd293):(!help_lt(x,11'd545) && help_lt(x,11'd595) && !help_lt(y,11'd313) && help_lt(y,11'd325));
wire text_hit_33=APPROVED_LAYOUT ? (x>=11'd678 && x<11'd728 && y>=11'd281 && y<11'd293):(!help_lt(x,11'd667) && help_lt(x,11'd717) && !help_lt(y,11'd313) && help_lt(y,11'd325));
wire text_hit_34=APPROVED_LAYOUT ? (x>=11'd609 && x<11'd659 && y>=11'd330 && y<11'd342):(!help_lt(x,11'd606) && help_lt(x,11'd656) && !help_lt(y,11'd370) && help_lt(y,11'd382));
wire text_hit_35=APPROVED_LAYOUT ? (x>=11'd518 && x<11'd558 && y>=11'd372 && y<11'd388):(!help_lt(x,11'd512) && help_lt(x,11'd552) && !help_lt(y,11'd414) && help_lt(y,11'd430));
wire text_hit_36=APPROVED_LAYOUT ? (x>=11'd568 && x<11'd672 && y>=11'd372 && y<11'd388):(!help_lt(x,11'd553) && help_lt(x,11'd657) && !help_lt(y,11'd414) && help_lt(y,11'd430));
wire text_hit_37=APPROVED_LAYOUT ? (x>=11'd518 && x<11'd558 && y>=11'd404 && y<11'd421):(!help_lt(x,11'd512) && help_lt(x,11'd552) && !help_lt(y,11'd441) && help_lt(y,11'd458));
wire text_hit_38=APPROVED_LAYOUT ? (x>=11'd568 && x<11'd709 && y>=11'd404 && y<11'd420):(!help_lt(x,11'd553) && help_lt(x,11'd694) && !help_lt(y,11'd441) && help_lt(y,11'd457));
wire text_hit_39=APPROVED_LAYOUT ? (x>=11'd518 && x<11'd558 && y>=11'd436 && y<11'd452):(!help_lt(x,11'd512) && help_lt(x,11'd552) && !help_lt(y,11'd468) && help_lt(y,11'd484));
wire text_hit_40=APPROVED_LAYOUT ? (x>=11'd568 && x<11'd709 && y>=11'd436 && y<11'd451):(!help_lt(x,11'd553) && help_lt(x,11'd694) && !help_lt(y,11'd468) && help_lt(y,11'd483));
wire text_hit_41=APPROVED_LAYOUT ? (x>=11'd40 && x<11'd336 && y>=11'd512 && y<11'd528):(!help_lt(x,11'd38) && help_lt(x,11'd334) && !help_lt(y,11'd534) && help_lt(y,11'd550));
wire text_hit_42=APPROVED_LAYOUT ? (x>=11'd40 && x<11'd232 && y>=11'd543 && y<11'd558):(!help_lt(x,11'd38) && help_lt(x,11'd230) && !help_lt(y,11'd559) && help_lt(y,11'd574));
wire text_hit_43=APPROVED_LAYOUT ? (x>=11'd619 && x<11'd732 && y>=11'd530 && y<11'd547):(!help_lt(x,11'd620) && help_lt(x,11'd733) && !help_lt(y,11'd544) && help_lt(y,11'd561));
wire [34:0] text_geometry=
    ({35{text_hit_0}} & (APPROVED_LAYOUT ? {11'd298,11'd39,8'd0,5'd15}:{11'd300,11'd39,8'd0,5'd15})) |
    ({35{text_hit_1}} & (APPROVED_LAYOUT ? {11'd337,11'd77,8'd13,5'd13}:{11'd322,11'd82,8'd13,5'd13})) |
    ({35{text_hit_2}} & (APPROVED_LAYOUT ? {11'd40,11'd122,8'd23,5'd11}:{11'd38,11'd135,8'd23,5'd11})) |
    ({35{text_hit_3}} & (APPROVED_LAYOUT ? {11'd498,11'd122,8'd30,5'd10}:{11'd496,11'd135,8'd30,5'd10})) |
    ({35{text_hit_4}} & (APPROVED_LAYOUT ? {11'd97,11'd162,8'd37,5'd15}:{11'd99,11'd178,8'd37,5'd15})) |
    ({35{text_hit_5}} & (APPROVED_LAYOUT ? {11'd244,11'd162,8'd49,5'd15}:{11'd247,11'd178,8'd49,5'd15})) |
    ({35{text_hit_6}} & (APPROVED_LAYOUT ? {11'd391,11'd162,8'd56,5'd15}:{11'd395,11'd178,8'd56,5'd15})) |
    ({35{text_hit_7}} & (APPROVED_LAYOUT ? {11'd51,11'd189,8'd39,5'd16}:{11'd50,11'd212,8'd39,5'd16})) |
    ({35{text_hit_8}} & (APPROVED_LAYOUT ? {11'd144,11'd163,8'd47,5'd13}:{11'd144,11'd180,8'd47,5'd13})) |
    ({35{text_hit_9}} & (APPROVED_LAYOUT ? {11'd609,11'd167,8'd133,5'd13}:{11'd606,11'd180,8'd133,5'd13})) |
    ({35{text_hit_10}} & (APPROVED_LAYOUT ? {11'd216,11'd189,8'd51,5'd16}:{11'd219,11'd212,8'd51,5'd16})) |
    ({35{text_hit_11}} & (APPROVED_LAYOUT ? {11'd371,11'd189,8'd58,5'd16}:{11'd367,11'd212,8'd58,5'd16})) |
    ({35{text_hit_12}} & (APPROVED_LAYOUT ? {11'd97,11'd238,8'd63,5'd15}:{11'd99,11'd256,8'd63,5'd15})) |
    ({35{text_hit_13}} & (APPROVED_LAYOUT ? {11'd244,11'd238,8'd70,5'd15}:{11'd247,11'd256,8'd70,5'd15})) |
    ({35{text_hit_14}} & (APPROVED_LAYOUT ? {11'd391,11'd238,8'd77,5'd15}:{11'd395,11'd256,8'd77,5'd15})) |
    ({35{text_hit_15}} & (APPROVED_LAYOUT ? {11'd78,11'd266,8'd65,5'd16}:{11'd71,11'd290,8'd65,5'd16})) |
    ({35{text_hit_16}} & (APPROVED_LAYOUT ? {11'd224,11'd266,8'd72,5'd16}:{11'd219,11'd290,8'd72,5'd16})) |
    ({35{text_hit_17}} & (APPROVED_LAYOUT ? {11'd370,11'd266,8'd79,5'd16}:{11'd367,11'd290,8'd79,5'd16})) |
    ({35{text_hit_18}} & (APPROVED_LAYOUT ? {11'd97,11'd314,8'd84,5'd15}:{11'd99,11'd334,8'd84,5'd15})) |
    ({35{text_hit_19}} & (APPROVED_LAYOUT ? {11'd244,11'd314,8'd91,5'd15}:{11'd247,11'd334,8'd91,5'd15})) |
    ({35{text_hit_20}} & (APPROVED_LAYOUT ? {11'd391,11'd314,8'd97,5'd15}:{11'd395,11'd334,8'd97,5'd15})) |
    ({35{text_hit_21}} & (APPROVED_LAYOUT ? {11'd78,11'd342,8'd86,5'd16}:{11'd71,11'd368,8'd86,5'd16})) |
    ({35{text_hit_22}} & (APPROVED_LAYOUT ? {11'd224,11'd342,8'd225,5'd16}:{11'd217,11'd368,8'd225,5'd16})) |
    ({35{text_hit_23}} & (APPROVED_LAYOUT ? {11'd376,11'd342,8'd230,5'd16}:{11'd373,11'd368,8'd230,5'd16})) |
    ({35{text_hit_24}} & (APPROVED_LAYOUT ? {11'd40,11'd385,8'd107,5'd13}:{11'd38,11'd408,8'd107,5'd13})) |
    ({35{text_hit_25}} & (APPROVED_LAYOUT ? {11'd98,11'd419,8'd112,5'd14}:{11'd100,11'd440,8'd112,5'd14})) |
    ({35{text_hit_26}} & (APPROVED_LAYOUT ? {11'd78,11'd444,8'd114,5'd16}:{11'd71,11'd474,8'd114,5'd16})) |
    ({35{text_hit_27}} & (APPROVED_LAYOUT ? {11'd370,11'd444,8'd128,5'd16}:{11'd367,11'd474,8'd128,5'd16})) |
    ({35{text_hit_28}} & (APPROVED_LAYOUT ? {11'd244,11'd419,8'd119,5'd15}:{11'd247,11'd440,8'd119,5'd15})) |
    ({35{text_hit_29}} & (APPROVED_LAYOUT ? {11'd224,11'd444,8'd121,5'd16}:{11'd219,11'd474,8'd121,5'd16})) |
    ({35{text_hit_30}} & (APPROVED_LAYOUT ? {11'd390,11'd419,8'd126,5'd14}:{11'd394,11'd440,8'd126,5'd14})) |
    ({35{text_hit_31}} & (APPROVED_LAYOUT ? {11'd615,11'd244,8'd137,5'd15}:{11'd614,11'd272,8'd137,5'd15})) |
    ({35{text_hit_32}} & (APPROVED_LAYOUT ? {11'd539,11'd281,8'd140,5'd13}:{11'd545,11'd313,8'd140,5'd13})) |
    ({35{text_hit_33}} & (APPROVED_LAYOUT ? {11'd678,11'd281,8'd144,5'd13}:{11'd667,11'd313,8'd144,5'd13})) |
    ({35{text_hit_34}} & (APPROVED_LAYOUT ? {11'd609,11'd330,8'd148,5'd13}:{11'd606,11'd370,8'd148,5'd13})) |
    ({35{text_hit_35}} & (APPROVED_LAYOUT ? {11'd518,11'd372,8'd152,5'd10}:{11'd512,11'd414,8'd152,5'd10})) |
    ({35{text_hit_36}} & (APPROVED_LAYOUT ? {11'd568,11'd372,8'd155,5'd16}:{11'd553,11'd414,8'd155,5'd16})) |
    ({35{text_hit_37}} & (APPROVED_LAYOUT ? {11'd518,11'd404,8'd162,5'd10}:{11'd512,11'd441,8'd162,5'd10})) |
    ({35{text_hit_38}} & (APPROVED_LAYOUT ? {11'd568,11'd404,8'd165,5'd16}:{11'd553,11'd441,8'd165,5'd16})) |
    ({35{text_hit_39}} & (APPROVED_LAYOUT ? {11'd518,11'd436,8'd174,5'd10}:{11'd512,11'd468,8'd174,5'd10})) |
    ({35{text_hit_40}} & (APPROVED_LAYOUT ? {11'd568,11'd436,8'd177,5'd16}:{11'd553,11'd468,8'd177,5'd16})) |
    ({35{text_hit_41}} & (APPROVED_LAYOUT ? {11'd40,11'd512,8'd186,5'd16}:{11'd38,11'd534,8'd186,5'd16})) |
    ({35{text_hit_42}} & (APPROVED_LAYOUT ? {11'd40,11'd543,8'd205,5'd13}:{11'd38,11'd559,8'd205,5'd13})) |
    ({35{text_hit_43}} & (APPROVED_LAYOUT ? {11'd619,11'd530,8'd217,5'd15}:{11'd620,11'd544,8'd217,5'd15}));
wire text_hit=text_hit_0 || text_hit_1 || text_hit_2 || text_hit_3 || text_hit_4 || text_hit_5 || text_hit_6 || text_hit_7 || text_hit_8 || text_hit_9 || text_hit_10 || text_hit_11 || text_hit_12 || text_hit_13 || text_hit_14 || text_hit_15 || text_hit_16 || text_hit_17 || text_hit_18 || text_hit_19 || text_hit_20 || text_hit_21 || text_hit_22 || text_hit_23 || text_hit_24 || text_hit_25 || text_hit_26 || text_hit_27 || text_hit_28 || text_hit_29 || text_hit_30 || text_hit_31 || text_hit_32 || text_hit_33 || text_hit_34 || text_hit_35 || text_hit_36 || text_hit_37 || text_hit_38 || text_hit_39 || text_hit_40 || text_hit_41 || text_hit_42 || text_hit_43;
always @* begin
fill=BG;ink=BG;text_line=8'd255;text_col=0;text_y=0;text_x=0;
text_left=0;text_top=0;dx=0;dy=0;ny=0;rx=0;ry=0;ax=0;ay=0;span=0;circ=0;keycol=0;keyrow=0;hit=0;isok=0;arrow=0;cx=0;cy=0;
if(APPROVED_LAYOUT)begin
 if(x>=20 && x<780 && y>=18 && y<582)begin
  if(x>=25 && x<775 || y>=24 && y<576)
   fill=(x==20 || x==779 || y==18 || y==581) ? BORDER:IDLE;
 end
 if((y==105 || y==491) && x>=40 && x<=759)fill=BORDER;
 if(x>=498 && x<760 && y>=151 && y<474)begin
  if(x>=504 && x<754 || y>=157 && y<468)
   fill=(x==498 || x==759 || y==151 || y==473) ? BORDER:DPAD;
 end
 if((y==153 || y==355) && x>=514 && x<744)fill=BORDER;
 if((x>=40 && x<176)||(x>=187 && x<323)||(x>=334 && x<470))begin
  dx={3'd0,x[7:0]-(x<187 ? 8'd40:x<334 ? 8'd187:8'd78)};
  if(y>=151 && y<217)begin dy={4'd0,y[6:0]-7'd23};hit=1;end
  else if(y>=227 && y<293)begin dy={4'd0,y[6:0]-7'd99};hit=1;end
  else if(y>=303 && y<369)begin dy={4'd0,y[6:0]-7'd47};hit=1;end
  else if(y>=408 && y<474)begin dy={4'd0,y[6:0]-7'd24};hit=1;end
  if(hit && (SHOW_COLOR_KEY || x<334 || y<303 || y>=369) && (dx>=4 && dx<132 || dy>=5 && dy<61))
   fill=(dx==0 || dx==135 || dy==0 || dy==65) ? BORDER:CARD;
 end
 if(y>=184 && y<=224 && x>=609 && x<=649)begin cx=629;cy=204;arrow=1;end
 else if(y>=284 && y<=324 && x>=609 && x<=649)begin cx=629;cy=304;arrow=2;end
 else if(y>=234 && y<=274)begin
  if(x>=553 && x<=593)begin cx=573;cy=254;arrow=3;end
  else if(x>=665 && x<=705)begin cx=685;cy=254;arrow=4;end
  else if(x>=609 && x<=649)begin cx=629;cy=254;isok=1;end
 end
 if(arrow!=0 || isok)begin
  ax={5'd0,(cpx[5] ? cnx:cpx)};ay={5'd0,(cpy[5] ? cny:cpy)};
  circ=circle_span(ay[4:0]+5'd3);
  if(ax+3<=circ[11:6])fill=(circ[5:0]!=63 && ax+3<=circ[5:0]) ? BUTTON:isok ? PILL_BORDER:BLUE;
  if(arrow==1 && y>=196 && y<=209 && ax<={8'd0,approved_up[3:1]})fill=BLUE;
  if(arrow==2 && y>=299 && y<=312 && ax<={8'd0,approved_down[3:1]})fill=BLUE;
  if(arrow==3 && x>=565 && x<=578 && ay<={8'd0,approved_left[3:1]})fill=BLUE;
  if(arrow==4 && x>=680 && x<=693 && ay<={8'd0,approved_right[3:1]})fill=BLUE;
 end
 if(x>=586 && x<760 && y>=516 && y<558)
  fill=(x==586 || x==759 || y==516 || y==557) ? PILL_BORDER:PILL;
end else begin
if(!help_lt(x,11'd20) && help_lt(x,11'd780) && !help_lt(y,11'd20) && help_lt(y,11'd580))begin
 ny={6'd0,frame_ny};span=rr18(help_lt(ny,11'd18) ? ny[4:0]:5'd31);
 ax={6'd0,frame_nx};if(ax>=span[9:5] && (span[4:0]==31 || ax<span[4:0]))fill=FRAME;
end
if((y==116 || y==516) && !help_lt(x,11'd40) && help_lt(x,11'd761))fill=BORDER;
if(y==415 && !help_lt(x,11'd128) && help_lt(x,11'd475))fill=BORDER;
if((!help_lt(x,11'd40) && help_lt(x,11'd178))||(!help_lt(x,11'd188) && help_lt(x,11'd326))||(!help_lt(x,11'd336) && help_lt(x,11'd474)))begin
 if(help_lt(x,11'd188))begin dx={3'd0,card_dx};keycol=0;end else if(help_lt(x,11'd336))begin dx={3'd0,card_dx};keycol=1;end else begin dx={3'd0,card_dx};keycol=2;end
 if(!help_lt(y,11'd169) && help_lt(y,11'd237))begin dy={4'd0,card_dy};keyrow=0;hit=1;end
 else if(!help_lt(y,11'd247) && help_lt(y,11'd315))begin dy={4'd0,card_dy};keyrow=1;hit=1;end
 else if(!help_lt(y,11'd325) && help_lt(y,11'd393))begin dy={4'd0,card_dy};keyrow=2;hit=1;end
 else if(!help_lt(y,11'd431) && help_lt(y,11'd499))begin dy={4'd0,card_dy};keyrow=3;hit=1;end
 if(hit)begin ny={4'd0,card_ny};span=rr9(help_lt(ny,11'd9) ? ny[4:0]:5'd31);
  ax={3'd0,card_nx};if(ax>=span[9:5])begin
   if(span[4:0]==31 || ax<span[4:0])fill=(keyrow==3 && keycol!=1) ? SYMBOL_BORDER:BORDER;
   else fill=CARD;
  end
 end
end
if(!help_lt(x,11'd498) && help_lt(x,11'd761) && !help_lt(y,11'd169) && help_lt(y,11'd499))begin
 ny={6'd0,dpad_ny};span=rr10(help_lt(ny,11'd10) ? ny[4:0]:5'd31);
 ax={6'd0,dpad_nx};if(ax>=span[9:5])begin
  if(span[4:0]==31 || ax<span[4:0])fill=BORDER;else fill=DPAD;
 end
end
hit=0;
if(!help_lt(y,11'd199) && help_lt(y,11'd246) && !help_lt(x,11'd606) && help_lt(x,11'd653))begin cx=629;cy=222;arrow=1;hit=1;end
else if(!help_lt(y,11'd315) && help_lt(y,11'd362) && !help_lt(x,11'd606) && help_lt(x,11'd653))begin cx=629;cy=338;arrow=2;hit=1;end
else if(!help_lt(y,11'd257) && help_lt(y,11'd304))begin
 if(!help_lt(x,11'd545) && help_lt(x,11'd592))begin cx=568;cy=280;arrow=3;hit=1;end
 else if(!help_lt(x,11'd667) && help_lt(x,11'd714))begin cx=690;cy=280;arrow=4;hit=1;end
 else if(!help_lt(x,11'd606) && help_lt(x,11'd653))begin cx=629;cy=280;isok=1;hit=1;end
end
if(hit)begin
 ax={5'd0,(cpx[5] ? cnx : cpx)};ay={5'd0,(cpy[5] ? cny : cpy)};circ=circle_span(ay[4:0]);
 if(ax<=circ[11:6])begin
  if(circ[5:0]!=63 && ax<=circ[5:0])fill=BUTTON;else fill=isok ? CORAL:BLUE;
 end
 if(arrow==1 && up_row<=14)begin ry={5'd0,up_row};if(ax<=triangle_half(ry[3:0]))fill=BLUE;end
 if(arrow==2 && down_row<=14)begin ry={5'd0,down_row};if(ax<=triangle_half(ry[3:0]))fill=BLUE;end
 if(arrow==3 && left_row<=14)begin rx={5'd0,left_row};if(ay<=triangle_side(arrow==4,rx[3:0]))fill=BLUE;end
 if(arrow==4 && right_row<=14)begin rx={5'd0,right_row};if(ay<=triangle_side(arrow==4,rx[3:0]))fill=BLUE;end
end
if(y==398 && !help_lt(x,11'd514) && help_lt(x,11'd745))fill=BORDER;
if(!help_lt(x,11'd590) && help_lt(x,11'd761) && !help_lt(y,11'd534) && help_lt(y,11'd569))begin
 ny={6'd0,pill_ny};span=rr7(help_lt(ny,11'd7) ? ny[4:0]:5'd31);
 ax={6'd0,pill_nx};if(ax>=span[9:5])begin
  if(span[4:0]==31 || ax<span[4:0])fill=PILL_BORDER;else fill=PILL;
 end
end
end
if(text_hit) {text_left,text_top,text_line,ink}=text_geometry;
text_col=text_dx[8:4];text_x=text_dx[3:0];text_y=text_dy[4:0];
end

reg [82:0] av0,av1,av2;reg [7:0] line0;reg [4:0] col0,dy0;
reg [3:0] gx0,gx1,gx2;reg valid0,valid1,valid2,txt1,txt2;
reg [4:0] fill0,fill1,fill2,ink0,ink1,ink2;reg [12:0] font_addr1;
assign help_text_id=text_line==255 ? 8'd255:text_line+{3'd0,text_col};
wire [22:0] tm=META_SHARED ? help_text_meta:tile_meta(PREDECODE ? line0:help_text_id);
wire [4:0] row=PREDECODE ? dy0:text_y;
wire [4:0] relative_row=row-tm[9:5];
// Digit 8 label uses a local synchronous ROM so the boot ROM's reserved rows stay zero.
wire digit8_font = font_addr1>=13'd5268 && font_addr1<13'd5427;
reg digit8_font_q;
reg [15:0] digit8_glyph_q;
assign local_font_read=SHARED_LOCAL_FONT && active && digit8_font;
assign local_font_addr=font_addr1[9:0]-10'd404;
assign help_font_addr=digit8_font ? 13'd0 : font_addr1;
always @(posedge clk) begin
 digit8_font_q<=digit8_font;
 if(!SHARED_LOCAL_FONT) case(font_addr1)
 13'd5269:digit8_glyph_q<=16'hFFFF;
 13'd5270:digit8_glyph_q<=16'hFFFF;
 13'd5271:digit8_glyph_q<=16'h01C0;
 13'd5272:digit8_glyph_q<=16'h01C0;
 13'd5273:digit8_glyph_q<=16'h7FFF;
 13'd5274:digit8_glyph_q<=16'h7FFF;
 13'd5275:digit8_glyph_q<=16'h7719;
 13'd5276:digit8_glyph_q<=16'h77F9;
 13'd5277:digit8_glyph_q<=16'h77F9;
 13'd5278:digit8_glyph_q<=16'h7719;
 13'd5279:digit8_glyph_q<=16'h7719;
 13'd5280:digit8_glyph_q<=16'h77F9;
 13'd5281:digit8_glyph_q<=16'h77F9;
 13'd5282:digit8_glyph_q<=16'h7719;
 13'd5283:digit8_glyph_q<=16'h7719;
 13'd5284:digit8_glyph_q<=16'h7FFF;
 13'd5285:digit8_glyph_q<=16'h7FFF;
 13'd5286:digit8_glyph_q<=16'h7001;
 13'd5287:digit8_glyph_q<=16'h0180;
 13'd5288:digit8_glyph_q<=16'hE19F;
 13'd5289:digit8_glyph_q<=16'hE19F;
 13'd5290:digit8_glyph_q<=16'h0FFC;
 13'd5291:digit8_glyph_q<=16'h0FFC;
 13'd5292:digit8_glyph_q<=16'hC7FC;
 13'd5293:digit8_glyph_q<=16'hC39F;
 13'd5294:digit8_glyph_q<=16'hC39F;
 13'd5295:digit8_glyph_q<=16'hC7DD;
 13'd5296:digit8_glyph_q<=16'hC7FD;
 13'd5297:digit8_glyph_q<=16'hC7FF;
 13'd5298:digit8_glyph_q<=16'hCFBD;
 13'd5299:digit8_glyph_q<=16'hCF9D;
 13'd5300:digit8_glyph_q<=16'hC59C;
 13'd5301:digit8_glyph_q<=16'hC1B8;
 13'd5302:digit8_glyph_q<=16'hC1B9;
 13'd5303:digit8_glyph_q<=16'hC1FF;
 13'd5304:digit8_glyph_q<=16'hC1F7;
 13'd5305:digit8_glyph_q<=16'hC1A2;
 13'd5306:digit8_glyph_q<=16'h7C00;
 13'd5307:digit8_glyph_q<=16'hFC7E;
 13'd5308:digit8_glyph_q<=16'hFC7E;
 13'd5309:digit8_glyph_q<=16'h007F;
 13'd5310:digit8_glyph_q<=16'h007F;
 13'd5311:digit8_glyph_q<=16'h007F;
 13'd5312:digit8_glyph_q<=16'hFC7D;
 13'd5313:digit8_glyph_q<=16'hFC7C;
 13'd5314:digit8_glyph_q<=16'h9C7C;
 13'd5315:digit8_glyph_q<=16'h9C7E;
 13'd5316:digit8_glyph_q<=16'h9876;
 13'd5317:digit8_glyph_q<=16'hB877;
 13'd5318:digit8_glyph_q<=16'hF066;
 13'd5319:digit8_glyph_q<=16'hF07F;
 13'd5320:digit8_glyph_q<=16'hF07F;
 13'd5321:digit8_glyph_q<=16'hF873;
 13'd5322:digit8_glyph_q<=16'hFE73;
 13'd5323:digit8_glyph_q<=16'h1C70;
 13'd5324:digit8_glyph_q<=16'h0800;
 13'd5325:digit8_glyph_q<=16'h7000;
 13'd5326:digit8_glyph_q<=16'h700F;
 13'd5327:digit8_glyph_q<=16'hFF8F;
 13'd5328:digit8_glyph_q<=16'hFF00;
 13'd5329:digit8_glyph_q<=16'hC706;
 13'd5330:digit8_glyph_q<=16'hFFC6;
 13'd5331:digit8_glyph_q<=16'hFFC6;
 13'd5332:digit8_glyph_q<=16'h01C7;
 13'd5333:digit8_glyph_q<=16'hFFC7;
 13'd5334:digit8_glyph_q<=16'h01C7;
 13'd5335:digit8_glyph_q<=16'hFFCF;
 13'd5336:digit8_glyph_q<=16'hFFC7;
 13'd5337:digit8_glyph_q<=16'h0E06;
 13'd5338:digit8_glyph_q<=16'h6E06;
 13'd5339:digit8_glyph_q<=16'hFECE;
 13'd5340:digit8_glyph_q<=16'hF3C5;
 13'd5341:digit8_glyph_q<=16'h7FE1;
 13'd5342:digit8_glyph_q<=16'h3F00;
 13'd5344:digit8_glyph_q<=16'h7380;
 13'd5345:digit8_glyph_q<=16'hFFFE;
 13'd5346:digit8_glyph_q<=16'hFFFE;
 13'd5347:digit8_glyph_q<=16'h318C;
 13'd5348:digit8_glyph_q<=16'h006C;
 13'd5349:digit8_glyph_q<=16'hFFFE;
 13'd5350:digit8_glyph_q<=16'hFAFC;
 13'd5351:digit8_glyph_q<=16'hC060;
 13'd5352:digit8_glyph_q<=16'hFFEC;
 13'd5353:digit8_glyph_q<=16'hDF7C;
 13'd5354:digit8_glyph_q<=16'hDF7C;
 13'd5355:digit8_glyph_q<=16'hD9F8;
 13'd5356:digit8_glyph_q<=16'hD9F0;
 13'd5357:digit8_glyph_q<=16'hDFF4;
 13'd5358:digit8_glyph_q<=16'hDAF6;
 13'd5359:digit8_glyph_q<=16'hDFF6;
 13'd5360:digit8_glyph_q<=16'hDFBC;
 13'd5361:digit8_glyph_q<=16'h801C;
 13'd5362:digit8_glyph_q<=16'h0008;
 13'd5363:digit8_glyph_q<=16'h0E00;
 13'd5364:digit8_glyph_q<=16'h0FF0;
 13'd5365:digit8_glyph_q<=16'h1FF0;
 13'd5366:digit8_glyph_q<=16'h3870;
 13'd5367:digit8_glyph_q<=16'h7060;
 13'd5368:digit8_glyph_q<=16'hFFFC;
 13'd5369:digit8_glyph_q<=16'h7FFC;
 13'd5370:digit8_glyph_q<=16'h318C;
 13'd5371:digit8_glyph_q<=16'h318C;
 13'd5372:digit8_glyph_q<=16'h3FFC;
 13'd5373:digit8_glyph_q<=16'h3FFC;
 13'd5374:digit8_glyph_q<=16'h3002;
 13'd5375:digit8_glyph_q<=16'h3007;
 13'd5376:digit8_glyph_q<=16'h3806;
 13'd5377:digit8_glyph_q<=16'h3FFE;
 13'd5378:digit8_glyph_q<=16'h1FFC;
 13'd5380:digit8_glyph_q<=16'h0784;
 13'd5381:digit8_glyph_q<=16'h7F8E;
 13'd5382:digit8_glyph_q<=16'h701C;
 13'd5383:digit8_glyph_q<=16'h59F8;
 13'd5384:digit8_glyph_q<=16'h7FA0;
 13'd5385:digit8_glyph_q<=16'h6F06;
 13'd5386:digit8_glyph_q<=16'h0C0E;
 13'd5387:digit8_glyph_q<=16'hFF9C;
 13'd5388:digit8_glyph_q<=16'hFFF8;
 13'd5389:digit8_glyph_q<=16'h1E32;
 13'd5390:digit8_glyph_q<=16'h3F07;
 13'd5391:digit8_glyph_q<=16'h6D9E;
 13'd5392:digit8_glyph_q<=16'hED3C;
 13'd5393:digit8_glyph_q<=16'h4C70;
 13'd5394:digit8_glyph_q<=16'h0C60;
 13'd5395:digit8_glyph_q<=16'h67FE;
 13'd5396:digit8_glyph_q<=16'h77FE;
 13'd5397:digit8_glyph_q<=16'h2666;
 13'd5398:digit8_glyph_q<=16'h07FE;
 13'd5399:digit8_glyph_q<=16'hE666;
 13'd5400:digit8_glyph_q<=16'hE6E6;
 13'd5401:digit8_glyph_q<=16'h67FE;
 13'd5402:digit8_glyph_q<=16'h67F6;
 13'd5403:digit8_glyph_q<=16'h6FF6;
 13'd5404:digit8_glyph_q<=16'h7F96;
 13'd5405:digit8_glyph_q<=16'h7DF6;
 13'd5406:digit8_glyph_q<=16'h7DF6;
 13'd5407:digit8_glyph_q<=16'h6C06;
 13'd5408:digit8_glyph_q<=16'h1C1E;
 13'd5409:digit8_glyph_q<=16'h081C;
 13'd5411:digit8_glyph_q<=16'h0C30;
 13'd5412:digit8_glyph_q<=16'h0E70;
 13'd5413:digit8_glyph_q<=16'hFFFF;
 13'd5414:digit8_glyph_q<=16'hFFFF;
 13'd5415:digit8_glyph_q<=16'h0C30;
 13'd5417:digit8_glyph_q<=16'h7FFE;
 13'd5418:digit8_glyph_q<=16'h7FFC;
 13'd5419:digit8_glyph_q<=16'h0E0C;
 13'd5420:digit8_glyph_q<=16'h0E0C;
 13'd5421:digit8_glyph_q<=16'h0E0C;
 13'd5422:digit8_glyph_q<=16'h0E0C;
 13'd5423:digit8_glyph_q<=16'h0EFC;
 13'd5424:digit8_glyph_q<=16'h0EF8;
 13'd5425:digit8_glyph_q<=16'h0E00;
 13'd5426:digit8_glyph_q<=16'h0E00;
 default:digit8_glyph_q<=16'd0;
 endcase
end
wire [15:0] selected_help_glyph = digit8_font_q ? (SHARED_LOCAL_FONT ? local_font_row : digit8_glyph_q) : help_font_glyph;
// Derive three ink levels from the existing bitmap and its horizontal
// neighbours. The two edge shades share the current palette and ROM port.
wire glyph_center=selected_help_glyph[4'd15-gx2];
wire glyph_left=gx2!=0 && selected_help_glyph[4'd0-gx2];
wire glyph_right=gx2!=15 && selected_help_glyph[4'd14-gx2];
wire [23:0] help_fg=palette(ink2),help_bg=palette(fill2);
wire [23:0] help_ink=txt2 && glyph_center ? help_fg:
 (APPROVED_LAYOUT && txt2 && (glyph_left || glyph_right)) ?
 (glyph_left && glyph_right ? 24'h748782:24'h45574E):help_bg;
always @(posedge clk or negedge rst_n)begin
 if(!rst_n)begin
 av0<=0;av1<=0;av2<=0;av_out<=0;line0<=63;col0<=0;dy0<=0;gx0<=0;gx1<=0;gx2<=0;
 valid0<=0;valid1<=0;valid2<=0;txt1<=0;txt2<=0;fill0<=0;fill1<=0;fill2<=0;ink0<=0;ink1<=0;ink2<=0;font_addr1<=0;
 end else begin
 av0<=av_in;line0<=text_line==255 ? 8'd255:text_line+{3'd0,text_col};col0<=text_col;dy0<=text_y;gx0<=text_x;fill0<=fill;ink0<=ink;
 valid0<=active && av_in[56] && help_lt(x,11'd800) && help_lt(y,11'd600);
 av1<=PREDECODE ? av0:av_in;gx1<=PREDECODE ? gx0:text_x;
 fill1<=PREDECODE ? fill0:fill;ink1<=PREDECODE ? ink0:ink;
 valid1<=PREDECODE ? valid0:(active && av_in[56] && help_lt(x,11'd800) && help_lt(y,11'd600));
 txt1<=(PREDECODE ? line0!=255:text_line!=255) && row>=tm[9:5] && row<=tm[4:0];font_addr1<=tm[22:10]+{8'd0,row};
 av2<=av1;gx2<=gx1;fill2<=fill1;ink2<=ink1;valid2<=valid1;txt2<=txt1;
 av_out<=valid2 ? {help_ink,av2[58:0]}:av2;
 end
end
endmodule

module remote_help_control(input wire sys_clk,sys_rst_n,pix_clk,pix_rst_n,key_toggle,
 input wire ready_pix,clear_sys,clear_pix,frame_tick,output reg blocked,output reg active);
 reg ready1,ready2,h1,h2;
 always @(posedge sys_clk or negedge sys_rst_n)
  if(!sys_rst_n)begin ready1<=0;ready2<=0;blocked<=0;end
  else begin
   ready1<=ready_pix;ready2<=ready1;
   if(!ready2 || clear_sys)blocked<=0;
   else if(key_toggle)blocked<=~blocked;
  end
 always @(posedge pix_clk or negedge pix_rst_n)
  if(!pix_rst_n)begin h1<=0;h2<=0;active<=0;end
  else begin h1<=blocked;h2<=h1;if(frame_tick)active<=ready_pix && !clear_pix && h2;end
endmodule

module interval_overlay #(parameter APPROVED_LAYOUT=0)(input clk,rst_n,active,input [7:0] digits,old_digits,
 input [4:0] flip_frame,bubble_frame,input direction,
 output wire [10:0] font_addr,input [15:0] font_glyph,
 output reg [8:0] title_addr,input [15:0] title_word,
 input [82:0] av_in,output wire [82:0] av_out);
 wire [10:0] x=active ? av_in[55:45]:11'd0,y=active ? av_in[44:34]:11'd0;
 reg bubble_on;reg title_on;reg [6:0] gid;reg [3:0] gx,gy;reg text_on;reg [2:0] color;
 reg [10:0] dx,dy;reg [4:0] col;reg [3:0] digit,previous;
 reg [5:0] local_y,fold_y;reg [2:0] phase;reg [5:0] height;
 reg moving,front;reg [8:0] bubble_y;reg [4:0] inset;reg panel,tile_on,panel_edge;
 wire [3:0] lift_up=y[3:0]-4'd13, lift_dn=4'd6-y[3:0];
 wire [4:0] gap_up=x[4:0]-5'd24, gap_dn=x[4:0]-5'd9;
 wire [4:0] gap_up_abs=gap_up[4] ? -gap_up:gap_up;
 wire [4:0] gap_dn_abs=gap_dn[4] ? -gap_dn:gap_dn;
 function [6:0] label_id;input [2:0] row;input [4:0] c;begin label_id=0;case(row)
 0:case(c)0:label_id=110;1:label_id=111;2:label_id=112;3:label_id=113;default:;endcase
 1:case(c)0:label_id=115;1:label_id=116;3:label_id=2;5:label_id=114;8:label_id=1;9:label_id=2;11:label_id=10;12:label_id=10;14:label_id=114;default:;endcase
 2:case(c)1:label_id=119;2:label_id=120;7:label_id=117;8:label_id=118;default:;endcase
 3:case(c)0:label_id=12;1:label_id=13;3:label_id=34;4:label_id=35;8:label_id=14;10:label_id=121;11:label_id=122;default:;endcase
 default:;endcase end endfunction
 always @* begin
  bubble_on=0;title_on=0;title_addr=0;gid=0;gx=0;gy=0;text_on=0;color=0;bubble_y={1'b0,y[7:0]}+{4'd0,bubble_frame}-9'd209;dx=0;dy=0;col=0;
  digit=0;previous=0;local_y=0;fold_y=0;phase=0;height=32;moving=0;front=0;inset=0;panel=0;tile_on=0;panel_edge=0;
  panel=((y>=153 && y<157 || y>=448 && y<452) && x>=238 && x<563) ||
        ((y>=157 && y<161 || y>=444 && y<448) && x>=233 && x<568) ||
        (y>=161 && y<444 && x>=230 && x<571);
  panel_edge=panel && (y==153 || y==451 ||
    ((y<157 || y>=448) && (x==238 || x==562)) ||
    (((y>=157 && y<161)||(y>=444 && y<448)) && (x==233 || x==567)) ||
    ((y>=161 && y<444) && (x==230 || x==570)));
  if(APPROVED_LAYOUT)begin
   panel=y>=153 && y<444 && x>=220 && x<580 &&
      ((y>=159 && y<438) || (x>=226 && x<574));
   panel_edge=panel && (y==153 || y==443 || x==220 || x==579 ||
      ((y<159 || y>=438) && (x==226 || x==573)));
  end
  if(panel)color=panel_edge ? 3'd2:3'd1;
  tile_on=y>=218 && y<326 && ((x>=305 && x<383) || (x>=391 && x<469));
  if(APPROVED_LAYOUT && panel && y>=375 && y<=429 && x>=231 && x<=568)begin
   color=(x==231 || x==568 || y==375 || y==429) ? 3'd2:3'd4;
  end
  if(tile_on)begin
   color=3'd3;
   if(y==218 || y==325 || x==305 || x==382 || x==391 || x==468)color=2;
   if(y==271 || y==272)color=4;
  end
  if(x>=336 && x<464 && y>=170 && y<202)begin
   dx=x-336;dy=y-170;title_addr={1'b0,dx[6:5],dy[4:0],dx[4]};gx=dx[3:0];title_on=1;text_on=1;
  end
  if(y>=240 && y<304 && ((x>=312 && x<376)||(x>=398 && x<462)))begin
   dx=x[7] ? x-398:x-312;local_y=y-240;
   digit=x[7] ? digits[3:0]:digits[7:4];previous=x[7] ? old_digits[3:0]:old_digits[7:4];
   gx=dx[5:2];gy=local_y[5:2];text_on=1;
   if(flip_frame<24 && digit!=previous)begin
    case(flip_frame)0,1,2:phase=0;3,4,5:phase=1;6,7,8:phase=2;9,10,11:phase=3;
    12,13,14:phase=4;15,16,17:phase=5;18,19,20:phase=6;default:phase=7;endcase
    case(phase)0,7:height=32;1,6:height=24;2,5:height=16;default:height=8;endcase
    if(direction)begin
     if(local_y<32)begin
      moving=phase<4 && local_y>=32-height;fold_y=local_y-(32-height);
      if(moving)begin digit=previous;front=1;end
     end else begin
      moving=phase>=4 && local_y<32+height;fold_y=local_y-32;
      if(!moving)digit=previous;else front=1;
     end
    end else begin
     if(local_y<32)begin
      moving=phase>=4 && local_y>=32-height;fold_y=local_y-(32-height);
      if(!moving)digit=previous;else front=1;
     end else begin
      moving=phase<4 && local_y<32+height;fold_y=local_y-32;
      if(moving)begin digit=previous;front=1;end
     end
    end
    if(moving)case(height)
     8:gy={local_y[5],fold_y[2:0]};
     16:gy={local_y[5],fold_y[3:1]};
     24:gy=(local_y[5] ? 4'd8:4'd0)+(fold_y/6'd3);
     default:gy={local_y[5],fold_y[4:2]};
    endcase
   end
   gid={3'd0,digit}+7'd1;
   if(y==271 || y==272)text_on=0;
  end
  if(x>=480 && x<512 && y>=287 && y<319)begin dx=x-480;dy=y-287;title_addr={3'd4,dy[4:0],dx[4]};gx=dx[3:0];title_on=1;text_on=1;end
  if(!APPROVED_LAYOUT)begin
  if(x>=280 && x<520 && y>=342 && y<358)begin dx=x-280;dy=y-342;col=dx[7:4];gid=label_id(1,col);gx=dx[3:0];gy=dy[3:0];text_on=1;end
  if(y==350 && x>=440 && x<452)color=2;
  if(x>=320 && x<480 && y>=380 && y<396)begin dx=x-320;dy=y-380;gid=label_id(2,dx[7:4]);gx=dx[3:0];gy=dy[3:0];text_on=1;end
  // Explicit arrows: DOWN reduces, UP increases. LEFT/RIGHT are inert.
  if((x>=318 && x<=322 && y>=378 && y<=391) || (y>=387 && y<=393 && x>=313+(y-387) && x<=327-(y-387)))color=5;
  if((x>=414 && x<=418 && y>=382 && y<=395) || (y>=378 && y<=384 && x>=416-(y-378) && x<=416+(y-378)))color=5;
  if(x>=304 && x<496 && y>=418 && y<434)begin dx=x-304;dy=y-418;gid=label_id(3,dx[7:4]);gx=dx[3:0];gy=dy[3:0];text_on=1;end
  if(y==366 && x>=250 && x<551 && !APPROVED_LAYOUT)color=2;
  end
  if(APPROVED_LAYOUT)begin
   if(y>=342 && y<358 && x>=280 && x<520)begin
    text_on=0;
    if(x>=344 && x<456)begin
     dx={4'd0,x[6:0]-7'd88};gx=dx[3:0];gy=y[3:0]-4'd6;text_on=1;
     case(dx[6:4])
       0:gid=2; 2,3:gid=10; 5:gid=114; default:gid=0;
     endcase
     if(dx>=16 && dx<32 && y==350)color=2;
    end
   end
   if(y>=394 && y<410 && x>=266 && x<554)begin
    dx={2'd0,x[8:0]-9'd266};gx=dx[3:0];gy=y[3:0]-4'd10;text_on=1;
    case(dx[8:4])
      1,6:gid=2;
      8:gid=12;9:gid=13;10:gid=34;11:gid=35;
      14:gid=14;16:gid=121;17:gid=122;
      default:gid=0;
    endcase
   end
   if(y>=397 && y<=406 && x>=239 && x<=257 && gap_up_abs<={2'd0,lift_up[3:1]})color=6;
   if(y>=397 && y<=406 && x>=320 && x<=338 && gap_dn_abs<={2'd0,lift_dn[3:1]})color=6;
   if(y==402 && ((x>=266 && x<=276)||(x>=345 && x<=355)))color=6;
   if(x==271 && y>=397 && y<=407)color=6;
   if((y==206 && x>=239 && x<=560) || (y>=390 && y<=415 && (x==312 || x==387 || x==477)))color=2;
  end
  // Native bold white labels,44x32. Plus right, minus left; no extra panel.
  if(bubble_frame<24 && y>=186 && y<241 && bubble_y<32 &&
     (direction ? (x>=475 && x<519):(x>=260 && x<304)))begin
   dx=x-(direction ? 11'd475:11'd260);
   title_addr=(direction ? 9'd320:9'd416)+{3'd0,bubble_y[4:0],1'b0}+{4'd0,bubble_y[4:0]}+{7'd0,dx[5:4]};
   gx=dx[3:0];title_on=1;text_on=1;bubble_on=1;
  end
 end
 assign font_addr={gid,gy};
 reg [82:0] pipe;reg [2:0] ink1;reg title1;reg tx1;reg [3:0] gx1;reg bubble1;reg [1:0] fade1;
 wire [15:0] selected_glyph=title1 ? title_word:font_glyph;
 wire glyph_bit=selected_glyph[4'd15-gx1];
 reg [23:0] result;
 always @* begin
  result=pipe[82:59];case(ink1)
   1:result={3'b000,pipe[82:78],3'b000,pipe[74:70],3'b000,pipe[66:62]}+24'h0B1D17;
   2:result=24'h9DBEAA;3:result=24'h18352D;4:result=24'h091D16;
   5:result=24'hEDF1E6;6:result=24'hF1DBA9;default:;
  endcase
  if(tx1 && glyph_bit)result=(APPROVED_LAYOUT && title1 && !bubble1) ? 24'hE7EFEC:24'hF1DBA9;
  if(bubble1 && tx1 && glyph_bit)case(fade1)
    0:result=24'hFFFFFF;1:result=24'hDADADA;default:result=24'hA8A8A8;endcase
 end
 always @(posedge clk or negedge rst_n)
 if(!rst_n)begin title1<=0;pipe<=0;ink1<=0;tx1<=0;gx1<=0;bubble1<=0;fade1<=0;end
 else begin title1<=title_on;pipe<=av_in;ink1<=active && av_in[56] ? color:3'd0;tx1<=active && av_in[56] && text_on;gx1<=gx;
  bubble1<=bubble_on;
  fade1<=bubble_frame<16 ? 2'd0:bubble_frame<20 ? 2'd1:2'd2;end
 assign av_out={result,pipe[58:0]};
endmodule



// Pixel-clock color editor. The panel ink remains neutral while the scene
// beneath it reflects the draft RGB gains.
module color_panel_overlay(
    input wire clk,rst_n,active,de,
    input wire [10:0] x,y,
    input wire [1:0] selection,mode,
    input wire [14:0] levels,
    input wire [23:0] rgb_in,
    output wire [23:0] rgb_out,
    output reg visible,
    output wire font_read,
    output wire [9:0] font_addr,
    input wire [15:0] font_row
);
    localparam [23:0] GOLD=24'hF2D38D, WHITE=24'hF3F6F0;
    localparam [23:0] MUTED=24'hBCCEC9, RULE=24'h506D68;
    wire [5:0] py=y[5:0]-6'd2;
    wire [4:0] edge_y=y<142 ? py[4:0] : y>=388 ? 5'd13-py[4:0] : 5'd12;
    reg [3:0] corner_cut;
    always @* begin
        case(edge_y)
            0:corner_cut=9; 1:corner_cut=6; 2:corner_cut=5;
            3:corner_cut=4; 4:corner_cut=3;
            5,6:corner_cut=2; 7,8:corner_cut=1;
            default:corner_cut=0;
        endcase
    end
    wire panel=active && de && x>=161 && x<640 && y>=130 && y<400 &&
        (x>=170 || x[3:0]-4'd1>=corner_cut) &&
        (x<=630 || 4'd15-x[3:0]>=corner_cut);
    wire rim=y==130 || y==399 || (x<171 && x[3:0]-4'd1==corner_cut) ||
        (x>629 && 4'd15-x[3:0]==corner_cut);

    wire [1:0] row=y<219 ? 2'd0 : y<257 ? 2'd1 : y<295 ? 2'd2 : 2'd3;
    reg [5:0] row_y;
    always @* begin
        case(row)
            0:row_y=py[5:0]-6'd54;
            1:row_y=py[5:0]-6'd28;
            2:row_y=py[5:0]-6'd2;
            default:row_y=py[5:0]-6'd40;
        endcase
    end
    wire row_zone=y>=184 && y<=330 && row_y<=32;
    wire selected=row_zone && selection==row;
    wire [4:0] step=row==1 ? levels[14:10] : row==2 ? levels[9:5] : levels[4:0];
    wire [7:0] bar_end={step,3'b0}+{2'd0,step,1'b0}+{3'd0,step};
    wire [7:0] bar_x=x[7:0]-8'd46;
    wire track=row_zone && row!=0 && x>=305 && x<=525 &&
        row_y>=14 && row_y<=18;
    wire knob=row_zone && row!=0 && x>=302 && x<=528 &&
        bar_x>=bar_end && bar_x<=bar_end+8'd6 &&
        row_y>=10 && row_y<=22;

    wire footer=y>=350 && y<=390 && x>=170 && x<=630;
    // Same 9/16 background blend as unified_hud. Footer is a darker glass band.
    function [7:0] glass_channel;
        input [7:0] pixel;
        input [3:0] bias;
        input dark;
        reg [6:0] major;
        reg [4:0] minor;
        begin
            major=dark ? {1'b0,pixel[7:2]} : pixel[7:1];
            minor=dark ? pixel[7:3] : {1'b0,pixel[7:4]};
            glass_channel={1'b0,major}+{3'd0,minor}+{4'd0,bias};
        end
    endfunction
    wire [23:0] glass={
        glass_channel(rgb_in[23:16],4'd5,footer),
        glass_channel(rgb_in[15:8],4'd9,footer),
        glass_channel(rgb_in[7:0],4'd7,footer)};
    wire row_box=selected && x>=181 && x<=619;
    wire row_outline=row_box && (x==181 || x==619 || row_y==0 || row_y==32);
    wire mode_left=x>=326 && x<=336;
    wire mode_right=x>=464 && x<=474;
    wire [5:0] row_dy=row_y>=16 ? row_y-6'd16 : 6'd16-row_y;
    wire mode_arrow=row_zone && row==0 && row_dy<=5 &&
        ((mode_left && row_dy<=((x[4:0]-5'd6)>>1)) || (mode_right && row_dy<=((5'd26-x[4:0])>>1)));
    wire rule=(y==177 || y==343) && x>=183 && x<=617;

    // Footer has four equal-width groups. The first two use the same solid
    // triangles and circular keycaps as the remote-help direction pad.
    wire [8:0] footer_x=x[8:0]-9'd185;
    wire [4:0] footer_cell=footer_x[8:4];
    wire [3:0] key_x=footer_x[3:0];
    wire [4:0] key_y=py[4:0]-5'd7;
    wire [4:0] key_dx=key_x>=8 ? {1'b0,key_x}-5'd8 : 5'd8-{1'b0,key_x};
    wire [4:0] key_dy=key_y>=8 ? key_y-5'd8 : 5'd8-key_y;
    wire direction_key=footer_cell==0 || footer_cell==1 || footer_cell==7 || footer_cell==8;
    wire round_key=direction_key && key_y<=16 && key_dx+key_dy<=11;
    wire key_border=round_key && (key_dx==8 || key_dy==8 || key_dx+key_dy==11);
    wire key_arrow=round_key && key_dx<=4 && key_dy<=4 &&
        ((footer_cell==0 && key_dx<=key_y-5'd4) ||
         (footer_cell==1 && key_dx<=5'd12-key_y) ||
         (footer_cell==7 && key_dy<={1'b0,key_x}-5'd4) ||
         (footer_cell==8 && key_dy<=5'd12-{1'b0,key_x}));
    wire action_key=key_y<=16 && (footer_cell==14 || footer_cell==15 || footer_cell==21);
    wire action_border=action_key && (key_y==0 || key_y==16 ||
        (footer_cell!=15 && key_x==0) || (footer_cell!=14 && key_x==15));

    reg [5:0] id;
    reg [3:0] gx,gy;
    reg [1:0] text_style;
    localparam [3:0] SHAPE_GLASS=0, RIM_TOP=1, RIM_SIDE=2, DIVIDER=3,
        FOCUS_LINE=4, HANDLE=5, TRACK=6, RED_FILL=7, GREEN_FILL=8, BLUE_FILL=9,
        MUTED_ARROW=10, FOCUS_FILL=11, KEY_ARROW=12, KEY_EDGE=13, KEY_FILL=14;
    reg [3:0] shape, shape_q;
    reg [23:0] geometry_rgb;
    assign font_addr={id,gy};
    assign font_read=active && y>=130 && y<400;
    reg [3:0] bit_x;
    reg [1:0] style_q;
    reg [23:0] base_q;

    // Scale the existing 16px title glyphs to 24px without extra font storage.
    function [3:0] title_sample;
        input [4:0] position;
        begin
            case(position)
                0,1:title_sample=0; 2:title_sample=1;
                3,4:title_sample=2; 5:title_sample=3;
                6,7:title_sample=4; 8:title_sample=5;
                9,10:title_sample=6; 11:title_sample=7;
                12,13:title_sample=8; 14:title_sample=9;
                15,16:title_sample=10; 17:title_sample=11;
                18,19:title_sample=12; 20:title_sample=13;
                21,22:title_sample=14; default:title_sample=15;
            endcase
        end
    endfunction
    wire [1:0] title_col=x<376 ? 2'd0 : x<400 ? 2'd1 : x<424 ? 2'd2 : 2'd3;
    reg [4:0] title_gx;
    always @* begin
        case(title_col)
            0:title_gx=x[4:0]-5'd0;
            1:title_gx=x[4:0]-5'd24;
            2:title_gx=x[4:0]-5'd16;
            default:title_gx=x[4:0]-5'd8;
        endcase
    end
    wire [4:0] title_gy=py[4:0]-5'd16;
    reg [17:0] mode_line;
    reg [11:0] row_label;
    wire [4:0] label_x=x[4:0]-5'd6;
    wire [5:0] mode_x=x[5:0]-(mode==3 ? 6'd56 : 6'd0);
    wire [5:0] number_x=x[5:0]-6'd41;
    always @* begin
        case(row)
            2'd0: row_label={6'd16,6'd17};
            2'd1: row_label={6'd18,6'd12};
            2'd2: row_label={6'd19,6'd12};
            default: row_label={6'd20,6'd12};
        endcase
        case(mode)
            2'd0:mode_line={6'd21,6'd22,6'd0};
            2'd1:mode_line={6'd23,6'd24,6'd0};
            2'd2:mode_line={6'd25,6'd26,6'd0};
            default:mode_line={6'd27,6'd28,6'd29};
        endcase
        id=0;gx=0;gy=0;text_style=0;
        shape=SHAPE_GLASS;
        if(rim) shape=y<136 ? RIM_TOP : RIM_SIDE;
        else if(rule) shape=DIVIDER;
        else if(row_outline) shape=FOCUS_LINE;
        else if(knob) shape=HANDLE;
        else if(track) shape=bar_x>bar_end+8'd3 ? TRACK :
                            row==1 ? RED_FILL : row==2 ? GREEN_FILL : BLUE_FILL;
        else if(mode_arrow) shape=selected ? FOCUS_LINE : MUTED_ARROW;
        else if(row_box) shape=FOCUS_FILL;
        else if(footer && x>=185 && key_y<=16) begin
            if(key_arrow) shape=KEY_ARROW;
            else if(key_border || action_border) shape=KEY_EDGE;
            else if(round_key || action_key) shape=KEY_FILL;
        end
        if(y>=146 && y<170 && x>=352 && x<448) begin
            id=6'd12+{4'd0,title_col};
            gx=title_sample(title_gx);gy=title_sample(title_gy);
        end else if(row_zone && row_y>=8 && row_y<24) begin
            gy=row_y[3:0]-4'd8;
            if(x>=198 && x<230) begin
                id=label_x[4] ? row_label[5:0]:row_label[11:6];
                gx=label_x[3:0];text_style={1'b0,selected};
            end else if(row==0 && (mode==3 ? (x>=376 && x<424) : (x>=384 && x<416))) begin
                case(mode_x[5:4])
                    0:id=mode_line[17:12];
                    1:id=mode_line[11:6];
                    default:id=mode_line[5:0];
                endcase
                gx=mode_x[3:0];text_style={1'b0,selected};
            end else if(row!=0 && x>=553 && x<601) begin
                case(number_x[5:4])
                    0:id=step==20 ? 6'd2 : 6'd0;
                    1:id=step==20 ? 6'd1 : step<2 ? 6'd0 : {2'd0,step[4:1]}+6'd1;
                    2:id=step[0] ? 6'd6 : 6'd1;
                    default:id=0;
                endcase
                gx=number_x[3:0];
            end
        end else if(footer && key_y<16 && x>=185) begin
            gx=key_x;gy=key_y[3:0];text_style=2;
            case(footer_cell)
                3:id=6'd32;
                4:id=6'd33;
                10:id=6'd14;
                11:id=6'd36;
                14:begin id=6'd37;text_style=1;end
                15:begin id=6'd38;text_style=1;end
                17:id=6'd39;
                18:id=6'd40;
                21:id=6'd41;
                23:id=6'd42;
                24:id=6'd43;
                default:id=0;
            endcase
        end
    end
    always @(posedge clk) begin
        if(!rst_n) begin
            visible<=0;bit_x<=0;style_q<=0;base_q<=0;shape_q<=SHAPE_GLASS;
        end else begin
            visible<=panel;bit_x<=gx;style_q<=text_style;
            base_q<=panel ? glass : rgb_in;
            shape_q<=panel ? shape : SHAPE_GLASS;
        end
    end
    wire [3:0] ink_shape=style_q==1 ? FOCUS_LINE : style_q==2 ? MUTED_ARROW : HANDLE;
    wire [3:0] pixel_shape=visible && font_row[4'd15-bit_x] ? ink_shape : shape_q;
    always @* begin
        case(pixel_shape)
            RIM_TOP: geometry_rgb=24'hDCE8E4;
            RIM_SIDE: geometry_rgb=24'hA9BCB7;
            DIVIDER: geometry_rgb=RULE;
            FOCUS_LINE: geometry_rgb=GOLD;
            HANDLE: geometry_rgb=WHITE;
            TRACK: geometry_rgb=24'h526462;
            RED_FILL: geometry_rgb=24'hF0A3A1;
            GREEN_FILL: geometry_rgb=24'hABD39F;
            BLUE_FILL: geometry_rgb=24'h9ECDEC;
            MUTED_ARROW: geometry_rgb=MUTED;
            FOCUS_FILL: geometry_rgb=24'h303127;
            KEY_ARROW: geometry_rgb=24'hA6D4E2;
            KEY_EDGE: geometry_rgb=24'h6C8D95;
            KEY_FILL: geometry_rgb=24'h203132;
            default: geometry_rgb=base_q;
        endcase
    end
    assign rgb_out=geometry_rgb;
endmodule
