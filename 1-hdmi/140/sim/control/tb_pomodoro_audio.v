`timescale 1ns/1ps
module tb_pomodoro_audio;
reg clk=0;always #5 clk=~clk;
reg rst=1,finish=0,frame=0,scene=1,valid=1,busy=0,eot=0;
wire play,load,sv,active;wire [1:0] track,sel;
pomodoro_audio d(.clk(clk),.rst(rst),.finish_tg(finish),.frame_tg(frame),.scene_on(scene),.reminder_valid(valid),
.aud_busy(busy),.aud_eot(eot),.base_play(1'b1),.base_track(2'd1),.base_sel(2'd1),.reminder_track(2'd3),.base_load(1'b0),.base_sel_valid(1'b1),
.play(play),.load(load),.sel_valid(sv),.track(track),.sel(sel),.reminder_active(active));
integer n;
task step;begin @(posedge clk);#1;end endtask
task tick;begin @(negedge clk);frame=~frame;repeat(5)step;end endtask
initial begin repeat(3)step;rst=0;step;if(!play || active)$fatal(1,"normal");
 finish=1;repeat(4)step;if(play || !active)$fatal(1,"stop");
 busy=1;repeat(7)tick;if(play)$fatal(1,"unsafe load");busy=0;tick;
 if(!play || track!=3 || sel!=3)$fatal(1,"reminder track");
 busy=1;repeat(5)tick;eot=1;step;eot=0;busy=0;
 repeat(12)tick;if(!play || active || sel!=1)$fatal(1,"restore theme");
 valid=0;finish=0;repeat(4)step;if(active)$fatal(1,"missing reminder");
 valid=1;finish=1;repeat(5)step;scene=0;step;if(active)$fatal(1,"scene cancel");
 rst=1;step;if(active)$fatal(1,"reset");
 $display("POMODORO_AUDIO ALL PASS");$finish;end
endmodule
