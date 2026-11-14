`timescale 1ns/1ps
module tb_scene_queue_131;
reg clk=0,rst=1; always #10 clk=~clk;
reg press=0,menu=0,leave_req=0,ready=0,selected=1,busy=0,display=0,in_menu=0,engine=0,audio_only=0,failed=0,permit=1;
reg focus_pulse=0,focus_enable=1;
wire request,take,dyn,active,audio,resume,retry,failed_ack;
integer errors=0,retries=0,starts=0; reg was_active=0;
`ifdef BASELINE_130
assign request=0;assign failed_ack=0;
`else
wire focus_pending;
scene_start_latch latch(.clk(clk),.rst(rst),.start_pulse(focus_pulse),.scene_on(active||audio),.cancel(menu||leave_req||press||failed_ack),.enable(focus_enable),.pending(focus_pending),.request(request));
`endif
night_scene_ctrl dut(.clk(clk),.rst(rst),.anim_req(press),.mode_req(1'b0),.menu_req(menu),
`ifndef BASELINE_130
.start_req(request),.leave_req(leave_req),.load_failed(failed),.request_failed(failed_ack),
`endif
.night_ready(ready),.night_selected(selected),.anim_busy(busy),.display_busy(display),.in_menu(in_menu),.engine_busy(engine),.load_permit(permit),.audio_only(audio_only),.dyn_audio(audio),.take_req(take),.dyn_request(dyn),.dyn_active(active),.menu_resume(resume),.retry_req(retry));
always @(posedge clk) if(!rst)begin
 if(retry)retries=retries+1;
 if((active||audio)&&!was_active)starts=starts+1;
 was_active<=active||audio;
end else was_active<=0;
task settle;begin repeat(6)@(negedge clk);end endtask
task check;input value;input [511:0] message;begin
 if(value!==1'b1)begin errors=errors+1;$display("FAIL %s",message);end
end endtask
task reset_case;begin rst=1;press=0;menu=0;leave_req=0;ready=0;selected=1;busy=0;display=0;in_menu=0;engine=0;audio_only=0;failed=0;permit=1;focus_pulse=0;focus_enable=1;settle;rst=0;settle;end endtask
task hash_press;begin @(negedge clk);press=1;@(negedge clk);press=0;end endtask
initial begin
 reset_case; display=1;settle;hash_press;settle;
 check(!active,"early hash does not enter while display busy");
 display=0;ready=1;settle;check(active,"one early hash survives display transition");
 reset_case; busy=1;settle;hash_press;settle;busy=0;settle;
 check(!active,"busy fall alone is not successful load");
 ready=1;settle;check(active,"busy fall before ready does not discard intent");
 reset_case; busy=1;settle;hash_press;settle;hash_press;settle;hash_press;settle;
 check(!active,"repeated pending hash remains waiting");ready=1;busy=0;settle;check(active,"pending repeats start only once when ready");
 hash_press;repeat(22)@(negedge clk);check(!active,"hash still stops running scene");
 reset_case;busy=1;settle;hash_press;settle;menu=1;settle;menu=0;ready=1;busy=0;settle;check(!active,"menu cancels pending request");
 reset_case;display=1;selected=0;settle;hash_press;settle;selected=1;display=0;ready=1;settle;
 check(active,"capture while selected metadata is still settling");
`ifndef BASELINE_130
 reset_case;busy=1;settle;hash_press;settle;leave_req=1;settle;leave_req=0;ready=1;busy=0;settle;check(!active,"navigation cancels pending request");
 reset_case;busy=1;settle;hash_press;settle;failed=1;busy=0;settle;check(!active&&dut.state==0,"explicit failed load retires intent without false success");
 failed=0;hash_press;settle;busy=1;settle;ready=1;busy=0;settle;check(active,"fresh press can retry after actual failure");
 reset_case;busy=1;display=1;focus_enable=0;settle;focus_pulse=1;@(negedge clk);focus_pulse=0;settle;
 check(focus_pending&&!active,"digit9 intent waits for dispatch permission");display=0;focus_enable=1;settle;
 check(focus_pending&&!active,"digit9 intent held until scene truly enters");busy=0;settle;ready=1;settle;
 check(active&&!focus_pending,"digit9 acknowledged by actual scene entry");
 repeat(20)@(negedge clk);check(active,"held start never acts as a stop toggle");
 reset_case;busy=1;settle;hash_press;settle;busy=0;repeat(24)@(negedge clk);
 check(!active && dut.load_issued,"cancelled preload automatically retries after settled idle");
 busy=1;settle;ready=1;busy=0;settle;check(active,"retry after cancelled preload starts without another key");
 reset_case;busy=1;settle;focus_pulse=1;@(negedge clk);focus_pulse=0;settle;
 failed=1;busy=0;repeat(20)@(negedge clk);check(!focus_pending&&!active&&dut.state==0,"digit9 real failure acknowledged without retry loop");
 reset_case;audio_only=1;busy=1;settle;hash_press;settle;busy=0;settle;check(audio,"non-rain theme request also survives loader drain");
 reset_case;in_menu=1;settle;hash_press;settle;in_menu=0;ready=1;settle;check(!active,"hash inside stable menu does not arm playback");
 reset_case;display=1;engine=1;settle;hash_press;settle;display=0;ready=1;settle;check(!active,"engine drain still gates start");engine=0;settle;check(active,"engine drain completion releases pending request");
`endif
 if(errors)begin $display("SCENE_QUEUE_131 FAIL errors=%0d",errors);$finish(1);end
 else begin $display("SCENE_QUEUE_131 ALL PASS");$finish;end
end
initial begin #100000;$fatal(1,"TIMEOUT");end
endmodule
