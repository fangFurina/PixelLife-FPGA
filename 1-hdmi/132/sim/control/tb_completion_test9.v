`timescale 1ns/1ps
module tb_completion_test9;
reg clk=0;always #5 clk=~clk;
reg rst=0,cv=0,fr=0,scene=1,ready_static=0;reg [2:0] cmd=0;
wire [2:0] mode;wire done;reg ft=0,frame_tg=0,cancel_tg=0;
wire play,load,sv,active;wire [1:0] track,sel;reg busy=0,eot=0;
wire [5:0] breath;wire [3:0] fade;
pomodoro_ctrl #(.SECOND_TICKS(600)) timer(.clk(clk),.rst_n(rst),.frame_tick(fr),.cmd_valid(cv),.cmd(cmd),.scene_on(scene),.play_ready(scene),.start_permit(1'b1),.show_info(1'b1),.completion_ready(ready_static),
.ui_mode(mode),.focus(),.min_t(),.min_u(),.sec_t(),.sec_u(),.fade(fade),.border_bright(breath),.start_tg(),.sel_tg(),.ok_tg(),.finished(done));
pomodoro_audio audio(.clk(clk),.rst(!rst),.finish_tg(ft),.frame_tg(frame_tg),.scene_on(scene),.cancel_tg(cancel_tg),.reminder_valid(1'b1),.aud_busy(busy),.aud_eot(eot),
.base_play(1'b1),.base_track(2'd1),.base_sel(2'd1),.base_load(1'b0),.base_sel_valid(1'b1),.reminder_track(2'd3),.play(play),.load(load),.sel_valid(sv),.track(track),.sel(sel),.reminder_active(active));
always @(posedge clk)if(done)ft<=~ft;
integer i,last_b,checks=0;
task tick;begin @(negedge clk);fr=1;frame_tg=~frame_tg;@(negedge clk);fr=0;repeat(8)@(negedge clk);end endtask
initial begin repeat(3)@(negedge clk);rst=1;
// Reach actual end through the real BCD countdown;5min with scaled100-clock seconds.
cv=1;cmd=7;@(negedge clk);cv=0;
if(timer.mt!=0 || timer.mu!=0 || timer.st!=1 || timer.su!=0 || timer.selecting)$fatal(1,"test9 must directly load00:10");
repeat(17)tick;wait(done);repeat(8)@(negedge clk);
if(mode!=0 || play)$fatal(1,"must await static, stop background");
repeat(8)tick;if(play)$fatal(1,"reminder before static");scene=0;ready_static=1;
repeat(2)tick;if(mode!=3)$fatal(1,"static popup missing");
repeat(5)tick;if(!play || track!=3 || sel!=3)$fatal(1,"wrong reminder track");busy=1;
last_b=breath;for(i=0;i<120;i=i+1)begin tick;checks=checks+1;if(breath>59)$fatal(1,"breath range");if(breath>last_b+2 || last_b>breath+2)$fatal(1,"breath discontinuity");last_b=breath;end
eot=1;@(negedge clk);eot=0;busy=0;repeat(14)tick;
if(play || active)$fatal(1,"background must not restart after reminder");
repeat(6000)@(negedge clk);if(mode!=0)$fatal(1,"popup must dismiss10seconds");
scene=1;repeat(8)@(negedge clk);if(!play)$fatal(1,"new hash may play again");
$display("TEST9 COMPLETION WAV3/NO_RESTART/SMOOTH/10SEC PASS checks=%0d",checks);$finish;
end
initial begin #4000000;$fatal(1,"timeout");end
endmodule
