`timescale 1ns/1ps
// 131-a1-02: native-pixel remote layout; four-cycle complete AV with PREDECODE=1.
// Static text reuses existing two font BRAMs and unused boot-palette words.
module remote_help_overlay #(parameter FONT_SHARED=1,parameter PREDECODE=0,parameter META_SHARED=0)(
 input wire clk,rst_n,active,input wire [82:0] av_in,output reg [82:0] av_out,
 output wire [12:0] help_font_addr,input wire [15:0] help_font_glyph,
 output wire [7:0] help_text_id,input wire [22:0] help_text_meta);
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
wire [5:0] cpx=x[5:0]-cx[5:0],cnx=cx[5:0]-x[5:0];
wire [5:0] cpy=y[5:0]-cy[5:0],cny=cy[5:0]-y[5:0];
wire [5:0] up_row=cpy+6'd9,down_row=cny+6'd9,left_row=cpx+6'd9,right_row=cnx+6'd9;
wire [10:0] text_dx=x-text_left,text_dy=y-text_top;
wire [7:0] card_left=(help_lt(x,11'd188)) ? 8'd40:(help_lt(x,11'd336)) ? 8'd188:8'd80;
wire [6:0] card_top=(help_lt(y,11'd247)) ? 7'd41:(help_lt(y,11'd325)) ? 7'd119:(help_lt(y,11'd431)) ? 7'd69:7'd47;
wire [7:0] card_dx=x[7:0]-card_left,card_nx=card_dx<69 ? card_dx:8'd137-card_dx;
wire [6:0] card_dy=y[6:0]-card_top,card_ny=card_dy<34 ? card_dy:7'd67-card_dy;
wire [9:0] frame_dx=x[9:0]-10'd20,frame_dy=y[9:0]-10'd20;
wire [9:0] frame_nx=frame_dx<380 ? frame_dx:10'd759-frame_dx,frame_ny=frame_dy<280 ? frame_dy:10'd559-frame_dy;
wire [8:0] dpad_dx=x[8:0]-9'd498,dpad_dy=y[8:0]-9'd169;
wire [8:0] dpad_nx=dpad_dx<131 ? dpad_dx:9'd262-dpad_dx,dpad_ny=dpad_dy<165 ? dpad_dy:9'd329-dpad_dy;
wire [7:0] pill_dx=x[7:0]-8'd78,pill_nx=pill_dx<85 ? pill_dx:8'd170-pill_dx;
wire [5:0] pill_dy=y[5:0]-6'd22,pill_ny=pill_dy<17 ? pill_dy:6'd34-pill_dy;reg [9:0] span;reg [11:0] circ;
reg [1:0] keycol,keyrow;reg hit,isok;reg [2:0] arrow;
always @* begin
fill=BG;ink=BG;text_line=8'd255;text_col=0;text_y=0;text_x=0;
text_left=0;text_top=0;dx=0;dy=0;ny=0;rx=0;ry=0;ax=0;ay=0;span=0;circ=0;keycol=0;keyrow=0;hit=0;isok=0;arrow=0;cx=0;cy=0;
if(!help_lt(x,11'd20) && help_lt(x,11'd780) && !help_lt(y,11'd20) && help_lt(y,11'd580))begin
 dx={1'b0,frame_dx};dy={1'b0,frame_dy};ny={1'b0,frame_ny};span=rr18(help_lt(ny,11'd18) ? ny[4:0]:5'd31);
 ax={1'b0,frame_nx};if(ax>=span[9:5] && (span[4:0]==31 || ax<span[4:0]))fill=FRAME;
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
   else fill=(keyrow==2 && keycol!=0) ? IDLE:CARD;
  end
 end
end
if(!help_lt(x,11'd498) && help_lt(x,11'd761) && !help_lt(y,11'd169) && help_lt(y,11'd499))begin
 dx={2'd0,dpad_dx};dy={2'd0,dpad_dy};ny={2'd0,dpad_ny};span=rr10(help_lt(ny,11'd10) ? ny[4:0]:5'd31);
 ax={2'd0,dpad_nx};if(ax>=span[9:5])begin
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
 ax=x>=cx ? {5'd0,cpx}:{5'd0,cnx};ay=y>=cy ? {5'd0,cpy}:{5'd0,cny};circ=circle_span(ay[4:0]);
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
 dx={3'd0,pill_dx};dy={5'd0,pill_dy};ny={5'd0,pill_ny};span=rr7(help_lt(ny,11'd7) ? ny[4:0]:5'd31);
 ax={3'd0,pill_nx};if(ax>=span[9:5])begin
  if(span[4:0]==31 || ax<span[4:0])fill=PILL_BORDER;else fill=PILL;
 end
end
if(!help_lt(y,11'd39) && help_lt(y,11'd67) && ((!help_lt(x,11'd300) && help_lt(x,11'd504))))begin
 text_top=11'd39;
 if(!help_lt(x,11'd300) && help_lt(x,11'd504))begin text_left=11'd300;text_line=8'd0;ink=5'd15;end
end
else if(!help_lt(y,11'd82) && help_lt(y,11'd98) && ((!help_lt(x,11'd322) && help_lt(x,11'd482))))begin
 text_top=11'd82;
 if(!help_lt(x,11'd322) && help_lt(x,11'd482))begin text_left=11'd322;text_line=8'd13;ink=5'd13;end
end
else if(!help_lt(y,11'd135) && help_lt(y,11'd153) && ((!help_lt(x,11'd38) && help_lt(x,11'd136))))begin
 text_top=11'd135;
 if(!help_lt(x,11'd38) && help_lt(x,11'd136))begin text_left=11'd38;text_line=8'd23;ink=5'd11;end
end
else if(!help_lt(y,11'd135) && help_lt(y,11'd154) && ((!help_lt(x,11'd496) && help_lt(x,11'd594))))begin
 text_top=11'd135;
 if(!help_lt(x,11'd496) && help_lt(x,11'd594))begin text_left=11'd496;text_line=8'd30;ink=5'd10;end
end
else if(!help_lt(y,11'd178) && help_lt(y,11'd198) && ((!help_lt(x,11'd99) && help_lt(x,11'd123)) || (!help_lt(x,11'd247) && help_lt(x,11'd271)) || (!help_lt(x,11'd395) && help_lt(x,11'd419))))begin
 text_top=11'd178;
 if(!help_lt(x,11'd99) && help_lt(x,11'd123))begin text_left=11'd99;text_line=8'd37;ink=5'd15;end
 else if(!help_lt(x,11'd247) && help_lt(x,11'd271))begin text_left=11'd247;text_line=8'd49;ink=5'd15;end
 else if(!help_lt(x,11'd395) && help_lt(x,11'd419))begin text_left=11'd395;text_line=8'd56;ink=5'd15;end
end
else if(!help_lt(y,11'd212) && help_lt(y,11'd228) && ((!help_lt(x,11'd50) && help_lt(x,11'd173))))begin
 text_top=11'd212;
 if(!help_lt(x,11'd50) && help_lt(x,11'd173))begin text_left=11'd50;text_line=8'd39;ink=5'd16;end
end
else if(!help_lt(y,11'd180) && help_lt(y,11'd192) && ((!help_lt(x,11'd144) && help_lt(x,11'd173)) || (!help_lt(x,11'd606) && help_lt(x,11'd656))))begin
 text_top=11'd180;
 if(!help_lt(x,11'd144) && help_lt(x,11'd173))begin text_left=11'd144;text_line=8'd47;ink=5'd13;end
 else if(!help_lt(x,11'd606) && help_lt(x,11'd656))begin text_left=11'd606;text_line=8'd133;ink=5'd13;end
end
else if(!help_lt(y,11'd212) && help_lt(y,11'd230) && ((!help_lt(x,11'd219) && help_lt(x,11'd299))))begin
 text_top=11'd212;
 if(!help_lt(x,11'd219) && help_lt(x,11'd299))begin text_left=11'd219;text_line=8'd51;ink=5'd16;end
end
else if(!help_lt(y,11'd212) && help_lt(y,11'd231) && ((!help_lt(x,11'd367) && help_lt(x,11'd447))))begin
 text_top=11'd212;
 if(!help_lt(x,11'd367) && help_lt(x,11'd447))begin text_left=11'd367;text_line=8'd58;ink=5'd16;end
end
else if(!help_lt(y,11'd256) && help_lt(y,11'd276) && ((!help_lt(x,11'd99) && help_lt(x,11'd123)) || (!help_lt(x,11'd247) && help_lt(x,11'd271)) || (!help_lt(x,11'd395) && help_lt(x,11'd419))))begin
 text_top=11'd256;
 if(!help_lt(x,11'd99) && help_lt(x,11'd123))begin text_left=11'd99;text_line=8'd63;ink=5'd15;end
 else if(!help_lt(x,11'd247) && help_lt(x,11'd271))begin text_left=11'd247;text_line=8'd70;ink=5'd15;end
 else if(!help_lt(x,11'd395) && help_lt(x,11'd419))begin text_left=11'd395;text_line=8'd77;ink=5'd15;end
end
else if(!help_lt(y,11'd290) && help_lt(y,11'd309) && ((!help_lt(x,11'd71) && help_lt(x,11'd151)) || (!help_lt(x,11'd219) && help_lt(x,11'd299)) || (!help_lt(x,11'd367) && help_lt(x,11'd447))))begin
 text_top=11'd290;
 if(!help_lt(x,11'd71) && help_lt(x,11'd151))begin text_left=11'd71;text_line=8'd65;ink=5'd16;end
 else if(!help_lt(x,11'd219) && help_lt(x,11'd299))begin text_left=11'd219;text_line=8'd72;ink=5'd16;end
 else if(!help_lt(x,11'd367) && help_lt(x,11'd447))begin text_left=11'd367;text_line=8'd79;ink=5'd16;end
end
else if(!help_lt(y,11'd334) && help_lt(y,11'd354) && ((!help_lt(x,11'd99) && help_lt(x,11'd123)) || (!help_lt(x,11'd247) && help_lt(x,11'd271)) || (!help_lt(x,11'd395) && help_lt(x,11'd419))))begin
 text_top=11'd334;
 if(!help_lt(x,11'd99) && help_lt(x,11'd123))begin text_left=11'd99;text_line=8'd84;ink=5'd15;end
 else if(!help_lt(x,11'd247) && help_lt(x,11'd271))begin text_left=11'd247;text_line=8'd91;ink=5'd12;end
 else if(!help_lt(x,11'd395) && help_lt(x,11'd419))begin text_left=11'd395;text_line=8'd97;ink=5'd12;end
end
else if(!help_lt(y,11'd368) && help_lt(y,11'd387) && ((!help_lt(x,11'd71) && help_lt(x,11'd151)) || (!help_lt(x,11'd228) && help_lt(x,11'd290))))begin
 text_top=11'd368;
 if(!help_lt(x,11'd71) && help_lt(x,11'd151))begin text_left=11'd71;text_line=8'd86;ink=5'd16;end
 else if(!help_lt(x,11'd228) && help_lt(x,11'd290))begin text_left=11'd228;text_line=8'd93;ink=5'd12;end
end
else if(!help_lt(y,11'd368) && help_lt(y,11'd387) && !help_lt(x,11'd376) && help_lt(x,11'd438))begin
 text_top=11'd368;text_left=11'd376;text_line=8'd93;ink=5'd12;
end
else if(!help_lt(y,11'd408) && help_lt(y,11'd420) && ((!help_lt(x,11'd38) && help_lt(x,11'd116))))begin
 text_top=11'd408;
 if(!help_lt(x,11'd38) && help_lt(x,11'd116))begin text_left=11'd38;text_line=8'd107;ink=5'd13;end
end
else if(!help_lt(y,11'd440) && help_lt(y,11'd451) && ((!help_lt(x,11'd100) && help_lt(x,11'd121))))begin
 text_top=11'd440;
 if(!help_lt(x,11'd100) && help_lt(x,11'd121))begin text_left=11'd100;text_line=8'd112;ink=5'd14;end
end
else if(!help_lt(y,11'd474) && help_lt(y,11'd492) && ((!help_lt(x,11'd71) && help_lt(x,11'd151)) || (!help_lt(x,11'd367) && help_lt(x,11'd447))))begin
 text_top=11'd474;
 if(!help_lt(x,11'd71) && help_lt(x,11'd151))begin text_left=11'd71;text_line=8'd114;ink=5'd16;end
 else if(!help_lt(x,11'd367) && help_lt(x,11'd447))begin text_left=11'd367;text_line=8'd128;ink=5'd16;end
end
else if(!help_lt(y,11'd440) && help_lt(y,11'd460) && ((!help_lt(x,11'd247) && help_lt(x,11'd271))))begin
 text_top=11'd440;
 if(!help_lt(x,11'd247) && help_lt(x,11'd271))begin text_left=11'd247;text_line=8'd119;ink=5'd15;end
end
else if(!help_lt(y,11'd474) && help_lt(y,11'd493) && ((!help_lt(x,11'd219) && help_lt(x,11'd299))))begin
 text_top=11'd474;
 if(!help_lt(x,11'd219) && help_lt(x,11'd299))begin text_left=11'd219;text_line=8'd121;ink=5'd16;end
end
else if(!help_lt(y,11'd440) && help_lt(y,11'd458) && ((!help_lt(x,11'd394) && help_lt(x,11'd419))))begin
 text_top=11'd440;
 if(!help_lt(x,11'd394) && help_lt(x,11'd419))begin text_left=11'd394;text_line=8'd126;ink=5'd14;end
end
else if(!help_lt(y,11'd272) && help_lt(y,11'd286) && ((!help_lt(x,11'd614) && help_lt(x,11'd649))))begin
 text_top=11'd272;
 if(!help_lt(x,11'd614) && help_lt(x,11'd649))begin text_left=11'd614;text_line=8'd137;ink=5'd15;end
end
else if(!help_lt(y,11'd313) && help_lt(y,11'd325) && ((!help_lt(x,11'd545) && help_lt(x,11'd595)) || (!help_lt(x,11'd667) && help_lt(x,11'd717))))begin
 text_top=11'd313;
 if(!help_lt(x,11'd545) && help_lt(x,11'd595))begin text_left=11'd545;text_line=8'd140;ink=5'd13;end
 else if(!help_lt(x,11'd667) && help_lt(x,11'd717))begin text_left=11'd667;text_line=8'd144;ink=5'd13;end
end
else if(!help_lt(y,11'd370) && help_lt(y,11'd382) && ((!help_lt(x,11'd606) && help_lt(x,11'd656))))begin
 text_top=11'd370;
 if(!help_lt(x,11'd606) && help_lt(x,11'd656))begin text_left=11'd606;text_line=8'd148;ink=5'd13;end
end
else if(!help_lt(y,11'd414) && help_lt(y,11'd430) && ((!help_lt(x,11'd512) && help_lt(x,11'd552)) || (!help_lt(x,11'd553) && help_lt(x,11'd657))))begin
 text_top=11'd414;
 if(!help_lt(x,11'd512) && help_lt(x,11'd552))begin text_left=11'd512;text_line=8'd152;ink=5'd10;end
 else if(!help_lt(x,11'd553) && help_lt(x,11'd657))begin text_left=11'd553;text_line=8'd155;ink=5'd16;end
end
else if(!help_lt(y,11'd441) && help_lt(y,11'd458) && ((!help_lt(x,11'd512) && help_lt(x,11'd552))))begin
 text_top=11'd441;
 if(!help_lt(x,11'd512) && help_lt(x,11'd552))begin text_left=11'd512;text_line=8'd162;ink=5'd10;end
end
else if(!help_lt(y,11'd441) && help_lt(y,11'd457) && ((!help_lt(x,11'd553) && help_lt(x,11'd694))))begin
 text_top=11'd441;
 if(!help_lt(x,11'd553) && help_lt(x,11'd694))begin text_left=11'd553;text_line=8'd165;ink=5'd16;end
end
else if(!help_lt(y,11'd468) && help_lt(y,11'd484) && ((!help_lt(x,11'd512) && help_lt(x,11'd552))))begin
 text_top=11'd468;
 if(!help_lt(x,11'd512) && help_lt(x,11'd552))begin text_left=11'd512;text_line=8'd174;ink=5'd10;end
end
else if(!help_lt(y,11'd468) && help_lt(y,11'd483) && ((!help_lt(x,11'd553) && help_lt(x,11'd694))))begin
 text_top=11'd468;
 if(!help_lt(x,11'd553) && help_lt(x,11'd694))begin text_left=11'd553;text_line=8'd177;ink=5'd16;end
end
else if(!help_lt(y,11'd534) && help_lt(y,11'd550) && ((!help_lt(x,11'd38) && help_lt(x,11'd334))))begin
 text_top=11'd534;
 if(!help_lt(x,11'd38) && help_lt(x,11'd334))begin text_left=11'd38;text_line=8'd186;ink=5'd16;end
end
else if(!help_lt(y,11'd559) && help_lt(y,11'd574) && ((!help_lt(x,11'd38) && help_lt(x,11'd230))))begin
 text_top=11'd559;
 if(!help_lt(x,11'd38) && help_lt(x,11'd230))begin text_left=11'd38;text_line=8'd205;ink=5'd13;end
end
else if(!help_lt(y,11'd544) && help_lt(y,11'd561) && ((!help_lt(x,11'd620) && help_lt(x,11'd733))))begin
 text_top=11'd544;
 if(!help_lt(x,11'd620) && help_lt(x,11'd733))begin text_left=11'd620;text_line=8'd217;ink=5'd15;end
end
text_col=text_dx[8:4];text_x=text_dx[3:0];text_y=text_dy[4:0];
end

reg [82:0] av0,av1,av2;reg [7:0] line0;reg [4:0] col0,dy0;
reg [3:0] gx0,gx1,gx2;reg valid0,valid1,valid2,txt1,txt2;
reg [4:0] fill0,fill1,fill2,ink0,ink1,ink2;reg [12:0] font_addr1;
assign help_text_id=text_line==255 ? 8'd255:text_line+{3'd0,text_col};
wire [22:0] tm=META_SHARED ? help_text_meta:tile_meta(PREDECODE ? line0:help_text_id);
wire [4:0] row=PREDECODE ? dy0:text_y;
wire [4:0] relative_row=row-tm[9:5];
assign help_font_addr=font_addr1;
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
 av_out<=valid2 ? {palette(txt2 && help_font_glyph[4'd15-gx2] ? ink2:fill2),av2[58:0]}:av2;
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

module interval_overlay(input clk,rst_n,active,input [7:0] digits,old_digits,
 input [4:0] flip_frame,bubble_frame,input direction,
 output wire [10:0] font_addr,input [15:0] font_glyph,
 output reg [8:0] title_addr,input [15:0] title_word,
 input [82:0] av_in,output wire [82:0] av_out);
 wire [10:0] x=active ? av_in[55:45]:11'd0,y=active ? av_in[44:34]:11'd0;
 reg bubble_on;reg title_on;reg [6:0] gid;reg [3:0] gx,gy;reg text_on;reg [2:0] color;
 reg [10:0] dx,dy;reg [4:0] col;reg [3:0] digit,previous;
 reg [5:0] local_y,fold_y;reg [2:0] phase;reg [5:0] height;
 reg moving,front;reg [8:0] bubble_y;reg [4:0] inset;reg panel,tile_on,panel_edge;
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
  if(panel)color=panel_edge ? 3'd2:3'd1;
  tile_on=y>=218 && y<326 && ((x>=305 && x<383) || (x>=391 && x<469));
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
  if(x>=280 && x<520 && y>=342 && y<358)begin dx=x-280;dy=y-342;col=dx[7:4];gid=label_id(1,col);gx=dx[3:0];gy=dy[3:0];text_on=1;end
  if(y==350 && x>=440 && x<452)color=2;
  if(x>=320 && x<480 && y>=380 && y<396)begin dx=x-320;dy=y-380;gid=label_id(2,dx[7:4]);gx=dx[3:0];gy=dy[3:0];text_on=1;end
  // Explicit arrows: DOWN reduces, UP increases. LEFT/RIGHT are inert.
  if((x>=318 && x<=322 && y>=378 && y<=391) || (y>=387 && y<=393 && x>=313+(y-387) && x<=327-(y-387)))color=5;
  if((x>=414 && x<=418 && y>=382 && y<=395) || (y>=378 && y<=384 && x>=416-(y-378) && x<=416+(y-378)))color=5;
  if(x>=304 && x<496 && y>=418 && y<434)begin dx=x-304;dy=y-418;gid=label_id(3,dx[7:4]);gx=dx[3:0];gy=dy[3:0];text_on=1;end
  if(y==366 && x>=250 && x<551)color=2;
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
  if(tx1 && glyph_bit)result=24'hF1DBA9;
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

