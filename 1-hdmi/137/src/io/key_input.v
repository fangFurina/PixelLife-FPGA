`timescale 1ns/1ps
/*********************************************************************
 * key_input.v -- 45-S2 (R4+R5): 按键输入层 · 事件出口唯一
 *
 * 收进原 top.v 的 4 个 ax_debounce 实例(SW1/KEY2/KEY3/KEY4) + 事件整形,
 * 对外只出一组干净事件, top.v 不再直接碰消抖件。
 *
 * 79-a1-05: SW1(C8) 拨码已释放 —— 模式开关迁到红外遥控器 '#' 键,
 * mode_audio 由 top.v 的翻转 FF 产生, 本模块改为**输入**该电平;
 * SW1 的消抖件随之摘除。事件门口径不变: ~mode_audio 与
 * k2_press 同为 clk 域寄存器输出, 同拍判定无竞态。
 *
 * 对外接口(全部 clk 域):
 *   mode_audio       输入: 模式电平(0=图像 / 1=音频, top.v IR-'#' 翻转 FF)
 *   k2/k3/k4_press   丝印 KEY2(B2)/KEY3(B1)/KEY4(C1) 消抖按下沿(1 拍)
 *                    (顶层端口名 key1/key2/key4 与丝印错位, 本模块统一按丝印命名)
 *   k2_img_ev        图像模式 KEY2 切图事件 = R5 事件门: 消抖按下沿 & 非音频模式,
 *                    拉宽 8 拍(160ns)供 clk -> sd_card_clk 跨域采样(与 aud_track_next
 *                    同款惯例; 同频异源 20ns 单拍脉冲可能整拍落在目的沿之间被漏掉)。
 *
 * R5 行为变化(用户 2026-09-12 裁决): 取代旧「top 电平门 img_next_en +
 * sd_card_bmp 内部 u_next_db 二次消抖」后, "音频模式按住 KEY2 再拨回图像模式
 * 会触发一次切图"的遗留边缘行为消失 —— k2_press 沿在按下的那一拍已被消费
 * (音频模式走 aud_next_ev), 模式翻转不产生新沿, k2_img_ev 不再触发。
 *********************************************************************/
module key_input(
    input  wire clk,
    input  wire rst_n,
    input  wire mode_audio,     // 79-a1-05: 输入(top.v IR-'#' 翻转 FF); SW1 已释放
    input  wire key2_in,        // 丝印 KEY2 原始电平(顶层端口 key1)
    input  wire key3_in,        // 丝印 KEY3 原始电平(顶层端口 key2)
    input  wire key4_in,        // 丝印 KEY4 原始电平(顶层端口 key4)
    output wire k2_press,
    output wire k3_press,
    output wire k4_press,
    output wire k2_img_ev
);
    ax_debounce #(.N(20), .FREQ(50), .MAX_TIME(20)) u_db_key2(
        .clk(clk), .rst(~rst_n), .button_in(key2_in),
        .button_posedge(), .button_negedge(k2_press), .button_out());
    ax_debounce #(.N(20), .FREQ(50), .MAX_TIME(20)) u_db_key3(
        .clk(clk), .rst(~rst_n), .button_in(key3_in),
        .button_posedge(), .button_negedge(k3_press), .button_out());
    ax_debounce #(.N(20), .FREQ(50), .MAX_TIME(20)) u_db_key4(
        .clk(clk), .rst(~rst_n), .button_in(key4_in),
        .button_posedge(), .button_negedge(k4_press), .button_out());

    // R5 事件门: ~mode_audio 与 k2_press 同为 clk 域寄存器输出, 同拍判定无竞态;
    // 寄存一拍出 1 拍沿, 再按工程跨域惯例拉宽到 8 拍。
    reg       k2_img_edge;
    reg [3:0] ev_cnt;
    reg       k2_img_ev_r;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) k2_img_edge <= 1'b0;
        else        k2_img_edge <= ~mode_audio & k2_press;
    always @(posedge clk or negedge rst_n)
        if (!rst_n)              begin ev_cnt <= 4'd0; k2_img_ev_r <= 1'b0; end
        else if (k2_img_edge)    begin ev_cnt <= 4'd7; k2_img_ev_r <= 1'b1; end
        else if (ev_cnt != 4'd0) ev_cnt <= ev_cnt - 4'd1;
        else                     k2_img_ev_r <= 1'b0;
    assign k2_img_ev = k2_img_ev_r;
endmodule

// 129: shared 1ms enable; each key must be stable for 20..21ms.
// DB_MS is the minimum debounce time, supported range 1..30.
module local_board_keys #(parameter DB_MS=20, parameter KEY2_EN=0)(
 input wire clk,rst_n,key3_n,key4_n,allow,
 output wire next_event,mode_event,
 input wire key2_n,allow_tone,output wire tone_event
);
 localparam [4:0] DB_LIMIT=DB_MS;
 reg [15:0] ms_div;
 wire ms_tick=(ms_div==16'd49999);
 reg s31,s32,s41,s42,last3,last4,stable3,stable4,press3,press4;
 reg [4:0] quiet3,quiet4;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin s31<=0;s32<=0;s41<=0;s42<=0;end
  else begin s31<=key3_n;s32<=s31;s41<=key4_n;s42<=s41;end
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   ms_div<=0;last3<=0;last4<=0;stable3<=1;stable4<=1;
   quiet3<=0;quiet4<=0;press3<=0;press4<=0;
  end else begin
   if(ms_tick)ms_div<=0;else ms_div<=ms_div+1'b1;
   last3<=s32;last4<=s42;press3<=0;press4<=0;
   if(s32!=last3)quiet3<=0;
   else if(ms_tick)begin
    if(quiet3<DB_LIMIT)quiet3<=quiet3+1'b1;
    else begin stable3<=s32;press3<=stable3 && !s32;end
   end
   if(s42!=last4)quiet4<=0;
   else if(ms_tick)begin
    if(quiet4<DB_LIMIT)quiet4<=quiet4+1'b1;
    else begin stable4<=s42;press4<=stable4 && !s42;end
   end
  end
 end
 // 132: KEY2 shares the existing millisecond tick; one event per press.
 generate if(KEY2_EN)begin:g_key2
 reg s21,s22,last2,stable2,press2;reg [4:0] quiet2;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin s21<=0;s22<=0;last2<=0;stable2<=1;press2<=0;quiet2<=0;end
  else begin
   s21<=key2_n;s22<=s21;last2<=s22;press2<=0;
   if(s22!=last2)quiet2<=0;
   else if(ms_tick)begin
    if(quiet2<DB_LIMIT)quiet2<=quiet2+1'b1;
    else begin stable2<=s22;press2<=stable2 && !s22;end
   end
  end
 end
 assign tone_event=allow_tone && press2;
 end else begin:g_no_key2 assign tone_event=1'b0;end endgenerate
 assign next_event=allow && press3;
 assign mode_event=allow && press4 && !press3;
endmodule
