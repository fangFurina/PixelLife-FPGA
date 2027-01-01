`timescale 1ns/1ps
module tb_key2_interval;
reg clk=0;always #10 clk=~clk;
reg sd=0;always #13 sd=~sd;
reg pix=0;always #7 pix=~pix;
reg rst=0,k2=1,k3=1,k4=1,allow=1,at=1;
wire next_ev,mode_ev,tone;integer nt=0,nn=0,nm=0;
local_board_keys #(.DB_MS(1),.KEY2_EN(1)) keys(.clk(clk),.rst_n(rst),.key2_n(k2),.key3_n(k3),.key4_n(k4),.allow(allow),.allow_tone(at),.next_event(next_ev),.mode_event(mode_ev),.tone_event(tone));
always @(posedge clk)begin if(tone)nt=nt+1;if(next_ev)nn=nn+1;if(mode_ev)nm=nm+1;end
reg start=0,op=0,cv=0;reg[2:0] cmd=0;
wire blocked,commit,active;wire[16:0] period;wire[7:0] digits;integer commits=0;
interval_control interval(.clk(clk),.rst_n(rst),.local_start(start),.open_req(op),.cmd_valid(cv),.pause_pending(1'b0),.cmd(cmd),.cancel(1'b0),.blocked(blocked),.committed(commit),.sd_clk(sd),.sd_rst_n(rst),.sd_period_ms(period),.sd_block(),.pix_clk(pix),.pix_rst_n(rst),.frame_tick(1'b1),.active(active),.digits(digits),.old_digits(),.flip_frame(),.bubble_frame(),.direction());
always @(posedge clk)if(commit)begin commits=commits+1;if(period!==1000 && period!==2000)$fatal(1,"committed before period transfer");end
wire ten;reg ir=0;wire trig;
key_route #(.INTERACTIVE(1),.TONE_CYCLES(28'd19)) route(.clk(clk),.rst_n(rst),.mode_audio(1'b0),.k2_press(1'b0),.k3_press(1'b0),.k4_press(1'b0),.param_sel(1'b0),.ir_tone_req(ir|tone),.ir_param_up(1'b0),.ir_param_dn(1'b0),.ir_param_obj(1'b0),.ir_trk_next(1'b0),.ir_trk_prev(1'b0),.ir_action_valid(1'b0),.ir_action(3'd0),.ir_auto_brightness(1'b0),.ambient_valid(1'b0),.ambient_sample(1'b0),.ambient_target(4'd0),.browse_mode(1'b0),.image_busy(1'b0),.image_ack(1'b0),.image_cancel(1'b0),.ir_ui_status(),.image_toggle(),.image_command(),.brightness_auto(),.param_contrast(),.bright_lvl(),.contrast_lvl(),.aud_play_toggle(),.aud_track_next(),.aud_track_prev(),.param_bump(),.aud_next_ev(),.aud_prev_ev(),.aud_test_ev(),.aud_play_ev(),.tone_en_3s(ten),.tone_trig(trig));
reg saw=0;always @(posedge clk)if(ten)saw<=1;
task waitms;input integer n;begin repeat(n*50000)@(negedge clk);end endtask
task command;input[2:0] c;begin @(negedge clk);cv=1;cmd=c;@(negedge clk);cv=0;repeat(40)@(negedge clk);end endtask
initial begin
 repeat(6)@(negedge clk);rst=1;waitms(4);
 // bounce must not trigger, then one event for stable press/hold.
 k2=0;repeat(20)@(negedge clk);k2=1;repeat(20)@(negedge clk);k2=0;waitms(5);
 if(nt!=1 || !saw)$fatal(1,"KEY2 did not trigger single tone %0d",nt);
 k2=1;waitms(4);saw=0;at=0;k2=0;waitms(4);if(nt!=1)$fatal(1,"blocked tone accepted");k2=1;waitms(4);at=1;
 ir=1;@(negedge clk);ir=0;repeat(30)@(negedge clk);if(!saw || ten)$fatal(1,"IR window/timeout broken");
 k3=0;waitms(4);k3=1;waitms(4);k4=0;waitms(4);k4=1;waitms(4);if(nn!=1 || nm!=1)$fatal(1,"KEY3/4 changed");
 if(period!==3000)$fatal(1,"remote initial period changed");
 start=1;@(negedge clk);start=0;repeat(80)@(negedge clk);
 if(period!==1000 || commits!=1 || active)$fatal(1,"local 1s commit failed");
 // Remote editor can still change local1s to2s and commit atomically.
 op=1;@(negedge clk);op=0;repeat(50)@(negedge clk);command(3);command(1);repeat(80)@(negedge clk);
 if(period!==2000 || commits!=2)$fatal(1,"remote editor broken");
 start=1;@(negedge clk);start=0;repeat(80)@(negedge clk);if(period!==1000 || commits!=3)$fatal(1,"local restart did not restore1s");
 $display("KEY2_INTERVAL_132 PASS key2=%0d key3=%0d key4=%0d commits=%0d",nt,nn,nm,commits);$finish;
end
initial begin #200000000;$fatal(1,"timeout");end
endmodule
