`timescale 1ns/1ps
/*********************************************************************
 * hdmi_audio_packets.v -- 46-S3: 包内容生成层(符号层切分, 讲义
 *                         hdmi_audio_symbol_core 的"内容"半边)
 *
 * 职责: 按 ptype 生成数据岛包的 (header, sub0..sub3) —— ACR / 音频采样包 /
 *       Audio InfoFrame 三类的内容与 Null, **不含**调度(何槽发何包)与
 *       物理层(TERC4/前导/guard, 留在 hdmi_av_encoder)。
 * 输入: 契约层输出的 4 对样本(p_l* / p_r*, 乒乓缓冲锁存值) + frame_counter
 *       (CS 块 192 帧计数, 由 encoder 按 data_period 槽推进) + ptype。
 *
 * ★ 手册对标结论(46-S0, 详见 46/run_td/S0_包格式对标.md; 依据 = HDMI 1.3
 *   Table 5-8/5-10/5-11/5-12/5-13/5-15/8-4/8-5 + §7.1/7.2/7.3/7.6/8.2.2):
 *   - ACR: SB0=0x00(规范要求), SB1[7:4]=0+SB1[3:0]=CTS[19:16], SB2/3=CTS[15:8]/[7:0],
 *     SB4..6 同构放 N; 四子包相同。N=6144=128·fS/1000(§7.2.1 推荐式),
 *     CTS=40000=f_pixel/1000(§7.2.2, 40MHz 8bit 色深下 TMDS 钟=像素钟)。
 *   - 采样包: HB0=0x02, HB1={rsvd0,layout0,present=1111}(2ch×4样本 Layout 0,
 *     Table 7-6/7-7), HB2={B.3..0, flat=0000}(B=CS 块首帧, §7.1); 子包
 *     SB6={P_R,C_R,U_R,V_R,P_L,C_L,U_L,V_L}(Table 5-13); P=^(C,24bit样本)
 *     (IEC 60958 子帧偶校验); V/U=0 合规(V=0=有效); CS 位 25=1(48kHz 必填,
 *     Table 7-4), 位 2/20/21/33=IEC 60958 消费级扩展(Sink 不依赖)。
 *     16bit 样本经 <<6 放入 24bit 时隙(音量设计 ≈-13dBFS, 非左对齐惯例位,
 *     见 S0 文档备注1, 改动=听感变更不在架构卡内)。
 *   - InfoFrame: 0x84/0x01/0x0A; PB1=0x01(CT=0 L-PCM 强制 + CC=001=2ch);
 *     PB2=0(SF/SS 对 L-PCM shall always 0 —— "补全 48k/16bit"反而违规,
 *     46-S0 结论否定原方案卡 S4); 校验和 = 包头3字节+PB1..PB10+自身 ≡0
 *     (Table 5-15 原文)。
 *
 * ★ 改像素时钟必须重算 CTS(不变量): 128·fS = f_TMDS·N/CTS。
 *   CLK_KHZ / SAMPLE_KHZ 两参数推导 N/CTS(纯乘法, 无常数除法 —— TD 常数
 *   除法器坑见经验卡), 并由 generate 编译期断言把关失配。
 *********************************************************************/
module hdmi_audio_packets #(
  parameter BLIP_BOOST = 0   // 52-S1/S2: 0=blip 不增强(=50 默认响度 <<6); 52-S3 起改 2=<<8(+12dB) / 1=<<7
)(
  input  wire [7:0]  frame_counter,
  input  wire [15:0] p_l0, p_r0, p_l1, p_r1, p_l2, p_r2, p_l3, p_r3,
  input  wire [7:0]  ptype,
  input  wire        boost,            // 52-S3: 本包样本为 blip(来自桥 aud_boost, 电平)
  output reg  [23:0] pkt_header,
  output reg  [55:0] pkt_sub0, pkt_sub1, pkt_sub2, pkt_sub3
);
  // ---- ACR 参数化(46-S3): N = 128·fS(kHz), CTS = f_pixel(kHz) = f_pixel/1000 ----
  // 全部用定宽 localparam 算术推导(纯乘法, 无常数除法/无 parameter 位选 ——
  // TD 常数除法器与 parameter 位选坑见经验卡)。
  localparam [31:0] CLK_KHZ    = 32'd40000;              // 像素/TMDS 钟 kHz
  localparam [31:0] SAMPLE_KHZ = 32'd48;                 // 采样率 kHz
  localparam [19:0] ACR_N      = 20'd128 * SAMPLE_KHZ;   // 48kHz -> 6144
  localparam [19:0] ACR_CTS    = CLK_KHZ;                // 40MHz -> 40000

  // ---- 编译期断言: CTS·128·fS == f_pixel·N (§7.2 关系式整型恒等) ----
  // 失配时 elaborate 走入非法分支(越界位选)强制报错, 防改时序后静默失配。
  generate
    if (ACR_CTS * SAMPLE_KHZ * 128 != CLK_KHZ * ACR_N) begin : g_cts_mismatch
      // 本分支只在参数失配时被 elaborate -> 越界位选 = 编译期错误
      wire [3:0] cts_mismatch_assert = 4'd0;
      assign cts_mismatch_assert[31] = 1'b1;
    end
  endgenerate

  // ---- ACR 子包内容(位布局逐字段对照 Table 5-11, 见文件头) ----
  wire [55:0] acr_sub = {ACR_N[7:0], ACR_N[15:8], {4'd0, ACR_N[19:16]},
                         ACR_CTS[7:0], ACR_CTS[15:8], {4'd0, ACR_CTS[19:16]}, 8'd0};

  // ---- 音频采样包内容(Table 5-12/5-13): 16bit 样本 <<6 入 24bit 时隙 ----
  // 52-S3: boost=1 的样本(且仅 blip)按 BLIP_BOOST 位移单源增强; 其余源逐位
  // 与 48 相同(<<6)。24bit 满幅 = 32767x256, <<8 无溢出; 奇偶位由采样包
  // 模块按移位后 24bit 值重算, 包格式不变。
  function [23:0] smp24;
    input [15:0] s;
    input        b;
    begin
      if (b && BLIP_BOOST == 2)      smp24 = {s, 8'b0};
      else if (b && BLIP_BOOST == 1) smp24 = {s[15], s, 7'b0};
      else                           smp24 = {{2{s[15]}}, s, 6'b0};
    end
  endfunction
  wire [23:0] ahead; wire [55:0] as0, as1, as2, as3;
  hdmi_audio_sample_packet u_audio(frame_counter,
    smp24(p_l0,boost), smp24(p_r0,boost),
    smp24(p_l1,boost), smp24(p_r1,boost),
    smp24(p_l2,boost), smp24(p_r2,boost),
    smp24(p_l3,boost), smp24(p_r3,boost),
    ahead, as0, as1, as2, as3);

  // ---- Audio InfoFrame 内容(Table 8-4/8-5) ----
  wire [23:0] ihead; wire [55:0] is0, is1, is2, is3;
  hdmi_audio_info_frame u_info(ihead, is0, is1, is2, is3);

  // ---- 包内容复用(调度决策 ptype 由 encoder 给出) ----
  always @* begin
    pkt_header = 24'h0; pkt_sub0 = 56'h0; pkt_sub1 = 56'h0; pkt_sub2 = 56'h0; pkt_sub3 = 56'h0;
    case (ptype)
      8'h01:   begin pkt_header = 24'h000001; pkt_sub0 = acr_sub; pkt_sub1 = acr_sub; pkt_sub2 = acr_sub; pkt_sub3 = acr_sub; end
      8'h02:   begin pkt_header = ahead;      pkt_sub0 = as0;      pkt_sub1 = as1;      pkt_sub2 = as2;      pkt_sub3 = as3; end
      8'h84:   begin pkt_header = ihead;      pkt_sub0 = is0;      pkt_sub1 = is1;      pkt_sub2 = is2;      pkt_sub3 = is3; end
      default: begin /* Null: 全 0 (§5.3.2) */ end
    endcase
  end

endmodule
