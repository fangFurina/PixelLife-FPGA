`timescale 1ns/1ps
/*********************************************************************
 * tb_pcm_contract_adapter.v -- 46-S1: 契约层 TB(源选择层+契约层整链)
 *
 * 45 定稿 tb_audio_src_mux 的 M2~M5 在**新边界**(audio_src_mux 纯选择 +
 * pcm_contract_adapter 契约层)上原样重跑, 另加接口断言:
 *
 *   M1 零回归: sel_wav=0 时 enc_strobe/enc_l/enc_r 与 36 基线表达式
 *      (a48_strobe & tone_en) / tone_l / tone_r **逐拍逐位**相同(两种 tone_en)。
 *      —— 45 只写在 audio_src_mux 头注的"零回归契约", 46-S1 起成为断言。
 *   M2 起播门槛: sel_wav=1 且 FIFO 水位 < 384 帧 -> 绝不发读请求, 输出 0(静音);
 *      水位 >= 384 -> wav_active=1 并开始出真样本。
 *   M3 取帧正确性: 每个出样拍 enc_l/enc_r == 对应 FIFO 帧的 L/R。
 *   M4 欠载不爆音: 播放中 FIFO 排空 -> 输出 0 且 underrun_cnt 递增,
 *      wav_active 回落(滞回), 补数据后自动恢复。
 *   M5 欠载恢复后帧序不错位(按序续读)。
 *   I1 未选中源看不到 ready: sel_wav=0 全程 fifo_re===0(逐拍)。
 *   I2 节拍不丢: sel_wav=1 期间 enc_strobe 计数 == a48_strobe 计数
 *      (欠载输出 0 样本但节拍照发, 数据岛包与 ACR 维持精确 48kHz)。
 *********************************************************************/
module tb_pcm_contract_adapter;

  reg clk = 0, rst_n = 0;
  always #12.5 clk = ~clk;                 // 40MHz(video_clk)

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

  // ---- 48kHz 节拍(加速: 每 20 拍一次, 便于仿真) ----
  reg [15:0] stk = 0;
  reg        a48_strobe = 0;
  always @(posedge clk) begin
    if (stk == 16'd19) begin stk <= 0; a48_strobe <= 1'b1; end
    else begin stk <= stk + 16'd1; a48_strobe <= 1'b0; end
  end

  // ---- 测试音源(值随节拍递增, 便于验证直通) ----
  reg        tone_en = 0;
  reg signed [15:0] tone_l = 16'sd0, tone_r = 16'sd0;
  always @(posedge clk) if (a48_strobe) begin
    tone_l <= tone_l + 16'sd3;
    tone_r <= tone_r - 16'sd5;
  end

  // ---- 模型 FIFO(64 深, 语义对齐 rfifo_32_32_512: re 后下一拍 dout 有效) ----
  reg  [31:0] fm [0:63];
  reg  [10:0] fw = 0, fr = 0;
  wire [10:0] fused = fw - fr;
  wire        fifo_empty = (fused == 11'd0);
  reg  [31:0] fdout = 32'd0;

  reg wav_req = 0;
  wire fifo_re, enc_strobe, sel_valid, wav_valid, wav_rd, wav_active;
  wire signed [15:0] enc_l, enc_r, sel_l, sel_r, wav_l2, wav_r2;
  wire [15:0] underrun_cnt;
  wire started;

  // 与 top.v 同构接线: mux(选择) + adapter(契约)
  audio_src_mux u_mux(
    .sel_wav(wav_req), .tone_en(tone_en), .tone_l(tone_l), .tone_r(tone_r),
    .wav_valid(wav_valid), .wav_l(wav_l2), .wav_r(wav_r2),
    .wav_rd(wav_rd), .fifo_re(fifo_re),
    .valid(sel_valid), .l(sel_l), .r(sel_r)
  );
  pcm_contract_adapter u_ctr(
    .clk_pixel(clk), .rst_n(rst_n),
    .a48_strobe(a48_strobe), .sel_wav(wav_req),
    .sel_valid(sel_valid), .sel_l(sel_l), .sel_r(sel_r),
    .wav_rd(wav_rd), .fifo_dout(fdout), .fifo_empty(fifo_empty), .fifo_used(fused[8:0]),
    .wav_valid(wav_valid), .wav_l(wav_l2), .wav_r(wav_r2),
    .enc_strobe(enc_strobe), .enc_l(enc_l), .enc_r(enc_r),
    .wav_active(wav_active), .started(started), .underrun_cnt(underrun_cnt)
  );

  // 模型 FIFO 读口
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) fr <= 0;
    else if (fifo_re && !fifo_empty) fr <= fr + 11'd1;
  end
  always @(posedge clk) begin
    if (fifo_re && !fifo_empty) fdout <= fm[fr[5:0]];
  end

  task push_frame;
    input [31:0] v;
    begin
      fm[fw[5:0]] = v; fw = fw + 11'd1;
    end
  endtask

  // ---- M1 逐拍检查(零回归) + I1(未选中无 ready) ----
  reg chk_a8 = 0;
  always @(posedge clk) if (chk_a8 && rst_n) begin
    if (enc_strobe !== (a48_strobe & tone_en)) begin
      errors = errors + 1;
      $display("FAIL M1 strobe: got=%b exp=%b (strobe=%b en=%b)",
               enc_strobe, a48_strobe & tone_en, a48_strobe, tone_en);
    end
    if (enc_l !== tone_l) begin errors=errors+1; $display("FAIL M1 L: got=%0d exp=%0d", enc_l, tone_l); end
    if (enc_r !== tone_r) begin errors=errors+1; $display("FAIL M1 R: got=%0d exp=%0d", enc_r, tone_r); end
    if (!wav_req && fifo_re !== 1'b0) begin
      errors = errors + 1; $display("FAIL I1: fifo_re=%b while unselected", fifo_re);
    end
  end

  // ---- M3/M4: 出样拍比对 ----
  // 期望值跟"这一拍被读走的那一帧"对齐: fifo_re(拍 N) -> fdout(拍 N+1) ->
  // enc 输出(拍 N+2)。把 fifo_re 时刻的帧打两拍再比。
  integer m3chk = 0, m3err = 0, m4sil = 0;
  reg     chk_m3 = 0;
  reg [31:0] ef1, ef2; reg ev1, ev2;
  always @(posedge clk) begin
    if (fifo_re && !fifo_empty) begin ef1 <= fm[fr[5:0]]; ev1 <= 1'b1; end
    else ev1 <= 1'b0;
    ef2 <= ef1; ev2 <= ev1;
  end
  always @(posedge clk) if (chk_m3 && enc_strobe) begin
    if (ev2) begin
      if (enc_l !== ef2[15:0] || enc_r !== ef2[31:16]) begin
        m3err = m3err + 1;
        $display("FAIL M3: enc=(%0d,%0d) exp=%08X", enc_l, enc_r, ef2);
      end
      m3chk = m3chk + 1;
    end else begin
      if (enc_l !== 16'sd0 || enc_r !== 16'sd0) begin
        m3err = m3err + 1;
        $display("FAIL M4-silence: enc=(%0d,%0d) exp=(0,0)", enc_l, enc_r);
      end
      m4sil = m4sil + 1;
    end
  end

  // ---- I2: 节拍不丢(sel_wav=1 期间 enc_strobe 数 == a48_strobe 数) ----
  integer i2_strobe = 0, i2_enc = 0;
  reg     i2_on = 0;
  always @(posedge clk) if (i2_on && rst_n) begin
    if (a48_strobe) i2_strobe = i2_strobe + 1;
    if (enc_strobe) i2_enc   = i2_enc + 1;
  end

  integer i, j, k;
  reg [15:0] ur0, ur1;

  initial begin
    rst_n = 0; repeat(5) @(posedge clk); rst_n = 1; repeat(5) @(posedge clk);

    // ================= M1 零回归 + I1 =================
    wav_req = 0;
    for (j = 0; j < 2; j = j + 1) begin
      tone_en = j[0];
      chk_a8 = 1;
      repeat(400) @(posedge clk);
      chk_a8 = 0;
      repeat(5) @(posedge clk);
    end
    expect_eq(errors, 0, "M1-zero-regression+I1");
    $display("NOTE M1/I1 done (tone_en=0/1, 800 cycles bit-compared)");

    // ================= M2 起播门槛 =================
    wav_req = 1;
    chk_m3 = 1;
    for (i = 0; i < 100; i = i + 1) push_frame(32'h0001_0000 + i);
    repeat(600) @(posedge clk);
    expect_eq(wav_active, 1'b0, "M2-below-threshold-inactive");
    expect_eq(fifo_re, 1'b0, "M2-below-threshold-no-read");
    expect_eq(enc_l, 16'sd0, "M2-silent-l");
    expect_eq(enc_r, 16'sd0, "M2-silent-r");
    for (i = 100; i < 420; i = i + 1) push_frame(32'h0001_0000 + i);
    k = 0;
    while ((wav_active !== 1'b1) && (k < 200)) begin @(posedge clk); k = k + 1; end
    expect_eq(wav_active, 1'b1, "M2-threshold-start");
    $display("NOTE M2 start latency %0d cycles", k);
    repeat(400) @(posedge clk);
    expect_eq((m3chk > 10), 1'b1, "M2-samples-flowing");
    expect_eq(m3err, 0, "M3-frame-mapping");

    // ================= I2 节拍不丢 =================
    i2_strobe = 0; i2_enc = 0; i2_on = 1;
    repeat(2000) @(posedge clk);
    i2_on = 0;
    expect_eq(i2_enc, i2_strobe, "I2-beat-continuity");
    $display("NOTE I2 strobes=%0d enc=%0d (欠载槽也发节拍)", i2_strobe, i2_enc);

    // ================= M4 欠载不爆音 =================
    ur0 = underrun_cnt;
    k = 0;
    while ((fused != 11'd0) && (k < 30000)) begin @(posedge clk); k = k + 1; end
    expect_eq(fused, 11'd0, "M4-drained");
    wait_cycles_strobe(6);
    expect_eq(enc_l, 16'sd0, "M4-underrun-l-zero");
    expect_eq(enc_r, 16'sd0, "M4-underrun-r-zero");
    expect_eq(wav_active, 1'b0, "M4-underrun-inactive");
    expect_eq(started, 1'b1, "M4-started-latched");
    ur1 = underrun_cnt;
    expect_eq((ur1 > ur0), 1'b1, "M4-underrun-counted");

    // ================= M5 恢复 =================
    for (i = 0; i < 420; i = i + 1) push_frame(32'h0002_0000 + i);
    k = 0;
    while ((wav_active !== 1'b1) && (k < 400)) begin @(posedge clk); k = k + 1; end
    expect_eq(wav_active, 1'b1, "M5-recovered");
    repeat(400) @(posedge clk);
    expect_eq(m3err, 0, "M5-frame-mapping-after-recovery");

    // 退回 sel_wav=0: wav_active/started 必须清零(门槛状态随选择复位)
    wav_req = 0;
    repeat(10) @(posedge clk);
    expect_eq(wav_active, 1'b0, "M6-unselect-clears-active");
    expect_eq(started, 1'b0, "M6-unselect-clears-started");

    chk_m3 = 0;
    if (errors == 0) $display("TB_PCM_CONTRACT_ADAPTER ALL PASS (m3 checked %0d samples)", m3chk);
    else             $display("TB_PCM_CONTRACT_ADAPTER FAILED errors=%0d", errors);
    $finish;
  end

  task wait_cycles_strobe;
    input integer n;
    integer t;
    begin
      t = 0;
      while (t < n) begin
        @(posedge clk);
        if (a48_strobe) begin t = t + 1; @(posedge clk); end
      end
    end
  endtask

  initial begin
    #10_000_000;
    $display("TB_PCM_CONTRACT_ADAPTER TIMEOUT errors=%0d", errors);
    $finish;
  end
endmodule
