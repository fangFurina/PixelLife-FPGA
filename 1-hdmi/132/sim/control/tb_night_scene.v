`timescale 1ns/1ps
module tb_night_scene;
    reg clk=0,rst=1;
    always #10 clk=~clk;
    reg anim_req=0,mode_req=0,menu_req=0;
    reg night_ready=0,night_selected=0,anim_busy=0,display_busy=0,in_menu=0,engine_busy=0;
    wire take_req,dyn_request,dyn_active,menu_resume;
    wire retry_req;      // 85-a1: 手动起载脉冲(未就绪按4且装载器闲)
    integer errors=0,resumes=0,retries=0;
    always @(posedge clk)if(retry_req)retries=retries+1;
    integer menu_dispatches=0;
    wire image_toggle;
    wire [2:0] image_command;
    reg image_prev=0;
    key_route #(.INTERACTIVE(1)) route(.clk(clk),.rst_n(!rst),.mode_audio(1'b0),
        .k2_press(1'b0),.k3_press(1'b0),.k4_press(1'b0),.param_sel(1'b0),
        .browse_mode(1'b0),.image_busy(engine_busy),.image_ack(image_toggle),.image_cancel(1'b0),
        .ir_action_valid(menu_resume || (menu_req && !dyn_active)),.ir_action(3'd2),.ir_tone_req(1'b0),
        .ir_param_up(1'b0),.ir_param_dn(1'b0),.ir_param_obj(1'b0),.ir_trk_next(1'b0),.ir_trk_prev(1'b0),   // 92-a3
        .image_toggle(image_toggle),.image_command(image_command));
    always @(negedge clk)if(!rst)begin
        if(image_toggle!=image_prev)begin
            menu_dispatches=menu_dispatches+1;
            check(image_command==3'd2,"deferred menu enters actual key_route");
        end
        image_prev=image_toggle;
    end
    task check;input c;input [255:0] label;
        begin if(c!==1'b1)begin $display("FAIL %s t=%0t",label,$time);errors=errors+1;end end
    endtask
    task settle;begin repeat(5)@(negedge clk);end endtask
    task drain;begin engine_busy=0;repeat(16)@(negedge clk);check(!dyn_active,"drain releases");end endtask
    task p4;begin @(negedge clk);anim_req=1;@(negedge clk);anim_req=0;end endtask
    reg aud_only=0;
    integer r0; integer menu_before;
    wire dyn_audio;
    task pm;begin @(negedge clk);mode_req=1;@(negedge clk);mode_req=0;end endtask
    task pn;begin @(negedge clk);menu_req=1;@(negedge clk);menu_req=0;end endtask
    always @(posedge clk)if(menu_resume)resumes=resumes+1;
    night_scene_ctrl dut(.start_req(1'b0),.leave_req(1'b0),.load_failed(1'b0),.clk(clk),.rst(rst),.anim_req(anim_req),.mode_req(mode_req),.menu_req(menu_req),
        .night_ready(night_ready),.night_selected(night_selected),.anim_busy(anim_busy),
        .display_busy(display_busy),.in_menu(in_menu),.engine_busy(engine_busy),.load_permit(1'b1),
        .audio_only(aud_only),.dyn_audio(dyn_audio),
        .take_req(take_req),.dyn_request(dyn_request),.dyn_active(dyn_active),.menu_resume(menu_resume),
        .retry_req(retry_req));
    initial begin
        repeat(4)@(negedge clk);rst=0;settle;
        // 85-a1 合同: 未选夜景按 4 = 完全无动作(无脉冲/无起载/无动态)
        p4;check(!take_req && !dyn_active && retries==0,"other theme digit4 inert");
        // 已选夜景、装载器闲、缓存未就绪: 按 4 = 手动起载脉冲 + 锁存(S_LOAD)
        night_selected=1;settle;p4;settle;
        check(!take_req && !dyn_active && retries==1,"cold press pulses loader, no take");
        // 装载中再按 4: 既不取消也不重复发脉冲(锁存幂等)
        anim_busy=1;settle;p4;settle;
        check(retries==1 && !dyn_active,"press during load latches without cancel or repulse");
        // 装载成功: 锁存自动接续开播(单次按键链条)
        night_ready=1;anim_busy=0;settle;
        check(dyn_request && dyn_active,"autostart after load, single press chain");
        engine_busy=1;settle;p4;
        check(dyn_active && !dyn_request,"4 requests exit");
        repeat(20)@(negedge clk);check(dyn_active,"hold lock until renderer drains");
        drain;
        // 锁存后用 # 取消: 回静态, 不开播
        night_ready=0;settle;p4;settle;
        check(retries==2 && !dyn_active,"cold retry pulses once");
        anim_busy=1;settle;pm;settle;anim_busy=0;settle;
        check(!dyn_request && !dyn_active,"# cancels latched load");
        // 失败回合: 回静态; 再按 4 = 再发手动重试脉冲
        p4;settle;check(retries==3,"failed-then-press pulses again");
        anim_busy=1;settle;anim_busy=0;settle;
        check(!dyn_request && !dyn_active,"busy fall retains pending without false start");
        pn;settle;
        // 手动重试成功路径
        p4;settle;check(retries==4,"manual retry pulses");
        anim_busy=1;settle;night_ready=1;anim_busy=0;settle;
        check(dyn_request && dyn_active,"manual retry autostarts");
        engine_busy=1;settle;p4;drain;
        // 入口闸: display_busy / 菜单内按 4 均无动作(不发脉冲)
        night_ready=1;display_busy=1;settle;p4;settle;
        check(!dyn_active && retries==4,"display busy queues, no pulse");
        pn;settle;
        display_busy=0;in_menu=1;settle;p4;settle;
        check(!dyn_active && retries==4,"menu digit4 inert");
        in_menu=0;settle;
        // 真实系统 night_ready=cache_valid&&selected, 反选时必须随落(TB 驱动口径)
        night_selected=0;night_ready=0;settle;p4;settle;
        check(!dyn_active && retries==4,"deselected digit4 inert");
        night_selected=1;night_ready=1;settle;p4;settle;
        check(dyn_request && dyn_active,"reselected press starts when ready");
        engine_busy=1;settle;p4;drain;
        // 菜单延迟派发链(保留 82-a1 合同)
        p4;engine_busy=1;settle;pm;check(!dyn_request,"# requests exit");drain;
        menu_before=menu_dispatches;p4;engine_busy=1;settle;pn;
        repeat(12)@(negedge clk);check(resumes==0,"menu deferred while renderer busy");
        drain;check(resumes==1 && menu_dispatches==menu_before+1,"one star dispatches menu after drain");
        // 缓存丢失排水 + 就绪后二连按(第二按=退出)
        p4;engine_busy=1;settle;night_ready=0;settle;
        check(!dyn_request && dyn_active,"cache loss drains");drain;
        night_ready=1;settle;p4;p4;drain;
        check(!dyn_request,"second press exits run");
        // ==== 95-a1 方案B: 音频-only 场景(非雨巷主题) ====
        night_ready=0;anim_busy=0;engine_busy=0;settle;
        r0=retries;
        aud_only=1;settle;p4;settle;
        check(dyn_audio && !dyn_active && !dyn_request && retries==r0,"audio-only entry: no engine, no cache wait");
        p4;settle;
        check(!dyn_audio && !dyn_active,"second hash exits audio scene");
        aud_only=1;settle;p4;settle;check(dyn_audio,"re-enter audio scene");
        menu_before=menu_dispatches;pn;settle;
        check(!dyn_audio && resumes>=1,"menu exits audio scene with resume");
        check(menu_dispatches==menu_before+1,"audio menu dispatch exactly once");
        p4;settle;check(dyn_audio,"entry again after menu");
        night_selected=0;settle;
        check(!dyn_audio,"leaving theme cancels audio scene");
        night_selected=1;settle;p4;settle;check(dyn_audio,"back in");
        in_menu=1;settle;check(!dyn_audio,"menu rising cancels");in_menu=0;settle;
        // 音频场景不查缓存(night_ready=0 已证); 装载器忙不阻断进入与维持
        anim_busy=1;settle;p4;settle;check(!dyn_audio,"loader busy queues entry");
        anim_busy=0;settle;check(dyn_audio,"queued entry after loader idle");
        p4;settle;check(!dyn_audio,"hash exits under loader busy");
        p4;settle;check(dyn_audio,"audio entry before image change");
        display_busy=1;settle;check(!dyn_audio,"image transaction stops old scene");
        display_busy=0;settle;p4;settle;check(dyn_audio,"audio entry after image change");
        aud_only=0;settle;check(!dyn_audio,"switch to rain cancels audio-only scene");
        anim_busy=0;aud_only=0;settle;
        $display("NIGHT_SCENE errors=%0d menu_resumes=%0d menu_dispatches=%0d retries=%0d",errors,resumes,menu_dispatches,retries);
        if(errors)$fatal(1,"scene control failed");else $finish;
    end
    initial begin #1000000;$fatal(1,"TIMEOUT");end
endmodule
