`timescale 1ns/1ps
// tb_key4_gate.v — 用真实时间验证 KEY4 门控 3s 测试音
// video_clk=40MHz(周期25ns), clk=50MHz(周期20ns)。
// 用 #(延迟) 精确推进到关键时间点。
module tb_key4_gate;
  reg clk = 0; reg video_clk = 0; reg rst_n = 0; reg key4 = 1;
  always #10 clk = ~clk;            // 50M, 周期 20ns
  always #12.5 video_clk = ~video_clk; // 40M, 周期 25ns

  wire key4_press, key4_release, key4_raw;
  ax_debounce #(.N(32), .FREQ(50), .MAX_TIME(20)) u_db(
    .clk(clk), .rst(~rst_n), .button_in(key4),
    .button_posedge(key4_release), .button_negedge(key4_press), .button_out(key4_raw)
  );
  reg [27:0] au_timer; reg audio_en;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin audio_en <= 1'b0; au_timer <= 28'd0; end
    else if (key4_press) begin audio_en <= 1'b1; au_timer <= 28'd0; end
    else if (audio_en) begin
      if (au_timer >= 28'd149_999_999) begin audio_en <= 1'b0; au_timer <= 28'd0; end
      else au_timer <= au_timer + 28'd1;
    end
  end
  reg au_sync1, au_sync2;
  always @(posedge video_clk or negedge rst_n) begin
    if (!rst_n) begin au_sync1 <= 1'b0; au_sync2 <= 1'b0; end
    else begin au_sync1 <= audio_en; au_sync2 <= au_sync1; end
  end
  wire tone_en = au_sync2;

  // 视频+音频链
  wire read_req, hs_t, vs_t, de_t, img_t;
  wire read_en_w;
  wire [10:0] hpos_t, vpos_t, hpos_r, vpos_r;
  wire hs_r, vs_r, de_r; wire [23:0] vout_data;
  wire tone_strobe; wire signed [15:0] tone_l, tone_r;
  wire [9:0] tmds_r, tmds_g, tmds_b;
  video_timing_data u_vtd(.video_clk(video_clk), .rst(~rst_n),
    .read_req(read_req), .read_req_ack(1'b0), .hs(hs_t), .vs(vs_t), .de(de_t),
    .img_active(img_t), .hpos(hpos_t), .vpos(vpos_t));
  video_delay #(.DATA_WIDTH(24)) u_vd(.video_clk(video_clk), .rst(~rst_n),
    .read_en(read_en_w), .read_data(24'h3C699C), .hs(hs_t), .vs(vs_t), .de(de_t),
    .img_active(img_t), .hpos(hpos_t), .vpos(vpos_t),
    .hs_r(hs_r), .vs_r(vs_r), .de_r(de_r), .hpos_r(hpos_r), .vpos_r(vpos_r),
    .vout_data(vout_data));
  hdmi_test_tone u_tone(.clk(video_clk), .rst_n(rst_n),
    .sample_strobe(tone_strobe), .sample_l(tone_l), .sample_r(tone_r));
  wire enc_strobe = tone_strobe & tone_en;
  hdmi_av_encoder u_enc(.clk_pixel(video_clk), .rst_n(rst_n), .rgb(vout_data),
    .hs(hs_r), .vs(vs_r), .de(de_r), .hpos(hpos_r), .vpos(vpos_r),
    .sample_strobe(enc_strobe), .sample_l(tone_l), .sample_r(tone_r),
    .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b));

  reg [10:0] hq; always @(posedge video_clk) hq <= hpos_r;
  function [3:0] terc4; input [9:0] c;
    case(c)
      10'b1010011100:terc4=4'd0; 10'b1001100011:terc4=4'd1;
      10'b1011100100:terc4=4'd2; 10'b1011100010:terc4=4'd3;
      10'b0101110001:terc4=4'd4; 10'b0100011110:terc4=4'd5;
      10'b0110001110:terc4=4'd6; 10'b0100111100:terc4=4'd7;
      10'b1011001100:terc4=4'd8; 10'b0100111001:terc4=4'd9;
      10'b0110011100:terc4=4'd10; 10'b1011000110:terc4=4'd11;
      10'b1010001110:terc4=4'd12; 10'b1001110001:terc4=4'd13;
      10'b0101100011:terc4=4'd14; 10'b1011000011:terc4=4'd15;
      default:terc4=4'hX;
    endcase
  endfunction
  wire w_data = (hq>=810 && hq<1002);
  wire [4:0] counter = hq[4:0] - 5'd10;
  wire [3:0] q_b = terc4(tmds_b);
  reg [31:0] hdr_bits;
  reg collecting;
  reg [31:0] audio_pkts = 0;
  always @(negedge video_clk) begin
    if (w_data) begin
      hdr_bits[counter] <= q_b[2];
      // 每个 slot 边界(counter==31)立即判定，处理一行内全部 slot
      if (counter == 5'd31) begin
        if (hdr_bits[7:0] === 8'h02 && hdr_bits[11:8] === 4'hF)
          audio_pkts <= audio_pkts + 1;
        hdr_bits <= 0;
      end
    end
  end
  integer audio_pkts_before = 0, audio_pkts_after = 0, audio_pkts_window = 0;
  reg key_pressed = 0;


  initial begin
    rst_n = 0; key4 = 1;
    #400 rst_n = 1;
    // 复位后先跑 0.5s，确认静音（未按键）
    #500_000_000;
    audio_pkts_before = audio_pkts;
    $display("[t=%0t ns] 按键前 audio_pkts=%0d (预期 0)", $time, audio_pkts_before);
    // 按下 KEY4 (活动低)，持续 20ms 消抖后松开
    key4 = 0; #50_000_000;
    $display("[t=%0t ns] 按下 KEY4", $time);
    key4 = 1;
    // 等 3s 窗口（按键后真实 3.5s 窗口，确保越过 3s 静音回归）
    #3_500_000_000;
    audio_pkts_after = audio_pkts;
    $display("[t=%0t ns] 3.5s 后音频包总数=%0d", $time, audio_pkts_after);
    audio_pkts_window = audio_pkts_after - audio_pkts_before;
    // 再等 1s 确认彻底静音回归
    #1_000_000_000;
    $display("[t=%0t ns] 再过1s 后总数=%0d", $time, audio_pkts);
    if (audio_pkts_window > 35000 && audio_pkts_window < 37000 && (audio_pkts - audio_pkts_after) < 10)
      $display("TB_KEY4_GATE PASS");
    else
      $display("TB_KEY4_GATE FAIL: window=%0d tail=%0d", audio_pkts_window, audio_pkts-audio_pkts_after);
    $finish;
  end
endmodule
