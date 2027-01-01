`timescale 1ns/1ps
/*********************************************************************
 * audio_fifo_cdc.v -- 38 D09-S1: 音频跨域缓冲(纯结构包装, 不含任何时序判断)
 *
 * 写侧 = sd_card_clk(sd_card 读卡域) / 读侧 = video_clk(像素 40MHz 域)。
 * 内含 1 个 rfifo_32_32_512(32bit x 512 = 10.7ms @48kHz 立体声), 即 .al 已登记的
 * al_ip/afifo_32_16_256.ipc 生成的同一个 IP(frame_read_write.v 里的 read_buf 同款,
 * 上板已验证)。**本步不新增任何 IP 文件/登记**。
 *
 * ---- 端口语义(照 al_ip/afifo_32_16_256.v 生成源码逐条核对, 不信注释) ----
 *   模块名 rfifo_32_32_512(SHOW_AHEAD_EN=0 / OUTREG_EN="NOREG")
 *     clkw = 写时钟(sd_card_clk)   clkr = 读时钟(video_clk)
 *     full_flag / afull / wrusedw  -> **写时钟域**
 *     empty_flag / rdusedw         -> **读时钟域**
 *     re -> dout 为同步读: re 有效后**下一拍** dout 才有效(valid = re_r1 & ~empty_flag_r1)
 *     rst 为异步清(高有效), 内部两侧各自"异步置位 + 同步释放"(asy_w_rst/asy_r_rst 2FF)
 *
 * ★ 搬运器在 wav_stream_player 里到 FIFO 写口有 ring_re -> ring_q -> buf_wr_en 两拍
 *   流水, 所以水位门必须取 **afull**(AL_FULL_NUM=509) 而不是 full(511) —— 用 full 会
 *   在最后 1~2 帧上写溢出丢帧(音频表现为瞬时咔哒)。
 *********************************************************************/
module audio_fifo_cdc(
  input  wire        wr_clk,     // sd_card_clk 50MHz
  input  wire        rd_clk,     // video_clk  40MHz
  input  wire        rst,        // 异步复位, 高有效
  // ---- 写口(sd 域) ----
  input  wire [31:0] wr_data,    // {R[15:0], L[15:0]}
  input  wire        wr_en,
  output wire        wr_full,    // 写侧满(511)
  output wire        wr_afull,   // 写侧近满(509) -- 播放器水位门用这个
  output wire [8:0]  wr_used,    // 写侧已存帧数(0..511)
  // ---- 读口(video 域) ----
  input  wire        rd_en,
  output wire [31:0] rd_data,
  output wire        rd_empty,   // 读侧空
  output wire [8:0]  rd_used     // 读侧可读帧数(0..511, 保守: 灰码同步有延迟)
);
  rfifo_32_32_512 u_fifo(
    .rst        (rst      ),
    .clkw       (wr_clk   ),
    .clkr       (rd_clk   ),
    .we         (wr_en    ),
    .di         (wr_data  ),
    .re         (rd_en    ),
    .dout       (rd_data  ),
    .valid      (         ),
    .full_flag  (wr_full  ),
    .empty_flag (rd_empty ),
    .afull      (wr_afull ),
    .aempty     (         ),
    .wrusedw    (wr_used  ),
    .rdusedw    (rd_used  )
  );
endmodule
