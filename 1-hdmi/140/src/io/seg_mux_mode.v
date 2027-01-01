`timescale 1ns/1ps
/*********************************************************************
 * seg_mux_mode.v -- P5a Step2: 数码管模式排版选择 (29 工程)
 * 图像模式 = Step0 布局: digit5=图片编号 / digit4=空 / digit3=轮播模式 /
 *            digit2=空 / digit1=SD 状态 / digit0=1(模式标志: 图像=1)。
 * 音频模式 = Step3 起: digit5/1 = 0 / digit3 = WAV 曲数 / digit4/2=空 / digit0=2(模式标志)。
 * Step5 将把音频模式扩展为 digit4=播放状态 / digit3=曲号。
 * 输出为 7 段段码(不含小数点位); 空位由 top 以 {1'b1, 8'hFF} 全灭拼接。
 *********************************************************************/
module seg_mux_mode(
  input  wire       mode_audio,    // 0=图像 / 1=音频
  input  wire [6:0] seg_index,     // 图像: 图片编号 7 段
  input  wire [6:0] seg_auto,      // 图像: 轮播模式 7 段
  input  wire [6:0] seg_state,     // 图像: SD 状态 7 段
  input  wire [6:0] seg_wav,       // 音频: WAV 曲数 7 段 (P5a Step3; Step5 扩展为曲号)
  output reg  [6:0] d5,
  output reg  [6:0] d4,
  output reg  [6:0] d3,
  output reg  [6:0] d2,
  output reg  [6:0] d1,
  output reg  [6:0] d0
);
  localparam [6:0] SEG_0 = 7'b100_0000;   // 与 seg_decoder 4'd0 一致
  localparam [6:0] SEG_1 = 7'b111_1001;   // 与 seg_decoder 4'd1 一致
  localparam [6:0] SEG_2 = 7'b010_0100;   // 与 seg_decoder 4'd2 一致
  localparam [6:0] BLANK = 7'b111_1111;

  always @(*) begin
    if(!mode_audio) begin
      d5 = seg_index;
      d4 = BLANK;
      d3 = seg_auto;
      d2 = BLANK;
      d1 = seg_state;
      d0 = SEG_1;
    end else begin
      d5 = SEG_0;
      d4 = BLANK;
      d3 = seg_wav;                  // P5a Step3: 音频模式 digit3 = 识别到的曲数(0..4)
      d2 = BLANK;
      d1 = SEG_0;
      d0 = SEG_2;
    end
  end
endmodule
