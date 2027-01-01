`timescale 1ns/1ps
// tb_aud_scene_probe.v -- 95-a1 minimal probe: audio-only scene entry/exit
module tb_aud_scene_probe;
    reg clk=0,rst=1;
    always #10 clk=~clk;
    reg anim_req=0,mode_req=0,menu_req=0;
    reg night_ready=0,night_selected=1,anim_busy=0,display_busy=0,in_menu=0,engine_busy=0;
    reg aud_only=0;
    wire take_req,dyn_request,dyn_active,menu_resume,retry_req,dyn_audio;
    integer errors=0;
    task check;input c;input [255:0] label;
        begin if(c!==1'b1)begin $display("FAIL %0s t=%0t",label,$time);errors=errors+1;end end
    endtask
    task p4;begin @(negedge clk);anim_req=1;@(negedge clk);anim_req=0;end endtask
    night_scene_ctrl dut(.start_req(1'b0),.leave_req(1'b0),.load_failed(1'b0),.clk(clk),.rst(rst),.anim_req(anim_req),.mode_req(mode_req),.menu_req(menu_req),
        .night_ready(night_ready),.night_selected(night_selected),.anim_busy(anim_busy),
        .display_busy(display_busy),.in_menu(in_menu),.engine_busy(engine_busy),
        .audio_only(aud_only),.dyn_audio(dyn_audio),.load_permit(1'b1),
        .take_req(take_req),.dyn_request(dyn_request),.dyn_active(dyn_active),.menu_resume(menu_resume),
        .retry_req(retry_req));
    initial begin
        repeat(4)@(negedge clk);rst=0;repeat(4)@(negedge clk);
        aud_only=1;repeat(6)@(negedge clk);
        $display("pre-entry: ao_s2=%b state=%0d",dut.ao_s2,dut.state);
        p4;repeat(4)@(negedge clk);
        $display("post-p4 : dyn_audio=%b dyn_active=%b state=%0d",dyn_audio,dyn_active,dut.state);
        check(dyn_audio && !dyn_active && !dyn_request,"audio-only entry");
        p4;repeat(4)@(negedge clk);
        check(!dyn_audio,"second press exits");
        aud_only=1;repeat(6)@(negedge clk);p4;repeat(4)@(negedge clk);
        check(dyn_audio,"re-enter");
        anim_busy=1;repeat(4)@(negedge clk);
        check(dyn_audio,"stays under loader busy");
        anim_busy=0;repeat(4)@(negedge clk);
        night_selected=0;repeat(4)@(negedge clk);
        check(!dyn_audio,"deselect cancels");
        night_selected=1;repeat(4)@(negedge clk);p4;repeat(4)@(negedge clk);
        check(dyn_audio,"re-enter after deselect");
        menu_req=1;@(negedge clk);menu_req=0;repeat(4)@(negedge clk);
        check(!dyn_audio,"menu exits");
        if(errors==0)$display("TB_AUD_SCENE_PROBE ALL PASS");else $fatal(1,"errors=%0d",errors);
        $finish;
    end
endmodule
