`timescale 1ns/1ps
module tb_pomodoro;
reg clk=0;always #5 clk=~clk;
reg rst=0,frame=0,cv=0,on=0,ready=0,permit=1,show=1;
reg [2:0] cmd=0;wire [2:0] mode;wire [1:0] focus;
wire [3:0] mt,mu,st,su,fade;wire start,sel,ok,done;wire [1:0] bb;
integer cycles,n,events=0;
pomodoro_ctrl #(.SECOND_TICKS(20)) d(.clk(clk),.rst_n(rst),.frame_tick(frame),.cmd_valid(cv),.cmd(cmd),
.scene_on(on),.play_ready(ready),.start_permit(permit),.show_info(show),.ui_mode(mode),.focus(focus),
.min_t(mt),.min_u(mu),.sec_t(st),.sec_u(su),.fade(fade),.border_bright(bb),.start_tg(start),.sel_tg(sel),.ok_tg(ok),.finished(done));
always @(posedge clk)if(done)events=events+1;
task step;begin @(posedge clk);#1;end endtask
task key;input [2:0] k;begin @(negedge clk);cv=1;cmd=k;step;@(negedge clk);cv=0;end endtask
task ck;input cond;input [255:0] message;begin if(!cond)begin $display("FAIL %s",message);$fatal(1);end end endtask
initial begin
 repeat(3)step;rst=1;step;ck(mode==0,"reset");
 key(1);ck(mode==1 && focus==0,"open 25");key(2);ck(focus==2,"left wraps to5");key(3);ck(focus==0,"right wraps25");
 key(3);key(4);ck(mt==1 && mu==0 && mode==4,"10 minute selected");
 repeat(40)step;ck({mt,mu,st,su}==16'h1000,"wait does not count");
 frame=1;repeat(17)step;frame=0;ck(start==1,"one start toggle");repeat(5)step;ck(start==1,"no repeat start");
 on=1;ready=1;step;ck(mode==2,"play ready starts");
 cycles=0;while({mt,mu,st,su}!=16'h0959)begin step;cycles=cycles+1;ck(cycles<=20,"second tick bound");end
 ck(cycles==20,"first second exact20");
 key(1);n={mt,mu,st,su};repeat(80)step;ck({mt,mu,st,su}==n,"selector pauses");key(5);ck(mode==2,"cancel resumes");
 show=0;step;ck(mode==0,"hidden timer keeps running");repeat(21)step;ck({mt,mu,st,su}!=n,"hidden advances");show=1;
 key(6);ck(mode==0,"hash cancel");
 key(1);key(3);key(4);ck({mt,mu,st,su}==16'h0500,"5min selected");
 frame=1;while(mode!=2)step;frame=0;ck(mode==2,"already playing no toggle off");
 cycles=0;while(mode!=3)begin step;cycles=cycles+1;ck(cycles<=6000,"5min bound");end
 ck(cycles==6000 && {mt,mu,st,su}==0,"full 300seconds exact");step;ck(events==1,"finish exactly once");
 repeat(198)step;ck(mode==3,"completion remains before10sec");step;ck(mode==0,"completion auto off10sec");repeat(50)step;ck(events==1,"no finish retrigger");
 key(1);key(4);frame=1;repeat(17)step;frame=0;on=0;step;ck(mode==0,"scene stopped cancels");
 rst=0;step;rst=1;step;ck(mode==0 && start==0,"async reset");
 $display("POMODORO_CTRL ALL PASS");$finish;
end
initial begin #500000;$fatal(1,"timeout");end
endmodule
