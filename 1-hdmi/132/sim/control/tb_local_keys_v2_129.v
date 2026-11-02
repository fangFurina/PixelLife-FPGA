`timescale 1ns/1ps
module tb_local_keys;
reg clk=0;always #10 clk=~clk;
reg sdclk=0;initial begin #3;forever #10 sdclk=~sdclk;end
reg rst_sys_n=0,key3_n=1,key4_n=1;
reg interval_allow_c2=1,brw_q2=0,interval_block=0,dyn_active=0,dyn_audio=0;
reg help_blocked=0,rest_block=0,ir_focus_capture=0,reminder_c2=0,mode_audio=0;
reg ir_action_valid=0,ir_car_req=0,interval_open_req=0,focus_ok_sys=0,interval_commit=0,scene_menu_resume=0;
reg ir_osd_req=0,ir_anim_req=0,ir_timer_req=0,ir_test_timer_req=0,ir_mute_req=0;
reg [2:0] ir_action=0;
reg carousel_manual;
wire local_next,local_mode,routed_ir_valid;wire [2:0] routed_ir_action;
wire local_keys_allow=interval_allow_c2 && !brw_q2 && !interval_block &&
 !dyn_active && !dyn_audio && !help_blocked && !rest_block &&
 !ir_focus_capture && !reminder_c2 && !mode_audio &&
 !ir_action_valid && !ir_car_req && !interval_open_req &&
 !ir_osd_req && !ir_anim_req && !ir_timer_req && !ir_test_timer_req && !ir_mute_req;
local_board_keys #(.DB_MS(1)) keys(.clk(clk),.rst_n(rst_sys_n),.key3_n(key3_n),.key4_n(key4_n),.allow(local_keys_allow),.next_event(local_next),.mode_event(local_mode));
always @(posedge clk or negedge rst_sys_n)
    if (!rst_sys_n)          carousel_manual <= 1'b1;
    else if (focus_ok_sys) carousel_manual <= 1'b1;
    else if (interval_commit) carousel_manual <= 1'b0;
    else if (local_next) carousel_manual <= 1'b1;
    else if (local_mode) carousel_manual <= ~carousel_manual;
    else if (ir_car_req && !carousel_manual) carousel_manual <= 1'b1; //3 stops auto; manual starts only after editor OK
    // 92-a3: 全屏 LEFT/RIGHT 切图 = 退出自动轮播(键位表 §二; 菜单页/动态不触发)
    else if (ir_action_valid && !dyn_active && !brw_q2 &&
             (ir_action == 3'd5 || ir_action == 3'd6)) carousel_manual <= 1'b1;
assign routed_ir_action=scene_menu_resume ? 3'd2:focus_ok_sys && brw_q2 ? 3'd1:local_next ? 3'd6:ir_action;
assign routed_ir_valid=scene_menu_resume || (focus_ok_sys && brw_q2) || (ir_action_valid && !dyn_active && !ir_focus_capture) || local_next;
wire it,ia,locked,ft,rt,view,am;wire [2:0] cmd;wire [1:0] bank;
reg da=0,fa=0;
key_route #(.INTERACTIVE(1),.AMBIENT(1)) route(
 .clk(clk),.rst_n(rst_sys_n),.mode_audio(1'b0),.k2_press(1'b0),.k3_press(1'b0),.k4_press(1'b0),
 .param_sel(1'b0),.browse_mode(view),.image_busy(locked),.image_ack(ia),.image_cancel(1'b0),
 .ir_action_valid(routed_ir_valid),.ir_action(routed_ir_action),.ir_tone_req(1'b0),
 .ir_param_up(1'b0),.ir_param_dn(1'b0),.ir_param_obj(1'b0),.ir_trk_next(1'b0),.ir_trk_prev(1'b0),
 .ambient_valid(1'b0),.ambient_sample(1'b0),.ambient_target(4'd5),.ir_auto_brightness(1'b0),
 .image_toggle(it),.image_command(cmd));
four_bank_player #(.PERIOD_BITS(17),.THUMBNAIL(1),.INTERACTIVE(1),.THREE_MENU(1),.STATIC_CONFIRM(1),.MS_DIV_LAST(16'd9)) player(
 .clk(sdclk),.rst(!rst_sys_n),.sw_mode(carousel_manual),.key_next(1'b0),.aud_busy(interval_block),
 .preload_done(1'b1),.period_ms(17'd3000),.bank_valid(4'b0111),.meta0(32'd0),.meta1(32'd1),.meta2(32'd2),.meta3(32'd3),
 .select_valid(1'b0),.select_bank(2'd0),.select_view(1'b0),.menu_bank0(2'd0),.menu_bank1(2'd1),.menu_bank2(2'd2),
 .image_toggle(it),.image_command(cmd),.mode_audio(1'b0),.image_ack(ia),.image_locked(locked),
 .theme_busy(1'b0),.focus_ack(fa),.focus_toggle(ft),.ack_toggle(da),.request_toggle(rt),.request_bank(bank),.request_view(view),.auto_mode(am));
always @(negedge sdclk)if(rst_sys_n)begin da=rt;fa=ft;end
integer errors=0,n=0,m=0,i,oldn,oldm;reg [1:0] before_bank;
always @(posedge clk)begin if(local_next)n=n+1;if(local_mode)m=m+1;end
task check;input ok;input [511:0] label;begin if(ok!==1'b1)begin errors=errors+1;$display("FAIL %s",label);end end endtask
task settle;begin repeat(100)@(negedge clk);end endtask
task press3;begin key3_n=0;repeat(120000)@(negedge clk);key3_n=1;repeat(120000)@(negedge clk);end endtask
task press4;begin key4_n=0;repeat(120000)@(negedge clk);key4_n=1;repeat(120000)@(negedge clk);end endtask
initial begin
 repeat(10)@(negedge clk);rst_sys_n=1;repeat(1100000)@(negedge clk);
 check(carousel_manual && !am,"startup manual");
 repeat(8)begin key3_n=0;repeat(200)@(negedge clk);key3_n=1;repeat(200)@(negedge clk);end
 repeat(120000)@(negedge clk);check(n==0,"bounce ignored");
 before_bank=bank;press3();settle();check(n==1 && bank==(before_bank==2 ? 0:before_bank+1),"KEY3 advances actual player once");
 key3_n=0;repeat(310000)@(negedge clk);check(n==2,"held key one event");key3_n=1;repeat(120000)@(negedge clk);
 for(i=0;i<17;i=i+1)begin
 oldn=n;case(i)0:interval_allow_c2=0;1:brw_q2=1;2:interval_block=1;3:dyn_active=1;4:dyn_audio=1;5:help_blocked=1;6:rest_block=1;7:ir_focus_capture=1;8:reminder_c2=1;9:mode_audio=1;10:ir_car_req=1;11:interval_open_req=1;12:ir_osd_req=1;13:ir_anim_req=1;14:ir_timer_req=1;15:ir_test_timer_req=1;16:ir_mute_req=1;endcase
 key3_n=0;repeat(120000)@(negedge clk);
 interval_allow_c2=1;brw_q2=0;interval_block=0;dyn_active=0;dyn_audio=0;help_blocked=0;rest_block=0;ir_focus_capture=0;reminder_c2=0;mode_audio=0;ir_car_req=0;interval_open_req=0;
 ir_osd_req=0;ir_anim_req=0;ir_timer_req=0;ir_test_timer_req=0;ir_mute_req=0;
 repeat(1000)@(negedge clk);check(n==oldn,"blocked press no replay");key3_n=1;repeat(120000)@(negedge clk);
 end
 press4();repeat(1050000)@(negedge clk);check(!carousel_manual && am,"KEY4 directly starts auto");
 before_bank=bank;repeat(31000)@(negedge clk);check(bank!=before_bank,"auto cycle reaches actual player");
 press4();repeat(1050000)@(negedge clk);check(carousel_manual && !am,"KEY4 directly stops auto");
 oldn=n;oldm=m;key3_n=0;key4_n=0;repeat(120000)@(negedge clk);key3_n=1;key4_n=1;repeat(120000)@(negedge clk);check(n==oldn+1 && m==oldm,"simultaneous next wins");
 interval_commit=1;settle();interval_commit=0;check(!carousel_manual,"IR editor commit starts auto");
 ir_car_req=1;settle();ir_car_req=0;check(carousel_manual,"IR3 stops auto");
 ir_car_req=1;settle();ir_car_req=0;check(carousel_manual,"IR3 manual still needs editor");
 before_bank=bank;ir_action=6;ir_action_valid=1;@(negedge clk);ir_action_valid=0;settle();check(bank==(before_bank==2 ? 0:before_bank+1),"IR next still works");
 $display("LOCAL_KEYS_RESULT errors=%0d next_events=%0d mode_events=%0d",errors,n,m);if(errors)$fatal(1,"local keys failed");$finish;
end
initial begin #500000000;$fatal(1,"watchdog");end
endmodule
