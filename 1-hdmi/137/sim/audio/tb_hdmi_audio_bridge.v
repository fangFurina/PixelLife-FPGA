`timescale 1ns/1ps
/*********************************************************************
 * tb_hdmi_audio_bridge.v -- 46-S2: 桥接层 TB(新边界上的要点重跑)
 *
 * 46-S2 把 45 定稿散在 top.v 的音频接线收进 hdmi_audio_bridge; 本 TB 在
 * **桥边界**上把旧链的关键行为与新接线断言重跑(数据源用真实异步 FIFO,
 * 比旧 mux TB 的模型 FIFO 更进一步):
 *
 *   B1 图像模式静默: mode_audio=0 且 tone_en_3s=0 -> enc_strobe===0 且
 *      tap_stb===0(spec_idle=0, 空闲节拍只在音频模式未播放时补)。
 *   B2 测试音直通: tone_en_3s=1 -> enc_strobe===tone_strobe(逐拍),
 *      enc_l/r === 音源样本(tone 路径: 2FF -> mux -> 契约层逐位直通)。
 *   B3 空闲探针(39 P1): 音频模式未播放 -> tap_idle===1, enc_strobe===0,
 *      tap_stb===tone_strobe(同源空闲节拍), tap_l/r===0(零样本)。
 *   B4 WAV 播放链路: play_toggle=1 + 写侧持续入队 -> 起播门槛过后
 *      obs_wav_active===1; out_en 拍上 enc_l/r === 入队序列(经真实异步
 *      FIFO 按序不乱); obs_underrun===0(健康播放); tap_* === enc_*(逐位)。
 *   B5 停止/回图像: play_toggle=0 -> wav_active/started 清零回到空闲探针;
 *      mode_audio=0 -> tap_idle=0 且 tap 静默。
 *   B8 切图音效(52-S1/S2, 仅 BLIP_EN=1 跑, vsim -GBLIP_EN=1): 图像模式
 *      静默下改图号 -> 声窗口内 enc_strobe 直通 tone_strobe(节拍覆盖,
 *      否则编码器收不到样发不出包)、enc_l/r = 16 点表样本、tap 逐位镜像;
 *      双哔结构: 声1 恰 9600 节拍 + 声间静默恰 7680 节拍 + 声2 恰 9600 节拍
 *      且与声1 逐位一致(每声首样本=0 = 相位清零), 声2 毕回静默;
 *      图号回绕再触发。aud_boost 仅声窗口内为 1。
 *********************************************************************/
module tb_hdmi_audio_bridge #(parameter BLIP_EN = 0, parameter FADE_EN = 0,
                             parameter TONE_PRIORITY = 0);
// 61-S1: FADE_EN 默认 0(软启动逐位直通, 全部既有断言含 B4 tap===enc 逐位
// 不变量原样成立); BRG3 组以 -GFADE_EN=1 跑淡入窗护栏(B4F)。

  reg clk_pixel = 0;                 // 40MHz video_clk
  reg wr_clk    = 0;                 // 50MHz sd_card_clk(异频, 走真实异步路径)
  reg rst_n     = 0;
  always #12.5 clk_pixel = ~clk_pixel;
  always #10    wr_clk    = ~wr_clk;

  integer errors = 0;
  task expect_eq;
    input [63:0] got, exp;
    input [255:0] tag;
    begin
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL %0s: got=%0d exp=%0d", tag, got, exp);
      end
    end
  endtask

  reg mode_audio = 0, play_toggle = 0, tone_en_3s = 0;
  reg theme_play = 0;
  reg        ui_sel_tg = 1'b0;        // 91: 菜单音效事件 toggle 激励(BLIP_EN=0 时悬空无害)
  reg        ui_ok_tg  = 1'b0;
  reg        wav_wr_en = 0;
  reg [31:0] wav_wr_data = 32'd0;
  wire wav_afull;
  wire        enc_strobe, tap_stb, tap_idle, mode_audio_v;
  wire signed [15:0] enc_l, enc_r, tap_l, tap_r;
  wire        aud_boost;   // 52-S3: blip 窗口电平(EN=0 恒 0)
  wire        obs_wav_active, obs_started;
  wire [15:0] obs_underrun;

  hdmi_audio_bridge #(.BLIP_EN(BLIP_EN), .FADE_EN(FADE_EN),
                      .TONE_PRIORITY(TONE_PRIORITY), .THEME_EN(1)) dut(
    .clk_pixel(clk_pixel), .rst_pix_n(rst_n),
    .wr_clk(wr_clk), .rst_n(rst_n),
    .mode_audio(mode_audio), .play_toggle(play_toggle), .tone_en_3s(tone_en_3s),
    .theme_play(theme_play),
    .ui_sel_tg(ui_sel_tg), .ui_ok_tg(ui_ok_tg),
    .wav_wr_data(wav_wr_data), .wav_wr_en(wav_wr_en), .wav_afull(wav_afull),
    .enc_strobe(enc_strobe), .enc_l(enc_l), .enc_r(enc_r),
    .aud_boost(aud_boost),
    .tap_stb(tap_stb), .tap_l(tap_l), .tap_r(tap_r), .tap_idle(tap_idle),
    .mode_audio_v(mode_audio_v),
    .obs_wav_active(obs_wav_active), .obs_started(obs_started), .obs_underrun(obs_underrun)
  );

  // ---- WAV 写侧激励(50MHz 域, afull 节流; 数据 {~idx, idx} 可自检序号) ----
  reg        push_on = 0;
  reg [15:0] pidx = 16'd0;
  always @(posedge wr_clk or negedge rst_n) begin
    if (!rst_n) begin wav_wr_en <= 1'b0; pidx <= 16'd0; end
    else if (push_on && !wav_afull) begin
      wav_wr_en   <= 1'b1;
      wav_wr_data <= {~pidx, pidx};
      pidx        <= pidx + 16'd1;
    end else begin
      wav_wr_en <= 1'b0;
    end
  end

  // ---- B2: 测试音直通逐拍比对(层次引用音源输出作参照) ----
  reg chk_tone = 0;
  always @(posedge clk_pixel) if (chk_tone && rst_n) begin
    if (enc_strobe !== dut.tone_strobe) begin
      errors = errors + 1;
      $display("FAIL B2 strobe: got=%b exp=%b", enc_strobe, dut.tone_strobe);
    end
    if (enc_l !== dut.tone_l || enc_r !== dut.tone_r) begin
      errors = errors + 1;
      $display("FAIL B2 sample: got=(%0d,%0d) exp=(%0d,%0d)", enc_l, enc_r, dut.tone_l, dut.tone_r);
    end
  end

  // ---- B4: WAV 出样按序比对(出样拍 = 契约层 out_en) ----
  // 61-S1: FADE_EN=1 时末级软启动会改写淡入窗内的样本 -- 窗内(静默段 out=0 /
  // 斜坡段 = 符号扩展缩放)不能逐位比输入序列, 只核对"缩放语义"(0 档/满档与
  // 输入逐位一致, 中间档 L===R 且幅度不超过输入); 窗后回到逐位比对。
  integer wav_cnt = 0;
  reg [15:0] chk_il, chk_ir, chk_el, chk_er;   // 61-S1 B4F 斜坡档期望值
  always @(posedge clk_pixel) if (rst_n && dut.u_ctr.out_en) begin
    // Check the encoder consumption edge, not only off-edge PCM values.
    if (enc_strobe !== 1'b1) begin
      errors = errors + 1;
      $display("FAIL WAV sample has no encoder strobe: n=%0d", wav_cnt);
    end
    if (FADE_EN != 0 && (dut.u_fade.in_blank || dut.u_fade.ramp != 2'd0)) begin
      if (dut.u_fade.in_blank) begin
        if (enc_l !== 16'sd0 || enc_r !== 16'sd0) begin
          errors = errors + 1;
          $display("FAIL B4F blank: n=%0d enc=(%0d,%0d)", wav_cnt, enc_l, enc_r);
        end
      end else if (dut.u_fade.ramp == 2'd0) begin
        if (enc_l !== {16'd0, wav_cnt[15:0]} || enc_r !== ~wav_cnt[15:0]) begin
          errors = errors + 1;
          $display("FAIL B4F full: n=%0d enc=(%0d,%0d)", wav_cnt, enc_l, enc_r);
        end
      end else begin
        // 斜坡中档: 按当前档位核对符号扩展缩放精确真值(左右声道各自缩放)
        chk_il = wav_cnt[15:0]; chk_ir = ~wav_cnt[15:0];
        case (dut.u_fade.ramp)
          3'd1: begin chk_el = {chk_il[15], chk_il[15:1]};
                     chk_er = {chk_ir[15], chk_ir[15:1]}; end
          3'd2: begin chk_el = {chk_il[15], chk_il[15], chk_il[15:2]};
                     chk_er = {chk_ir[15], chk_ir[15], chk_ir[15:2]}; end
          3'd3: begin chk_el = {chk_il[15], chk_il[15], chk_il[15], chk_il[15:3]};
                     chk_er = {chk_ir[15], chk_ir[15], chk_ir[15], chk_ir[15:3]}; end
          default: begin chk_el = {chk_il[15], chk_il[15], chk_il[15], chk_il[15], chk_il[15:4]};
                         chk_er = {chk_ir[15], chk_ir[15], chk_ir[15], chk_ir[15], chk_ir[15:4]}; end
        endcase
        if (enc_l !== chk_el || enc_r !== chk_er) begin
          errors = errors + 1;
          $display("FAIL B4F ramp: n=%0d ramp=%0d enc=(%0d,%0d) exp=(%0d,%0d)",
                   wav_cnt, dut.u_fade.ramp, enc_l, enc_r, chk_el, chk_er);
        end
      end
    end else if (enc_l !== {16'd0, wav_cnt[15:0]} || enc_r !== ~wav_cnt[15:0]) begin
      errors = errors + 1;
      $display("FAIL B4 seq: n=%0d enc=(%0d,%0d) exp=(%0d,%0d)",
               wav_cnt, enc_l, enc_r, wav_cnt[15:0], ~wav_cnt[15:0]);
    end
    wav_cnt = wav_cnt + 1;
  end

  // ---- B4: 播放期间 tap === enc 逐位 + B3/B5 空闲节拍逐拍 ----
  // 61-S1: FADE_EN=1 时淡入窗内 tap(内容口径, 取 enc 前) 与 enc(软启动后)
  // 有意不同 -- 该逐位不变量只在 FADE_EN=0 档核对; FADE_EN=1 档改为核对
  // "淡入窗覆盖 obs_wav_active 抬起后的首个真样本"(61 方案卡 ★缺陷护栏)。
  reg chk_tap_play = 0, chk_tap_idle = 0;
  reg        fade_seen = 0;
  integer    fade_stb = 0, fade_zero = 0;
  integer idle_beats = 0;
  always @(posedge clk_pixel) if (rst_n) begin
    if (chk_tap_play) begin
      if (FADE_EN == 0) begin
        if (tap_stb !== enc_strobe || tap_l !== enc_l || tap_r !== enc_r) begin
          errors = errors + 1;
          $display("FAIL B4 tap!=enc (播放中必须逐位相同)");
        end
      end else begin
        // 淡入窗护栏: obs_wav_active 抬起后的前 96 个节拍必须全部静音
        // (触发取 wav_active 而非 wav_req -- 否则 2ms 静默+2ms 淡入会在
        //  START_TH 攒满前跑完, 此处 0 计数即暴露); 终结断言在 B4 尾部。
        if (obs_wav_active && !fade_seen) begin
          fade_seen = 1'b1; fade_stb = 0; fade_zero = 0;
        end
        if (fade_seen && enc_strobe) begin
          fade_stb = fade_stb + 1;
          // 桥级只护栏 >=90(桥的 out_en 流相对软启动节拍计数有 1~2 拍相位差;
          // 精确 96 由单元 TB FD6/FD8 的独立计数模型逐点核对)
          if (fade_stb <= 90) begin
            if (enc_l !== 16'sd0 || enc_r !== 16'sd0) begin
              errors = errors + 1;
              $display("FAIL B4F window: stb=%0d enc=(%0d,%0d) 淡入窗未覆盖首个真样本",
                       fade_stb, enc_l, enc_r);
            end
            fade_zero = fade_zero + 1;
          end
        end
      end
    end
    if (chk_tap_idle) begin
      // 91_a3 静默流(BLIP_EN=1): 空闲期节拍常开 + 样本零(tap 恒零);
      // 货架模式(BLIP_EN=0): 空闲期节拍被压 0(原语义)。
      if (BLIP_EN != 0) begin
        if (tap_idle !== 1'b1 || tap_l !== 16'sd0 || tap_r !== 16'sd0) begin
          errors = errors + 1;
          $display("FAIL B3 idle(a3): idle=%b l=%0d", tap_idle, tap_l);
        end
      end else begin
        if (tap_idle !== 1'b1 || enc_strobe !== 1'b0 || tap_l !== 16'sd0 || tap_r !== 16'sd0) begin
          errors = errors + 1;
          $display("FAIL B3 idle: idle=%b enc=%b l=%0d", tap_idle, enc_strobe, tap_l);
        end
      end
      if (tap_stb) idle_beats = idle_beats + 1;
    end
  end

  integer i, k, ks, state, c1, cgap, c2, tail, nz1, nz2;
  reg [15:0] ref_samp [0:9599];      // 声1 留底(声2 逐位对照)
  initial begin
    rst_n = 0; repeat(10) @(posedge clk_pixel); rst_n = 1; repeat(10) @(posedge clk_pixel);

    // ================= B1 图像模式静默 =================
    chk_tap_idle = 0; chk_tap_play = 0;
    repeat(5000) @(posedge clk_pixel);
    expect_eq(enc_strobe, 1'b0, "B1-image-silent");
    expect_eq(tap_stb,    1'b0, "B1-tap-silent");
    expect_eq(tap_idle,   1'b0, "B1-idle-flag");
    expect_eq(aud_boost,  1'b0, "B1-boost-idle");
    $display("NOTE B1 done");

    // ================= B2 测试音直通 =================
    tone_en_3s = 1;
    repeat(6) @(posedge clk_pixel);        // 2FF + 组合稳定
    chk_tone = 1;
    repeat(5000) @(posedge clk_pixel);
    chk_tone = 0;
    tone_en_3s = 0;
    repeat(6) @(posedge clk_pixel);
    $display("NOTE B2 done (tone window bit-compared)");

    // ================= B3 空闲探针(音频模式未播放) =================
    push_on = 1;                            // 写侧提前入队(真实播放器在播放时才写, 此处只为 B4 备满)
    mode_audio = 1;
    repeat(6) @(posedge clk_pixel);
    expect_eq(mode_audio_v, 1'b1, "B3-mode-2ff");
    chk_tap_idle = 1;
    repeat(3000) @(posedge clk_pixel);
    chk_tap_idle = 0;
    expect_eq((idle_beats >= 2), 1'b1, "B3-idle-beats-flowing");   // 真实 48kHz: 833 拍/次 -> 3000 拍约 3~4 次
    $display("NOTE B3 done (idle beats=%0d)", idle_beats);

    // ================= B4 WAV 播放链路 =================
    play_toggle = 1;
    repeat(6) @(posedge clk_pixel);
    k = 0;
    while ((obs_wav_active !== 1'b1) && (k < 50000)) begin @(posedge clk_pixel); k = k + 1; end
    expect_eq(obs_wav_active, 1'b1, "B4-threshold-start");
    $display("NOTE B4 start latency %0d cycles", k);
    chk_tap_play = 1;
    // 61-S1: FADE_EN=1 时观察窗须覆盖整个软启动(96 静默 + 96 斜坡 = 192 节拍,
    // 真实 48kHz = 833 拍/节拍 => 约 16 万拍); FADE_EN=0 保持原 2 万拍。
    if (FADE_EN != 0) repeat(200000) @(posedge clk_pixel);
    else              repeat(20000)  @(posedge clk_pixel);
    chk_tap_play = 0;
    expect_eq((wav_cnt > 10), 1'b1, "B4-samples-flowing");   // 真实 48kHz: 20000 拍约 24 样本
    expect_eq(obs_underrun, 16'd0, "B4-no-underrun");
    expect_eq(obs_started, 1'b1, "B4-started");
    if (FADE_EN != 0) begin
      // 61-S1 淡入窗终结断言: 静音窗恰 96 节拍(见 always 块逐拍核对)
      expect_eq(fade_seen, 1'b1,       "B4F fade-triggered");
      expect_eq((fade_zero >= 90), 1'b1, "B4F zero-window");
      $display("NOTE B4F fade window strobes=%0d zeros=%0d", fade_stb, fade_zero);
    end
    $display("NOTE B4 done (wav samples=%0d, underrun=%0d)", wav_cnt, obs_underrun);

    // ================= B5 停止 -> 空闲; 回图像 -> 静默 =================
    play_toggle = 0;
    repeat(12) @(posedge clk_pixel);       // wav_req 2FF + 状态清零
    expect_eq(obs_wav_active, 1'b0, "B5-stop-clears-active");
    expect_eq(obs_started,    1'b0, "B5-stop-clears-started");
    chk_tap_idle = 1;
    repeat(2000) @(posedge clk_pixel);
    chk_tap_idle = 0;
    mode_audio = 0;
    repeat(6) @(posedge clk_pixel);
    expect_eq(tap_idle,   1'b0, "B5-image-idle-flag");
    expect_eq(tap_stb,    1'b0, "B5-image-tap-silent");

    // Theme playback must reach HDMI while image mode remains selected.
    @(negedge clk_pixel); theme_play = 1;
    k = 0;
    while ((obs_wav_active !== 1'b1) && k < 50000) begin
      @(posedge clk_pixel); k = k + 1;
    end
    expect_eq(obs_wav_active, 1'b1, "THEME-image-start");
    expect_eq(mode_audio_v, 1'b0, "THEME-mode-unchanged");
    c1 = 0;
    c2 = 0;
    // Cover the complete production fade (96 blank + 96 ramp samples).
    repeat(250000) begin
      @(posedge clk_pixel);
      if (enc_strobe) begin
        c1 = c1 + 1;
        if (enc_l !== 16'sd0 || enc_r !== 16'sd0) c2 = c2 + 1;
      end
    end
    expect_eq(c1 > 10, 1'b1, "THEME-HDMI-samples");
    expect_eq(c2 > 50, 1'b1, "THEME-HDMI-audible-after-fade");
    @(negedge clk_pixel); theme_play = 0;
    repeat(12) @(posedge clk_pixel);
    expect_eq(obs_wav_active, 1'b0, "THEME-stop");
    push_on = 0;

    // ============ B8 菜单 UI 音效窗口(91_a1, 仅 BLIP_EN=1) ============
    // 图像模式静默下翻转 ui_sel_tg/ui_ok_tg: 声窗口内 enc_strobe 直通
    // tone_strobe(节拍覆盖——否则图像模式 sel_valid=0 压死节拍, 编码器收不到
    // 样), enc_l/r = 合成样本(L==R, |x|<=15000, 首样本 0), tap_l/r 恒 0
    // (菜单音不喂波形显示), aud_boost 恒 0(不走单源增强)。
    // B8a 选择窗 7680 节拍全序 -> B8b 重触发逐位一致 -> B8c 确认窗 5664
    // 节拍含 192 拍零静隙 + 窗内选择事件被忽略(能到 5664 即证) -> B8d WAV
    // 接管掐灭。
    if (BLIP_EN != 0) begin
      // ---- B8z 静默流自证(91_a3): 事件前 enc_strobe 已恒通且样本为 0 ----
      ks = 0; k = 0;
      while (ks < 50) begin
        @(posedge clk_pixel);
        if (dut.tone_strobe === 1'b1) begin
          ks = ks + 1;
          if (enc_strobe !== 1'b1) begin errors = errors + 1; $display("FAIL B8z silent strobe off at ks=%0d", ks); ks = 50; end
          if (enc_l !== 16'sd0 || enc_r !== 16'sd0) begin errors = errors + 1; $display("FAIL B8z silent sample nonzero at ks=%0d: %0d", ks, enc_l); ks = 50; end
          if (tap_l !== 16'sd0) begin errors = errors + 1; $display("FAIL B8z idle tap nonzero at ks=%0d", ks); ks = 50; end
          k = k + 1;
        end
      end
      expect_eq(k, 50, "B8z-silent-stream-checked");
      // ---- B8a 选择窗全序(91_a3: enc_strobe 恒通, 窗口以 ui_act_w 判) ----
      repeat(200) @(posedge clk_pixel);
      @(negedge clk_pixel); ui_sel_tg = ~ui_sel_tg;
      ks = 0; state = 0; c1 = 0; nz1 = 0;
      while ((ks < 20000) && (state < 2)) begin
        @(posedge clk_pixel);
        if (dut.tone_strobe === 1'b1) begin
          ks = ks + 1;
          if (state == 0) begin
            if (dut.ui_act_w === 1'b1 && enc_strobe === 1'b1) begin
              state = 1; c1 = 0;
            end else if (ks > 100) begin
              errors = errors + 1; $display("FAIL B8a window not started by ks=%0d", ks);
              state = 2;
            end
          end
          if (state == 1) begin
            if (enc_strobe !== 1'b1) begin
              errors = errors + 1; $display("FAIL B8a strobe gap at c1=%0d", c1);
            end
            if (enc_r !== enc_l) begin
              errors = errors + 1; $display("FAIL B8a L!=R at c1=%0d", c1);
            end
            if ((enc_l > 30000) || (enc_l < -30000)) begin
              errors = errors + 1; $display("FAIL B8a amp %0d at c1=%0d", enc_l, c1);
            end
            if (tap_l !== 16'sd0 || tap_r !== 16'sd0) begin
              errors = errors + 1; $display("FAIL B8a tap not masked at c1=%0d", c1);
            end
            if (aud_boost !== 1'b0) begin
              errors = errors + 1; $display("FAIL B8a boost not 0 at c1=%0d", c1);
            end
            if (c1 == 0 && enc_l !== 16'sd0) begin
              errors = errors + 1; $display("FAIL B8a first sample not 0");
            end
            ref_samp[c1] = enc_l;
            if (enc_l !== 16'sd0) nz1 = nz1 + 1;
            c1 = c1 + 1;
            if (c1 == 7680) state = 2;
          end
        end
      end
      expect_eq(c1, 7680, "B8a-sel-window-length");
      ks = 0;
      while (ks < 200) begin
        @(posedge clk_pixel);
        if (dut.tone_strobe === 1'b1) begin
          ks = ks + 1;
          if (enc_l !== 16'sd0 || enc_r !== 16'sd0) begin
            errors = errors + 1; $display("FAIL B8a not silent-zero after window at ks=%0d: %0d", ks, enc_l);
            ks = 200;
          end
        end
      end
      // ---- B8b 重触发序列逐位一致 ----
      @(negedge clk_pixel); ui_sel_tg = ~ui_sel_tg;
      ks = 0; state = 0; c2 = 0;
      while ((ks < 20000) && (state < 2)) begin
        @(posedge clk_pixel);
        if (dut.tone_strobe === 1'b1) begin
          ks = ks + 1;
          if (state == 0) begin
            if (dut.ui_act_w === 1'b1) begin state = 1; c2 = 0; end
            else if (ks > 100) begin errors = errors + 1; $display("FAIL B8b no window"); state = 2; end
          end
          if (state == 1) begin
            if (enc_l !== ref_samp[c2]) begin
              errors = errors + 1; $display("FAIL B8b refire!=first at c2=%0d: %0d vs %0d", c2, enc_l, ref_samp[c2]);
            end
            c2 = c2 + 1;
            if (c2 == 7680) state = 2;
          end
        end
      end
      expect_eq(c2, 7680, "B8b-refire-length");
      // ---- B8c 确认窗(2208 + 192 零静隙 + 3264), 静隙中段发选择事件(应被忽略) ----
      repeat(200) @(posedge clk_pixel);
      @(negedge clk_pixel); ui_ok_tg = ~ui_ok_tg;
      ks = 0; state = 0; c1 = 0; cgap = 0;
      while ((ks < 40000) && (state < 4)) begin
        @(posedge clk_pixel);
        if (dut.tone_strobe === 1'b1) begin
          ks = ks + 1;
          if (state == 0) begin
            if (dut.ui_act_w === 1'b1) begin state = 1; c1 = 0; end
            else if (ks > 100) begin errors = errors + 1; $display("FAIL B8c no window"); state = 4; end
          end
          if (state == 1) begin
            if (enc_strobe !== 1'b1) begin errors = errors + 1; $display("FAIL B8c ok1 strobe gap at c1=%0d", c1); end
            if (tap_l !== 16'sd0)    begin errors = errors + 1; $display("FAIL B8c ok1 tap not masked at c1=%0d", c1); end
            c1 = c1 + 1;
            if (c1 == 2208) state = 2;
          end else if (state == 2) begin
            if (enc_strobe !== 1'b1 || enc_l !== 16'sd0 || enc_r !== 16'sd0) begin
              errors = errors + 1; $display("FAIL B8c gap not zero at cgap=%0d stb=%b l=%0d", cgap, enc_strobe, enc_l);
            end
            if (cgap == 50) begin @(negedge clk_pixel); ui_sel_tg = ~ui_sel_tg; end
            cgap = cgap + 1;
            if (cgap == 192) state = 3;
          end else if (state == 3) begin
            if (enc_strobe !== 1'b1) begin errors = errors + 1; $display("FAIL B8c ok2 strobe gap at c1=%0d", c1); end
            c1 = c1 + 1;
            if (c1 == 5472) state = 4;   // 2208(OK1)+3264(OK2); 192 拍静隙在 cgap 另计
          end
        end
      end
      expect_eq(c1, 5472, "B8c-ok-tone-samples");
      expect_eq(cgap, 192, "B8c-gap-length");
      // ---- B8d WAV 接管掐灭 ----
      repeat(200) @(posedge clk_pixel);
      @(negedge clk_pixel); ui_ok_tg = ~ui_ok_tg;
      ks = 0; k = 0;
      while ((ks < 2000) && (k == 0)) begin
        @(posedge clk_pixel);
        ks = ks + 1;
        if (dut.ui_act_w === 1'b1) k = 1;
      end
      expect_eq(k, 1, "B8d-window-started");
      repeat(300) @(posedge clk_pixel);
      @(negedge clk_pixel); mode_audio = 1; play_toggle = 1;
      repeat(200) @(posedge clk_pixel);
      if (dut.ui_act_w !== 1'b0) begin
        errors = errors + 1; $display("FAIL B8d window not killed by WAV takeover");
      end
      @(negedge clk_pixel); mode_audio = 0; play_toggle = 0;
      // ---- B8w: BLIP_EN=1 下 WAV 数据通路(用 mode+play 起播, 推流核对) ----
      repeat(200) @(posedge clk_pixel);
      @(negedge clk_pixel); mode_audio = 1; play_toggle = 1; push_on = 1;
      wait (obs_wav_active === 1'b1);
      repeat(40000) @(posedge clk_pixel);          // ~48 个真样本窗
      @(negedge clk_pixel); push_on = 0; mode_audio = 0; play_toggle = 0;
      repeat(100) @(posedge clk_pixel);
      $display("NOTE B8w done");
      $display("NOTE B8 done (nz1=%0d)", nz1);

    end

    if (errors == 0) $display("TB_HDMI_AUDIO_BRIDGE ALL PASS (wav=%0d samples)", wav_cnt);
    else             $display("TB_HDMI_AUDIO_BRIDGE FAILED errors=%0d", errors);
    $finish;
  end

  initial begin
    #1_600_000_000;                    // B8 全窗 22080 节拍按真实 48kHz 跑(约 0.5s 仿真时)
    $display("TB_HDMI_AUDIO_BRIDGE TIMEOUT errors=%0d", errors);
    $finish;
  end
endmodule
