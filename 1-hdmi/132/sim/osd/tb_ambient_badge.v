`timescale 1ns/1ps
module tb_ambient_badge;
 reg clk=0,rst_n=0,en=1,auto_mode=1;always #12.5 clk=~clk;
 reg [10:0] x=0,y=0;reg de=0;
 wire [23:0] rgb;wire [10:0] ox,oy;
 osd_info #(.AMBIENT_BADGE(1),.AUTO_COLOR(0),.LINE2(0),.MENU(0)) dut(
 .clk_pixel(clk),.rst_n(rst_n),.en(1'b0),.en_badge(1'b0),.carousel_manual(1'b1),
 .brightness_auto(auto_mode),.en_brightness_badge(en),.menu_view(1'b0),.menu_focus(2'd0),
 .bright_lvl(4'd5),.contrast_lvl(4'd5),.img_width(16'd800),.img_height(16'd600),
 .mode_audio(1'b0),.img_idx(4'd0),.trk_idx(3'd0),.img_state(4'd0),.aud_state_i(3'd0),.aud_err_i(8'd0),
 .hs_in(1'b0),.vs_in(1'b0),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(24'h123456),
 .rgb_out(rgb),.hpos_out(ox),.vpos_out(oy));
 reg [9:0] addr=0;wire [23:0] glyph;
 font_rom_info_comb oracle(addr,glyph);
 integer xx,yy,mode,slot,col,checks=0;reg [23:0] expected;
 task pixel;input integer px,py;begin
  @(negedge clk);x=px;y=py;de=1;
  slot=31;
  if(px>=696 && px<792 && py>=64 && py<88)begin
   col=(px-696)/24;
   case(col)0:slot=auto_mode?32:36;1:slot=33;2:slot=0;3:slot=1;endcase
   addr=slot*24+(py-64);#1;
   expected=(en && glyph[23-((px-696)%24)])?24'hFFD700:24'h123456;
  end else expected=24'h123456;
  @(posedge clk);@(posedge clk);#1;
  if(rgb!==expected || ox!==px || oy!==py)$fatal(1,"badge pixel %0d,%0d got=%h exp=%h",px,py,rgb,expected);
  checks=checks+1;
 end endtask
 initial begin
  repeat(3)@(negedge clk);rst_n=1;
  for(mode=0;mode<2;mode=mode+1)begin auto_mode=mode;
   for(yy=64;yy<88;yy=yy+1)for(xx=692;xx<796;xx=xx+1)pixel(xx,yy);
  end
  en=0;for(yy=64;yy<88;yy=yy+1)for(xx=696;xx<792;xx=xx+1)pixel(xx,yy);
  pixel(696,63);pixel(696,88);
  $display("AMBIENT_BADGE_PASS pixels=%0d glyphs auto manual disabled boundaries latency2",checks);$finish;
 end
 initial begin #1000000;$fatal(1,"badge timeout");end
endmodule
