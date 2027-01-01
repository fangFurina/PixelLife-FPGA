`timescale 1ns/1ps
/*********************************************************************
 * hdmi_audio_bridge.v -- 46-S2: HDMI 音频桥接层(讲义 media_hdmi_audio_bridge 对位)
 *
 * 把 45 定稿散在 top.v 的音频接线(≈95 行)收进一层, 与 45-S3 对按键层做的
 * (key_input + key_route + top 只剩接线)完全同构。对内:
 *   hdmi_test_tone(唯一 48kHz 节拍源) + audio_fifo_cdc(跨域缓冲) +
 *   mode_audio/play_toggle/tone_en_3s 的 video 域 2FF + audio_src_mux(纯源选择)
 *   + pcm_contract_adapter(契约层) + 频谱/波形丝带探针(39 P1 口径)。
 * 对外(见端口): 输入 = 模式/按键源域电平 + WAV FIFO 写侧; 输出 = 编码器侧
 * enc_*、正式探针 tap_* / tap_idle / mode_audio_v、观测 obs_*。
 *
 * ★ 探针正式化(39 D14-S1 P1 口径, 表达式逐字保持):
 *     tap_idle = mode_audio_v & ~play_toggle_v   (音频模式但未播放)
 *     tap_stb  = enc_strobe | (tap_idle & tone_strobe)   -- 空闲补同源节拍
 *     tap_l/r  = tap_idle ? 0 : enc_l/r                  -- 空闲补零样本
 *   非空闲时 tap_* === enc_*(tb B6 断言); 显示链(spectrum/wave/band_energy)
 *   一律改吃 tap_*, 不再感知音频链内部。
 *
 * ★ 观测: obs_wav_active/obs_started/obs_underrun 为 video 域输出, 由顶层
 *   2FF 进 clk 域后接 uart_status_reporter 的 AU=/U= 字段(43 纪律: 只追加)。
 *
 * ★ 本层不产生节拍: tone_strobe 是全链路唯一 48kHz 节拍, 与 ACR 6144/40000
 *   严格同源(不变量, 见 pcm_contract_adapter 文件头)。
 *
 * 52-S1: + pcm_switch_blip 切图音效(讲义 §2.7 blip 对位, generate-if
 *   BLIP_EN 门控): media_id(sd 域图号, 本层 2FF)变化触发 1500Hz 双哔
 *   (200ms+60ms 静+200ms, 参数在 blip 模块内), 窗口内覆盖契约层出口;
 *   gate=wav_req(WAV 播放中封锁, WAV 优先)。
 *   BLIP_EN=0 时该块结构性不存在(else 直通, 50-S1 零贡献口径)。
 * 52-S3/S3b 的 legacy 扫描音效(合成版/素材 ROM 版)已按用户裁决**撤销**
 *   (板级听感"不自然"+ 素材 ROM 占 8 块 BRAM32K 性价比低); 淡入淡出档
 *   双哔保留原样。若重启该功能, 素材 ROM 方案与判定表见
 *   run_td/52-S3b_交付记录.md 与 _script_logs/wav_tools/gen_scan_rom.py。
 * 61-S1: 起播软启动(咔哒消除) -- blip 覆盖出口改走中间线 mix_*, 末级新增
 *   sync_fade_gain(蓝本 003/49废物 同名件), enc_* 由它驱动。触发 =
 *   ctr_wav_active 上升沿(**不是 wav_req**: 契约层 START_TH=384 约 8ms 加
 *   3 拍取帧流水, 按源切换沿触发会让 2ms 静默+2ms 淡入在真声音到达之前
 *   跑完, 静默失效且 PC 单元 TB 看不出 -- 见 sync_fade_gain.v 文件头)。
 *   FADE_EN=0 时逐位直通(货架零贡献); BRG 回归组默认 0(B4 的 tap===enc
 *   逐位不变量保持), BRG3 组以 GFADE_EN=1 核对桥级淡入窗。
 *********************************************************************/
module hdmi_audio_bridge #(
  parameter THEME_SOFT = 0,
  parameter BOOT_EN = 0,
  parameter VOLUME_EN = 0,
  parameter BLIP_EN = 0,              // 52-S1: 0=货架直通(零贡献) / 1=切图音效点亮
  parameter FADE_EN = 1,              // 61-S1: 0=bypass / 1=soft start
  parameter TONE_PRIORITY = 0,
  parameter FOCUS_UI_EN = 0,
  parameter THEME_EN = 0,
  parameter GAIN_DSP = 0,
  parameter VOLUME_75 = 0,
  parameter INK_AUDIO = 0
)(
  input wire soft_run,soft_bypass,
  input wire ink_menu,input wire [7:0] ink_age,
  input wire boot_active,input wire [31:0] boot_pcm,output wire boot_tick,
  input wire [1:0] volume_shift,input wire volume_mute,volume_changed,
  output wire volume_safe,
  input  wire        clk_pixel,        // video_clk: 音频主域
  input  wire        rst_pix_n,        // video 域复位
  input  wire        wr_clk,           // sd_card_clk: FIFO 写侧
  input  wire        rst_n,            // 全局复位(audio_fifo_cdc.rst = ~rst_n)
  // 模式/按键(源域电平, 本层内 2FF 进 video 域)
  input  wire        mode_audio,       // key_input 消抖电平
  input  wire        play_toggle,      // aud_play_toggle(key_route 电平)
  input  wire        theme_play,
  input  wire        tone_en_3s,       // 3s 测试音窗口(key_route 输出)
  input  wire        ui_sel_tg,        // 91: 菜单焦点事件 toggle(sd 域电平, g_blip 内 3FF)
  input wire focus_ui,focus_flush,focus_sel_tg,focus_ok_tg,
  input  wire        ui_ok_tg,         // 91: 菜单确认事件 toggle(sd 域电平, g_blip 内 3FF)
  // WAV FIFO 写侧(sd_card_clk 域直通)
  input  wire [31:0] wav_wr_data,
  input  wire        wav_wr_en,
  output wire        wav_afull,
  // 音频出口(接 hdmi_av_encoder)
  output wire        enc_strobe,
  output wire signed [15:0] enc_l,
  output wire signed [15:0] enc_r,
  output wire        test_tone_active, // pixel-domain source selection, no new CDC
  output wire        aud_boost,        // 52-S3: blip 窗口电平(单源响度旗, 编码器→打包位移)
  // 频谱/波形丝带探针(正式端口, 39 P1 口径)
  output wire        tap_stb,
  output wire signed [15:0] tap_l,
  output wire signed [15:0] tap_r,
  output wire        tap_idle,
  output wire        poem_sample_valid, // exactly one pulse per consumed WAV PCM frame
  output wire        poem_playing,
  // video 域模式电平(显示链: spectrum/wave 的 mode_audio、字幕/频谱开关)
  output wire        mode_audio_v,
  // 观测(video 域; 顶层 2FF 进 clk 域后接串口)
  output wire        obs_wav_active,
  output wire        obs_started,
  output wire [15:0] obs_underrun
);

  // ---- 源层: 48kHz 双声道测试音(自由跑, 唯一节拍源) ----
  wire                tone_strobe;
  assign boot_tick=tone_strobe;
  wire boot_selected=BOOT_EN && boot_active;
  wire signed [15:0]  tone_l, tone_r;
  hdmi_test_tone u_tone(
    .clk                        (clk_pixel   ),
    .rst_n                      (rst_pix_n   ),
    .sample_strobe              (tone_strobe ),
    .sample_l                   (tone_l      ),
    .sample_r                   (tone_r      )
  );

  // ---- 跨域缓冲: 写=sd_card_clk(播放器) / 读=video_clk ----
  wire        fifo_re, fifo_empty;
  wire [8:0]  fifo_used;
  wire [31:0] fifo_dout;
  audio_fifo_cdc u_aud_fifo(
    .wr_clk                     (wr_clk      ),
    .rd_clk                     (clk_pixel   ),
    .rst                        (~rst_n || (FOCUS_UI_EN && focus_flush)),
    .wr_data                    (wav_wr_data ),
    .wr_en                      (wav_wr_en   ),
    .wr_full                    (            ),
    .wr_afull                   (wav_afull   ),
    .wr_used                    (            ),
    .rd_en                      (fifo_re     ),
    .rd_data                    (fifo_dout   ),
    .rd_empty                   (fifo_empty  ),
    .rd_used                    (fifo_used   )
  );

  // ---- 模式/播放/音乐开关: 源域 -> video 域 2FF(与 45 定稿逐拍一致) ----
  reg ma_v1, ma_v2, pt_v1, pt_v2, au_sync1, au_sync2;
  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin ma_v1 <= 1'b0; ma_v2 <= 1'b0; pt_v1 <= 1'b0; pt_v2 <= 1'b0; end
    else begin ma_v1 <= mode_audio;      ma_v2 <= ma_v1;
               pt_v1 <= play_toggle;     pt_v2 <= pt_v1; end
  end
  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin au_sync1 <= 1'b0; au_sync2 <= 1'b0; end
    else begin au_sync1 <= tone_en_3s; au_sync2 <= au_sync1; end
  end
  wire tone_en = au_sync2;              // video 域有效音乐开关
  reg theme_v1, theme_v2;
  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin theme_v1<=0; theme_v2<=0; end
    else begin theme_v1<=THEME_EN ? theme_play : 1'b0; theme_v2<=theme_v1; end
  end
  wire wav_req = (ma_v2 & pt_v2) | theme_v2;

  // ---- 源选择层 + 契约层(46-S1 拆分, 接口契约见两文件头) ----
  wire        sel_valid, wav_valid, wav_rd;
  wire signed [15:0] sel_l, sel_r, wav_l, wav_r;
  audio_src_mux u_mux(
    .sel_wav                    (wav_req    ),
    .tone_en                    (tone_en    ),
    .tone_l                     (tone_l     ),
    .tone_r                     (tone_r     ),
    .wav_valid                  (wav_valid  ),
    .wav_l                      (wav_l      ),
    .wav_r                      (wav_r      ),
    .wav_rd                     (wav_rd     ),
    .fifo_re                    (fifo_re    ),
    .valid                      (sel_valid  ),
    .l                          (sel_l      ),
    .r                          (sel_r      )
  );
  wire        ctr_wav_active, ctr_started;
  wire [15:0] ctr_underrun;
  wire signed [15:0] ctr_l, ctr_r;    // 契约层出口(blip 覆盖前; 52-S1 起改接内部线)
  wire        ctr_strobe;             // 契约层节拍出口(图像模式被 sel_valid 压 0)
  pcm_contract_adapter u_ctr(
    .clk_pixel                  (clk_pixel     ),
    .rst_n                      (rst_pix_n     ),
    .a48_strobe                 (tone_strobe   ),
    .sel_wav                    (wav_req       ),
    .sel_valid                  (sel_valid     ),
    .sel_l                      (sel_l         ),
    .sel_r                      (sel_r         ),
    .wav_rd                     (wav_rd        ),
    .fifo_dout                  (fifo_dout     ),
    .fifo_empty                 (fifo_empty    ),
    .fifo_used                  (fifo_used     ),
    .wav_valid                  (wav_valid     ),
    .wav_l                      (wav_l         ),
    .wav_r                      (wav_r         ),
    .enc_strobe                 (ctr_strobe    ),
    .enc_l                      (ctr_l         ),
    .enc_r                      (ctr_r         ),
    .wav_active                 (ctr_wav_active),
    .started                    (ctr_started   ),
    .underrun_cnt               (ctr_underrun  )
);

  // ---- 91: 菜单 UI 音效(generate-if 门控, BLIP_EN=0 时本块结构性不存在;
  //      替换 52-S1 切图双哔——pcm_switch_blip 已退役) ----
  // 事件(u_ctrl 的 SD 域 toggle)进 pcm_ui_synth 的 3FF; 窗口内以合成样本
  // 覆盖契约层出口。★节拍必须一并覆盖: 菜单/图像模式 enc_strobe 被
  // sel_valid 压 0, 编码器收不到样就发不出包 —— 窗口内直通原始 tone_strobe,
  // 编码器收到一段真实样本突发, 窗毕(act=0)自然回契约层(菜单期即静默)。
  // cancel = wav_req: WAV 接管(按4进动态/模式播放)时掐灭+吞未决事件。
  // 61-S1: 覆盖出口走中间线 mix_*(软启动级在它之后), enc_* 由末级
  //   sync_fade_gain 驱动; tap_* 仍取 enc_* 且 UI 窗口强制零样本(菜单音效
  //   不得触发主题波形显示, 91 用户令)。
  wire ui_act_w;
  wire ink_sound;
  wire signed [15:0] ink_sample;
  generate if(INK_AUDIO) begin : g_ink
    menu_ink_pcm opening(.clk(clk_pixel),.rst_n(rst_pix_n),.sample_tick(tone_strobe),
      .enable(ink_menu && !wav_req),.age(ink_age),.active(ink_sound),.sample(ink_sample));
  end else begin : g_no_ink
    assign ink_sound=1'b0;
    assign ink_sample=16'sd0;
  end endgenerate
  wire        mix_strobe;
  wire signed [15:0] mix_l, mix_r;
  generate
    if (BLIP_EN != 0) begin : g_blip
      wire signed [15:0] ui_l, ui_r;
      pcm_ui_synth #(.FOCUS_EN(FOCUS_UI_EN)) u_ui_synth(
        .clk_pixel                  (clk_pixel   ),
        .rst_n                      (rst_pix_n   ),
        .a48_strobe                 (tone_strobe ),
        .focus_sel_tg(focus_sel_tg),.focus_ok_tg(focus_ok_tg),
        .ev_sel_tg                  (ui_sel_tg   ),
        .ev_ok_tg                   (ui_ok_tg    ),
        .cancel                     (wav_req && !(FOCUS_UI_EN && focus_ui)),
        .act                        (ui_act_w    ),
        .sample_l                   (ui_l        ),
        .sample_r                   (ui_r        )
      );
      // 91_a3 静默流(用户令: 菜单静默期持续按 48kHz 节拍送零样本, 使采样包与
      // ACR 常开、接收端不进静音/失锁 —— d1 诊断假设的修复方向):
      //   菜单/UI 使用 tone_strobe; WAV 使用同源三拍流水 ctr_strobe;
      //   非 UI 且被选源无样本(sel_valid=0: 菜单静默/起播阈值前)时补零;
      //   ★门控必须用 sel_valid 而非 ctr_wav_active —— 测试音不走契约层
      //   active(只反映 WAV), 首版门错把测试音也压零(B2 逮住);
      //   UI 窗照旧覆盖; WAV 起播切换沿由 61-S1 软启动(ctr_wav_active 上升
      //   沿触发 2ms 静默+2ms 淡入)自然掩蔽, 停播方向零样本流无缝接管。
      // ★91_a3_02 勘误(a3_01 板验 WAV 静音回填): 契约层输出是"节拍后第 3 拍的
      // 1 拍脉冲对"(out_en/w_l 与 s3 精确对齐, 见其文件头拍序契约)。首版把消费
      // 节拍恒改 tone_strobe(第 0 拍) -> 每帧都踩在 sel_valid=0 上 -> WAV 全零
      // (菜单音效无恙: UI 样本组合直出无流水偏差; 板验逮住)。
      // 修正 = 分流: WAV 消费保持 ctr_strobe(=s3, 拍 3 对齐原语义逐位不变);
      // UI 窗/静默流/测试音走 tone_strobe(零样本流维持采样包+ACR 常开)。
      assign mix_strobe = (ui_act_w | ink_sound | ~wav_req) ? tone_strobe : ctr_strobe;
      assign mix_l      = ui_act_w ? ui_l : ink_sound ? ink_sample:(sel_valid ? ctr_l : 16'sd0);
      assign mix_r      = ui_act_w ? ui_r : ink_sound ? ink_sample:(sel_valid ? ctr_r : 16'sd0);
      // 91: UI 音效不走 packets 单源增强(BLIP_BOOST=0 生产默认保持; 防意外放大)
      assign aud_boost  = 1'b0;
    end else begin : g_blip
      assign mix_strobe = ctr_strobe;
      assign mix_l      = ctr_l;
      assign mix_r      = ctr_r;
      assign aud_boost  = 1'b0;
      assign ui_act_w   = 1'b0;
    end
  endgenerate

  // ---- 61-S1: 起播软启动(末级, 数据通路纯组合 0 拍延迟) ----
  // 触发 = ctr_wav_active 上升沿(1 拍脉冲)。wav_active 带欠载滞回, 欠载
  // 恢复也会再触发(想要的行为: 每次欠载缺口一并软启动); 停止方向不需要
  // 处理(编码器无满组时 ptype=0 停发采样包, sink 侧保持)。
  reg wa_d;
  always @(posedge clk_pixel or negedge rst_n)
    if (!rst_n) wa_d <= 1'b0;
    else        wa_d <= ctr_wav_active;
  wire        fade_trig = ctr_wav_active & ~wa_d;
  wire        enc_strobe_f;
  wire signed [15:0] enc_l_f, enc_r_f;
  wire signed [15:0] fade_raw_l=boot_selected ? boot_pcm[15:0]:(TONE_PRIORITY && tone_en) ? tone_l:mix_l;
  wire signed [15:0] fade_raw_r=boot_selected ? boot_pcm[31:16]:(TONE_PRIORITY && tone_en) ? tone_r:mix_r;
  assign test_tone_active = tone_en && !boot_selected;
  wire selected_strobe=boot_selected ? tone_strobe:mix_strobe;
  wire fade_in_valid,analysis_ui;wire signed [15:0] fade_in_l,fade_in_r;
  generate if(FOCUS_UI_EN)begin:g_focus_mix
    reg valid_q,ui_q;reg signed [15:0] l_q,r_q;
    always @(posedge clk_pixel or negedge rst_pix_n)
      if(!rst_pix_n)begin valid_q<=0;ui_q<=0;l_q<=0;r_q<=0;end
      else begin valid_q<=selected_strobe;ui_q<=ui_act_w || ink_sound;l_q<=fade_raw_l;r_q<=fade_raw_r;end
    assign fade_in_valid=valid_q;assign fade_in_l=l_q;assign fade_in_r=r_q;assign analysis_ui=ui_q;
  end else begin:g_focus_mix
    assign fade_in_valid=selected_strobe;assign fade_in_l=fade_raw_l;assign fade_in_r=fade_raw_r;assign analysis_ui=ui_act_w;
  end endgenerate
  assign volume_safe=~fade_in_valid;
  sync_fade_gain #(.THEME_SOFT(THEME_SOFT),.FADE_EN(FADE_EN),.VOLUME_EN(VOLUME_EN),.GAIN_DSP(GAIN_DSP),.VOLUME_75(VOLUME_75)) u_fade(.soft_enable(THEME_SOFT && theme_v2 && ctr_wav_active && !soft_bypass && !boot_selected),.soft_run(soft_run),.volume_shift(volume_shift),.volume_mute(volume_mute),
    .clk_pixel                  (clk_pixel   ),
    .rst_n                      (rst_pix_n   ),
    .a48_strobe                 (tone_strobe ),
    .trig                       (fade_trig | (VOLUME_EN && volume_changed)),
    .in_valid                   (fade_in_valid  ),
    .in_l                       (fade_in_l),
    .in_r                       (fade_in_r),
    .out_valid                  (enc_strobe_f),
    .out_l                      (enc_l_f     ),
    .out_r                      (enc_r_f     )
  );
  assign enc_strobe = enc_strobe_f;
  assign enc_l      = enc_l_f;
  assign enc_r      = enc_r_f;

  wire tap_stb_raw;wire signed [15:0] tap_l_raw,tap_r_raw;
  // ---- 探针正式化(39 D14-S1 P1 表达式, 91 加 UI 窗口零样本掩蔽) ----
  wire spec_idle = ma_v2 & ~pt_v2;
  assign poem_sample_valid = ctr_strobe & wav_req & wav_valid;
  assign poem_playing = wav_req;
  assign tap_idle      = spec_idle;
  assign tap_stb_raw       = enc_strobe | (spec_idle & tone_strobe);
  assign tap_l_raw         = (spec_idle || analysis_ui) ? 16'sd0 : (VOLUME_EN ? fade_in_l:enc_l);   // 91: 菜单音效不喂波形显示
  assign tap_r_raw         = (spec_idle || analysis_ui) ? 16'sd0 : (VOLUME_EN ? fade_in_r:enc_r);
  assign mode_audio_v  = ma_v2;

  // ---- 观测接出 ----
  assign obs_wav_active = ctr_wav_active;
  assign obs_started    = ctr_started;
  assign obs_underrun   = ctr_underrun;

  // Focus UI may sound during WAV. Break synth/envelope -> visualization arithmetic.
  // HDMI PCM is unchanged; analysis data and strobe move together by exactly one clock.
  generate if(FOCUS_UI_EN)begin:g_focus_tap
    reg valid_q;reg signed [15:0] l_q,r_q;
    always @(posedge clk_pixel or negedge rst_pix_n)
      if(!rst_pix_n)begin valid_q<=0;l_q<=0;r_q<=0;end
      else begin valid_q<=tap_stb_raw;l_q<=tap_l_raw;r_q<=tap_r_raw;end
    assign tap_stb=valid_q;assign tap_l=l_q;assign tap_r=r_q;
  end else begin:g_focus_tap
    assign tap_stb=tap_stb_raw;assign tap_l=tap_l_raw;assign tap_r=tap_r_raw;
  end endgenerate
endmodule
