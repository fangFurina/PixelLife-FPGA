`timescale 1ns/1ps
module tb_focus4_pixels_132;
reg clk=0;always #5 clk=~clk;
reg rst=0,de=0;reg[10:0] x=0,y=0;reg[1:0] choice=0;reg[2:0] mode=1;
reg[23:0] rgb=0;reg[23:0] bg[0:479999];
wire[10:0] addr;wire[15:0] glyph;wire[23:0] a,b;wire ad,bd;wire[10:0] ax,ay,bx,by;
shared_ui_font #(.INTERVAL(1)) fonts(.clk(clk),.help_on(1'b0),.hud_enable(1'b1),.pod_enable(1'b1),.hud_addr(11'd0),.pod_addr(addr),.help_addr(13'd0),.help_spill_word(16'd0),.interval_on(1'b0),.interval_addr(11'd0),.hud_glyph(),.pod_glyph(glyph),.help_glyph());
pomodoro_overlay #(.SHARED_FONT(1)) shared(.shared_addr(addr),.shared_glyph(glyph),.clk(clk),.rst_n(rst),.mode(mode),.focus(choice),.min_t(4'd0),.min_u(4'd0),.sec_t(4'd1),.sec_u(4'd5),.fade(4'd15),.border_bright(6'd0),.hs_in(1'b0),.vs_in(1'b0),.de_in(de),.x_in(x),.y_in(y),.rgb_in(rgb),.hs_out(),.vs_out(),.de_out(ad),.x_out(ax),.y_out(ay),.rgb_out(a));
pomodoro_overlay #(.SHARED_FONT(0)) dedicated(.shared_addr(),.shared_glyph(16'd0),.clk(clk),.rst_n(rst),.mode(mode),.focus(choice),.min_t(4'd0),.min_u(4'd0),.sec_t(4'd1),.sec_u(4'd5),.fade(4'd15),.border_bright(6'd0),.hs_in(1'b0),.vs_in(1'b0),.de_in(de),.x_in(x),.y_in(y),.rgb_in(rgb),.hs_out(),.vs_out(),.de_out(bd),.x_out(bx),.y_out(by),.rgb_out(b));
integer n,c,fd,count,sel;reg[255:0] filename;
initial begin
 $readmemh("background.hex",bg);repeat(30)@(negedge clk);rst=1;
 for(c=0;c<4;c=c+1)begin choice=c;de=0;repeat(3)@(negedge clk);$sformat(filename,"focus_choice%0d.hex",c);fd=$fopen(filename,"w");count=0;
 for(n=0;n<480004;n=n+1)begin
 @(negedge clk);de=n<480000;x=n%800;y=n/800;rgb=n<480000 ? bg[n]:0;
 @(posedge clk);#1;
 if({ad,ax,ay,a}!=={bd,bx,by,b})$fatal(1,"shared/dedicated mismatch c=%0d n=%0d",c,n);
 if(ad)begin
 if(ax!==count%800 || ay!==count/800)$fatal(1,"AV skew");
 if(ax==160 && ay==160 && c==0 && a!==24'hF3D892)$fatal(1,"selected gold border");
 if(ax==160 && ay==160 && c!=0 && a!==24'h9DDBC0)$fatal(1,"unselected mint border");
 $fdisplay(fd,"%06h",a);count=count+1;end
 end
 $fclose(fd);if(count!=480000)$fatal(1,"missing frame %0d",count);
 end
 $display("FOCUS4_PIXELS_132 PASS 1920000 pixels native shared/dedicated AV");$finish;
end
endmodule
