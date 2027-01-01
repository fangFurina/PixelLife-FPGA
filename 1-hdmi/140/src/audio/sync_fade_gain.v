`timescale 1ns/1ps
/*********************************************************************
 * sync_fade_gain.v -- 61-S1: 起播软启动(咔哒消除)
 *
 * 蓝本 = 003/49废物/src/audio/sync_fade_gain.v(49-S4 版, PC 单元 TB 已过、
 * 从未单独上板 -- 49 工程整体判否时陪葬), 本移植改两处:
 *   1) 头注释整段重写: 原文件头曾因"反引号"与"注释内星号加斜杠"两次触发
 *      TD 解析事故(前者被当编译器指令直接段错误, 后者提前闭合块注释使
 *      UTF-8 字节落入代码区报 HDL-8007)。本文件严禁出现这两类字符序列。
 *   2) 触发语义改为"wav_active 上升沿"(61 由 hdmi_audio_bridge 供 trig):
 *      从 wav_req 抬起到首个真样本, 中间隔着契约层 START_TH=384(约 8ms)
 *      加 3 拍取帧流水; 若按"源切换沿"触发, 2ms 静默加 2ms 淡入会在真声音
 *      到达之前跑完, 咔哒照旧 -- 且该缺陷 PC 单元 TB 看不出来(静默失效),
 *      所以 tb_hdmi_audio_bridge 的 FADE_EN=1 档(BRG3 组)在桥级核对
 *      "淡入窗覆盖首个真样本", 本单元 TB 的 FD6 用"样本先流动、trig 后到"
 *      序列核对同一性质。
 *
 * 形态(零 DSP): 触发后先静默 96 节拍(2ms, 不可闻), 再 4 级 x 24 节拍斜坡
 * 淡入(符号扩展拼接, 4 到 0)。切换前的预斜坡在纯组合单级里不可得(触发即
 * 切换), 故用"短静默 + 淡入"标准手法替代双向斜坡; 2ms 缺口远低于可闻阈,
 * 而咔哒声可闻, 取舍成立。
 *
 * 接口契约:
 *   - a48_strobe: 全链唯一 48kHz 节拍(与 ACR 6144/40000 同源, 从动消费,
 *     本级不产生不丢节拍); 斜坡只在该拍推进。
 *   - trig: 1 拍脉冲。wav_active 带欠载滞回, 欠载恢复也会再触发(想要的
 *     行为: 每次欠载缺口一并软启动)。
 *   - 数据通路纯组合 0 拍延迟: out = f(in, ramp)。寄存一级会把样本相对
 *     hs/vs 推后一拍, 有跨数据岛包边界风险(照 41-S4 audio_volume 纪律)。
 *   - FADE_EN=0: out 与 in 逐位恒等(参数分支常量折叠, 零贡献逃生口)。
 *   - 停止方向不归本级管: 编码器在无满组时 ptype=0 停发采样包, sink 侧
 *     保持(hdmi_av_encoder.v:100), 预期不咔。
 *********************************************************************/
module sync_fade_gain #(
  parameter THEME_SOFT = 0,
  parameter VOLUME_EN = 0,
  parameter FADE_EN = 1,
  parameter GAIN_DSP = 0,
  parameter VOLUME_75 = 0
)(
  input wire soft_enable,soft_run,
  input  wire        clk_pixel,
  input  wire        rst_n,
  input wire [1:0] volume_shift,input wire volume_mute,
  input  wire        a48_strobe,     // 斜坡按唯一 48kHz 节拍推进
  input  wire        trig,           // 软启动触发(1 拍脉冲)
  input  wire        in_valid,
  input  wire signed [15:0] in_l,
  input  wire signed [15:0] in_r,
  output wire        out_valid,
  output wire signed [15:0] out_l,
  output wire signed [15:0] out_r
);
  localparam [6:0]  BLANK_LAST = 7'd95;   // 静默 96 节拍(2ms)
  localparam [2:0]  RAMP_TOP   = 3'd4;    // 斜坡级数(0=满幅, 4=最轻)
  localparam [4:0]  LEVEL_LAST = 5'd23;   // 每级 24 节拍

  reg [6:0] blank_cnt;
  reg       in_blank;
  reg [2:0] ramp;      // ★61 勘误: 须 3bit -- 49 版为 reg[1:0] + RAMP_TOP=2'd4,
                       //   2bit 装不下 4 回绕成 0, 斜坡从未离开满幅档 = 死代码
                       //   (静默后直接跳回满幅, 咔哒只是推迟 2ms 并未消除);
                       //   49 的 TB 期望模型引用 ramp 本身做键值, 自我一致故全绿
                       //   (真空洞 TB)。61 的 TB 改用"节拍计数独立模型"核对。
  reg [4:0] lvl_cnt;

  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin
      in_blank  <= 1'b0;
      blank_cnt <= 7'd0;
      ramp      <= 3'd0;
      lvl_cnt   <= 5'd0;
    end else begin
      if (trig) begin
        in_blank  <= 1'b1;
        blank_cnt <= 7'd0;
        ramp      <= RAMP_TOP;
        lvl_cnt   <= 5'd0;
      end else if (a48_strobe) begin
        if (in_blank) begin
          if (blank_cnt == BLANK_LAST) in_blank <= 1'b0;
          else blank_cnt <= blank_cnt + 7'd1;
        end else if (ramp != 3'd0) begin
          if (lvl_cnt == LEVEL_LAST) begin
            ramp    <= ramp - 3'd1;
            lvl_cnt <= 5'd0;
          end else lvl_cnt <= lvl_cnt + 5'd1;
        end
      end
    end
  end

  // Q7 envelope:128 steps *32 samples =4096 samples (85.33ms).
  // No sample clock or multiplier is added; the existing gain DSP is reused.
  reg [7:0] envelope;
  reg [4:0] soft_count;
  always @(posedge clk_pixel or negedge rst_n) begin
    if(!rst_n)begin envelope<=0;soft_count<=0;end
    else if(THEME_SOFT==0 || !soft_enable)begin envelope<=0;soft_count<=0;end
    else if(a48_strobe)begin
      soft_count<=soft_count+1'b1;
      if(soft_count==31)begin
        if(soft_run && envelope<128)envelope<=envelope+1'b1;
        else if(!soft_run && envelope!=0)envelope<=envelope-1'b1;
      end
    end
  end
  wire soft_active=THEME_SOFT && soft_enable;
  wire [7:0] soft_coefficient=(VOLUME_75 && VOLUME_EN && volume_shift==3) ?
      (envelope-(envelope>>2)):(envelope>>(VOLUME_EN ? volume_shift:2'd0));
  // ramp is reachable0..4 and volume_shift<=3: sum<=7, no high barrel stage.
  wire [2:0] shift=(FADE_EN==0 ? 3'd0:ramp)+(VOLUME_EN==0 ? 3'd0:{1'b0,volume_shift});
  wire blank=(!soft_active && FADE_EN!=0 && (in_blank || trig)) || (VOLUME_EN!=0 && volume_mute);
  assign out_valid=in_valid;
  generate if(GAIN_DSP)begin:g_gain_dsp
    // Q7 power-of-two coefficient gives the same signed floor as >>>.
    // All DSP registers bypassed: valid and data retain zero-cycle latency.
    // Factor theme/legacy envelope before volume mapping: one Q7 gain path.
    // Legacy base is128,64,32,16,8 so b-b/4 equals96>>ramp exactly.
    wire [7:0] base_gain=soft_active ? envelope:(8'd128 >> (FADE_EN==0 ? 3'd0:ramp));
    wire [7:0] gain_q7=(VOLUME_75 && VOLUME_EN && volume_shift==3) ?
       (base_gain-(base_gain>>2)):(base_gain>>(VOLUME_EN ? volume_shift:2'd0));
    wire [17:0] coefficient={10'd0,gain_q7};
    wire [35:0] product_l,product_r;
    EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("DISABLE"),.MODE("MULT18X18C")) gain_l(
      .a({{2{in_l[15]}},in_l}),.b(coefficient),.p(product_l),.signeda(1'b1),.signedb(1'b0),
      .acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
      .rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk_pixel),.acout(),.bcout());
    assign out_l=blank ? 16'sd0:product_l[22:7];
    EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("DISABLE"),.MODE("MULT18X18C")) gain_r(
      .a({{2{in_r[15]}},in_r}),.b(coefficient),.p(product_r),.signeda(1'b1),.signedb(1'b0),
      .acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
      .rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk_pixel),.acout(),.bcout());
    assign out_r=blank ? 16'sd0:product_r[22:7];
  end else begin:g_gain_lut
  wire signed [17:0] ql=in_l,qr=in_r;
  wire signed [17:0] triple_l=(ql<<<1)+ql,triple_r=(qr<<<1)+qr;
  wire [2:0] quarter_shift=3'd2+(FADE_EN==0 ? 3'd0:ramp);
  assign out_l=blank ? 16'sd0:(VOLUME_75 && VOLUME_EN && volume_shift==3) ? (triple_l>>>quarter_shift):(in_l>>>shift);
  assign out_r=blank ? 16'sd0:(VOLUME_75 && VOLUME_EN && volume_shift==3) ? (triple_r>>>quarter_shift):(in_r>>>shift);
  end endgenerate
endmodule

module theme_audio_tail(input wire clk,rst_n,scene,frame_tg,cancel,output wire scene_hold);
  reg f1,f2,fh,held;reg [2:0] frames;
  assign scene_hold=scene || held;
  always @(posedge clk or negedge rst_n)begin
    if(!rst_n)begin f1<=0;f2<=0;fh<=0;held<=0;frames<=0;end
    else begin
      f1<=frame_tg;f2<=f1;fh<=f2;
      if(cancel)begin held<=0;frames<=0;end
      else if(scene)begin held<=1;frames<=0;end
      else if(held && f2!=fh)begin
        if(frames==6)begin held<=0;frames<=0;end
        else frames<=frames+1'b1;
      end
    end
  end
endmodule
