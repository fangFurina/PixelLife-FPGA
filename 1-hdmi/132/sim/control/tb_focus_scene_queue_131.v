`timescale 1ns/1ps
// Integration: selector-confirm timer command -> CDC -> held start -> scene -> timer RUN.
module tb_focus_scene_queue_131;
reg clk=0,pix=0,rst=1;always #10 clk=~clk;always #12.5 pix=~pix;
reg tick=0,cmd_valid=0;reg [2:0] cmd=0;
reg busy=1,ready=0,display=1,selected=1,menu=0,nav=0;
wire active,audio,request,pending,start_tg,failed_ack;wire [2:0] ui;
reg s1=0,s2=0,sh=0,v1=0,v2=0;wire scene=active||audio;
always @(posedge clk)if(rst)begin s1<=0;s2<=0;sh<=0;end else begin s1<=start_tg;s2<=s1;sh<=s2;end
always @(posedge pix)if(rst)begin v1<=0;v2<=0;end else begin v1<=scene;v2<=v1;end
scene_start_latch mailbox(.clk(clk),.rst(rst),.start_pulse(s2!=sh),.scene_on(scene),.cancel(menu||nav||failed_ack),.enable(!display),.pending(pending),.request(request));
night_scene_ctrl sc(.clk(clk),.rst(rst),.anim_req(1'b0),.start_req(request),.request_failed(failed_ack),.leave_req(nav),.load_failed(1'b0),.mode_req(1'b0),.menu_req(menu),.night_ready(ready),.night_selected(selected),.anim_busy(busy),.display_busy(display),.load_permit(1'b1),.in_menu(1'b0),.engine_busy(1'b0),.audio_only(1'b0),.dyn_audio(audio),.take_req(),.dyn_request(),.dyn_active(active),.menu_resume(),.retry_req());
pomodoro_ctrl timer(.clk(pix),.rst_n(!rst),.frame_tick(tick),.cmd_valid(cmd_valid),.cmd(cmd),.scene_on(v2),.play_ready(v2),.start_permit(!display),.show_info(1'b1),.completion_ready(!v2),.ui_mode(ui),.focus(),.min_t(),.min_u(),.sec_t(),.sec_u(),.fade(),.border_bright(),.start_tg(start_tg),.sel_tg(),.ok_tg(),.finished());
task frames;input integer n;integer i;begin for(i=0;i<n;i=i+1)begin @(negedge pix);tick=1;@(negedge pix);tick=0;repeat(8)@(negedge pix);end end endtask
initial begin
 repeat(8)@(negedge pix);rst=0;
 @(negedge pix);cmd=1;cmd_valid=1;@(negedge pix);cmd_valid=0;
 @(negedge pix);cmd=2;cmd_valid=1;@(negedge pix);cmd_valid=0;
 @(negedge pix);cmd=4;cmd_valid=1;@(negedge pix);cmd_valid=0;
 frames(18);if(scene||pending)$fatal(1,"selector15s must wait for display permission");
 display=0;frames(18);if(!pending||scene||timer.state!=2)$fatal(1,"selector15s must remain WAIT during animation load");
 busy=0;frames(4);if(!pending||scene)$fatal(1,"busy falling cannot consume selector15s intent");
 ready=1;frames(4);if(!active||pending||timer.state!=1)$fatal(1,"selector15s did not auto-enter scene and RUN");
 frames(12);if(!active)$fatal(1,"held start toggled the scene back off");
 $display("FOCUS_SCENE_QUEUE_131 ALL PASS");$finish;
end
initial begin #100000;$fatal(1,"TIMEOUT");end
endmodule
