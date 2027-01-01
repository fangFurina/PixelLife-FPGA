`timescale 1ns/1ps
/*********************************************************************
 * audio_src_mux.v -- 46-S1: 纯源选择层(组合, 无时序/无状态)
 *
 * 46-S1 把起播门槛/欠载滞回/取帧流水/欠载计数整体搬入 pcm_contract_adapter
 * (契约层, 见其文件头接口契约), 本模块只剩"测试音 ⇄ TF 卡 WAV"二选一:
 *   sel_wav=0 -> 测试音(电平使能): valid=tone_en, l/r=tone_l/tone_r
 *   sel_wav=1 -> WAV(契约层供样):  valid=wav_valid, l/r=欠载时 0
 *
 * ★ 接口契约(与 pcm_contract_adapter 文件头同文):
 *   - valid: 本拍被选中源有样本。
 *   - wav_rd: 契约层取帧 ready; fifo_re = sel_wav & wav_rd —— **未被选中的
 *     源永远看不到 ready**, FIFO 不被误消耗(tb_audio_src_mux I1 断言)。
 *   - 组合实现: sel_wav=0 时 (valid,l,r) 与 36 基线 (tone_en,tone_l,tone_r)
 *     逐位相同; enc_strobe/enc_l/enc_r 的逐位零回归在契约层输出处断言
 *     (tb_pcm_contract_adapter M1)。
 *
 * ★ 本级**不产生节拍**: a48_strobe 直达契约层。另起一个 48kHz 发生器会
 *   与写死的 ACR(N=6144/CTS=40000) 打架。
 *********************************************************************/
module audio_src_mux(
  input  wire        sel_wav,            // = wav_req(video 域 2FF)
  input  wire        tone_en,            // 测试音使能电平
  input  wire signed [15:0] tone_l,
  input  wire signed [15:0] tone_r,
  input  wire        wav_valid,          // 契约层 out_en
  input  wire signed [15:0] wav_l,
  input  wire signed [15:0] wav_r,
  input  wire        wav_rd,             // 契约层取帧 ready(= rd_go)
  output wire        fifo_re,            // = sel_wav & wav_rd
  output wire        valid,              // 本拍被选源有样本
  output wire signed [15:0] l,
  output wire signed [15:0] r
);
  assign fifo_re = sel_wav & wav_rd;
  assign valid   = sel_wav ? wav_valid : tone_en;
  assign l = sel_wav ? (wav_valid ? wav_l : 16'sd0) : tone_l;
  assign r = sel_wav ? (wav_valid ? wav_r : 16'sd0) : tone_r;
endmodule
