`timescale 1ns/1ps
/*********************************************************************
 * pcm_ui_synth.v -- 91: 菜单 UI 音效合成器(共享振荡器; 替换 52-S1 切图双哔)
 *
 * 职责: 菜单事件 -> 短合成音, 经桥的 act 窗口覆盖通路出 HDMI:
 *   - 选择(焦点实际变化): 750Hz / 35ms, 轻短快衰
 *   - 确认(进主题):       750Hz 46ms + 4ms 静隙 + 1125Hz 68ms(第二声稍长)
 *
 * ★与生成器逐位同构(试听/oracle = _script_logs/gen_ui_synth_audition_91.py):
 *   同 sine16 表 / 同 20 位相位累加器(750Hz=INC 16384、1125Hz=INC 24576,
 *   48000*INC/2^20 恰整数零误差) / 同分段移位包络(算术右移, 每 +1 = -6dB)
 *   / 每段起点相位清零、每 a48_strobe 先出样本后推进(首样本恒 table[0]=0,
 *   天然无开机爆音)。左右声同样本; 无乘法器、无波形 ROM(case 表+移位)。
 *
 * 接口契约:
 *   - a48_strobe: 全链路唯一 48kHz 节拍(= tone_strobe, 从动消费; 与
 *     audio_src_mux / pcm_contract_adapter / hdmi_audio_bridge 文件头同文
 *     不变量)。空闲时相位/位置/包络全部保持, 只清不漂。
 *   - ev_sel_tg / ev_ok_tg: SD 域(u_ctrl) toggle 电平。★单拍脉冲不可直入
 *     2FF —— 本模块用 toggle + 3FF(2 级同步 + 1 级沿历史)的安全形态。
 *     同步窗内的多次快速翻转会合并为一次沿 = "响应最新、不排队"的预期
 *     语义(任何检测到的沿都从段头重开 = 播的必是最新事件)。
 *   - cancel(= 桥内 wav_req): 按 4 进动态/模式播放的音乐接管 -> 掐灭在响
 *     窗口并吞掉未决沿(启动判据带 !cancel, 沿历史逐拍直追同步值)。
 *     回菜单/无效按键不发事件, 无补响旧事件。
 *   - 优先级: 确认 > 选择; 确认窗口(含静隙)不被后续选择打断/覆盖;
 *     在播重触发 = 段头重开。
 *   - act: 窗口电平(含静隙; 桥内直通原始 tone_strobe 出声——菜单期契约层
 *     无节拍, 这是必要条件, 见桥 g_blip 块注释); 静隙样本恒 0。
 *
 * 定稿常数(2026-10-03 a1_02 响度修正; 单源=_script_logs/gen_ui_synth_final_91.py):
 *   选择=T4 亮长 900Hz/60ms(91_a3_02 板验拍板: 750Hz 后半段发哑->升音高); 确认 750->1125Hz 不变。
 *   (a1_02 起)峰值都=30000(a1_01 的 7500/15000 板上听感过轻, 用户令提响;
 *   选择 +12dB/确认 +6dB; 两种反馈靠时长区分)。<<6 打包后 = -12.8dBFS,
 *   与旧双哔峰值同响(板上已证可闻), 但保留渐入/衰减故听感更柔。
 *********************************************************************/
module pcm_ui_synth_ref(
  input  wire        clk_pixel,
  input  wire        rst_n,          // video 域复位(= rst_pix_n)
  input  wire        a48_strobe,     // 唯一 48kHz 节拍(从动消费)
  input  wire        ev_sel_tg,      // SD 域 toggle: 菜单焦点实际变化
  input  wire        ev_ok_tg,       // SD 域 toggle: 菜单确认进主题
  input  wire        cancel,         // 音乐接管(wav_req) = 掐灭+吞未决事件
  output wire        act,            // 音效窗口电平(含静隙)
  output wire signed [15:0] sample_l,
  output wire signed [15:0] sample_r
);
  // 定宽 localparam(勿对 parameter 做位选择/表达式截宽 —— TD elaborate 坑)
  localparam [19:0] INC_SEL = 20'd19661;   // 900.003Hz @48kHz(91_a3_02: T4 亮长拍板, 包络不动)
  localparam [19:0] INC_OK1 = 20'd16384;   // 750 Hz @48kHz(确认首段独立常数: a3_02 起与选择解耦——曾共用 INC_SEL, 选择改 900Hz 被 oracle TB 逮住)
  localparam [19:0] INC_OK2 = 20'd24576;   // 1125 Hz @48kHz
  localparam [12:0] SEL_LAST = 13'd2879;   // 段长-1: 2880(60ms, 选择_C3 定稿)
  localparam [12:0] OK1_LAST = 13'd2207;   // 2208(46ms)
  localparam [12:0] GAP_LAST = 13'd191;    // 192(4ms 静隙)
  localparam [12:0] OK2_LAST = 13'd3263;   // 3264(68ms)

  localparam [2:0] S_IDLE=3'd0, S_SEL=3'd1, S_OK1=3'd2, S_GAP=3'd3, S_OK2=3'd4;

  function signed [15:0] sine16;
    input [3:0] k;
    case (k)
      4'd0:  sine16 = 16'sd0;      4'd1:  sine16 = 16'sd11480;
      4'd2:  sine16 = 16'sd21213;  4'd3:  sine16 = 16'sd27717;
      4'd4:  sine16 = 16'sd30000;  4'd5:  sine16 = 16'sd27717;
      4'd6:  sine16 = 16'sd21213;  4'd7:  sine16 = 16'sd11480;
      4'd8:  sine16 = 16'sd0;      4'd9:  sine16 = -16'sd11480;
      4'd10: sine16 = -16'sd21213; 4'd11: sine16 = -16'sd27717;
      4'd12: sine16 = -16'sd30000; 4'd13: sine16 = -16'sd27717;
      4'd14: sine16 = -16'sd21213; default: sine16 = -16'sd11480;
    endcase
  endfunction

  // 分段移位包络(算术右移; 负数 floor 与生成器 Python >> 一致)
  function signed [15:0] shift_amp;
    input signed [15:0] s; input [2:0] k;
    shift_amp = s >>> k;
  endfunction

  // ---- 事件 CDC: 3FF(2 同步 + 1 沿历史); 沿 = 同步值 != 历史 ----
  reg sel_s1, sel_s2, sel_h, ok_s1, ok_s2, ok_h;
  reg [2:0]  state;
  reg [12:0] pos;
  reg [19:0] phase;

  wire ev_ok     = (ok_s2  != ok_h)  && !cancel;
  wire ev_sel    = (sel_s2 != sel_h) && !cancel;
  wire ev_sel_go = ev_sel && ((state==S_IDLE) || (state==S_SEL));  // 确认窗口不被选择打断

  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin
      sel_s1<=1'b0; sel_s2<=1'b0; sel_h<=1'b0;
      ok_s1<=1'b0;  ok_s2<=1'b0;  ok_h<=1'b0;
      state<=S_IDLE; pos<=13'd0; phase<=20'd0;
    end else begin
      sel_s1 <= ev_sel_tg; sel_s2 <= sel_s1; sel_h <= sel_s2;
      ok_s1  <= ev_ok_tg;  ok_s2  <= ok_s1;  ok_h  <= ok_s2;
      if (cancel) begin
        state <= S_IDLE;                       // 音乐接管: 掐灭+吞未决沿
      end else if (ev_ok) begin
        state <= S_OK1; pos <= 13'd0; phase <= 20'd0;   // 确认: 替换一切在播
      end else if (ev_sel_go) begin
        state <= S_SEL; pos <= 13'd0; phase <= 20'd0;   // 选择: 空闲/选择在播时(重)开
      end else if (a48_strobe && (state != S_IDLE)) begin
        case (state)
          S_SEL: begin phase <= phase + INC_SEL; pos <= pos + 13'd1;
                       if (pos == SEL_LAST) state <= S_IDLE; end
          S_OK1: begin phase <= phase + INC_OK1; pos <= pos + 13'd1;
                       if (pos == OK1_LAST) begin state <= S_GAP; pos <= 13'd0; end end
          S_GAP: begin pos <= pos + 13'd1;      // 静隙: 相位冻结
                       if (pos == GAP_LAST) begin state <= S_OK2; pos <= 13'd0; phase <= 20'd0; end end
          S_OK2: begin phase <= phase + INC_OK2; pos <= pos + 13'd1;
                       if (pos == OK2_LAST) state <= S_IDLE; end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

  // ---- 包络调度(阈值表: 最后一个 <= pos 的档位生效; 与生成器 SEG_* 一致) ----
  // a1_02 响度修正: 峰 k=0 -> 30000(<<6 打包后 -12.8dBFS; 阈值骨架不变)
  wire [2:0] k_sel = (pos<13'd144)  ? 3'd2 : (pos<13'd432)  ? 3'd1 :
                     (pos<13'd1152) ? 3'd0 : (pos<13'd2016) ? 3'd1 : 3'd2;
  wire [2:0] k_ok1 = (pos<13'd144)  ? 3'd2 : (pos<13'd288)  ? 3'd1 :
                     (pos<13'd768)  ? 3'd0 : (pos<13'd1152) ? 3'd1 : 3'd2;
  wire [2:0] k_ok2 = (pos<13'd144)  ? 3'd2 : (pos<13'd288)  ? 3'd1 :
                     (pos<13'd960)  ? 3'd0 : (pos<13'd1472) ? 3'd1 :
                     (pos<13'd2048) ? 3'd2 : 3'd3;
  wire [2:0] k_eff = (state==S_SEL) ? k_sel : (state==S_OK1) ? k_ok1 : k_ok2;

  wire signed [15:0] tone_env = shift_amp(sine16(phase[19:16]), k_eff);

  assign act      = (state != S_IDLE);
  assign sample_l = (state==S_GAP) ? 16'sd0 : tone_env;
  assign sample_r = sample_l;
endmodule
