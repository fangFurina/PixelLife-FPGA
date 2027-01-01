`timescale 1ns/1ps
/*********************************************************************
 * tb_hdmi_packets.v -- 46-S0: 三类 HDMI 音频包「手册字段」对标 TB (PKT)
 *
 * 手册侧 = HDMI 1.3 表 5-10/5-11(ACR)/5-12/5-13(采样包)/5-15(InfoFrame
 * 校验和)/8-4/8-5(Audio InfoFrame) + §7.1/7.2/7.3/7.6/8.2.2 条文,
 * 期望值全部由手册位定义 + §7.2 公式(N=128*fS/1000, CTS=fTMDS*N/128fS)
 * 推出, **不从 RTL 拼接布局反推**。对标结论: run_td/S0_包格式对标.md。
 *
 * 物理层承载完整性(TERC4/BCH/包头重组)已由 tb_av_chain(T2/T3/T4)与
 * tb_audio_payload(A1~A4)覆盖, 本 TB 直接采 encoder 包内容层
 * (ptype/header/sub0..3/frame_counter, 层次引用, 与 tb_av_chain 的
 * debug 用法同风格), 断言逐字段字节布局。
 *
 * 断言表(每条一判):
 *  A1 ACR 包头 HB0=0x01(HB1/HB2 sink 忽略=0)      [Table 5-10]
 *  A2 ACR SB0=0                                   [Table 5-11]
 *  A3 ACR {SB1[3:0],SB2,SB3}==CTS_EXP, SB1[7:4]=0 [Table 5-11]
 *  A4 ACR {SB4[3:0],SB5,SB6}==N_EXP,  SB4[7:4]=0  [Table 5-11]
 *  A5 ACR 四子包相同                              [Table 5-11 原文]
 *  A6 N_EXP 在 §7.2.1 区间 [128fS/1500, 128fS/300]; CTS 整数
 *  S1 音频包头 HB0=0x02                           [Table 5-12]
 *  S2 HB1={3'b0,layout=0,present=1111}=0x0F       [Table 5-12 + 7-6/7-7]
 *  S3 HB2 高 4 位=B.3..0==(fc_this+X==0), 低 4 位 sample_flat=0 [5-12/7.1/7.6]
 *  S4 帧计数每包+4、192 回绕(188->0)              [7.6 CS 块]
 *  S5 每子包: L/R 字段位[5:0]=0 且 [23:22]==[21:20](符号扩展一致),
 *     tone 下 L==R; U/V 位=0                      [Table 5-13]
 *  S6 SB6={P_R,C_R,0,0,P_L,C_L,0,0}; P=^(C,24bit 样本)(IEC 60958 子帧
 *     偶校验); CS 位 25 必 1、24/26/27 必 0        [Table 5-13 + §7.3 表 7-4]
 *  S7 B.0 置位的音频包间隔恰 48 包                 [7.1/7.6]
 *  F1 IF 包头 0x84/0x01/0x0A, HB2[7:5]=0          [Table 8-4]
 *  F2 PB1=0b0000_0001 (CT=0 为 L-PCM 强制; CC=001=2ch) [Table 8-5]
 *  F3 PB2=0 (SF/SS 对 L-PCM shall always 0)       [§8.2.2 原文]
 *  F4 PB3..PB6=0, PB7..PB27=0                     [Table 8-5]
 *  F5 校验和: HB0+HB1+HB2+PB1..PB10+PB0 ≡ 0 (mod 256) [Table 5-15 原文]
 *  F6 IF 每帧 >=1 (>=每 2 场 1 次)                 [§8.2.2]
 *  N1 Null 包全 0                                 [§5.3.2]
 *  C1 每帧: ACR>=1、音频包>=100                    [tb_av_chain T4 同口径]
 *
 * 字节序: 子包 sub[7:0]=SB0(先发), sub[15:8]=SB1, ... sub[55:48]=SB6;
 *         包头 header[7:0]=HB0(先发), [15:8]=HB1, [23:16]=HB2。
 *********************************************************************/
module tb_hdmi_packets;
  reg clk = 0;
  reg rst = 1;
  always #12.5 clk = ~clk;    // 40MHz

  wire        read_req;
  wire        hs_t, vs_t, de_t, img_t;
  wire [10:0] hpos_t, vpos_t;
  wire        read_en;
  wire [23:0] rgb_pat = 24'h3C699C;
  wire        hs_r, vs_r, de_r;
  wire [10:0] hpos_r, vpos_r;
  wire [23:0] vout_data;
  wire        tone_strobe;
  wire signed [15:0] tone_l, tone_r;
  wire [9:0]  tmds_r, tmds_g, tmds_b;
  wire [7:0]  dbg;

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
    .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b),
    .debug_packet_type(dbg)
  );

  // ---- 手册侧期望值(公式推导, 非反推); 乘法用 64bit 防 40e6*6144 溢出 ----
  localparam [31:0] FS_HZ   = 32'd48000;
  localparam [31:0] CLK_HZ  = 32'd40000000;
  localparam [63:0] DEN     = 32'd128 * FS_HZ;                    // 6.144e6
  localparam [31:0] N_EXP   = DEN / 32'd1000;                     // 6144
  localparam [63:0] NUM     = CLK_HZ * N_EXP;                     // 2.4576e11
  localparam [31:0] CTS_EXP = NUM / DEN;                          // 40000
  localparam [63:0] CTS_REM = NUM % DEN;                          // 0
  localparam [31:0] N_MIN   = DEN / 32'd1500;                     // 4096
  localparam [31:0] N_MAX   = DEN / 32'd300;                      // 20480
  localparam [23:0] ACR_HDR = 24'h000001;
  localparam [23:0] IF_HDR  = 24'h0A0184;

  integer err = 0;
  integer n_acr = 0, n_aud = 0, n_ifr = 0, n_null = 0;
  integer frames = 0;
  integer aud_total = 0, b0_dist = 0, b0_seen = 0, cs25_hits = 0;
  integer shown_acr = 0, shown_aud = 0, shown_if = 0;
  reg armed;
  reg [7:0] prev_fc;
  reg fc_valid = 0;

  // 1 拍对齐(与 tb_av_chain 同法)
  reg [10:0] hq, vq;
  reg de_q;
  always @(posedge clk) begin hq <= hpos_r; vq <= vpos_r; de_q <= de_r; end

  wire w_data   = (hq>=810 && hq<1002);
  wire [4:0] counter = hq[4:0] - 5'd10;    // 岛内像素计数: hq=810 -> 0

  // ---- ACR 包内容检查 ----
  task check_acr; begin
    if (u_enc.sub1 !== u_enc.sub0 || u_enc.sub2 !== u_enc.sub0 || u_enc.sub3 !== u_enc.sub0) begin
      err=err+1; $display("A5 FAIL ACR subpackets differ"); end
    if (u_enc.sub0[7:0] !== 8'h00) begin
      err=err+1; $display("A2 FAIL ACR SB0=%02x exp=00", u_enc.sub0[7:0]); end
    if (u_enc.sub0[15:12] !== 4'b0000) begin
      err=err+1; $display("A3 FAIL ACR SB1[7:4]=%b exp=0000", u_enc.sub0[15:12]); end
    if ({u_enc.sub0[11:8], u_enc.sub0[23:16], u_enc.sub0[31:24]} !== CTS_EXP[19:0]) begin
      err=err+1; $display("A3 FAIL ACR CTS=%05x exp=%05x",
                          {u_enc.sub0[11:8], u_enc.sub0[23:16], u_enc.sub0[31:24]}, CTS_EXP[19:0]); end
    if (u_enc.sub0[39:36] !== 4'b0000) begin
      err=err+1; $display("A4 FAIL ACR SB4[7:4]=%b exp=0000", u_enc.sub0[39:36]); end
    if ({u_enc.sub0[35:32], u_enc.sub0[47:40], u_enc.sub0[55:48]} !== N_EXP[19:0]) begin
      err=err+1; $display("A4 FAIL ACR N=%05x exp=%05x",
                          {u_enc.sub0[35:32], u_enc.sub0[47:40], u_enc.sub0[55:48]}, N_EXP[19:0]); end
    if (shown_acr == 0) begin
      shown_acr = 1;
      $display("ACR SB0..SB6=%02x %02x %02x %02x %02x %02x %02x | 手册: 00 | 0+CTS19..16=%02x | CTS15..8=%02x | CTS7..0=%02x | 0+N19..16=%02x | N15..8=%02x | N7..0=%02x",
               u_enc.sub0[7:0], u_enc.sub0[15:8], u_enc.sub0[23:16], u_enc.sub0[31:24],
               u_enc.sub0[39:32], u_enc.sub0[47:40], u_enc.sub0[55:48],
               CTS_EXP[19:16], CTS_EXP[15:8], CTS_EXP[7:0],
               N_EXP[19:16], N_EXP[15:8], N_EXP[7:0]);
    end
  end endtask

  // ---- 音频采样包内容检查 ----
  task check_audio;
    reg [23:0] fld_l, fld_r;
    reg [7:0] sb6;
    reg [7:0] fc_k, i0w, i1w, i2w, i3w, pos;
    reg cl, cr, pl, pr;
    integer x;
    begin
    fc_k = u_enc.frame_counter;
    // S2: HB1 = {rsvd=000, layout=0, present=1111}
    if (u_enc.header[15:8] !== 8'h0F) begin
      err=err+1; $display("S2 FAIL HB1=%02x exp=0F (rsvd=0,layout=0,present=1111)",
                          u_enc.header[15:8]); end
    // S3: sample_flat=0 + B 位 == (fc_k+X==0)
    if (u_enc.header[19:16] !== 4'b0000) begin
      err=err+1; $display("S3 FAIL sample_flat=%b exp=0000", u_enc.header[19:16]); end
    i0w = fc_k; i1w = fc_k + 8'd1; i2w = fc_k + 8'd2; i3w = fc_k + 8'd3;
    if (i1w >= 8'd192) i1w = i1w - 8'd192;
    if (i2w >= 8'd192) i2w = i2w - 8'd192;
    if (i3w >= 8'd192) i3w = i3w - 8'd192;
    if (u_enc.header[23:20] !== {i3w==8'd0, i2w==8'd0, i1w==8'd0, i0w==8'd0}) begin
      err=err+1; $display("S3 FAIL HB2.B=%b exp fc=%0d", u_enc.header[23:20], fc_k); end
    // S4: 帧计数连续 +4, 188->0 回绕
    if (fc_valid) begin
      if (prev_fc >= 8'd188) begin
        if (fc_k !== prev_fc - 8'd188) begin
          err=err+1; $display("S4 FAIL fc %0d->%0d exp wrap->0", prev_fc, fc_k); end
      end else begin
        if (fc_k !== prev_fc + 8'd4) begin
          err=err+1; $display("S4 FAIL fc %0d->%0d exp +4", prev_fc, fc_k); end
      end
    end
    fc_valid = 1;
    prev_fc = fc_k;
    // S5/S6: 逐子包字节布局
    for (x=0; x<4; x=x+1) begin
      case (x)
        0: begin fld_l=u_enc.sub0[23:0];  fld_r=u_enc.sub0[47:24]; sb6=u_enc.sub0[55:48]; end
        1: begin fld_l=u_enc.sub1[23:0];  fld_r=u_enc.sub1[47:24]; sb6=u_enc.sub1[55:48]; end
        2: begin fld_l=u_enc.sub2[23:0];  fld_r=u_enc.sub2[47:24]; sb6=u_enc.sub2[55:48]; end
        3: begin fld_l=u_enc.sub3[23:0];  fld_r=u_enc.sub3[47:24]; sb6=u_enc.sub3[55:48]; end
      endcase
      if (fld_l[5:0] !== 6'b0) begin
        err=err+1; $display("S5 FAIL sub%0d L[5:0]=%b exp=0", x, fld_l[5:0]); end
      if (fld_r[5:0] !== 6'b0) begin
        err=err+1; $display("S5 FAIL sub%0d R[5:0]=%b exp=0", x, fld_r[5:0]); end
      if (fld_l[23] !== fld_l[21] || fld_l[22] !== fld_l[21]) begin
        err=err+1; $display("S5 FAIL sub%0d L signext %b%b vs %b", x, fld_l[23], fld_l[22], fld_l[21]); end
      if (fld_r[23] !== fld_r[21] || fld_r[22] !== fld_r[21]) begin
        err=err+1; $display("S5 FAIL sub%0d R signext %b%b vs %b", x, fld_r[23], fld_r[22], fld_r[21]); end
      if (fld_l !== fld_r) begin
        err=err+1; $display("S5 FAIL sub%0d L!=R (tone 双声道同值)", x); end
      if (sb6[5:4] !== 2'b00 || sb6[1:0] !== 2'b00) begin
        err=err+1; $display("S5 FAIL sub%0d SB6 UV=%b%b exp 0", x, sb6[5:4], sb6[1:0]); end
      cl = sb6[2]; cr = sb6[6]; pl = sb6[3]; pr = sb6[7];
      if (pl !== (^{cl, fld_l})) begin
        err=err+1; $display("S6 FAIL sub%0d P_L=%b exp %b", x, pl, ^{cl, fld_l}); end
      if (pr !== (^{cr, fld_r})) begin
        err=err+1; $display("S6 FAIL sub%0d P_R=%b exp %b", x, pr, ^{cr, fld_r}); end
      // CS 块位置 = fc_k + x (mod 192); 位 25 必 1(48kHz), 24/26/27 必 0
      pos = fc_k + x;
      if (pos >= 8'd192) pos = pos - 8'd192;
      if (pos == 8'd25) begin
        cs25_hits = cs25_hits + 1;
        if (cl !== 1'b1) begin err=err+1; $display("S6 FAIL CS pos25 C_L=%b exp 1 (48kHz)", cl); end
        if (cr !== 1'b1) begin err=err+1; $display("S6 FAIL CS pos25 C_R=%b exp 1 (48kHz)", cr); end
      end
      if (pos == 8'd24 || pos == 8'd26 || pos == 8'd27) begin
        if (cl !== 1'b0) begin err=err+1; $display("S6 FAIL CS pos%0d C_L=%b exp 0", pos, cl); end
        if (cr !== 1'b0) begin err=err+1; $display("S6 FAIL CS pos%0d C_R=%b exp 0", pos, cr); end
      end
    end
    // S7: B.0 间隔恰 48 包
    b0_dist = b0_dist + 1;
    if (u_enc.header[20]) begin
      if (b0_seen && b0_dist != 48) begin
        err=err+1; $display("S7 FAIL B.0 间隔=%0d exp 48", b0_dist); end
      b0_seen = 1; b0_dist = 0;
    end
    aud_total = aud_total + 1;
    if (shown_aud == 0) begin
      shown_aud = 1;
      $display("AUD hdr HB0=%02x HB1=%02x HB2=%02x (HB1=0F: rsvd0+layout0+present1111; HB2=B.3..0+flat0)",
               u_enc.header[7:0], u_enc.header[15:8], u_enc.header[23:16]);
      $display("AUD SB0=%014h (L[23:0]|R[23:0]|{P_R,C_R,U_R,V_R,P_L,C_L,U_L,V_L}); V=0/U=0 合规(IEC 60958: V=0=有效); 样本位于 24bit 时隙[21:6]=<<6 音量设计(S0 文档备注1)", u_enc.sub0);
    end
  end endtask

  // ---- Audio InfoFrame 内容检查 ----
  task check_if;
    reg [7:0] sum;
    begin
    if (u_enc.header[23:21] !== 3'b000) begin
      err=err+1; $display("F1 FAIL HB2[7:5]=%b exp 000", u_enc.header[23:21]); end
    if (u_enc.sub0[15:8] !== 8'b0000_0001) begin
      err=err+1; $display("F2 FAIL PB1=%02x exp 01 (CT=0, rsvd=0, CC=001=2ch)", u_enc.sub0[15:8]); end
    if (u_enc.sub0[23:16] !== 8'h00) begin
      err=err+1; $display("F3 FAIL PB2=%02x exp 00 (SF/SS shall always 0 for L-PCM)", u_enc.sub0[23:16]); end
    if (u_enc.sub0[55:24] !== 32'h0) begin
      err=err+1; $display("F4 FAIL PB3..PB6!=0: %08x", u_enc.sub0[55:24]); end
    if (u_enc.sub1 !== 56'h0 || u_enc.sub2 !== 56'h0 || u_enc.sub3 !== 56'h0) begin
      err=err+1; $display("F4 FAIL PB7..PB27!=0"); end
    // F5: HB0+HB1+HB2 + PB0..PB10 ≡ 0 (PB7..PB10 已由 F4 断言为 0, 显式计入)
    sum = u_enc.header[7:0] + u_enc.header[15:8] + u_enc.header[23:16]
        + u_enc.sub0[7:0] + u_enc.sub0[15:8] + u_enc.sub0[23:16]
        + u_enc.sub0[31:24] + u_enc.sub0[39:32] + u_enc.sub0[47:40] + u_enc.sub0[55:48]
        + u_enc.sub1[7:0] + u_enc.sub1[15:8] + u_enc.sub1[23:16] + u_enc.sub1[31:24];
    if (sum !== 8'h00) begin
      err=err+1; $display("F5 FAIL InfoFrame checksum sum=%02x exp 00", sum); end
    if (shown_if == 0) begin
      shown_if = 1;
      $display("IF HB0=%02x HB1=%02x HB2=%02x PB0=%02x PB1=%02x PB2=%02x (chk=包头3字节+PB1..PB10+自身=0, Table 5-15)",
               u_enc.header[7:0], u_enc.header[15:8], u_enc.header[23:16],
               u_enc.sub0[7:0], u_enc.sub0[15:8], u_enc.sub0[23:16]);
    end
  end endtask

  // ---- 包捕获(窗口首拍 counter==0, ptype 已于前一拍 psel 更新并稳定) ----
  always @(negedge clk) begin
    if (!rst && armed && w_data && counter == 5'd0) begin
      if (u_enc.header === ACR_HDR) begin
        n_acr = n_acr + 1; check_acr;
      end else if (u_enc.header[7:0] === 8'h02) begin
        n_aud = n_aud + 1; check_audio;
      end else if (u_enc.header === IF_HDR) begin
        n_ifr = n_ifr + 1; check_if;
      end else if (u_enc.header === 24'h0) begin
        n_null = n_null + 1;
        if (u_enc.sub0 !== 56'h0 || u_enc.sub1 !== 56'h0 || u_enc.sub2 !== 56'h0 || u_enc.sub3 !== 56'h0) begin
          err=err+1; $display("N1 FAIL Null 包子包非全 0"); end
      end else begin
        err=err+1; $display("FAIL unknown header=%06x", u_enc.header);
      end
    end
  end

  // ---- 帧统计(vs 下降沿) ----
  reg vs_qq, vs_q;
  always @(posedge clk) begin vs_q <= vs_r; vs_qq <= vs_q; end
  always @(posedge clk) begin
    if (!rst && armed && vs_qq === 1'b1 && vs_q === 1'b0) begin
      frames = frames + 1;
      if (frames >= 2) begin
        if (n_acr < 1)  begin err=err+1; $display("C1 FAIL frame%0d no ACR", frames); end
        if (n_ifr < 1)  begin err=err+1; $display("F6/C1 FAIL frame%0d no InfoFrame", frames); end
        if (n_aud < 100) begin err=err+1; $display("C1 FAIL frame%0d aud=%0d", frames, n_aud); end
        $display("FRAME%0d: acr=%0d aud=%0d ifr=%0d null=%0d", frames, n_acr, n_aud, n_ifr, n_null);
      end
      n_acr=0; n_aud=0; n_ifr=0; n_null=0;
    end
  end

  initial begin
    prev_fc = 0;
    rst = 1;
    repeat (20) @(negedge clk);
    rst = 0;
    repeat (30) @(negedge clk);
    armed = 1;
    repeat (6*1056*628 + 100) @(negedge clk);
    #100;
    if (N_EXP < N_MIN || N_EXP > N_MAX) begin
      err=err+1; $display("A6 FAIL N=%0d 超出 §7.2.1 区间 [%0d, %0d]", N_EXP, N_MIN, N_MAX); end
    if (CTS_REM !== 64'd0) begin
      err=err+1; $display("A6 FAIL CTS 非整数 (rem=%0d)", CTS_REM); end
    $display("A6 N=%0d (区间 %0d..%0d), CTS=%0d(整), CS pos25(48kHz)命中=%0d, 音频包总数=%0d",
             N_EXP, N_MIN, N_MAX, CTS_EXP, cs25_hits, aud_total);
    if (cs25_hits < 8) begin
      err=err+1; $display("S6 FAIL CS pos25 命中过少=%0d", cs25_hits); end
    if (err == 0) $display("TB_HDMI_PACKETS PASS");
    else          $display("TB_HDMI_PACKETS FAIL errors=%0d", err);
    $finish;
  end
endmodule
