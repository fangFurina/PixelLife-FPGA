`timescale 1ns/1ps
module tb_counter_share_probe;
reg clk=0;always #5 clk=~clk;
reg rst=0,frame=0,cv=0,on=0,ready=0,permit=1,show=1;reg [2:0] cmd=0;
wire [2:0] ma,mb;wire [1:0] ca,cb,ba,bb;wire [3:0] at,au,as,az,af,bt,bu,bs,bz,bf;
wire aa,ab,ac,ad,xa,xb,xc,xd;
pomodoro_ctrl #(.SECOND_TICKS(8)) a(.clk(clk),.rst_n(rst),.frame_tick(frame),.cmd_valid(cv),.cmd(cmd),.scene_on(on),.play_ready(ready),.start_permit(permit),.show_info(show),
.ui_mode(ma),.focus(ca),.min_t(at),.min_u(au),.sec_t(as),.sec_u(az),.fade(af),.border_bright(ba),.start_tg(aa),.sel_tg(ab),.ok_tg(ac),.finished(ad));
pomodoro_ctrl_candidate #(.SECOND_TICKS(8)) b(.clk(clk),.rst_n(rst),.frame_tick(frame),.cmd_valid(cv),.cmd(cmd),.scene_on(on),.play_ready(ready),.start_permit(permit),.show_info(show),
.ui_mode(mb),.focus(cb),.min_t(bt),.min_u(bu),.sec_t(bs),.sec_u(bz),.fade(bf),.border_bright(bb),.start_tg(xa),.sel_tg(xb),.ok_tg(xc),.finished(xd));
integer checks=0,finishes=0,n;reg [31:0] random_word=32'h99337119;
always @(posedge clk)begin #1;if(rst)begin
 checks=checks+1;
 if({ma,ca,at,au,as,az,aa,ab,ac,ad}!={mb,cb,bt,bu,bs,bz,xa,xb,xc,xd})$fatal(1,"control mismatch");
 if(ma==3 && {af,ba}!={bf,bb})$fatal(1,"visible completion motion mismatch");
 if(ad)finishes=finishes+1;
end end
task key;input [2:0] k;begin @(negedge clk);cv=1;cmd=k;@(negedge clk);cv=0;end endtask
initial begin
repeat(3)@(negedge clk);rst=1;frame=1;key(1);key(2);key(4);on=1;ready=1;
repeat(2600)@(negedge clk);if(finishes!=1)$fatal(1,"completion not reached");
for(n=0;n<60000;n=n+1)begin
 @(negedge clk);random_word=random_word*32'd1664525+32'd1013904223;
 cv=random_word[7:0]==0;cmd=random_word[15:13];frame=random_word[1];
 show=random_word[2];on=random_word[23:16]!=0;ready=on && random_word[3];permit=random_word[4];
 if(n%10000==0)rst=0;else rst=1;
end
$display("COUNTER_SHARE_OBSERVABLE_EQ PASS checks=%0d finishes=%0d",checks,finishes);$finish;
end endmodule
