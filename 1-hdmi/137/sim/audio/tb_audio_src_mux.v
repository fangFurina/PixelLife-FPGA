`timescale 1ns/1ps
/*********************************************************************
 * tb_audio_src_mux.v -- 46-S1: 源选择层 TB(纯组合真值表)
 *
 * 46-S1 起 audio_src_mux 瘦身为纯源选择(时序/门槛/欠载全部迁入
 * pcm_contract_adapter, 那部分行为迁移到 tb_pcm_contract_adapter 跑)。
 *
 * 断言:
 *   T1 未选中(sel_wav=0): valid=tone_en, l/r=tone_l/tone_r —— 与 36 基线
 *      逐位相同; 且 wav_valid/wav_rd 任何取值不得泄漏到输出。
 *   T2 选中(sel_wav=1): valid=wav_valid; wav_valid=1 时 l/r=wav_l/wav_r;
 *      wav_valid=0 时 l/r=0(欠载静音, 不残留旧样本)。
 *   I1 未选中源的 ready 必须为 0: sel_wav=0 时无论 wav_rd 是什么,
 *      fifo_re===0(FIFO 不被误消耗, 方案卡 §四-S1 接口断言)。
 *   T3 选中: fifo_re = sel & wav_rd 逐拍成立。
 *********************************************************************/
`timescale 1ns/1ps
module tb_audio_src_mux;

  integer errors = 0;

  reg        sel_wav   = 0;
  reg        tone_en   = 0;
  reg signed [15:0] tone_l = 16'sd100, tone_r = -16'sd200;
  reg        wav_valid = 0;
  reg signed [15:0] wav_l = 16'sd300, wav_r = -16'sd400;
  reg        wav_rd    = 0;

  wire       fifo_re;
  wire       valid;
  wire signed [15:0] l, r;

  audio_src_mux dut(
    .sel_wav(sel_wav), .tone_en(tone_en), .tone_l(tone_l), .tone_r(tone_r),
    .wav_valid(wav_valid), .wav_l(wav_l), .wav_r(wav_r),
    .wav_rd(wav_rd), .fifo_re(fifo_re),
    .valid(valid), .l(l), .r(r)
  );

  task check;
    input [255:0] tag;
    reg exp_re, exp_v;
    reg signed [15:0] exp_l, exp_r;
    begin
      // 期望按真值表手写(if/else 形式, 不复用 RTL 表达式形态)
      if (sel_wav) begin
        exp_re = wav_rd;
        exp_v  = wav_valid;
        if (wav_valid) begin exp_l = wav_l; exp_r = wav_r; end
        else           begin exp_l = 16'sd0; exp_r = 16'sd0; end
      end else begin
        exp_re = 1'b0;                 // I1: 未选中源看不到 ready
        exp_v  = tone_en;
        exp_l  = tone_l;
        exp_r  = tone_r;
      end
      if (fifo_re !== exp_re) begin
        errors = errors + 1; $display("FAIL %0s fifo_re: got=%b exp=%b", tag, fifo_re, exp_re); end
      if (valid !== exp_v) begin
        errors = errors + 1; $display("FAIL %0s valid: got=%b exp=%b", tag, valid, exp_v); end
      if (l !== exp_l) begin
        errors = errors + 1; $display("FAIL %0s l: got=%0d exp=%0d", tag, l, exp_l); end
      if (r !== exp_r) begin
        errors = errors + 1; $display("FAIL %0s r: got=%0d exp=%0d", tag, r, exp_r); end
    end
  endtask

  integer a, b, c, d, v;
  initial begin
    // 穷举 sel_wav x tone_en x wav_valid x wav_rd x wav_valid 二值组合
    for (a = 0; a < 2; a = a + 1)
    for (b = 0; b < 2; b = b + 1)
    for (c = 0; c < 2; c = c + 1)
    for (d = 0; d < 2; d = d + 1)
    for (v = 0; v < 2; v = v + 1) begin
      sel_wav = a[0]; tone_en = b[0]; wav_rd = c[0];
      if (d[0]) begin wav_valid = v[0]; end else begin wav_valid = 1'b0; end
      #10;
      check("T1/T2/T3");
    end
    // 负值/临界值组合补几组
    tone_l = -16'sd32768; tone_r = 16'sd32767;
    wav_l  = -16'sd1;     wav_r  = 16'sd32767;
    for (a = 0; a < 2; a = a + 1)
    for (c = 0; c < 2; c = c + 1) begin
      sel_wav = a[0]; tone_en = 1'b1; wav_rd = c[0];
      wav_valid = 1'b1; #10; check("Tval");
      wav_valid = 1'b0; #10; check("Tval0");
    end
    if (errors == 0) $display("TB_AUDIO_SRC_MUX ALL PASS");
    else             $display("TB_AUDIO_SRC_MUX FAILED errors=%0d", errors);
    $finish;
  end
endmodule
