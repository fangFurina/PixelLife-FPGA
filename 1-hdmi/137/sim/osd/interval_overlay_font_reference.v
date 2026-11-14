module interval_overlay_before(input clk,rst_n,active,input [7:0] digits,old_digits,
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

