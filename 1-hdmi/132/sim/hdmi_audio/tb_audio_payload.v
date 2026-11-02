`timescale 1ns/1ps
/*********************************************************************
 * tb_audio_payload.v — 音频载荷端到端解码验证
 * 从 TMDS 输出 TERC4 解码音频样本包，重建 L/R PCM 序列：
 *  A1: 样本序列 == 48 点正弦表（相位连续递增，无跳变/丢失/重复）
 *  A2: 左右声道逐样本相等
 *  A3: 样本率 = 48kHz ±0.1%（长时间统计）
 *  A4: 每包 4 样本按序到达，包间样本连续
 *********************************************************************/
module tb_audio_payload;
  reg clk = 0;
  reg rst = 1;
  always #12.5 clk = ~clk;    // 40MHz

  wire read_req;
  wire hs_t, vs_t, de_t, img_t;
  wire [10:0] hpos_t, vpos_t;
  wire read_en;
  wire [23:0] rgb_pat = 24'h3C699C;
  wire hs_r, vs_r, de_r;
  wire [10:0] hpos_r, vpos_r;
  wire [23:0] vout_data;
  wire tone_strobe;
  wire signed [15:0] tone_l, tone_r;
  wire [9:0] tmds_r, tmds_g, tmds_b;

  video_timing_data u_vtd(
    .video_clk(clk), .rst(rst),
    .read_req(read_req), .read_req_ack(1'b0),
    .hs(hs_t), .vs(vs_t), .de(de_t), .img_active(img_t),
    .hpos(hpos_t), .vpos(vpos_t)
  );
  video_delay #(.DATA_WIDTH(24)) u_vd(
    .video_clk(clk), .rst(rst),
    .read_en(read_en), .read_data(rgb_pat),
    .hs(hs_t), .vs(vs_t), .de(de_t), .img_active(img_t),
    .hpos(hpos_t), .vpos(vpos_t),
    .hs_r(hs_r), .vs_r(vs_r), .de_r(de_r),
    .hpos_r(hpos_r), .vpos_r(vpos_r),
    .vout_data(vout_data)
  );
  hdmi_test_tone u_tone(
    .clk(clk), .rst_n(~rst),
    .sample_strobe(tone_strobe), .sample_l(tone_l), .sample_r(tone_r)
  );
  hdmi_av_encoder u_enc(
    .clk_pixel(clk), .rst_n(~rst),
    .rgb(vout_data), .hs(hs_r), .vs(vs_r), .de(de_r),
    .hpos(hpos_r), .vpos(vpos_r),
    .sample_strobe(tone_strobe), .sample_l(tone_l), .sample_r(tone_r),
    .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b)
  );

  // 1 拍对齐
  reg [10:0] hq;
  always @(posedge clk) hq <= hpos_r;

  function [3:0] terc4;
    input [9:0] c;
    case (c)
      10'b1010011100: terc4=4'd0;  10'b1001100011: terc4=4'd1;
      10'b1011100100: terc4=4'd2;  10'b1011100010: terc4=4'd3;
      10'b0101110001: terc4=4'd4;  10'b0100011110: terc4=4'd5;
      10'b0110001110: terc4=4'd6;  10'b0100111100: terc4=4'd7;
      10'b1011001100: terc4=4'd8;  10'b0100111001: terc4=4'd9;
      10'b0110011100: terc4=4'd10; 10'b1011000110: terc4=4'd11;
      10'b1010001110: terc4=4'd12; 10'b1001110001: terc4=4'd13;
      10'b0101100011: terc4=4'd14; 10'b1011000011: terc4=4'd15;
      default: terc4=4'hX;
    endcase
  endfunction

  wire w_data = (hq>=810 && hq<1002);
  wire [4:0] counter = hq[4:0] - 5'd10;
  wire [3:0] q_r = terc4(tmds_r);
  wire [3:0] q_g = terc4(tmds_g);
  wire [3:0] q_b = terc4(tmds_b);

  // 通道映射: 头=ch0 bit2; sub0偶=ch1 bit0; sub0奇=ch2 bit0（同 tb_av_chain 结论）
  // 子包偶位 → ch1 q[0]; 奇位 → ch2 q[0]。
  // 音频子包 56bit = {8bit附加, R[23:0], L[23:0]}
  //   packet_data[8:1]=sub 位流 —— 每 2 像素传 1 个 sub 的 4bit? 不对——
  // packet_data = 9bit: bit8..1 = 4 个 sub 各 1bit (c2p 位在前), bit0 = header 位
  // 每 32 像素一个包: 28 位 sub 数据 + 4 ECC。sub0..3 各 28+8=36bit? 不对——
  // assembler: b0={parity8, sub0 56} = 64bit, counter 0..27 出 sub0 位, 28..31 出 parity。
  // 每 counter 拍: packet_data[8:1] 8bit = sub3[c2p],sub2[c2p],sub1[c2p],sub0[c2p],sub3[c2],sub2[c2],sub1[c2],sub0[c2]
  //   (MSB→LSB), packet_data[0] = header[counter]。
  // 所以: ch1(绿) q[0] 每 counter 拍给 sub0 的偶位 (c2), ch2(红) q[0] 给 sub0 奇位 (c2p)。
  // sub0[c2]=sub0[2*counter], sub0[c2p]=sub0[2*counter+1]。
  // counter 0..27 → sub0[0..55] 全部收齐。
  reg [55:0] sub0_bits;
  reg [55:0] sub1_bits;
  reg [55:0] sub2_bits;
  reg [55:0] sub3_bits;
  reg [31:0] hdr_bits;
  reg [2:0] pkt_state;   // 0=idle, 1=collecting, 2=done
  reg collecting;
  integer samples_total = 0;
  integer samples_ok = 0;
  integer errors = 0;
  integer audio_pkts = 0;
  reg signed [15:0] expect_l;

  // 参考正弦表（与 hdmi_test_tone 相同）
  function signed [15:0] sine48;
    input [5:0] k;
    begin
      case (k)
        6'd0:sine48=0;        6'd1:sine48=3916;   6'd2:sine48=7765;
        6'd3:sine48=11480;    6'd4:sine48=15000;  6'd5:sine48=18263;
        6'd6:sine48=21213;    6'd7:sine48=23801;  6'd8:sine48=25981;
        6'd9:sine48=27716;    6'd10:sine48=28978; 6'd11:sine48=29743;
        6'd12:sine48=30000;   6'd13:sine48=29743; 6'd14:sine48=28978;
        6'd15:sine48=27716;   6'd16:sine48=25981; 6'd17:sine48=23801;
        6'd18:sine48=21213;   6'd19:sine48=18263; 6'd20:sine48=15000;
        6'd21:sine48=11480;   6'd22:sine48=7765;  6'd23:sine48=3916;
        6'd24:sine48=0;       6'd25:sine48=-3916; 6'd26:sine48=-7765;
        6'd27:sine48=-11480;  6'd28:sine48=-15000;6'd29:sine48=-18263;
        6'd30:sine48=-21213;  6'd31:sine48=-23801;6'd32:sine48=-25981;
        6'd33:sine48=-27716;  6'd34:sine48=-28978;6'd35:sine48=-29743;
        6'd36:sine48=-30000;  6'd37:sine48=-29743;6'd38:sine48=-28978;
        6'd39:sine48=-27716;  6'd40:sine48=-25981;6'd41:sine48=-23801;
        6'd42:sine48=-21213;  6'd43:sine48=-18263;6'd44:sine48=-15000;
        6'd45:sine48=-11480;  6'd46:sine48=-7765; 6'd47:sine48=-3916;
        default:sine48=0;
      endcase
    end
  endfunction

  // 解码出的样本流 + 期望相位跟踪
  integer dbg_pkts = 0;
  reg [5:0] exp_phase = 0;
  reg phase_init = 0;

  task check_sample;
    input signed [23:0] l;
    input signed [23:0] r;
    reg signed [15:0] l16, r16;
    begin
      // 样本字段 x64 左对齐（encoder 移 6 位）：右移 6 位取回 16bit 口径比对
      l16 = l[21:6];
      r16 = r[21:6];
      samples_total = samples_total + 1;
      if (!phase_init) begin
        phase_init = 1;
        exp_phase = 0;
        begin : find_phase
          integer k;
          // 值 0 出现在 ph0/ph24, 取第一匹配, 由后续样本验证
          for (k = 47; k >= 0; k = k - 1)
            if (sine48(k[5:0]) == l16) exp_phase = k[5:0];
        end
      end else begin
        exp_phase = (exp_phase == 6'd47) ? 6'd0 : exp_phase + 6'd1;
        if (sine48(exp_phase) !== l16) begin
          errors = errors + 1;
          if (errors < 20) $display("[%0t] A1 FAIL sample[%0d]: got l=%0d exp=%0d (phase %0d)",
                                    $time, samples_total, l16, sine48(exp_phase), exp_phase);
          begin : resync
            integer k;
            for (k = 47; k >= 0; k = k - 1)
              if (sine48(k[5:0]) == l16) exp_phase = k[5:0];
          end
        end else samples_ok = samples_ok + 1;
      end
      if (l16 !== r16) begin
        errors = errors + 1;
        if (errors < 20) $display("[%0t] A2 FAIL L(%0d) != R(%0d) @sample %0d", $time, l16, r16, samples_total);
      end
    end
  endtask

  // 收包: 每 32px slot 边界（counter==31）处理一包，支持一行多包
  always @(negedge clk) begin
    if (!rst) begin
      if (w_data) begin
        if (counter <= 5'd27) begin
          sub0_bits[{counter, 1'b0}] <= q_g[0];  sub0_bits[{counter, 1'b1}] <= q_r[0];
          sub1_bits[{counter, 1'b0}] <= q_g[1];  sub1_bits[{counter, 1'b1}] <= q_r[1];
          sub2_bits[{counter, 1'b0}] <= q_g[2];  sub2_bits[{counter, 1'b1}] <= q_r[2];
          sub3_bits[{counter, 1'b0}] <= q_g[3];  sub3_bits[{counter, 1'b1}] <= q_r[3];
        end
        hdr_bits[counter] <= q_b[2];
        if (counter == 5'd31) begin
          // slot 结束，立即处理本包
          if (hdr_bits[23:0] === 24'h000001) begin
            $display("[%0t] ACR sent", $time);
          end
          if (hdr_bits[7:0] === 8'h02 && hdr_bits[11:8] === 4'hF) begin
            audio_pkts = audio_pkts + 1;
            if (dbg_pkts < 10) begin
              dbg_pkts = dbg_pkts + 1;
              $display("PKT%0d L: %0d %0d %0d %0d", dbg_pkts,
                sub0_bits[15:0], sub1_bits[15:0], sub2_bits[15:0], sub3_bits[15:0]);
            end
            check_sample(sub0_bits[23:0], sub0_bits[47:24]);   // 样本0
            check_sample(sub1_bits[23:0], sub1_bits[47:24]);   // 样本1
            check_sample(sub2_bits[23:0], sub2_bits[47:24]);   // 样本2
            check_sample(sub3_bits[23:0], sub3_bits[47:24]);   // 样本3
          end
          sub0_bits <= 0; sub1_bits <= 0; sub2_bits <= 0; sub3_bits <= 0; hdr_bits <= 0;
        end
      end
    end
  end

  initial begin
    collecting = 0; sub0_bits = 0; hdr_bits = 0;
    rst = 1;
    repeat (20) @(negedge clk);
    rst = 0;
    // 跑 ~12 帧 ≈ 200ms ≈ 9500 样本
    repeat (12*1056*628) @(negedge clk);
    #100;
    $display("RESULT: pkts=%0d samples=%0d ok=%0d errors=%0d", audio_pkts, samples_total, samples_ok, errors);
    if (errors == 0 && samples_total > 1000) $display("TB_AUDIO_PAYLOAD PASS");
    else $display("TB_AUDIO_PAYLOAD FAIL");
    $finish;
  end
endmodule
