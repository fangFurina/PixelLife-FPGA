`timescale 1ns/1ps
/*********************************************************************
 * tb_av_chain.v — 12 工程 HDMI AV 链结构验证（音频修复回归）
 * 链路: video_timing_data(内含 color_bar, 2拍) → video_delay(21拍)
 *        → hdmi_av_encoder(+hdmi_test_tone 48kHz)
 *
 * 验证项（修复前 hpos_r 恒为 0/1 → data_period 永不成立 → T2/T3/T4 全挂）:
 *  T1 对齐: de_r 行首像素处 hpos_r==0; de_r 期间 hpos_r 逐拍 +1
 *  T2 数据岛窗口: 岛 preamble/guard/data 均在消隐(de_r==0)且 hq∈[800,1004]
 *  T3 TERC4 合法: data 期间三通道均为 TERC4 码字; ch0 低2位透传 {vs,hs}
 *  T4 包头重组: 每帧出现 ACR(0x000001)/InfoFrame(0x0A0184)/Audio(hdr[7:0]==02,
 *     hdr[11:8]==F)/Null(0x000000); ACR sub0 通道重组==N/CTS 常量
 *  T5 视频前导: 1046..1053 处 ch1 出现 CTL=01 码 ⟺ vq<600; 每帧 4800/1200 px;
 *     行前导存在 ⟺ 该行 de 有效
 *  T6 音频节拍: 每帧 sample_strobe ≈ 795.8 (±2)
 *********************************************************************/
module tb_av_chain;
  reg clk = 0;
  reg rst = 1;
  always #12.5 clk = ~clk;    // 40MHz

  wire        read_req;
  wire        hs_t, vs_t, de_t, img_t;
  wire [10:0] hpos_t, vpos_t;
  wire        read_en;
  wire [23:0] rgb_pat = 24'h3C699C;
  wire        hs_r, vs_r, de_r, img_r;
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

  // ---- 1 拍对齐采样（tmds 输出反映上一拍的组合输入） ----
  reg [10:0] hq, vq;
  reg de_q, hs_q, vs_q;
  always @(posedge clk) begin
    hq <= hpos_r; vq <= vpos_r;
    de_q <= de_r; hs_q <= hs_r; vs_q <= vs_r;
  end

  // ---- TERC4 解码 ----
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
  function is_terc4;
    input [9:0] c;
    is_terc4 = (terc4(c) !== 4'hX);
  endfunction
  function is_ctrl;
    input [9:0] c;
    case (c)
      10'b1101010100,10'b0010101011,10'b0101010100,10'b1010101011: is_ctrl=1'b1;
      default: is_ctrl=1'b0;
    endcase
  endfunction

  // ---- 窗口（与 encoder 定义一致，基于 1 拍对齐后的 hq） ----
  wire w_dpre = (hq>=800 && hq<808);
  wire w_dgrd = (hq>=808 && hq<810) || (hq>=1002 && hq<1004);
  wire w_data = (hq>=810 && hq<1002);
  wire [4:0] counter = hq[4:0] - 5'd10;    // 岛内像素计数: hq=810 → 0（mod 32，5bit 模运算）
  wire [3:0] q_r = terc4(tmds_r);
  wire [3:0] q_g = terc4(tmds_g);
  wire [3:0] q_b = terc4(tmds_b);

  integer err = 0;
  integer n_acr = 0, n_aud = 0, n_ifr = 0, n_null = 0;
  integer vpre_px = 0, vgrd_px = 0;
  integer strobe_cnt = 0;
  integer frames = 0;
  integer lines_total = 0, lines_active = 0, lines_prematch = 0;
  integer cur_v = 0;
  reg had_vpre;
  reg armed;
  reg prev_de;
  reg [10:0] prev_hq;

  // ---- 帧统计（vs 下降沿） ----
  reg vs_qq;
  always @(posedge clk) begin
    vs_qq <= vs_q;
    if (!rst && armed && vs_qq === 1'b1 && vs_q === 1'b0) begin
      frames = frames + 1;
      if (frames == 2) begin
        // 首个完整帧结束：只清零不检查（armed 起点在帧中途，窗口不完整）
        n_acr=0; n_aud=0; n_ifr=0; n_null=0; vpre_px=0; vgrd_px=0; strobe_cnt=0;
        lines_total=0; lines_active=0; lines_prematch=0;
      end else if (frames >= 3) begin
        if (vpre_px != 4800) begin err=err+1; $display("T5 FAIL preamble px=%0d", vpre_px); end
        if (vgrd_px != 1200) begin err=err+1; $display("T5 FAIL guard px=%0d", vgrd_px); end
        if (n_acr < 1)        begin err=err+1; $display("T4 FAIL no ACR"); end
        if (n_ifr < 1)        begin err=err+1; $display("T4 FAIL no InfoFrame"); end
        if (n_aud < 100)      begin err=err+1; $display("T4 FAIL audio pkts=%0d", n_aud); end
        if (strobe_cnt < 793 || strobe_cnt > 798)
          begin err=err+1; $display("T6 FAIL strobes=%0d", strobe_cnt); end
        if (lines_prematch != lines_total)
          $display("NOTE lines=%0d active=%0d prematch=%0d", lines_total, lines_active, lines_prematch);
        $display("FRAME%0d: acr=%0d aud=%0d ifr=%0d null=%0d vpre=%0d vgrd=%0d strobe=%0d",
                 frames, n_acr, n_aud, n_ifr, n_null, vpre_px, vgrd_px, strobe_cnt);
        n_acr=0; n_aud=0; n_ifr=0; n_null=0; vpre_px=0; vgrd_px=0; strobe_cnt=0;
        lines_total=0; lines_active=0; lines_prematch=0;
      end
    end
  end

  // ---- 包头/子包重组 ----
  reg [31:0] hdr_shift;
  reg        hdr_ready;
  reg        sub0_e [0:27];
  reg        sub0_o [0:27];
  // ACR 期望值（46-S0 已按 HDMI 1.3 Table 5-11 复核：SB0=0, {SB1[3:0],SB2,SB3}=CTS
  // 20bit 零扩展高位对齐, {SB4[3:0],SB5,SB6}=N; 46-S3 起内容生成在 hdmi_audio_packets.v,
  // 手册口径逐字段断言见 tb_hdmi_packets/PKT 组）。N=6144=0x1800, CTS=40000=0x9C40
  wire [55:0] acr_exp = {8'h00, 8'h18, 8'h00, 8'h40, 8'h9C, 8'h00, 8'h00};
  wire [55:0] sub0_chk = {sub0_o[27],sub0_e[27],sub0_o[26],sub0_e[26],
                          sub0_o[25],sub0_e[25],sub0_o[24],sub0_e[24],
                          sub0_o[23],sub0_e[23],sub0_o[22],sub0_e[22],
                          sub0_o[21],sub0_e[21],sub0_o[20],sub0_e[20],
                          sub0_o[19],sub0_e[19],sub0_o[18],sub0_e[18],
                          sub0_o[17],sub0_e[17],sub0_o[16],sub0_e[16],
                          sub0_o[15],sub0_e[15],sub0_o[14],sub0_e[14],
                          sub0_o[13],sub0_e[13],sub0_o[12],sub0_e[12],
                          sub0_o[11],sub0_e[11],sub0_o[10],sub0_e[10],
                          sub0_o[9], sub0_e[9],  sub0_o[8],  sub0_e[8],
                          sub0_o[7], sub0_e[7],  sub0_o[6],  sub0_e[6],
                          sub0_o[5], sub0_e[5],  sub0_o[4],  sub0_e[4],
                          sub0_o[3], sub0_e[3],  sub0_o[2],  sub0_e[2],
                          sub0_o[1], sub0_e[1],  sub0_o[0],  sub0_e[0]};

  task classify; begin
    if (hdr_shift[23:0] === 24'h000001) begin
      n_acr = n_acr + 1;
      if (sub0_chk !== acr_exp) begin
        err=err+1; $display("T4 FAIL ACR sub0=%h exp=%h", sub0_chk, acr_exp);
      end
    end else if (hdr_shift[23:0] === 24'h0A0184) begin
      n_ifr = n_ifr + 1;
    end else if (hdr_shift[7:0] === 8'h02 && hdr_shift[11:8] === 4'hF) begin
      n_aud = n_aud + 1;
    end else if (hdr_shift[23:0] === 24'h000000) begin
      n_null = n_null + 1;
    end else begin
      err=err+1; $display("T4 FAIL unknown header=%h", hdr_shift[23:0]);
    end
  end endtask

  // 视频前导检测: ch1 CTL=01 码（preamble 期 control_data[3:2]={0,1}）
  wire pre_now = (hq>=1046 && hq<1054) && (tmds_g === 10'b0010101011);
  wire nopre_now = (hq>=1046 && hq<1054) && (tmds_g === 10'b1101010100);
  // 视频保护带: ch1 = 0100110011
  wire grd_now = (hq>=1054) && (tmds_g === 10'b0100110011);
  wire nogrd_now = (hq>=1054) && (is_ctrl(tmds_g));

  always @(negedge clk) begin
    if (!rst && armed) begin
      // ---- T2: 岛窗口在消隐内 ----
      if ((w_dpre || w_dgrd || w_data) && de_q) begin
        err=err+1; $display("[%0t] T2 FAIL island in active hq=%0d", $time, hq);
      end
      // ---- T3: TERC4 合法 + ch0 低2位透传同步 ----
      if (w_data) begin
        if (!is_terc4(tmds_r) || !is_terc4(tmds_g) || !is_terc4(tmds_b)) begin
          err=err+1; $display("[%0t] T3 FAIL non-TERC4 hq=%0d", $time, hq);
        end
        if ({q_b[1], q_b[0]} !== {vs_q, hs_q}) begin
          err=err+1; $display("[%0t] T3 FAIL sync trans {%b,%b} vs {%b,%b}",
                               $time, q_b[1], q_b[0], vs_q, hs_q);
        end
      end
      if (w_dpre || pre_now || nopre_now) begin
        if (!is_ctrl(tmds_g) || !is_ctrl(tmds_r))
          begin err=err+1; $display("[%0t] T3 FAIL preamble non-ctrl", $time); end
      end
      // ---- T5: 前导/保护带 与 vpos 等价 ----
      if (hq>=1046 && hq<1054) begin
        if (pre_now && vq>=600) begin
          err=err+1; $display("[%0t] T5 FAIL pre before blank vq=%0d", $time, vq);
        end
        if (nopre_now && vq<600) begin
          err=err+1; $display("[%0t] T5 FAIL no pre before active vq=%0d", $time, vq);
        end
        if (!pre_now && !nopre_now) begin
          err=err+1; $display("[%0t] T5 FAIL bad ctl code in pre window g=%b", $time, tmds_g);
        end
        if (pre_now) vpre_px = vpre_px + 1;
        if (pre_now) had_vpre = 1'b1;
      end
      if (hq>=1054) begin
        if (grd_now && vq>=600) begin
          err=err+1; $display("[%0t] T5 FAIL guard before blank vq=%0d", $time, vq);
        end
        if (grd_now) vgrd_px = vgrd_px + 1;
        else if (!nogrd_now) begin
          err=err+1; $display("[%0t] T5 FAIL bad ctl code in guard window g=%b", $time, tmds_g);
        end
      end
      // ---- 行首: T5 等价 + T1 ----
      if (hq === 11'd0) begin
        lines_total = lines_total + 1;
        if (de_q) lines_active = lines_active + 1;
        if (had_vpre === de_q) lines_prematch = lines_prematch + 1;
        else begin
          err=err+1;
          $display("[%0t] T5 FAIL line vpos=%0d active=%b had_pre=%b",
                   $time, vq, de_q, had_vpre);
        end
        had_vpre = 1'b0;
        if (de_q) begin
          if (prev_de) begin  // de 连续跨行（异常）
            err=err+1; $display("[%0t] T1 FAIL de across line wrap", $time);
          end
        end
      end else if (hq < 800) begin
        if (de_q && prev_de) begin
          if (hq !== (prev_hq + 11'd1)) begin
            err=err+1; $display("[%0t] T1 FAIL hpos jump %0d->%0d", $time, prev_hq, hq);
          end
        end
      end
      prev_hq = hq; prev_de = de_q;
    end
  end

  // ---- 包头收集与判定（negedge, 非阻塞移位 + 次拍判定） ----
  // HDMI 数据岛通道映射（按 packet_data 拼接序推导，MSB 在左）:
  //   pd[0]=b4[counter](包头位) → island[2] → ch0 q[2]
  //   pd[1]=b0[c2](sub0偶)      → island[4] → ch1 q[0]
  //   pd[5]=b0[c2p](sub0奇)     → island[8] → ch2 q[0]
  //   ch0 q[1:0]={vs,hs}; ch1=各sub偶位; ch2=各sub奇位
  always @(negedge clk) begin
    if (!rst && armed) begin
      if (w_data) begin
        if (hdr_ready) begin
          classify;
          hdr_ready <= 1'b0;
        end
        hdr_shift <= {q_b[2], hdr_shift[31:1]};       // 包头位在 ch0 bit2
        if (counter <= 5'd27) begin
          sub0_e[counter] <= q_g[0];                  // sub0 偶位在 ch1 bit0
          sub0_o[counter] <= q_r[0];                  // sub0 奇位在 ch2 bit0
        end
        if (counter == 5'd31) hdr_ready <= 1'b1;
      end else if (hdr_ready) begin
        classify;                    // 行末最后一个包
        hdr_ready <= 1'b0;
      end
    end
  end

  // ---- T6: strobe 计数 ----
  always @(posedge clk) if (!rst && armed && tone_strobe) strobe_cnt = strobe_cnt + 1;

  // ---- DEBUG: 已完成定位（通道映射: 头=ch0bit2, sub0偶=ch1bit0, sub0奇=ch2bit0），保留对照接口备用 ----
  wire [11:0] dbg_island = u_enc.island_data;
  wire [7:0]  dbg_ptype  = u_enc.ptype;

  integer i;
  initial begin
    for (i=0;i<28;i=i+1) begin sub0_e[i]=0; sub0_o[i]=0; end
    hdr_shift=0; hdr_ready=0;
    had_vpre=0; armed=0; prev_de=0; prev_hq=0;
    rst = 1;
    repeat (20) @(negedge clk);
    rst = 0;
    repeat (30) @(negedge clk);
    armed = 1;                       // 延迟链填满后开始检查
    repeat (5*1056*628 + 100) @(negedge clk);
    #100;
    if (err == 0) $display("TB_AV_CHAIN PASS");
    else           $display("TB_AV_CHAIN FAIL errors=%0d", err);
    $finish;
  end
endmodule
