`timescale 1ns/1ps
// 78: standard NEC, active-low, wire-order LSB first. Measure all 32 bits
// AND the stop mark. us_tick is an enable in clk, never a generated clock.
module ir_nec_dec #(parameter integer CLK_PER_US=50)(
    input wire clk,input wire rst_n,input wire ir_in,
    output wire ir_lvl,output wire key_ev,output reg [7:0] key_cmd,
    output wire repeat_ev,output reg [7:0] drop_cnt,
    output reg frame_valid,output reg repeat_valid,output reg [7:0] key_addr,
    output reg [7:0] frame_count,output reg [7:0] repeat_count,output wire us_tick
);
    function integer bits_for;
        input integer n;
        begin bits_for=1;while((2**bits_for)<n)bits_for=bits_for+1;end
    endfunction
    localparam integer DIV_W=bits_for(CLK_PER_US);
    localparam [DIV_W-1:0] DIV_LAST=CLK_PER_US-1;
    reg [DIV_W-1:0] div_us;
    assign us_tick=(div_us==DIV_LAST);
    always @(posedge clk or negedge rst_n)
        if(!rst_n)div_us<=0;
        else if(us_tick)div_us<=0;
        else div_us<=div_us+1'b1;
    reg ir_s1,ir_s2,ir_d;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin ir_s1<=1;ir_s2<=1;ir_d<=1;end
        else begin ir_s1<=ir_in;ir_s2<=ir_s1;ir_d<=ir_s2;end
    assign ir_lvl=ir_s2;
    wire fall_e=ir_d && !ir_s2,rise_e=!ir_d && ir_s2;
    localparam [2:0] IDLE=0,LEAD_LOW=1,LEAD_HIGH=2,
                     BIT_LOW=3,BIT_HIGH=4,STOP_LOW=5,REPEAT_LOW=6;
    reg [2:0] state;
    reg [13:0] elapsed;
    reg [4:0] index;
    reg [31:0] shift;
    reg drop;
    reg [3:0] key_width,repeat_width;
    // One-us allowance accounts for enable quantization at arbitrary phase.
    wire mark_ok=(elapsed>=14'd419 && elapsed<=14'd701);
    wire zero_ok=mark_ok;
    wire one_ok=(elapsed>=14'd1267 && elapsed<=14'd2113);
    wire inverse_ok=(shift[7:0]==~shift[15:8]) && (shift[23:16]==~shift[31:24]);
    assign key_ev=key_width!=0; // 8 cycles for legacy observer, never UI input
    assign repeat_ev=repeat_width!=0;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=IDLE;elapsed<=0;index<=0;shift<=0;drop<=0;
            key_cmd<=0;key_addr<=0;frame_valid<=0;repeat_valid<=0;
            drop_cnt<=0;frame_count<=0;repeat_count<=0;key_width<=0;repeat_width<=0;
        end else begin
            drop<=0;frame_valid<=0;repeat_valid<=0;
            if(key_width!=0)key_width<=key_width-1'b1;
            if(repeat_width!=0)repeat_width<=repeat_width-1'b1;
            if(drop && drop_cnt!=8'hff)drop_cnt<=drop_cnt+1'b1;
            if(us_tick && elapsed!=14'h3fff)elapsed<=elapsed+1'b1;
            if(fall_e || rise_e)elapsed<=0;
            case(state)
                IDLE:if(fall_e)state<=LEAD_LOW;
                LEAD_LOW:begin
                    if(rise_e)begin
                        if(elapsed>=14'd6749 && elapsed<=14'd11251)state<=LEAD_HIGH;
                        else begin state<=IDLE;if(elapsed>=14'd199)drop<=1;end
                    end else if(elapsed>14'd11251)begin state<=IDLE;drop<=1;end
                end
                LEAD_HIGH:begin
                    if(fall_e)begin
                        if(elapsed>=14'd3374 && elapsed<=14'd5626)begin
                            state<=BIT_LOW;index<=0;shift<=0;
                        end else if(elapsed>=14'd1686 && elapsed<=14'd2814)state<=REPEAT_LOW;
                        else begin state<=LEAD_LOW;drop<=1;end
                    end else if(elapsed>14'd5626)begin state<=IDLE;drop<=1;end
                end
                BIT_LOW:begin
                    if(rise_e)begin
                        if(mark_ok)state<=BIT_HIGH;
                        else begin state<=IDLE;drop<=1;end
                    end else if(elapsed>14'd701)begin state<=IDLE;drop<=1;end
                end
                BIT_HIGH:begin
                    if(fall_e)begin
                        if(zero_ok || one_ok)begin
                            shift<={one_ok,shift[31:1]};
                            if(index==31)state<=STOP_LOW;
                            else begin index<=index+1'b1;state<=BIT_LOW;end
                        end else begin state<=LEAD_LOW;drop<=1;end
                    end else if(elapsed>14'd2113)begin state<=IDLE;drop<=1;end
                end
                STOP_LOW:begin
                    if(rise_e)begin
                        state<=IDLE;
                        if(mark_ok && inverse_ok)begin
                            key_addr<=shift[7:0];key_cmd<=shift[23:16];frame_valid<=1;key_width<=8;
                            if(frame_count!=8'hff)frame_count<=frame_count+1'b1;
                        end else drop<=1;
                    end else if(elapsed>14'd701)begin state<=IDLE;drop<=1;end
                end
                REPEAT_LOW:begin
                    if(rise_e)begin
                        state<=IDLE;
                        if(mark_ok)begin
                            repeat_valid<=1;repeat_width<=8;
                            if(repeat_count!=8'hff)repeat_count<=repeat_count+1'b1;
                        end else drop<=1;
                    end else if(elapsed>14'd701)begin state<=IDLE;drop<=1;end
                end
                default:state<=IDLE;
            endcase
        end
    end
endmodule

// User board feedback corrected LEFT/RIGHT assignment, 2026-09-27.
// Address 00: *=16, UP=18, RIGHT=5A, DOWN=52, LEFT=08, OK=1C.
// 79-a1-02: digit 1 = 45 -> dedicated test-tone request (tone_req, one cycle
// per fresh press, ANY mode - remote keys are not multiplexed). Not a UI action.
// 79-a1-03: digit 0 = 19 -> global reset request (rst_req, any mode, same
// stretch/dedup session rules). Replaces silkscreen KEY1; KEY1 port released.
// 79-a1-04: digit 2 = 46 -> OSD toggle request (osd_req, any mode): user master
// switch for the top-left info bar and the scrolling subtitle.
// 79-a1-05: '#' = 0D -> mode toggle request (mode_req, any mode, one pulse per
// fresh press; repeats dedup'd like the digits). top.v flips mode_audio on it --
// the flip itself then lands in the mode_d!=mode_audio clear below (K=5),
// which retires the held session so a later '#' re-press starts a new one.
// 79-a1-07: digit 3 = 47 -> carousel auto/manual toggle request (car_req, any
// mode). top.v flips carousel_manual (0=auto/1=manual, reset=manual per
// 79-a1-08); the flip does NOT touch mode_audio, so held repeats dedup (K=4)
// like digits 1/2.
// 92-a4 (user directive 2026-10-04): '#' carries the dynamic start/stop
// (anim_req, the proven digit-4 pipeline: latch during preload, stop from
// S_RUN); digit 4 retired to empty. Standalone audio mode deleted from the
// product (top ties mode_audio=0); audio-mode LEFT/RIGHT track pulses removed.
// 92-a3 batch-1 (IR key table 2026-10-04): UP/DOWN gain dedicated display-param
// adjust pulses fired in ANY mode on a fresh press and re-fired on every NEC
// repeat frame rise (the ONLY keys that re-fire -- long-press continuous
// adjust); their legacy image-mode nav action (2x2 menu spatial, inert in the
// three-menu row) is kept in parallel. Digit 5 (40) toggles the adjust object
// (brightness/contrast). In AUDIO mode LEFT/RIGHT fire one-shot track
// prev/next requests; in image mode they keep the existing nav action path
// (fullscreen picture switch / menu focus).
module ir_keymap #(
    parameter INTERVAL=0,
    parameter HELP=0,
    parameter VOLUME=0,
    parameter ANIMATION=0,
    parameter AMBIENT=0,
    parameter FOCUS_TIMER=0,
    parameter CORNER_TOGGLE=0,
    parameter COLOR_PANEL=0,
    parameter [7:0] CMD_DIG8=8'h15,
    parameter [7:0] CMD_DIG4=8'h44,
    parameter [7:0] ADDRESS=8'h00,
    parameter [7:0] CMD_MENU=8'h16,CMD_OK=8'h1C,
    parameter [7:0] CMD_UP=8'h18,CMD_DOWN=8'h52,
    parameter [7:0] CMD_LEFT=8'h08,CMD_RIGHT=8'h5A,
    parameter [7:0] CMD_DIG1=8'h45,
    parameter [7:0] CMD_DIG0=8'h19,
    parameter [7:0] CMD_DIG2=8'h46,
    parameter [7:0] CMD_DIG3=8'h47,
    parameter [7:0] CMD_HASH=8'h0D,
    parameter [7:0] CMD_DIG6=8'h43,
    parameter [7:0] CMD_DIG5=8'h40,
    parameter [7:0] RELEASE_MS=8'd220
)(
    input wire clk,input wire rst_n,input wire us_tick,input wire mode_audio,
    input wire help_active,
    input wire interval_active,interval_allow,
    output wire interval_wait,output reg interval_req,interval_cmd_valid,output reg [2:0] interval_cmd,
    input wire frame_valid,input wire repeat_valid,
    input wire [7:0] key_addr,input wire [7:0] key_cmd,
    output reg action_valid,output reg [2:0] action,output reg [2:0] map_status,
    output reg volume_req,
    output reg tone_req,
    output reg rst_req,
    output reg osd_req,
    output reg corner_req,
    input wire color_active,
    output reg color_open_req,color_event_valid,
    output reg [2:0] color_event,
    output reg car_req,
    output reg anim_req,
    output reg param_up_req,   // 92-a3: UP fresh press + repeat re-fire, any mode
    output reg param_dn_req,   // 92-a3: DOWN fresh press + repeat re-fire, any mode
    output reg poetry_req,
    output reg timer_req,
    output reg test_timer_req,
    output reg auto_brightness_req,
    output reg param_obj_req   // 92-a3: digit-5 adjust-object toggle, any mode
);
    reg held;reg [7:0] last_cmd,silence_ms;
    reg [9:0] us_in_ms;
    // 126-a1-02: digit3 uses fresh press only. Existing held/repeat suppression
    // prevents a held digit3 from reopening the editor or toggling carousel.
    assign interval_wait=1'b0;

    reg mode_d,rep_d;
    reg [2:0] mapped;
    wire rep_rise = repeat_valid && !rep_d;   // 1-clk edge for UP/DOWN re-fire
    always @* begin
        case(key_cmd)
            CMD_MENU:mapped=3'd2;CMD_OK:mapped=3'd1;
            CMD_UP:mapped=3'd3;CMD_DOWN:mapped=3'd4;
            CMD_LEFT:mapped=3'd5;CMD_RIGHT:mapped=3'd6;
            default:mapped=3'd7;
        endcase
    end
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            us_in_ms<=0;silence_ms<=0;last_cmd<=0;held<=0;mode_d<=0;rep_d<=0;
            interval_req<=0;interval_cmd_valid<=0;interval_cmd<=0;
            color_open_req<=0;color_event_valid<=0;color_event<=0;
            volume_req<=0;action_valid<=0;action<=7;map_status<=0;tone_req<=0;rst_req<=0;osd_req<=0;corner_req<=0;car_req<=0;anim_req<=0;
            param_up_req<=0;param_dn_req<=0;param_obj_req<=0;poetry_req<=0;timer_req<=0;test_timer_req<=0;auto_brightness_req<=0;
        end else begin
            interval_req<=0;interval_cmd_valid<=0;
            color_open_req<=0;color_event_valid<=0;
            volume_req<=0;action_valid<=0;tone_req<=0;rst_req<=0;osd_req<=0;corner_req<=0;car_req<=0;anim_req<=0;mode_d<=mode_audio;
            param_up_req<=0;param_dn_req<=0;param_obj_req<=0;poetry_req<=0;timer_req<=0;test_timer_req<=0;auto_brightness_req<=0;rep_d<=repeat_valid;
            if(us_tick)begin
                if(us_in_ms==999)begin
                    us_in_ms<=0;
                    if(silence_ms<RELEASE_MS)silence_ms<=silence_ms+1'b1;
                    if(silence_ms>=RELEASE_MS-1'b1)held<=0;
                end else us_in_ms<=us_in_ms+1'b1;
            end
            if(mode_d!=mode_audio)begin
                if(!(ANIMATION && held && last_cmd==CMD_HASH))held<=0;
                silence_ms<=0;us_in_ms<=0;map_status<=5;
            end else if(frame_valid)begin
                if(key_addr!=ADDRESS)begin held<=0;map_status<=3;end
                else begin
                    held<=1;last_cmd<=key_cmd;silence_ms<=0;us_in_ms<=0;
                    if(held && last_cmd==key_cmd)map_status<=4;
                    else if(key_cmd==CMD_DIG0)begin
                        rst_req<=1;map_status<=1;
                    end
                    else if(COLOR_PANEL && color_active)begin
                        if(mapped!=7)begin color_event<=mapped;color_event_valid<=1;map_status<=1;end
                        else map_status<=5;
                    end
                    else if(INTERVAL && interval_active)begin
                        if(mapped==1 || mapped==2 || mapped==3 || mapped==4)begin interval_cmd<=mapped;interval_cmd_valid<=1;map_status<=1;end
                        else map_status<=5;
                    end
                    else if(HELP && key_cmd==CMD_DIG2)begin osd_req<=1;map_status<=1;end
                    else if(HELP && help_active)begin
                        if(key_cmd==CMD_MENU)begin osd_req<=1;map_status<=1;end
                        else map_status<=5;
                    end
                    else if(key_cmd==CMD_DIG1)begin
                        tone_req<=1;map_status<=1;
                    end
                    else if(key_cmd==CMD_DIG2)begin
                        // Digit2 reserved for the future help page: no product action.
                        map_status<=2;
                    end
                    else if(key_cmd==CMD_DIG3)begin
                        if(INTERVAL && interval_allow)interval_req<=1;else car_req<=1;map_status<=1;
                    end
                    else if(ANIMATION && key_cmd==CMD_HASH)begin
                        anim_req<=1;map_status<=1;     // 92-a4: # = 动态启停(原 4 管线; 装载中锁存不取消)
                    end
                    else if(CORNER_TOGGLE && key_cmd==CMD_DIG8)begin corner_req<=1;map_status<=1;end
                    else if(key_cmd==8'h09)begin
                        color_open_req<=COLOR_PANEL;map_status<=COLOR_PANEL ? 3'd1 : 3'd2;
                    end
                    else if(FOCUS_TIMER && key_cmd==CMD_DIG6)begin timer_req<=1;map_status<=1;end
                    // digit 6 now selects focus duration; hash still owns rain playback.
                    else if(AMBIENT && key_cmd==CMD_DIG4)begin
                        auto_brightness_req<=1;map_status<=1;
                    end
                    else if(VOLUME && key_cmd==8'h07)begin volume_req<=1;map_status<=1;end
                    else if(key_cmd==CMD_DIG5)begin
                        param_obj_req<=1;map_status<=1;   // 92-a3: 调节对象 亮度/对比度
                    end
                    else if(key_cmd==CMD_UP)begin
                        param_up_req<=1;map_status<=1;     // 92-a3: 参数+1(任意模式; 重复帧在 repeat 分支再触发)
                        if(!mode_audio)begin action<=3'd3;action_valid<=1;end   // 保留 2x2 菜单空间导航(三菜单产品天然无效)
                    end
                    else if(key_cmd==CMD_DOWN)begin
                        param_dn_req<=1;map_status<=1;     // 92-a3: 参数-1
                        if(!mode_audio)begin action<=3'd4;action_valid<=1;end   // 同上
                    end
                    else if(!mode_audio)begin
                        if(mapped==7)map_status<=2;
                        else begin action<=mapped;action_valid<=1;map_status<=1;end
                    end
                    else begin held<=0;map_status<=5;end
                end
            end else if(repeat_valid && held && silence_ms<RELEASE_MS)begin
                silence_ms<=0;us_in_ms<=0;map_status<=6;
                // 92-a3: 仅 ↑/↓ 在重复帧上再触发(长按连续调节); 其余键只刷新去抖窗。
                if(rep_rise && !(HELP && help_active))begin
                    if(COLOR_PANEL && color_active)begin
                        if(last_cmd==CMD_LEFT || last_cmd==CMD_RIGHT)begin
                            color_event<=last_cmd==CMD_LEFT ? 3'd5:3'd6;
                            color_event_valid<=1;
                        end
                    end else if(INTERVAL && interval_active)begin
                        if(last_cmd==CMD_UP || last_cmd==CMD_DOWN)begin interval_cmd<=last_cmd==CMD_UP ? 3'd3:3'd4;interval_cmd_valid<=1;end
                    end else begin
                        if(last_cmd==CMD_UP)param_up_req<=1;
                        else if(last_cmd==CMD_DOWN)param_dn_req<=1;
                    end
                end
            end
        end
    end
endmodule

// Atomic held payload CDC. Keys never directly enter the audio clock domain.
module remote_volume #(parameter ZERO_STEP=0)(input wire src_clk,src_rst_n,key_step,key_mute,
 input wire clk,rst_n,frame_tick,safe_update,allow,reminder,
 output reg [1:0] level,output reg muted,output reg changed,output wire show,
 output wire [1:0] gain_shift,output wire gain_mute,input wire startup_ready);
 reg [1:0] desired;reg desired_mute;
 reg [2:0] payload;reg request,ack,ack_s1,ack_s2,allow_s1,allow_s2;
 reg pending,req_v1,req_v2,seen;reg [7:0] display_frames;reg boot_pending;
 wire step=key_step && allow_s2;wire toggle_mute=key_mute && allow_s2;
 wire [1:0] next_level=step ? (ZERO_STEP && desired_mute ? 2'd2 : ZERO_STEP && desired==0 ? 2'd0 : desired==0 ? 2'd2:desired==2 ? 2'd1:desired==1 ? 2'd3:2'd0):desired;
 wire next_mute=step ? (ZERO_STEP && !desired_mute && desired==0):toggle_mute ? ~desired_mute:desired_mute;
 always @(posedge src_clk or negedge src_rst_n)
 if(!src_rst_n)begin desired<=1;desired_mute<=0;payload<=1;request<=0;ack_s1<=0;ack_s2<=0;allow_s1<=0;allow_s2<=0;pending<=0;end
 else begin
  ack_s1<=ack;ack_s2<=ack_s1;allow_s1<=allow;allow_s2<=allow_s1;
  if(step || toggle_mute)begin desired<=next_level;desired_mute<=next_mute;pending<=1;end
  if(request==ack_s2 && (pending || step || toggle_mute))begin
   payload<={next_mute,next_level};request<=~request;pending<=0;
  end
 end
 always @(posedge clk or negedge rst_n)
 if(!rst_n)begin level<=1;muted<=0;changed<=0;req_v1<=0;req_v2<=0;seen<=0;ack<=0;display_frames<=0;boot_pending<=1;end
 else begin
  req_v1<=request;req_v2<=req_v1;changed<=0;
  if(frame_tick && display_frames!=0)display_frames<=display_frames-1'b1;
  if(frame_tick && boot_pending && startup_ready && allow)begin display_frames<=180;boot_pending<=0;end
  if(safe_update && req_v2!=seen)begin
   level<=payload[1:0];muted<=payload[2];changed<=1;display_frames<=180;boot_pending<=0;seen<=req_v2;ack<=req_v2;
  end
 end
 assign show=display_frames!=0 && allow;
 // The end-of-focus reminder remains audible without changing saved user state.
 assign gain_shift=reminder ? (level==2 ? 2'd1:level):level;
 assign gain_mute=muted && !reminder;
endmodule

//126: modal state in sys domain; each clock crossing has a held payload/ACK.
module interval_control(input clk,rst_n,open_req,cmd_valid,pause_pending,input [2:0] cmd,input cancel,
 input local_start,
 output wire blocked,output reg committed,
 input sd_clk,sd_rst_n,output reg [16:0] sd_period_ms,output reg sd_block,
 input pix_clk,pix_rst_n,frame_tick,output reg active,output reg [7:0] digits,old_digits,
 output reg [4:0] flip_frame,bubble_frame,output reg direction);
 reg editing,closing,commit_close;reg [7:0] saved,draft;reg step_dir,event_toggle;
 reg [16:0] period_hold;reg period_tg,sd_ack,sa1,sa2,pt1,pt2,ptseen,sb1;
 reg [10:0] ui_hold;reg ui_tg,ui_ack,ua1,ua2,ut1,ut2,utseen;
 wire [10:0] ui_wanted={editing,step_dir,event_toggle,draft};
 wire [6:0] seconds_bin={3'd0,draft[7:4]}*7'd10+{3'd0,draft[3:0]};
 wire [16:0] sec_wide={10'd0,seconds_bin};
 assign blocked=editing || closing;
 always @(posedge clk or negedge rst_n)
 if(!rst_n)begin editing<=0;closing<=0;commit_close<=0;saved<=8'h03;draft<=8'h03;step_dir<=1;event_toggle<=0;
 period_hold<=17'd3000;period_tg<=0;sa1<=0;sa2<=0;ui_hold<=11'h003;ui_tg<=0;ua1<=0;ua2<=0;committed<=0;end
 else begin
  sa1<=sd_ack;sa2<=sa1;ua1<=ui_ack;ua2<=ua1;committed<=0;
  if(ui_tg==ua2 && ui_hold!=ui_wanted)begin ui_hold<=ui_wanted;ui_tg<=~ui_tg;end
  if(cancel && editing && !closing)begin editing<=0;closing<=1;commit_close<=0;draft<=saved;end
  else if(closing)begin
   if(editing)begin if(sa2==period_tg)editing<=0;end
   else if(ui_tg==ua2 && !ui_hold[10] && sa2==period_tg)begin closing<=0;saved<=draft;committed<=commit_close;end
  end else if(!editing)begin
   if(local_start)begin
    draft<=8'h01;period_hold<=17'd1000;period_tg<=~period_tg;
    closing<=1;commit_close<=1;
   end else if(open_req)begin editing<=1;draft<=saved;end
  end
  else if(cmd_valid)case(cmd)
   1:begin period_hold<=(sec_wide<<10)-(sec_wide<<4)-(sec_wide<<3);period_tg<=~period_tg;closing<=1;commit_close<=1;end
   2:begin editing<=0;closing<=1;commit_close<=0;draft<=saved;end
   3:if(draft!=8'h99)begin draft<=draft[3:0]==9 ? {draft[7:4]+4'd1,4'd0}:draft+8'd1;step_dir<=1;event_toggle<=~event_toggle;end
   4:if(draft!=8'h01)begin draft<=draft[3:0]==0 ? {draft[7:4]-4'd1,4'd9}:draft-8'd1;step_dir<=0;event_toggle<=~event_toggle;end
   default:;
  endcase
 end
 always @(posedge sd_clk or negedge sd_rst_n)
 if(!sd_rst_n)begin pt1<=0;pt2<=0;ptseen<=0;sd_ack<=0;sd_period_ms<=3000;sb1<=0;sd_block<=0;end
 else begin pt1<=period_tg;pt2<=pt1;sb1<=blocked || pause_pending;sd_block<=sb1;
  if(pt2!=ptseen)begin sd_period_ms<=period_hold;ptseen<=pt2;sd_ack<=pt2;end
 end
 reg event_seen;
 always @(posedge pix_clk or negedge pix_rst_n)
 if(!pix_rst_n)begin ut1<=0;ut2<=0;utseen<=0;ui_ack<=0;active<=0;digits<=8'h03;old_digits<=8'h03;
 flip_frame<=24;bubble_frame<=24;direction<=1;event_seen<=0;end
 else begin ut1<=ui_tg;ut2<=ut1;
  if(frame_tick)begin
   if(flip_frame<24)flip_frame<=flip_frame+1'b1;
   if(bubble_frame<24)bubble_frame<=bubble_frame+1'b1;
   if(ut2!=utseen)begin
    active<=ui_hold[10];direction<=ui_hold[9];digits<=ui_hold[7:0];
    old_digits<=digits;utseen<=ut2;ui_ack<=ut2;event_seen<=ui_hold[8];
    if(ui_hold[10] && active && ui_hold[8]!=event_seen)begin flip_frame<=0;bubble_frame<=0;end
    else begin flip_frame<=24;bubble_frame<=24;end
   end
  end
 end
endmodule



// System-clock editor. Channel values are steps of five percent (0..20).
module color_panel_control(
    input wire clk,rst_n,open_req,open_allowed,event_valid,
    input wire [2:0] event_code,
    output reg editing,nav_toggle,
    output reg [1:0] selection,
    output reg [1:0] applied_mode,draft_mode,
    output wire [14:0] applied_rgb,
    output reg [14:0] draft_rgb
);
    localparam [1:0] ORIGINAL=0, COOL=1, WARM=2, CUSTOM=3;
    localparam [14:0] ORIGINAL_RGB={5'd20,5'd20,5'd20};
    reg [14:0] custom_rgb;
    wire increase=event_code==3'd6;
    wire [1:0] next_mode=increase ? draft_mode+2'd1 : draft_mode-2'd1;

    function [14:0] preset;
        input [1:0] mode;
        input [14:0] personal;
        begin
            case(mode)
                COOL:preset={5'd12,5'd18,5'd20};
                WARM:preset={5'd20,5'd16,5'd8};
                CUSTOM:preset=personal;
                default:preset=ORIGINAL_RGB;
            endcase
        end
    endfunction
    assign applied_rgb=preset(applied_mode,custom_rgb);

    function [4:0] adjust;
        input [4:0] value;
        input up;
        begin
            if(up) adjust=value==20 ? value : value+5'd1;
            else adjust=value==0 ? value : value-5'd1;
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            editing<=0;
            selection<=0;
            nav_toggle<=0;
            applied_mode<=ORIGINAL;
            draft_mode<=ORIGINAL;
            draft_rgb<=ORIGINAL_RGB;
            custom_rgb<=ORIGINAL_RGB;
        end else if(!editing) begin
            if(open_req && open_allowed) begin
                editing<=1;
                selection<=0;
                draft_mode<=applied_mode;
                draft_rgb<=applied_rgb;
            end
        end else if(event_valid) begin
            case(event_code)
                3'd1: begin
                    applied_mode<=draft_mode;
                    if(draft_mode==CUSTOM) custom_rgb<=draft_rgb;
                    editing<=0;
                end
                3'd2: editing<=0;
                3'd3: if(selection!=0) begin
                    selection<=selection-2'd1;
                    nav_toggle<=~nav_toggle;
                end
                3'd4: if(selection!=3) begin
                    selection<=selection+2'd1;
                    nav_toggle<=~nav_toggle;
                end
                3'd5,3'd6: begin
                    if(selection==0) begin
                        draft_mode<=next_mode;
                        draft_rgb<=preset(next_mode,custom_rgb);
                    end else begin
                        draft_mode<=CUSTOM;
                        case(selection)
                            2'd1:draft_rgb[14:10]<=adjust(draft_rgb[14:10],increase);
                            2'd2:draft_rgb[9:5]<=adjust(draft_rgb[9:5],increase);
                            2'd3:draft_rgb[4:0]<=adjust(draft_rgb[4:0],increase);
                        endcase
                    end
                end
                default: ;
            endcase
        end
    end
endmodule
