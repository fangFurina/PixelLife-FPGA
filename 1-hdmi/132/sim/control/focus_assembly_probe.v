`timescale 1ns/1ps
module focus_assembly_probe(input wire clk,video_clk,rst_sys_n,rst_pix_n,
input wire tr,ar,ir_action_valid,input wire [2:0] ir_action,
input wire brw_q2,active_thumbnail,dyn_active,dyn_audio,display_busy,vs_w,osd_show_s2,obs_wav_active_v,theme_play,
output wire [2:0] mode,output wire valid,output wire [2:0] action,output wire scene_start);
wire focus_reminder=0,scene_menu_resume=0;
wire [2:0] routed_ir_action;wire routed_ir_valid,focus_scene_sys,focus_frame;
wire ir_anim_req;
wire ir_timer_req;
wire [2:0] focus_mode;
wire [1:0] focus_choice;
wire [3:0] focus_mt,focus_mu,focus_st,focus_su,focus_fade;
wire [1:0] focus_bright;
wire focus_start_tg,focus_sel_tg,focus_ok_tg,focus_finish;
wire focus_select=focus_mode==3'd1;
reg fs_c1,fs_c2,fs_h,fo_c1,fo_c2,fo_h,fsel_c1,fsel_c2;
reg fc_tg;reg [2:0] fc_payload;reg fa_c1,fa_c2;
reg fc_v1,fc_v2,fc_seen,fc_ack;reg [2:0] focus_command;
reg focus_cmd_valid;
reg focus_finish_tg,focus_frame_tg;
wire focus_start_sys=fs_c2!=fs_h;
wire focus_ok_sys=fo_c2!=fo_h;
wire ir_focus_capture=fsel_c2;
reg focus_scene_v1,focus_scene_v2,focus_busy_v1,focus_busy_v2;
reg focus_run_v1,focus_run_v2,focus_wait_sys;
reg focus_disp_c1,focus_disp_c2;
wire focus_scene_start=focus_wait_sys && !brw_q2 && !focus_disp_c2 && !focus_scene_sys;
always @(posedge clk or negedge rst_sys_n)begin
 if(!rst_sys_n)begin fs_c1<=0;fs_c2<=0;fs_h<=0;fo_c1<=0;fo_c2<=0;fo_h<=0;fsel_c1<=0;fsel_c2<=0;
  fc_tg<=0;fc_payload<=0;fa_c1<=0;fa_c2<=0;focus_wait_sys<=0;end
 else begin fs_c1<=focus_start_tg;fs_c2<=fs_c1;fs_h<=fs_c2;
  fo_c1<=focus_ok_tg;fo_c2<=fo_c1;fo_h<=fo_c2;fsel_c1<=focus_select;fsel_c2<=fsel_c1;
  fa_c1<=fc_ack;fa_c2<=fa_c1;
  if(focus_start_sys)focus_wait_sys<=1;
  if(focus_scene_sys || focus_scene_start || ir_anim_req || (ir_action_valid && ir_action==2 && !ir_focus_capture))focus_wait_sys<=0;
  if(fc_tg==fa_c2)begin
   if(ir_timer_req)begin fc_payload<=1;fc_tg<=~fc_tg;end
   else if(ir_anim_req)begin fc_payload<=6;fc_tg<=~fc_tg;end
   else if(ir_action_valid)begin
    if(ir_focus_capture)case(ir_action)
     5:begin fc_payload<=2;fc_tg<=~fc_tg;end
     6:begin fc_payload<=3;fc_tg<=~fc_tg;end
     1:begin fc_payload<=4;fc_tg<=~fc_tg;end
     2:begin fc_payload<=5;fc_tg<=~fc_tg;end
     default:;
    endcase
    else if(ir_action==2)begin fc_payload<=6;fc_tg<=~fc_tg;end
    else if(ir_action==1)begin fc_payload<=4;fc_tg<=~fc_tg;end
   end
  end
 end
end
always @(posedge clk or negedge rst_sys_n)
 if(!rst_sys_n)begin focus_disp_c1<=0;focus_disp_c2<=0;end
 else begin focus_disp_c1<=display_busy;focus_disp_c2<=focus_disp_c1;end
reg focus_rem_v1,focus_rem_v2;
reg focus_vs_d;
always @(posedge video_clk or negedge rst_pix_n)begin
 if(!rst_pix_n)begin fc_v1<=0;fc_v2<=0;fc_seen<=0;fc_ack<=0;focus_command<=0;focus_cmd_valid<=0;
  focus_scene_v1<=0;focus_scene_v2<=0;focus_busy_v1<=0;focus_busy_v2<=0;focus_run_v1<=0;focus_run_v2<=0;
  focus_rem_v1<=0;focus_rem_v2<=0;focus_vs_d<=0;focus_finish_tg<=0;focus_frame_tg<=0;end
 else begin fc_v1<=fc_tg;fc_v2<=fc_v1;focus_cmd_valid<=0;focus_vs_d<=vs_w;
  focus_scene_v1<=focus_scene_sys;focus_scene_v2<=focus_scene_v1;
  focus_busy_v1<=display_busy;focus_busy_v2<=focus_busy_v1;
  focus_rem_v1<=focus_reminder;focus_rem_v2<=focus_rem_v1;focus_run_v1<=theme_play;focus_run_v2<=focus_run_v1;
  if(fc_v2!=fc_seen)begin focus_command<=fc_payload;focus_cmd_valid<=1;fc_seen<=fc_v2;fc_ack<=fc_v2;end
  if(focus_finish)focus_finish_tg<=~focus_finish_tg;
  if(focus_frame)focus_frame_tg<=~focus_frame_tg;
 end
end
pomodoro_ctrl #(.SECOND_TICKS(20)) u_focus_timer(.clk(video_clk),.rst_n(rst_pix_n),.frame_tick(focus_frame),
 .cmd_valid(focus_cmd_valid),.cmd(focus_command),.scene_on(focus_scene_v2),
 .play_ready(obs_wav_active_v),.start_permit(!active_thumbnail && !focus_busy_v2),.show_info(osd_show_s2),
 .ui_mode(focus_mode),.focus(focus_choice),.min_t(focus_mt),.min_u(focus_mu),.sec_t(focus_st),.sec_u(focus_su),
 .fade(focus_fade),.border_bright(focus_bright),.start_tg(focus_start_tg),.sel_tg(focus_sel_tg),.ok_tg(focus_ok_tg),.finished(focus_finish));

assign routed_ir_action=scene_menu_resume ? 3'd2:focus_ok_sys && brw_q2 ? 3'd1:ir_action;
assign routed_ir_valid=scene_menu_resume || (focus_ok_sys && brw_q2) || (ir_action_valid && !dyn_active && !ir_focus_capture);
assign focus_scene_sys=dyn_active || dyn_audio;
assign focus_frame=focus_vs_d && !vs_w;
assign ir_timer_req=tr;assign ir_anim_req=ar;
assign mode=focus_mode;assign valid=routed_ir_valid;assign action=routed_ir_action;assign scene_start=focus_scene_start;
endmodule
