`timescale 1ns/1ps
/*********************************************************************
 * pcm_contract_adapter.v -- 46-S1: PCM 契约层(讲义 m06_pcm_contract_adapter 对位)
 *
 * 职责(全部自 45 定稿 audio_src_mux **整体搬入**, 时序表达式逐字保留):
 *   1. 起播门槛 START_TH=384(≈8ms@48kHz) + 欠载滞回(wav_active 排空回落);
 *   2. s1/s2/s3 三拍节拍流水 + rd_go/rd_go_d/out_en 取帧时序(SHOW_AHEAD=0):
 *      拍0 a48_strobe=1 -> 拍1 rd_go=1 -> 拍2 fifo_dout 有效 -> 拍3 enc 输出;
 *   3. 欠载时输出 0 样本(不丢 48kHz 节拍, 数据岛包与 ACR 维持精确 48kHz);
 *   4. underrun_cnt 观测计数(只统计起播后的空槽)。
 *
 * ★ 接口契约(46-S1 起"零回归"从源选择层头注升级为本层 TB 断言):
 *   - a48_strobe = 全链路唯一 48kHz 节拍(= tone_strobe, 与 ACR 6144/40000 同源)。
 *     **本层不产生节拍**, 另起一个 48kHz 发生器会与 ACR 打架。
 *   - sel_valid: 源选择层输出"本拍被选源有样本"。编码器输出
 *       enc_strobe = sel_wav ? s3 : (a48_strobe & sel_valid)
 *     sel_wav=0 时逐位等于 36 基线表达式 (a48_strobe & tone_en)(tb M1 断言)。
 *   - wav_rd = rd_go: 取帧 ready。经源选择层门控(sel_wav & rd)到 FIFO,
 *     **未被选中的源永远看不到 ready**(FIFO 不被误消耗, tb_audio_src_mux I1)。
 *   - enc_* 拍数与 45 完全一致(tb_pcm_contract_adapter M3 逐帧比对)。
 *********************************************************************/
module pcm_contract_adapter(
  input  wire        clk_pixel,
  input  wire        rst_n,
  input  wire        a48_strobe,       // = tone_strobe(自由跑, 唯一节拍源)
  input  wire        sel_wav,          // = wav_req(video 域 2FF 准静态电平)
  // 源选择层(audio_src_mux)输出
  input  wire        sel_valid,
  input  wire signed [15:0] sel_l,
  input  wire signed [15:0] sel_r,
  // WAV FIFO 读侧
  output wire        wav_rd,
  input  wire [31:0] fifo_dout,
  input  wire        fifo_empty,
  input  wire [8:0]  fifo_used,
  // WAV 源供样(回源选择层)
  output wire        wav_valid,
  output wire signed [15:0] wav_l,
  output wire signed [15:0] wav_r,
  // 编码器契约输出(与 45 逐拍一致)
  output wire        enc_strobe,
  output wire signed [15:0] enc_l,
  output wire signed [15:0] enc_r,
  // 观测(46-S2 起接串口)
  output reg         wav_active,       // 起播门槛已过, 正在出真样本
  output reg         started,          // 本场播放曾经真的出过样本
  output reg  [15:0] underrun_cnt
);
  localparam [8:0] START_TH = 9'd384;    // 起播门槛 8ms(方案卡 §4.5⑤)

  reg rd_go, rd_go_d, out_en;
  reg signed [15:0] w_l, w_r;
  reg s1, s2, s3;

  assign wav_rd = rd_go;
  assign wav_valid = out_en;
  assign wav_l = w_l;
  assign wav_r = w_r;
  assign enc_strobe = sel_wav ? s3 : (a48_strobe & sel_valid);
  assign enc_l = sel_l;
  assign enc_r = sel_r;

  always @(posedge clk_pixel or negedge rst_n) begin
    if (!rst_n) begin
      wav_active<=1'b0; rd_go<=1'b0; rd_go_d<=1'b0; out_en<=1'b0;
      w_l<=16'sd0; w_r<=16'sd0; s1<=1'b0; s2<=1'b0; s3<=1'b0;
      underrun_cnt<=16'd0; started<=1'b0;
    end else begin
      // ---- 起播门槛 + 欠载滞回 ----
      if (!sel_wav) begin
        wav_active <= 1'b0; started <= 1'b0;
      end else if (wav_active) begin
        started <= 1'b1;
        if (fifo_empty) wav_active <= 1'b0;   // 排空 -> 回到门槛判定(滞回), 避免断续
      end else begin
        if (fifo_used >= START_TH) wav_active <= 1'b1;
      end
      // ---- 节拍流水 ----
      s1 <= a48_strobe; s2 <= s1; s3 <= s2;
      // ---- 取帧 ----
      rd_go   <= sel_wav & wav_active & a48_strobe & ~fifo_empty;
      rd_go_d <= rd_go;
      out_en  <= rd_go_d;
      if (rd_go_d) begin
        w_l <= $signed(fifo_dout[15:0]);  // L 在前(小端 2 字节)
        w_r <= $signed(fifo_dout[31:16]);
      end
      // ---- 欠载计数(有节拍、播放请求在、起播过、但这一槽没有数据) ----
      if (s3 && sel_wav && started && !out_en) underrun_cnt <= underrun_cnt + 16'd1;
    end
  end

endmodule
