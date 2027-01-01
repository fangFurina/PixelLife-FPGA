`timescale 1ns/1ps
module tb_pomodoro_pixels;
reg clk=0;always #5 clk=~clk;
reg rst=0;reg [2:0] mode=0;reg [10:0] x=0,y=0;reg de=0;
wire [23:0] out;wire od;wire [10:0] ox,oy;
reg [23:0] rgb=24'h507080;
integer fd,n,m,seen;
pomodoro_overlay d(.clk(clk),.rst_n(rst),.mode(mode),.focus(2'd0),.min_t(4'd2),.min_u(4'd4),.sec_t(4'd5),.sec_u(4'd9),.fade(4'd15),.border_bright(6'd59),
.hs_in(1'b1),.vs_in(1'b0),.de_in(de),.x_in(x),.y_in(y),.rgb_in(rgb),.hs_out(),.vs_out(),.de_out(od),.x_out(ox),.y_out(oy),.rgb_out(out));
initial begin
repeat(3)@(negedge clk);rst=1;
for(m=0;m<4;m=m+1)begin
 mode=m;seen=0;
case(m)0:fd=$fopen("../run_td/100_completion/pixels_bypass.hex","w");1:fd=$fopen("../run_td/100_completion/pixels_select.hex","w");2:fd=$fopen("../run_td/100_completion/pixels_running.hex","w");3:fd=$fopen("../run_td/100_completion/pixels_done.hex","w");endcase
 de=0;repeat(3)@(negedge clk);
 for(n=0;n<=480000;n=n+1)begin
  @(negedge clk);de=n<480000;x=n%800;y=n/800;
  @(posedge clk);#1;
  if(od)begin
   if(ox!=seen%800 || oy!=seen/800)$fatal(1,"coordinate pipeline");
   if(m==0 && out!=rgb)$fatal(1,"bypass altered");
   $fdisplay(fd,"%06x",out);seen=seen+1;
  end
 end
 if(seen!=480000)$fatal(1,"pixel count");$fclose(fd);
end
$display("POMODORO_PIXELS PASS 1920000 pixels coordinates and bypass");$finish;
end
endmodule
