`timescale 1ns/1ps
/*********************************************************************
 * key_route.v -- 45-S3 (R6): 按键路由 + 策略集中（原 P5a Step2 路由矩阵扩展）
 *
 * 输入层 key_input(45-S2) 出干净事件，本模块做两件事：
 *   ① 模式路由（原样保留）：mode_audio × 键 -> 五个事件；
 *   ② 策略集中（本步从 top.v 收拢的四段映射，逐寄存器等价改写）：
 *       图像 KEY3(param_bump)  -> 亮度/对比度档位 +1（SW4 param_sel 选择，0..10 循环，复位 5/5 中性）
 *       音频 KEY4(aud_play_ev) -> 播放/停止电平翻转；拨回图像模式立即清（释放 SD 总线，38 D09-S1 语义）
 *       音频 KEY2(aud_next_ev) -> 换曲脉冲拉宽 8 拍（跨域给 sd_card_clk 域，沿消费在下游）
 *       图像 KEY4(tone_trig)   -> 3s 测试音窗口（非交互兼容路径；TONE_CYCLES，复位/超时自动关）
 *       IR数字1(ir_tone_req) -> 3s 测试音窗口（79-a1-02 起任意模式——遥控键不复用无需隔离；
 *                                   79-a1-01 自音频 KEY3 迁入, KEY3 空闲）
 *   top.v 只剩实例化与 CDC 2FF。
 *
 * 事件出口(param_bump/tone_trig/aud_*_ev)仍对外保留仅供 TB 观测，板上无消费者时综合剪除。
 * 45-S2 起图像 KEY2 切图事件门在 key_input(k2_img_ev)，本模块 img_next_en 电平口已删。
 * TONE_CYCLES 仅仿真可缩（TB 用小值钉窗口关断），板上默认 = 3s@50MHz 逐拍等价。
 *********************************************************************/
module key_route #(parameter AMBIENT=0,
    parameter [27:0] TONE_CYCLES = 28'd149_999_999,  // 3s @ 50MHz
    parameter INTERACTIVE = 0,
    parameter BRIGHT_20 = 0
)(
  input  wire clk,
  input  wire rst_n,
  input  wire mode_audio,     // 0=图像模式 / 1=音频模式(消抖后电平)
  input  wire k2_press,       // 丝印 KEY2 消抖按下沿(1 拍)
  input  wire k3_press,       // 丝印 KEY3 消抖按下沿(1 拍)
  input  wire k4_press,       // 丝印 KEY4 消抖按下沿(1 拍)
  input  wire param_sel,      // SW4 准静态电平(top 2FF): 0=调亮度 1=调对比度
  input  wire browse_mode,
  input  wire image_busy,
  input  wire image_ack,
  input  wire image_cancel,
  input  wire ir_action_valid,
  input  wire [2:0] ir_action,
  input  wire ir_tone_req,    // IR digit-1(0x45) 测试音请求(任意模式, keymap 直连, 不占 3 位 UI 码)
  input  wire ir_param_up,    // 92-a3: IR UP 新按/重复帧脉冲(keymap, 任意模式)
  input  wire ir_param_dn,    // 92-a3: IR DOWN 新按/重复帧脉冲
  input  wire ir_param_obj,   // 92-a3: IR digit-5(0x40) 调节对象切换脉冲(任意模式/页面)
  input  wire ir_trk_next,    // 92-a3: IR RIGHT 音频模式 下一曲脉冲(keymap 已限音频模式)
  input  wire ir_trk_prev,    // 92-a3: IR LEFT  音频模式 上一曲脉冲
  output reg  [3:0] ir_ui_status,
  output reg  image_toggle,
  output reg [2:0] image_command,
  // ---- 策略输出(全部 clk 域寄存器) ----
  input wire ambient_valid,ambient_sample,ir_auto_brightness,
  input wire [3+BRIGHT_20:0] ambient_target,
  output wire brightness_auto,
  output wire param_contrast,
  output reg  [3+BRIGHT_20:0] bright_lvl,
  output reg  [3:0] contrast_lvl,  // 0..10 循环, 复位 5(中性)
  output reg  aud_play_toggle,     // 播放/停止电平; !mode_audio 自清
  output reg  aud_track_next,      // 换曲 8 拍脉冲(跨域)
  output reg  aud_track_prev,      // 92-a3: 上一曲 8 拍脉冲(跨域, 同 tn 模板)
  output wire tone_en_3s,          // 测试音窗口电平(top 再 2FF 进 video 域)
  // ---- 事件观测口(仅供 TB; 板上综合剪除) ----
  output reg  param_bump,     // 图像模式 KEY3 -> 调参 +1 事件(1 拍)
  output reg  tone_trig,      // 图像模式 KEY4 -> 测试音触发事件(1 拍)
  output reg  aud_next_ev,    // 音频模式 KEY2 -> 切下一曲事件(1 拍)
  output reg  aud_prev_ev,    // 92-a3: IR LEFT -> 上一曲事件(1 拍, TB 观测)
  output reg  aud_test_ev,    // IR digit-1 test-tone event (79-a1-02: any mode); KEY3 freed.
  output reg  aud_play_ev     // 音频模式 KEY4 -> 播放/停止事件(1 拍)
);
  reg browse_s1,browse_s2,locked_s1,locked_s2,ack_s1,ack_s2;
  reg cancel_s1,cancel_s2,ack_d,staged,from_ir;
  always @(posedge clk or negedge rst_n) begin
    if(!rst_n)begin
      browse_s1<=0;browse_s2<=0;locked_s1<=1;locked_s2<=1;ack_s1<=0;ack_s2<=0;
      image_toggle<=0;image_command<=0;
      cancel_s1<=0;cancel_s2<=0;ack_d<=0;staged<=0;from_ir<=0;ir_ui_status<=0;
    end else if(INTERACTIVE)begin
      browse_s1<=browse_mode;browse_s2<=browse_s1;
      locked_s1<=image_busy;locked_s2<=locked_s1;
      ack_s1<=image_ack;ack_s2<=ack_s1;
      cancel_s1<=image_cancel;cancel_s2<=cancel_s1;ack_d<=ack_s2;
      if(ack_s2!=ack_d && from_ir && cancel_s2)ir_ui_status<=6;
      // Payload is stable a whole source cycle BEFORE request; hold until ACK.
      if(staged)begin
        staged<=0;
        if(!mode_audio)image_toggle<=~image_toggle;
        else if(from_ir)ir_ui_status<=5;
      end
      if(ir_action_valid)begin
        if(mode_audio)ir_ui_status<=5;
        else if(k2_press || k3_press || k4_press)ir_ui_status<=4;
        else if(locked_s2 || staged || image_toggle!=ack_s2)ir_ui_status<=2;
        // 92-a3: 全屏放行 LEFT/RIGHT(切上一张/下一张); OK/UP/DOWN 全屏仍无效。
        else if(ir_action!=2 && ir_action!=5 && ir_action!=6 && !browse_s2)ir_ui_status<=3;
        else ir_ui_status<=1;
      end
      // Physical priority: MENU > CONFIRM > NEXT. A fullscreen KEY3 also
      // suppresses a simultaneous IR action while adjusting the parameter.
      if(!mode_audio && !locked_s2 && !staged && image_toggle==ack_s2)begin
        if(k4_press)begin image_command<=3'd2;staged<=1;from_ir<=0;end
        else if(k3_press && browse_s2)begin image_command<=3'd1;staged<=1;from_ir<=0;end
        else if(k2_press)begin image_command<=3'd0;staged<=1;from_ir<=0;end
        else if(!k3_press && ir_action_valid && ir_action!=7 &&
                (ir_action==2 || ir_action==5 || ir_action==6 || browse_s2))begin
          image_command<=ir_action;staged<=1;from_ir<=1;
        end
      end
    end
  end
  // ==================== ① 模式路由（原样保留） ====================
  always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
      param_bump  <= 1'b0;
      tone_trig   <= 1'b0;
      aud_next_ev <= 1'b0;
      aud_prev_ev <= 1'b0;
      aud_test_ev <= 1'b0;
      aud_play_ev <= 1'b0;
    end else begin
      param_bump  <= ~mode_audio & k3_press &
                     (!INTERACTIVE || (!browse_s2 && !locked_s2 && !k4_press));
      tone_trig   <= ir_tone_req | (~INTERACTIVE & ~mode_audio & k4_press);
      // 92-a3: 音频模式换曲 = 板载 KEY2 | IR RIGHT(keymap 已限音频模式)
      aud_next_ev <=  (mode_audio & k2_press) | ir_trk_next;
      aud_prev_ev <=  ir_trk_prev;
      aud_test_ev <=  ir_tone_req;
      aud_play_ev <=  mode_audio & k4_press;
    end
  end

  // ==================== ② 策略集中（45-S3 自 top.v 收拢） ====================
  // ②-1 图像 KEY3 -> 档位 +1（原 top.v E4 段逐寄存器等价）
  //     92-a3: 调节对象 = SW4 电平 XOR IR '5' 翻转(并联, 两入口等价翻转);
  //            IR ↑/↓ 档位增减(夹取 0..10 不回绕, 菜单页抑制, 任意模式)。
  reg ir_obj_tgl;
  reg auto_requested;
  localparam [3+BRIGHT_20:0] BRIGHT_MAX=BRIGHT_20 ? 20 : 10;
  localparam [3+BRIGHT_20:0] BRIGHT_DEFAULT=BRIGHT_20 ? 8 : 5;
  assign brightness_auto=AMBIENT && auto_requested && ambient_valid;
  wire param_sel_eff = param_sel ^ ir_obj_tgl;
  assign param_contrast=param_sel_eff;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin bright_lvl <= BRIGHT_DEFAULT; contrast_lvl <= 4'd5; ir_obj_tgl <= 1'b0; auto_requested<=1'b1; end
    else begin
      if (ir_param_obj) ir_obj_tgl <= ~ir_obj_tgl;
      if(AMBIENT)begin
        if((param_bump || (!browse_s2 && (ir_param_up || ir_param_dn))) && !param_sel_eff)
          auto_requested<=0;
        else if(ir_auto_brightness)auto_requested<=~auto_requested;
        if(auto_requested && ambient_valid && ambient_sample &&
           !(param_bump || (!browse_s2 && (ir_param_up || ir_param_dn))))begin
          if(bright_lvl<ambient_target)bright_lvl<=bright_lvl+1'b1;
          else if(bright_lvl>ambient_target)bright_lvl<=bright_lvl-1'b1;
        end
      end
      if (param_bump) begin
        if (!param_sel_eff) bright_lvl   <= (bright_lvl   >= BRIGHT_MAX) ? 4'd0 : bright_lvl   + 4'd1;
        else            contrast_lvl <= (contrast_lvl >= 4'd10) ? 4'd0 : contrast_lvl + 4'd1;
      end
      if (!browse_s2) begin
        if (ir_param_up) begin
          if (!param_sel_eff) begin if (bright_lvl   < BRIGHT_MAX) bright_lvl   <= bright_lvl   + 4'd1; end
          else            begin if (contrast_lvl < 4'd10) contrast_lvl <= contrast_lvl + 4'd1; end
        end else if (ir_param_dn) begin
          if (!param_sel_eff) begin if (bright_lvl   > 4'd0)  bright_lvl   <= bright_lvl   - 4'd1; end
          else            begin if (contrast_lvl > 4'd0)  contrast_lvl <= contrast_lvl - 4'd1; end
        end
      end
    end
  end

  // ②-2 音频 KEY4 -> 播放翻转; 拨回图像立即停播并释放 SD 总线（原 38 D09-S1 语义）
  always @(posedge clk or negedge rst_n)
    if (!rst_n)              aud_play_toggle <= 1'b0;
    else if (!mode_audio)    aud_play_toggle <= 1'b0;
    else if (aud_play_ev)    aud_play_toggle <= ~aud_play_toggle;

  // ②-3 音频 KEY2 -> 1 拍事件拉宽 8 拍（原 top.v aud_tn_cnt 段; 20ns 单拍跨域会漏）
  reg [3:0] tn_cnt;
  always @(posedge clk or negedge rst_n)
    if (!rst_n)              begin tn_cnt <= 4'd0; aud_track_next <= 1'b0; end
    else if (aud_next_ev)    begin tn_cnt <= 4'd7; aud_track_next <= 1'b1; end
    else if (tn_cnt != 4'd0) tn_cnt <= tn_cnt - 4'd1;
    else                     aud_track_next <= 1'b0;

  // ②-3b 92-a3: IR LEFT 上一曲 -> 同模板拉宽 8 拍(跨域给 sd_card_clk 域沿消费)
  reg [3:0] tp_cnt;
  always @(posedge clk or negedge rst_n)
    if (!rst_n)              begin tp_cnt <= 4'd0; aud_track_prev <= 1'b0; end
    else if (aud_prev_ev)    begin tp_cnt <= 4'd7; aud_track_prev <= 1'b1; end
    else if (tp_cnt != 4'd0) tp_cnt <= tp_cnt - 4'd1;
    else                     aud_track_prev <= 1'b0;

  // ②-4 3s 测试音窗口（79-a1-02: IR数字1 任意模式可触发、窗口仅超时自关不随模式清;
  //     非交互兼容路径=图像 KEY4; TONE_CYCLES 仅仿真缩时）
  reg [27:0] au_timer;
  reg        tone_en_r;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)           begin tone_en_r <= 1'b0; au_timer <= 28'd0; end
    else if (tone_trig)   begin tone_en_r <= 1'b1; au_timer <= 28'd0; end
    else if (tone_en_r) begin
      if (au_timer >= TONE_CYCLES) begin tone_en_r <= 1'b0; au_timer <= 28'd0; end
      else au_timer <= au_timer + 28'd1;
    end
  end
  assign tone_en_3s = tone_en_r;
endmodule

// 97 VEML7700 fixed-format word driver. System clock only; open-drain I2C.
// 0x10 address; CONF=0x1000 (gain 1/8, IT 100ms), ALS register 0x04.
module veml7700_reader #(
 parameter integer QUARTER=125, parameter integer POLL=10000000,
 parameter integer WATCH_TICKS=4095
)(input clk,rst_n,inout scl,sda,output reg valid,sample,
 output reg [3:0] target,output wire [15:0] raw_value,filtered_value);
 reg scl_low,sda_low;
 assign scl=scl_low?1'b0:1'bz;
 assign sda=sda_low?1'b0:1'bz;
 reg scl_s1,scl_s2,sda_s1,sda_s2;
 always @(posedge clk or negedge rst_n)
 if(!rst_n)begin scl_s1<=1;scl_s2<=1;sda_s1<=1;sda_s2<=1;end
 else begin scl_s1<=scl;scl_s2<=scl_s1;sda_s1<=sda;sda_s2<=sda_s1;end
 reg [7:0] div;
 wire tick=(div==QUARTER-1);
 always @(posedge clk or negedge rst_n)
 if(!rst_n)div<=0;else if(tick)div<=0;else div<=div+1'b1;
 localparam WAIT=0,START=1,TX0=2,TX1=3,TX2=4,TX3=5,
 ACK0=6,ACK1=7,ACK2=8,ACK3=9,RS0=10,RS1=11,RS2=12,
 RX0=13,RX1=14,RX2=15,RX3=16,MA0=17,MA1=18,MA2=19,MA3=20,
 STOP0=21,STOP1=22,STOP2=23,CLEAR0=24,CLEAR1=25,CLEAR2=26,CLEAR3=27,
 START_HOLD=28,RS_HOLD=29,STOP_HOLD=30;
 reg [4:0] state;
 reg [23:0] pause;
 reg [11:0] watchdog;
 reg configured,writing,failed,high_byte,filter_set,high_seen;
 reg [2:0] byte_index,bit_index;
 reg [3:0] clear_count;
 reg [7:0] shift,low_byte;
 reg [15:0] raw,filtered;
 assign raw_value=raw;assign filtered_value=filtered;
 function [3:0] initial_level;
  input [15:0] v;
  begin
   if(v<8)initial_level=1;else if(v<20)initial_level=2;
   else if(v<40)initial_level=3;else if(v<60)initial_level=4;
   else if(v<100)initial_level=5;else if(v<180)initial_level=6;
   else if(v<320)initial_level=7;else if(v<550)initial_level=8;
   else initial_level=9;
  end
 endfunction
 function [15:0] rise_limit;
  input [3:0] level;
  begin case(level)
   1:rise_limit=10;2:rise_limit=25;3:rise_limit=48;4:rise_limit=72;
   5:rise_limit=120;6:rise_limit=216;7:rise_limit=384;8:rise_limit=660;
   default:rise_limit=16'hFFFF;
  endcase end
 endfunction
 function [15:0] fall_limit;
  input [3:0] level;
  begin case(level)
   2:fall_limit=6;3:fall_limit=15;4:fall_limit=32;5:fall_limit=48;
   6:fall_limit=80;7:fall_limit=144;8:fall_limit=256;9:fall_limit=440;
   default:fall_limit=0;
  endcase end
 endfunction
 // This output remains held while sample is high; consumer sees settled target.
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=WAIT;pause<=0;watchdog<=0;configured<=0;writing<=0;failed<=0;
   high_byte<=0;filter_set<=0;high_seen<=0;byte_index<=0;bit_index<=7;clear_count<=0;
   shift<=0;low_byte<=0;raw<=0;filtered<=0;target<=5;valid<=0;sample<=0;
   scl_low<=0;sda_low<=0;
  end else begin
   sample<=0;
   if(state==WAIT)begin
    watchdog<=0;
    if(pause<POLL-1)pause<=pause+1'b1;
    else if(tick)begin
     pause<=0;failed<=0;byte_index<=0;bit_index<=7;high_byte<=0;
     writing<=!configured;shift<=8'h20;
     if(!scl_s2 || !sda_s2)begin failed<=1;clear_count<=0;state<=CLEAR0;end
     else begin sda_low<=1;state<=START_HOLD;end
    end
   end else if(tick)begin
    watchdog<=watchdog+1'b1;
    if(watchdog>=WATCH_TICKS-1)begin
     scl_low<=0;sda_low<=0;state<=WAIT;pause<=0;valid<=0;configured<=0;filter_set<=0;
    end else case(state)
     START_HOLD:state<=START;
     START:begin scl_low<=1;state<=TX0;end
     TX0:begin sda_low<=!shift[7];state<=TX1;end
     TX1:begin scl_low<=0;high_seen<=0;state<=TX2;end
     TX2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=TX3;end
     TX3:begin
      scl_low<=1;shift<={shift[6:0],1'b0};
      if(bit_index==0)state<=ACK0;else begin bit_index<=bit_index-1'b1;state<=TX0;end
     end
     ACK0:begin sda_low<=0;state<=ACK1;end
     ACK1:begin scl_low<=0;high_seen<=0;state<=ACK2;end
     ACK2:if(scl_s2)begin
      if(!high_seen)high_seen<=1;
      else begin if(sda_s2)failed<=1;state<=ACK3;end
     end
     ACK3:begin
      scl_low<=1;bit_index<=7;
      if(failed)state<=STOP0;
      else if(writing)begin
       if(byte_index==3)state<=STOP0;
       else begin
        byte_index<=byte_index+1'b1;
        shift<=byte_index==2 ? 8'h10 : 8'h00;
        state<=TX0;
       end
      end else if(byte_index==0)begin byte_index<=1;shift<=8'h04;state<=TX0;end
      else if(byte_index==1)state<=RS0;
      else begin shift<=0;state<=RX0;end
     end
     RS0:begin sda_low<=0;state<=RS1;end
     RS1:begin scl_low<=0;high_seen<=0;state<=RS2;end
     RS2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=RS_HOLD;end
     RS_HOLD:begin sda_low<=1;byte_index<=2;shift<=8'h21;state<=START_HOLD;end
     RX0:begin sda_low<=0;state<=RX1;end
     RX1:begin scl_low<=0;high_seen<=0;state<=RX2;end
     RX2:if(scl_s2)begin if(!high_seen)high_seen<=1;else begin shift<={shift[6:0],sda_s2};state<=RX3;end end
     RX3:begin
      scl_low<=1;
      if(bit_index==0)begin
       if(!high_byte)low_byte<=shift;else raw<={shift,low_byte};
       state<=MA0;
      end else begin bit_index<=bit_index-1'b1;state<=RX0;end
     end
     MA0:begin sda_low<=!high_byte;state<=MA1;end
     MA1:begin scl_low<=0;high_seen<=0;state<=MA2;end
     MA2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=MA3;end
     MA3:begin
      scl_low<=1;sda_low<=0;
      if(high_byte)state<=STOP0;
      else begin high_byte<=1;bit_index<=7;shift<=0;state<=RX0;end
     end
     STOP0:begin scl_low<=1;sda_low<=1;state<=STOP1;end
     STOP1:begin scl_low<=0;high_seen<=0;state<=STOP2;end
     STOP2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=STOP_HOLD;end
     STOP_HOLD:begin
      sda_low<=0;state<=WAIT;pause<=0;
      if(failed)begin valid<=0;configured<=0;filter_set<=0;end
      else if(writing)configured<=1;
      else begin
       valid<=1;sample<=1;
       if(!filter_set)begin filtered<=raw;filter_set<=1;end
       else if(raw>=filtered)filtered<=filtered+((raw-filtered)>>2);
       else filtered<=filtered-((filtered-raw)>>2);
       // Nine automatic levels, calibrated to the measured raw range 0..936.
       if(!filter_set)target<=initial_level(raw);
       else if(target<9 && filtered>=rise_limit(target))target<=target+1'b1;
       else if(target>1 && filtered<fall_limit(target))target<=target-1'b1;
      end
     end
     CLEAR0:begin scl_low<=1;sda_low<=0;state<=CLEAR1;end
     CLEAR1:begin scl_low<=0;high_seen<=0;state<=CLEAR2;end
     CLEAR2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=CLEAR3;end
     CLEAR3:begin
      scl_low<=1;
      if(clear_count==8)state<=STOP0;
      else begin clear_count<=clear_count+1'b1;state<=CLEAR0;end
     end
     default:begin state<=WAIT;scl_low<=0;sda_low<=0;configured<=0;valid<=0;end
    endcase
   end
  end
 end
endmodule

// 98 SHT45 sensor: high precision, heater disabled, CRC validated.
module sht45_reader #(
 parameter integer QUARTER=125, parameter integer POLL=50000000, parameter integer CONVERT=500000,
 parameter integer WATCH_TICKS=4095
)(input clk,rst_n,inout scl,sda,output reg valid,sample,
 output reg [15:0] raw_t,raw_h,output reg [3:0] error,
 output reg [15:0] temp_bcd,hum_bcd,output reg temp_negative);
 reg scl_low,sda_low;
 assign scl=scl_low?1'b0:1'bz;
 assign sda=sda_low?1'b0:1'bz;
 reg scl_s1,scl_s2,sda_s1,sda_s2;
 always @(posedge clk or negedge rst_n)
 if(!rst_n)begin scl_s1<=1;scl_s2<=1;sda_s1<=1;sda_s2<=1;end
 else begin scl_s1<=scl;scl_s2<=scl_s1;sda_s1<=sda;sda_s2<=sda_s1;end
 reg [7:0] div;
 wire tick=(div==QUARTER-1);
 always @(posedge clk or negedge rst_n)
 if(!rst_n)div<=0;else if(tick)div<=0;else div<=div+1'b1;
 localparam WAIT=0,START=1,TX0=2,TX1=3,TX2=4,TX3=5,
 ACK0=6,ACK1=7,ACK2=8,ACK3=9,RS0=10,RS1=11,RS2=12,
 RX0=13,RX1=14,RX2=15,RX3=16,MA0=17,MA1=18,MA2=19,MA3=20,
 STOP0=21,STOP1=22,STOP2=23,CLEAR0=24,CLEAR1=25,CLEAR2=26,CLEAR3=27,
 START_HOLD=28,RS_HOLD=29,STOP_HOLD=30,CONV_WAIT=31,MATH_WAIT=32;
 reg [5:0] state;
 localparam integer POLL_TICKS=(POLL+QUARTER-1)/QUARTER;
 localparam integer CONVERT_TICKS=(CONVERT+QUARTER-1)/QUARTER;
 localparam integer PAUSE_W=$clog2((POLL_TICKS>CONVERT_TICKS)?POLL_TICKS:CONVERT_TICKS);
 reg [PAUSE_W-1:0] pause;
 reg [11:0] watchdog;
 reg writing,failed,high_seen,math_start;
 reg [7:0] crc;reg [15:0] pending_t,pending_h;
 wire math_done,fixed_negative;wire [15:0] fixed_t,fixed_h;
 sht45_fixed u_fixed(.clk(clk),.rst_n(rst_n),.start(math_start),
 .raw_t(pending_t),.raw_h(pending_h),.done(math_done),
 .temp_bcd(fixed_t),.hum_bcd(fixed_h),.negative(fixed_negative));
 reg [2:0] byte_index,bit_index;
 reg [3:0] clear_count;
 reg [7:0] shift,low_byte;
 // Public converted values and raw words commit atomically after both CRCs and conversion.
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=WAIT;pause<=0;watchdog<=0;writing<=1;failed<=0;
   high_seen<=0;byte_index<=0;bit_index<=7;clear_count<=0;
   shift<=0;low_byte<=0;raw_t<=0;raw_h<=0;valid<=0;sample<=0;
   crc<=8'hFF;pending_t<=0;pending_h<=0;error<=0;math_start<=0;temp_bcd<=0;hum_bcd<=0;temp_negative<=0;
   scl_low<=0;sda_low<=0;
  end else begin
   sample<=0;math_start<=0;
   if(state==CONV_WAIT)begin
    watchdog<=0;
    if(tick)begin
    if(pause<CONVERT_TICKS-1)pause<=pause+1'b1;
    else begin
     pause<=0;writing<=0;byte_index<=0;bit_index<=7;shift<=8'h89;
     crc<=8'hFF;sda_low<=1;state<=START_HOLD;
    end
    end
   end else if(state==MATH_WAIT)begin
    watchdog<=0;
    if(math_done)begin temp_bcd<=fixed_t;hum_bcd<=fixed_h;temp_negative<=fixed_negative;raw_t<=pending_t;raw_h<=pending_h;valid<=1;sample<=1;state<=WAIT;pause<=0;end
   end else if(state==WAIT)begin
    watchdog<=0;
    if(tick)begin
    if(pause<POLL_TICKS-1)pause<=pause+1'b1;
    else begin
     pause<=0;failed<=0;byte_index<=0;bit_index<=7;
     writing<=1;shift<=8'h88;error<=0;
     if(!scl_s2 || !sda_s2)begin failed<=1;error<=3;clear_count<=0;state<=CLEAR0;end
     else begin sda_low<=1;state<=START_HOLD;end
    end
    end
   end else if(tick)begin
    watchdog<=watchdog+1'b1;
    if(watchdog>=WATCH_TICKS-1)begin
     scl_low<=0;sda_low<=0;state<=WAIT;pause<=0;valid<=0;error<=3;sample<=1;
    end else case(state)
     START_HOLD:state<=START;
     START:begin scl_low<=1;state<=TX0;end
     TX0:begin sda_low<=!shift[7];state<=TX1;end
     TX1:begin scl_low<=0;high_seen<=0;state<=TX2;end
     TX2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=TX3;end
     TX3:begin
      scl_low<=1;shift<={shift[6:0],1'b0};
      if(bit_index==0)state<=ACK0;else begin bit_index<=bit_index-1'b1;state<=TX0;end
     end
     ACK0:begin sda_low<=0;state<=ACK1;end
     ACK1:begin scl_low<=0;high_seen<=0;state<=ACK2;end
     ACK2:if(scl_s2)begin
      if(!high_seen)high_seen<=1;
      else begin if(sda_s2)begin failed<=1;error<=1;end state<=ACK3;end
     end
     ACK3:begin
      scl_low<=1;bit_index<=7;
      if(failed)state<=STOP0;
      else if(writing)begin
       if(byte_index==1)state<=STOP0;
       else begin byte_index<=1;shift<=8'hFD;state<=TX0;end
      end else begin shift<=0;byte_index<=0;crc<=8'hFF;state<=RX0;end
     end
     RS0:begin sda_low<=0;state<=RS1;end
     RS1:begin scl_low<=0;high_seen<=0;state<=RS2;end
     RS2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=RS_HOLD;end
     RS_HOLD:begin sda_low<=1;byte_index<=2;shift<=8'h21;state<=START_HOLD;end
     RX0:begin sda_low<=0;state<=RX1;end
     RX1:begin scl_low<=0;high_seen<=0;state<=RX2;end
     RX2:if(scl_s2)begin if(!high_seen)high_seen<=1;else begin
      shift<={shift[6:0],sda_s2};state<=RX3;
      if(byte_index!=2 && byte_index!=5)
       crc<={crc[6:0],1'b0} ^ ((crc[7]^sda_s2)?8'h31:8'h00);
     end end
     RX3:begin
      scl_low<=1;
      if(bit_index==0)begin
       case(byte_index)
        0,3:low_byte<=shift;
        1:pending_t<={low_byte,shift};
        4:pending_h<={low_byte,shift};
        2,5:if(shift!=crc)begin failed<=1;error<=2;end
       endcase
       state<=MA0;
      end else begin bit_index<=bit_index-1'b1;state<=RX0;end
     end
     MA0:begin sda_low<=(byte_index!=5);state<=MA1;end
     MA1:begin scl_low<=0;high_seen<=0;state<=MA2;end
     MA2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=MA3;end
     MA3:begin
      scl_low<=1;sda_low<=0;
      if(byte_index==5)state<=STOP0;
      else begin byte_index<=byte_index+1'b1;bit_index<=7;shift<=0;state<=RX0;
       if(byte_index==2)crc<=8'hFF;
      end
     end
     STOP0:begin scl_low<=1;sda_low<=1;state<=STOP1;end
     STOP1:begin scl_low<=0;high_seen<=0;state<=STOP2;end
     STOP2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=STOP_HOLD;end
     STOP_HOLD:begin
      sda_low<=0;state<=WAIT;pause<=0;
      if(failed)begin valid<=0;sample<=1;end
      else if(writing)state<=CONV_WAIT;
      else begin math_start<=1;state<=MATH_WAIT;end
     end
     CLEAR0:begin scl_low<=1;sda_low<=0;state<=CLEAR1;end
     CLEAR1:begin scl_low<=0;high_seen<=0;state<=CLEAR2;end
     CLEAR2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=CLEAR3;end
     CLEAR3:begin
      scl_low<=1;
      if(clear_count==8)state<=STOP0;
      else begin clear_count<=clear_count+1'b1;state<=CLEAR0;end
     end
     default:begin state<=WAIT;scl_low<=0;sda_low<=0;valid<=0;error<=3;sample<=1;end
    endcase
   end
  end
 end
endmodule

// Shared bit-serial constant multiply and BCD conversion. Exact rounded /65535:
// N=hi*65536+lo=hi*65535+(hi+lo), with at most one correction here.
module sht45_fixed(input clk,rst_n,start,input [15:0] raw_t,raw_h,
 output reg done,output reg [15:0] temp_bcd,output wire [15:0] hum_bcd,output reg negative);
 reg [2:0] state;reg humidity;reg [3:0] count;
 reg [15:0] source,held_h;reg [26:0] acc;
 wire [10:0] factor=humidity?11'd1250:11'd1750;
 reg [11:0] binary;reg [15:0] bcd;
 // Internal result is consumed only on done; parent commits both channels atomically.
 assign hum_bcd=bcd;
 wire [16:0] residue={1'b0,acc[15:0]}+{6'd0,acc[26:16]}+17'd32767;
 wire [11:0] quotient={1'b0,acc[26:16]}+(residue>=17'd65535);
 wire [11:0] magnitude=humidity ? ((quotient<60)?12'd0:((quotient>1060)?12'd1000:quotient-12'd60)) :
                               ((quotient<450)?12'd450-quotient:quotient-12'd450);
 reg [15:0] adjusted;
 always @* begin
  adjusted=bcd;
  if(bcd[3:0]>=5)adjusted[3:0]=bcd[3:0]+4'd3;
  if(bcd[7:4]>=5)adjusted[7:4]=bcd[7:4]+4'd3;
  if(bcd[11:8]>=5)adjusted[11:8]=bcd[11:8]+4'd3;
  if(bcd[15:12]>=5)adjusted[15:12]=bcd[15:12]+4'd3;
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin state<=0;humidity<=0;count<=0;source<=0;held_h<=0;acc<=0;
   binary<=0;bcd<=0;done<=0;temp_bcd<=0;negative<=0;end
  else begin done<=0;case(state)
   0:if(start)begin source<=raw_t;held_h<=raw_h;acc<=0;count<=0;humidity<=0;state<=1;end
   1:begin acc<=source * factor;state<=2;end
   2:begin binary<=magnitude;bcd<=0;count<=0;state<=3;
    if(!humidity)negative<=quotient<450;end
   3:begin bcd<={adjusted[14:0],binary[11]};binary<=binary<<1;
    if(count==11)state<=4;else count<=count+1'b1;end
   4:if(!humidity)begin temp_bcd<=bcd;humidity<=1;source<=held_h;acc<=0;count<=0;state<=1;end
     else begin done<=1;state<=0;end
   default:state<=0;
  endcase end
 end
endmodule


module sensor_shared_reader #(
 
 parameter integer ALS_POLL=10000000, parameter integer QUARTER=125, parameter integer POLL=50000000, parameter integer CONVERT=500000,
 parameter integer WATCH_TICKS=4095, parameter BRIGHT_20=0
)(input clk,rst_n,inout als_scl,als_sda,th_scl,th_sda,output reg als_valid,als_sample,
 output reg [3+BRIGHT_20:0] target,output wire [15:0] als_raw,als_filtered,output reg valid,sample,
 output reg [15:0] raw_t,raw_h,output reg [3:0] error,
 output reg [15:0] temp_bcd,hum_bcd,output reg temp_negative);
 reg channel,scl_low,sda_low;
 assign als_scl=(!channel && scl_low)?1'b0:1'bz;assign als_sda=(!channel && sda_low)?1'b0:1'bz;
 assign th_scl=(channel && scl_low)?1'b0:1'bz;assign th_sda=(channel && sda_low)?1'b0:1'bz;
 reg ac1,ac2,ad1,ad2,tc1,tc2,td1,td2;
 always @(posedge clk or negedge rst_n)
 if(!rst_n)begin ac1<=1;ac2<=1;ad1<=1;ad2<=1;tc1<=1;tc2<=1;td1<=1;td2<=1;end
 else begin ac1<=als_scl;ac2<=ac1;ad1<=als_sda;ad2<=ad1;tc1<=th_scl;tc2<=tc1;td1<=th_sda;td2<=td1;end
 wire scl_s2=channel ? tc2:ac2,sda_s2=channel ? td2:ad2;
 reg [7:0] div;
 wire tick=(div==QUARTER-1);
 localparam WAIT=0,START=1,TX0=2,TX1=3,TX2=4,TX3=5,
 ACK0=6,ACK1=7,ACK2=8,ACK3=9,RS0=10,RS1=11,RS2=12,
 RX0=13,RX1=14,RX2=15,RX3=16,MA0=17,MA1=18,MA2=19,MA3=20,
 STOP0=21,STOP1=22,STOP2=23,CLEAR0=24,CLEAR1=25,CLEAR2=26,CLEAR3=27,
 START_HOLD=28,RS_HOLD=29,STOP_HOLD=30,CONV_WAIT=31,MATH_WAIT=32;
 reg [5:0] state;
 always @(posedge clk or negedge rst_n)
 if(!rst_n)div<=0;else if(tick)div<=0;else div<=div+1'b1;
 localparam integer POLL_TICKS=(POLL+QUARTER-1)/QUARTER;
 localparam integer CONVERT_TICKS=(CONVERT+QUARTER-1)/QUARTER;
 localparam integer PAUSE_W=$clog2((POLL_TICKS>CONVERT_TICKS)?POLL_TICKS:CONVERT_TICKS);
 reg [PAUSE_W-1:0] pause;
 reg [11:0] watchdog;
 localparam integer ALS_TICKS=(ALS_POLL+QUARTER-1)/QUARTER;
 localparam integer ALS_W=ALS_TICKS<=1 ? 1:$clog2(ALS_TICKS);
 reg [ALS_W-1:0] als_pause;
 reg configured,high_byte,filter_set;reg [15:0] raw,filtered;
 assign als_raw=raw;assign als_filtered=filtered;
 wire signed [16:0] filter_delta=$signed({1'b0,raw})-$signed({1'b0,filtered});
 wire signed [16:0] filter_adjusted=filter_delta[16] ? filter_delta+17'sd3:filter_delta;
 wire signed [16:0] filter_step=filter_adjusted>>>2;
 wire als_due=als_pause>=ALS_TICKS-1,th_due=pause>=POLL_TICKS-1;
 wire next_channel=th_due && (!als_due || !channel);
 wire next_scl=next_channel ? tc2:ac2,next_sda=next_channel ? td2:ad2;
 reg writing,failed,high_seen,math_start;
 reg [7:0] crc;reg [15:0] pending_t,pending_h;
 wire math_done,fixed_negative;wire [15:0] fixed_t,fixed_h;
 sht45_fixed_held u_fixed(.clk(clk),.rst_n(rst_n),.start(math_start),
 .raw_t(pending_t),.raw_h(pending_h),.done(math_done),
 .temp_bcd(fixed_t),.hum_bcd(fixed_h),.negative(fixed_negative));
 reg [2:0] byte_index,bit_index;
 reg [3:0] clear_count;
 wire [4:0] fine_target;
 generate if(BRIGHT_20) begin : g_fine_target
     als_fine_target u_fine_target(.raw(raw),.filtered(filtered),.initialized(filter_set),
         .current(target),.next_level(fine_target));
 end else begin : g_legacy_target
     assign fine_target=5'd0;
 end endgenerate
 reg [7:0] shift,low_byte;
 function [3:0] initial_level;
  input [15:0] v;
  begin
   if(v<8)initial_level=1;else if(v<20)initial_level=2;
   else if(v<40)initial_level=3;else if(v<60)initial_level=4;
   else if(v<100)initial_level=5;else if(v<180)initial_level=6;
   else if(v<320)initial_level=7;else if(v<550)initial_level=8;
   else initial_level=9;
  end
 endfunction
 function [15:0] rise_limit;
  input [3:0] level;
  begin case(level)
   1:rise_limit=10;2:rise_limit=25;3:rise_limit=48;4:rise_limit=72;
   5:rise_limit=120;6:rise_limit=216;7:rise_limit=384;8:rise_limit=660;
   default:rise_limit=16'hFFFF;
  endcase end
 endfunction
 function [15:0] fall_limit;
  input [3:0] level;
  begin case(level)
   2:fall_limit=6;3:fall_limit=15;4:fall_limit=32;5:fall_limit=48;
   6:fall_limit=80;7:fall_limit=144;8:fall_limit=256;9:fall_limit=440;
   default:fall_limit=0;
  endcase end
 endfunction
 // Public converted values and raw words commit atomically after both CRCs and conversion.
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   channel<=0;als_pause<=0;configured<=0;high_byte<=0;filter_set<=0;raw<=0;filtered<=0;als_valid<=0;als_sample<=0;target<=BRIGHT_20 ? 8 : 5;
   state<=WAIT;pause<=0;watchdog<=0;writing<=1;failed<=0;
   high_seen<=0;byte_index<=0;bit_index<=7;clear_count<=0;
   shift<=0;low_byte<=0;raw_t<=0;raw_h<=0;valid<=0;sample<=0;
   crc<=8'hFF;pending_t<=0;pending_h<=0;error<=0;math_start<=0;temp_bcd<=0;hum_bcd<=0;temp_negative<=0;
   scl_low<=0;sda_low<=0;
  end else begin
   sample<=0;als_sample<=0;math_start<=0;
   if(state==CONV_WAIT)begin
    watchdog<=0;
    if(tick)begin
    if(pause<CONVERT_TICKS-1)pause<=pause+1'b1;
    else begin
     pause<=0;writing<=0;byte_index<=0;bit_index<=7;shift<=8'h89;
     crc<=8'hFF;sda_low<=1;state<=START_HOLD;
    end
    end
   end else if(state==MATH_WAIT)begin
    watchdog<=0;
    if(math_done)begin temp_bcd<=fixed_t;hum_bcd<=fixed_h;temp_negative<=fixed_negative;raw_t<=pending_t;raw_h<=pending_h;valid<=1;sample<=1;state<=WAIT;pause<=0;end
   end else if(state==WAIT)begin
    watchdog<=0;
    if(tick)begin
     if(!als_due)als_pause<=als_pause+1'b1;
     if(!th_due)pause<=pause+1'b1;
     if(als_due || th_due)begin
      channel<=next_channel;failed<=0;byte_index<=0;bit_index<=7;high_byte<=0;
      writing<=next_channel ? 1'b1:!configured;shift<=next_channel ? 8'h88:8'h20;
      if(next_channel)error<=0;
      if(!next_scl || !next_sda)begin failed<=1;if(next_channel)error<=3;clear_count<=0;state<=CLEAR0;end
      else begin sda_low<=1;state<=START_HOLD;end
     end
    end
   end else if(tick)begin
    watchdog<=watchdog+1'b1;
    if(watchdog>=WATCH_TICKS-1)begin
     scl_low<=0;sda_low<=0;state<=WAIT;
     if(channel)begin pause<=0;valid<=0;error<=3;sample<=1;end
     else begin als_pause<=0;als_valid<=0;configured<=0;filter_set<=0;end
    end else case(state)
     START_HOLD:state<=START;
     START:begin scl_low<=1;state<=TX0;end
     TX0:begin sda_low<=!shift[7];state<=TX1;end
     TX1:begin scl_low<=0;high_seen<=0;state<=TX2;end
     TX2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=TX3;end
     TX3:begin
      scl_low<=1;shift<={shift[6:0],1'b0};
      if(bit_index==0)state<=ACK0;else begin bit_index<=bit_index-1'b1;state<=TX0;end
     end
     ACK0:begin sda_low<=0;state<=ACK1;end
     ACK1:begin scl_low<=0;high_seen<=0;state<=ACK2;end
     ACK2:if(scl_s2)begin
      if(!high_seen)high_seen<=1;
      else begin if(sda_s2)begin failed<=1;if(channel)error<=1;end state<=ACK3;end
     end
     ACK3:begin
      scl_low<=1;bit_index<=7;
      if(failed)state<=STOP0;
      else if(writing)begin
       if(channel)begin if(byte_index==1)state<=STOP0;else begin byte_index<=1;shift<=8'hFD;state<=TX0;end end
       else if(byte_index==3)state<=STOP0;
       else begin byte_index<=byte_index+1'b1;shift<=byte_index==2 ? 8'h10:8'h00;state<=TX0;end
      end else if(!channel && byte_index==0)begin byte_index<=1;shift<=8'h04;state<=TX0;end
      else if(!channel && byte_index==1)state<=RS0;
      else begin shift<=0;if(channel)begin byte_index<=0;crc<=8'hFF;end state<=RX0;end
     end
     RS0:begin sda_low<=0;state<=RS1;end
     RS1:begin scl_low<=0;high_seen<=0;state<=RS2;end
     RS2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=RS_HOLD;end
     RS_HOLD:begin sda_low<=1;byte_index<=2;shift<=8'h21;state<=START_HOLD;end
     RX0:begin sda_low<=0;state<=RX1;end
     RX1:begin scl_low<=0;high_seen<=0;state<=RX2;end
     RX2:if(scl_s2)begin if(!high_seen)high_seen<=1;else begin
      shift<={shift[6:0],sda_s2};state<=RX3;
      if(channel && byte_index!=2 && byte_index!=5)
       crc<={crc[6:0],1'b0} ^ ((crc[7]^sda_s2)?8'h31:8'h00);
     end end
     RX3:begin
      scl_low<=1;
      if(bit_index==0)begin
       if(!channel)begin if(!high_byte)low_byte<=shift;else raw<={shift,low_byte};end
       else case(byte_index)
        0,3:low_byte<=shift;
        1:pending_t<={low_byte,shift};
        4:pending_h<={low_byte,shift};
        2,5:if(shift!=crc)begin failed<=1;error<=2;end
       endcase
       state<=MA0;
      end else begin bit_index<=bit_index-1'b1;state<=RX0;end
     end
     MA0:begin sda_low<=channel ? (byte_index!=5):!high_byte;state<=MA1;end
     MA1:begin scl_low<=0;high_seen<=0;state<=MA2;end
     MA2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=MA3;end
     MA3:begin
      scl_low<=1;sda_low<=0;
      if(channel)begin
       if(byte_index==5)state<=STOP0;
       else begin byte_index<=byte_index+1'b1;bit_index<=7;shift<=0;state<=RX0;if(byte_index==2)crc<=8'hFF;end
      end else if(high_byte)state<=STOP0;
      else begin high_byte<=1;bit_index<=7;shift<=0;state<=RX0;end
     end
     STOP0:begin scl_low<=1;sda_low<=1;state<=STOP1;end
     STOP1:begin scl_low<=0;high_seen<=0;state<=STOP2;end
     STOP2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=STOP_HOLD;end
     STOP_HOLD:begin
      sda_low<=0;state<=WAIT;
      if(channel)begin
       pause<=0;
       if(failed)begin valid<=0;sample<=1;end
       else if(writing)state<=CONV_WAIT;
       else begin math_start<=1;state<=MATH_WAIT;end
      end else begin
       als_pause<=0;
       if(failed)begin als_valid<=0;configured<=0;filter_set<=0;end
       else if(writing)configured<=1;
       else begin
        als_valid<=1;als_sample<=1;
        if(!filter_set)begin filtered<=raw;filter_set<=1;end
        else filtered<=filtered+filter_step[15:0];
        if(BRIGHT_20)target<=fine_target;
        else if(!filter_set)target<=initial_level(raw);
        else if(target<9 && filtered>=rise_limit(target))target<=target+1'b1;
        else if(target>1 && filtered<fall_limit(target))target<=target-1'b1;
       end
      end
     end
     CLEAR0:begin scl_low<=1;sda_low<=0;state<=CLEAR1;end
     CLEAR1:begin scl_low<=0;high_seen<=0;state<=CLEAR2;end
     CLEAR2:if(scl_s2)begin if(!high_seen)high_seen<=1;else state<=CLEAR3;end
     CLEAR3:begin
      scl_low<=1;
      if(clear_count==8)state<=STOP0;
      else begin clear_count<=clear_count+1'b1;state<=CLEAR0;end
     end
     default:begin state<=WAIT;scl_low<=0;sda_low<=0;if(channel)begin valid<=0;error<=3;sample<=1;pause<=0;end else begin als_valid<=0;configured<=0;filter_set<=0;als_pause<=0;end end
    endcase
   end
  end
 end
endmodule


module sht45_fixed_held(input clk,rst_n,start,input [15:0] raw_t,raw_h,
 output reg done,output reg [15:0] temp_bcd,output wire [15:0] hum_bcd,output reg negative);
 reg [2:0] state;reg humidity;reg [3:0] count;
 reg [26:0] acc;
 wire [10:0] factor=humidity?11'd1250:11'd1750;
 reg [10:0] binary;reg [12:0] bcd;
 // Internal result is consumed only on done; parent commits both channels atomically.
 assign hum_bcd={3'd0,bcd};
 wire [16:0] residue={1'b0,acc[15:0]}+{6'd0,acc[26:16]}+17'd32767;
 wire [11:0] quotient={1'b0,acc[26:16]}+(residue>=17'd65535);
 wire [11:0] magnitude=humidity ? ((quotient<60)?12'd0:((quotient>1060)?12'd1000:quotient-12'd60)) :
                               ((quotient<450)?12'd450-quotient:quotient-12'd450);
 reg [12:0] adjusted;
 always @* begin
  adjusted=bcd;
  if(bcd[3:0]>=5)adjusted[3:0]=bcd[3:0]+4'd3;
  if(bcd[7:4]>=5)adjusted[7:4]=bcd[7:4]+4'd3;
  if(bcd[11:8]>=5)adjusted[11:8]=bcd[11:8]+4'd3;

 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin state<=0;humidity<=0;count<=0;acc<=0;
   binary<=0;bcd<=0;done<=0;temp_bcd<=0;negative<=0;end
  else begin done<=0;case(state)
   0:if(start)begin acc<=0;count<=0;humidity<=0;state<=1;end
   1:begin acc<=(humidity ? raw_h:raw_t) * factor;state<=2;end
   2:begin binary<=magnitude;bcd<=0;count<=0;state<=3;
    if(!humidity)negative<=quotient<450;end
   3:begin bcd<={adjusted[11:0],binary[10]};binary<=binary<<1;
    if(count==10)state<=4;else count<=count+1'b1;end
   4:if(!humidity)begin temp_bcd<={3'd0,bcd};humidity<=1;acc<=0;count<=0;state<=1;end
     else begin done<=1;state<=0;end
   default:state<=0;
  endcase end
 end
endmodule



// Stable ALS targets. Each adjacent pair has independent rise/fall edges.
module als_fine_target(
    input wire [15:0] raw,filtered,
    input wire initialized,
    input wire [4:0] current,
    output reg [4:0] next_level
);
    reg [9:0] rise, fall;
    wire [15:0] reading=initialized ? filtered : raw;
    always @* begin
      case(current)
        5'd0: begin rise=10'd3; fall=10'd0; end
        5'd1: begin rise=10'd10; fall=10'd2; end
        5'd2: begin rise=10'd16; fall=10'd7; end
        5'd3: begin rise=10'd25; fall=10'd13; end
        5'd4: begin rise=10'd35; fall=10'd21; end
        5'd5: begin rise=10'd48; fall=10'd30; end
        5'd6: begin rise=10'd60; fall=10'd41; end
        5'd7: begin rise=10'd72; fall=10'd52; end
        5'd8: begin rise=10'd120; fall=10'd64; end
        5'd9: begin rise=10'd216; fall=10'd105; end
        5'd10: begin rise=10'd270; fall=10'd195; end
        5'd11: begin rise=10'd300; fall=10'd250; end
        5'd12: begin rise=10'd328; fall=10'd280; end
        5'd13: begin rise=10'd356; fall=10'd308; end
        5'd14: begin rise=10'd384; fall=10'd336; end
        5'd15: begin rise=10'd440; fall=10'd364; end
        5'd16: begin rise=10'd495; fall=10'd416; end
        5'd17: begin rise=10'd550; fall=10'd470; end
        5'd18: begin rise=10'd605; fall=10'd525; end
        5'd19: begin rise=10'd660; fall=10'd580; end
        5'd20: begin rise=10'd1023; fall=10'd635; end
        default: begin rise=10'd0; fall=10'd0; end
      endcase
      next_level=current;
      if(current<20 && reading>=rise) next_level=current+1'b1;
      else if(current>0 && reading<fall) next_level=current-1'b1;
    end
endmodule
