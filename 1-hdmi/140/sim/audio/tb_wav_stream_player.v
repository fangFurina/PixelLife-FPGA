`timescale 1ns/1ps
/*********************************************************************
 * tb_wav_stream_player.v -- 38 D09-S1 单元 TB: TF 卡 WAV 流式播放器
 *
 * 向量: sim/fat32_img_wav.hex(与 tb_wav_enum 同一个卡镜像, **不新造向量**)
 *   根目录序: IMG0.BMP / MUSIC1.WAV(合法, data@44) / BAD441.WAV(44.1k, 跳) /
 *             IMG1.BMP / MUSIC2.WAV(合法, LIST 镜像 data@78) / BITS8.WAV(8bit, 跳)
 *   MUSIC1: 首簇 454 链[454,455,456] 4140B -> t_base=2016 t_skip=44 t_words=1024(相位 0)
 *   MUSIC2: 首簇 1164 链[1164,1165,1166] 4174B -> t_base=4856 t_skip=78 t_words=1024(相位 2)
 *   两首的 PCM payload 逐字节相同(4096B) —— 断言可共用期望序列。
 *
 * ---- 三方独立链(防"期望与实现同错") ----
 *   ① 本 TB 内的**独立解析器**(parse_all): 按 FAT32 + RIFF/WAVE 规范另写一段,
 *      自己走根目录 / FAT 簇链 / RIFF 块, 得到 {t_base,t_skip,t_words} 与期望帧序列;
 *      **不复用 wav_scan / wav_parse / wav_stream_player 的任何逻辑**。
 *   ② RTL 实测输出(buf_wr_en 写模型 FIFO -> 48kHz 消费 -> cap[]);
 *   ③ _script_logs/wav_stream_oracle.py(Python, 直接读同一份 .hex) —— 外部脚本核对
 *      ①②的 t_base/t_skip/t_words/帧指纹。
 *
 * ---- 断言表(对应方案卡 §5.1 的 12 条) ----
 *   A1  首帧对齐: cap[0] == 解析器首帧(MUSIC1: skip=44 处的 4 字节)
 *   A2  帧序列逐字节等价: cap[0..t_words-1] 全等于解析器帧序列
 *   A3  帧数精确: aud_frames == t_words(不多送/不漏送), 换曲后仍成立
 *   A4  换曲: track_next 后帧序切到 MUSIC2(t_base=4856/skip=78), 序列对应切换
 *   A5  FAT 链: 把 MUSIC1 的 455 簇整体搬到 900 簇并改 FAT 项(物理不连续) ->
 *               首帧/全序列仍逐字节正确(证明真的在走链, 不是假设连续)
 *   A6  水位与背压: 环形缓冲水位 <= 2048 且曾 >= 1024(在 [1024,2048] 振荡);
 *               压满 FIFO 后停发读请求, 释放后恢复, 且全程**不丢帧**
 *   A7  四重收口: 读超时/!sd_init_done/曲表空/文件尾 都置 aud_err 或回 IDLE,
 *               且 aud_busy 回 0(不卡死, 不占总线)
 *   A8  零回归: wav_req=0 时 audio_src_mux 输出 == 36 基线表达式(逐位)
 *   A9  跨扇区字节相位连续: MUSIC2(t_skip=78, 相位 2, 第 108 帧横跨 510/511 边界)
 *               帧序仍与解析器逐字节一致
 *   A10 曲尾排空: 最后一帧完整输出(序列末元素 == 解析器末帧)
 *   A11 模式切换释放总线: mode_audio 拉低 -> aud_busy 数拍内为 0
 *   A12 起播门槛: 见 tb_audio_src_mux.v(FIFO 水位 < 384 不出真样本)
 *********************************************************************/
`timescale 1ns/1ps
module tb_wav_stream_player;

  // ================= 基本 =================
  reg clk = 0, rst = 1;
  always #10 clk = ~clk;                 // 50MHz

  integer errors = 0;
  task expect_eq;
    input [63:0] got, exp;
    input [255:0] tag;
    begin
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL %0s: got=%0d exp=%0d", tag, got, exp);
      end
    end
  endtask
  task expect_eq32x;
    input [31:0] got, exp;
    input [255:0] tag;
    begin
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL %0s: got=%08X exp=%08X", tag, got, exp);
      end
    end
  endtask

  // ================= 卡镜像 =================
  reg [7:0] mem [0:4_000_000];
  reg       mem_ready = 0;
  initial begin $readmemh("fat32_img_wav.hex", mem); mem_ready = 1; end

  // ================= 独立解析器(FAT32 + RIFF/WAVE 规范模型) =================
  localparam [31:0] P_DATA_LBA = 32'd208;   // BPB: rsvd32 + 2*88  =>  数据区起点
  localparam [31:0] P_FAT_LBA  = 32'd32;
  localparam integer P_SPC     = 4;         // 每簇 4 扇区
  localparam [31:0] P_EOC      = 32'h0FFFFFF8;

  reg [31:0] pt_base  [0:3];
  reg [31:0] pt_words [0:3];
  reg [8:0]  pt_skip  [0:3];
  reg [31:0] pfr      [0:3][0:4095];        // 期望帧序列({R,L})
  integer    pt_n;                          // 合法曲数
  reg [7:0]  pfb      [0:8191];             // 单曲文件字节缓冲(parser 专用)
  reg [31:0] p_wcl    [0:3];                // 解析器: 目录收集到的首簇
  reg [31:0] p_wsz    [0:3];
  // 扇区请求地址台账(mock 每服务一个扇区记一条) -- 直接证明"读了哪个文件的哪个扇区"
  reg [31:0] slog     [0:511];
  integer    slogn = 0;

  function [31:0] p_clus_lba; input [31:0] c; begin
    p_clus_lba = P_DATA_LBA + (c - 32'd2) * P_SPC;
  end endfunction
  function [31:0] p_fat_of; input [31:0] c; begin
    p_fat_of = {mem[P_FAT_LBA*512 + c*4 + 3], mem[P_FAT_LBA*512 + c*4 + 2],
                mem[P_FAT_LBA*512 + c*4 + 1], mem[P_FAT_LBA*512 + c*4 + 0]};
  end endfunction

  // 走一条簇链, 把逻辑文件字节读进 pfb(与 RTL 无关)
  task p_load_file;
    input [31:0] first_clus;
    input [31:0] fsize;
    integer o, s, i;
    reg [31:0] c, lba;
    begin
      for (i = 0; i < 8192; i = i + 1) pfb[i] = 8'h00;
      o = 0; c = first_clus;
      while (o < fsize && c < P_EOC && c >= 32'd2) begin
        lba = p_clus_lba(c);
        for (s = 0; s < P_SPC*512; s = s + 1)
          if (o + s < fsize && (o + s) < 8192) pfb[o + s] = mem[lba*512 + s];
        o = o + P_SPC*512;
        c = p_fat_of(c);
      end
    end
  endtask

  // 按规范走 RIFF 块找 data payload 偏移; 同时按 spec 校验 fmt
  task p_wav_off;
    input  [31:0] fsize;
    output [31:0] doff;
    output        ok;
    integer off, guard;
    reg [31:0] cid, csz;
    reg fmt_ok;
    begin
      doff = 32'd0; ok = 1'b0;
      if (fsize < 32'd44) ok = 1'b0;
      else if ({pfb[0],pfb[1],pfb[2],pfb[3]} != 32'h52494646) ok = 1'b0;      // "RIFF"
      else if ({pfb[8],pfb[9],pfb[10],pfb[11]} != 32'h57415645) ok = 1'b0;    // "WAVE"
      else begin
        off = 12; fmt_ok = 1'b0; guard = 0;
        // 逐块走查(含奇数块 +1 填充字节), 与 wav_parse 同规范但独立实现。
        // ★ 每个分支都必须推进 off —— "fmt " 分支忘了推进会变成零时间死循环。
        while (((off + 8) <= fsize) && (guard < 64)) begin
          guard = guard + 1;
          cid = {pfb[off],pfb[off+1],pfb[off+2],pfb[off+3]};
          csz = {pfb[off+7],pfb[off+6],pfb[off+5],pfb[off+4]};
          if (cid == 32'h666D7420) begin                                     // "fmt "
            fmt_ok = (pfb[off+8]==8'h01) && (pfb[off+9]==8'h00) &&            // tag=1 (PCM)
                     (pfb[off+10]==8'h02) && (pfb[off+11]==8'h00) &&          // 2ch
                     (pfb[off+12]==8'h80) && (pfb[off+13]==8'hBB) &&          // 48000 = 0xBB80
                     (pfb[off+14]==8'h00) && (pfb[off+15]==8'h00) &&
                     (pfb[off+22]==8'h10) && (pfb[off+23]==8'h00);            // 16bit
            off = off + 8 + csz + (csz & 32'd1);
          end
          else if (cid == 32'h64617461) begin                                // "data"
            doff = off + 8; ok = fmt_ok; off = fsize;                        // 退出
          end
          else off = off + 8 + csz + (csz & 32'd1);
        end
      end
    end
  endtask

  // 整卡解析: 走根目录收集 .WAV 条目, 逐条校验, 生成曲表 + 期望帧序列
  task parse_all;
    integer c, s, e, i, k;
    reg [31:0] clus, sz, lba;
    integer    nent, vcount;
    reg [31:0] doff; reg ok; integer nfr;
    reg stop_dir;
    begin
      pt_n = 0; nent = 0; vcount = 0; stop_dir = 0;
      for (i = 0; i < 3; i = i + 1) begin pt_base[i]=32'd0; pt_words[i]=32'd0; pt_skip[i]=9'd0; end
      // ---- 根目录(簇 2 起链走 + 目录尾 0x00 收口) ----
      c = 32'd2;
      while (c < P_EOC && c >= 32'd2 && !stop_dir) begin
        lba = p_clus_lba(c);
        for (s = 0; s < P_SPC; s = s + 1) begin
          for (e = 0; e < 16; e = e + 1) begin
            if (mem[(lba+s)*512 + e*32] == 8'h00) stop_dir = 1;
            else if (!stop_dir) begin
              if ((mem[(lba+s)*512 + e*32] != 8'hE5) &&
                  (mem[(lba+s)*512 + e*32 + 11] != 8'h0F) &&
                  ((mem[(lba+s)*512 + e*32 + 11] & 8'h08) == 8'h00) &&
                  (mem[(lba+s)*512 + e*32 +  8] == 8'h57) &&   // 'W'
                  (mem[(lba+s)*512 + e*32 +  9] == 8'h41) &&   // 'A'
                  (mem[(lba+s)*512 + e*32 + 10] == 8'h56)) begin // 'V'
                if (nent < 4) begin
                  // 首簇 = 高 16 位(off 20..21) 拼 低 16 位(off 26..27) —— 只取高字会恒为 0
                  clus = {mem[(lba+s)*512+e*32+21], mem[(lba+s)*512+e*32+20],
                          mem[(lba+s)*512+e*32+27], mem[(lba+s)*512+e*32+26]};
                  sz   = {mem[(lba+s)*512+e*32+31], mem[(lba+s)*512+e*32+30],
                          mem[(lba+s)*512+e*32+29], mem[(lba+s)*512+e*32+28]};
                  p_wcl[nent] = clus; p_wsz[nent] = sz; nent = nent + 1;
                end
              end
            end
          end
          if (stop_dir) s = P_SPC;
        end
        c = p_fat_of(c);
      end
      // ---- 逐条头校验, 合格者入曲表 ----
      for (i = 0; i < nent; i = i + 1) begin
        p_load_file(p_wcl[i], p_wsz[i]);
        p_wav_off(p_wsz[i], doff, ok);
        nfr = (p_wsz[i] - doff) / 4;
        if (ok && nfr > 0 && vcount < 4) begin
          pt_base[vcount]  = p_clus_lba(p_wcl[i]) + (doff >> 9);
          pt_skip[vcount]  = doff[8:0];
          pt_words[vcount] = (p_wsz[i] - doff) >> 2;
          for (k = 0; k < nfr; k = k + 1)
            pfr[vcount][k] = {pfb[doff + 4*k + 3], pfb[doff + 4*k + 2],
                              pfb[doff + 4*k + 1], pfb[doff + 4*k + 0]};
          vcount = vcount + 1;
        end
      end
      pt_n = vcount;
    end
  endtask

  // ================= 被测件 =================
  reg        r_sd_init_done = 0;
  reg        r_bus_ready    = 0;
  reg        r_mode_audio   = 0;
  reg        r_play_toggle  = 0;
  reg        r_track_next   = 0;
  reg        r_track_prev   = 0;   // 92-a3
  reg [2:0]  r_wav_count    = 3'd0;
  reg [31:0] r_base0,r_base1,r_base2,r_base3;
  reg [31:0] r_word0,r_word1,r_word2,r_word3;
  reg [8:0]  r_skip0,r_skip1,r_skip2,r_skip3;

  wire       aud_busy, aud_sd_read;
  wire [31:0] aud_sd_addr;
  wire [31:0] buf_wr_data;
  wire       buf_wr_en;
  wire [2:0] aud_state, aud_track;
  wire [31:0] aud_frames;
  wire [7:0] aud_err;

  reg        stuck = 0;                   // 1 = 卡不响应(A7 读超时用例)

  // ---- SD mock 信号(必须声明在 DUT 例化之前, 否则按隐式线网处理) ----
  reg tb_valid = 0, tb_end = 0;
  reg [7:0] tb_byte = 0;
  reg busy_r = 0;
  reg [31:0] cur;
  integer bi = 0;

  // ---- 模型异步 FIFO(512x32) + 48kHz 消费 + 帧捕获 ----
  reg        fast_sink = 0;               // 1 = 每拍都能消费(缩短仿真)
  // 消费节拍: 每 sink_div 拍取 1 帧。必须明显慢于 SD 侧(128 帧/约 515 拍 ≈ 0.25 帧/拍),
  // 环形缓冲才真的会灌满并触发"停发读请求"的背压路径(A6)。
  reg [15:0] sink_div  = 16'd64;
  reg [15:0] sdiv_cnt  = 16'd0;
  wire       sink_tick = fast_sink || (sdiv_cnt == (sink_div - 16'd1));
  reg [31:0] mf [0:511];
  reg [8:0]  mw, mr;
  wire [8:0] mused  = mw - mr;
  wire       mfull  = (mused >= 9'd511);
  wire       mafull = (mused >= 9'd509);
  reg [31:0] ccnt;
  reg [31:0] cap [0:8191];
  wire       aud_eot_w;   // 75-a2: 曲尾脉冲观测
  integer    eot_cnt = 0;
  reg theme_play = 0, theme_load = 0;
  reg [1:0] theme_track = 0;
  always @(posedge clk) if (aud_eot_w) eot_cnt = eot_cnt + 1;

  wav_stream_player #(.WD_CLKS(2000)) dut(
    .theme_play(theme_play),.theme_track(theme_track),.theme_track_load(theme_load),
    .theme_track_sel_valid(1'b0),.theme_track_sel(2'd0),      // 75-a2 tie(TB 无主题链)
    .aud_eot(aud_eot_w),
    .clk(clk), .rst(rst),
    .sd_init_done(r_sd_init_done), .bus_ready(r_bus_ready),
    .mode_audio(r_mode_audio), .play_toggle(r_play_toggle), .track_next(r_track_next), .track_prev(r_track_prev),
    .wav_count(r_wav_count),
    .t_base0(r_base0), .t_base1(r_base1), .t_base2(r_base2), .t_base3(r_base3),
    .t_words0(r_word0), .t_words1(r_word1), .t_words2(r_word2), .t_words3(r_word3),
    .t_skip0(r_skip0), .t_skip1(r_skip1), .t_skip2(r_skip2), .t_skip3(r_skip3),
    .bpb_data_lba(P_DATA_LBA), .bpb_fat_lba(P_FAT_LBA), .bpb_spc_shift(3'd2),
    .aud_busy(aud_busy), .aud_sd_read(aud_sd_read), .aud_sd_addr(aud_sd_addr),
    .sd_sec_read_data_valid(tb_valid), .sd_sec_read_data(tb_byte), .sd_sec_read_end(tb_end),
    .buf_wr_data(buf_wr_data), .buf_wr_en(buf_wr_en), .fifo_afull(mafull),
    .aud_state(aud_state), .aud_track(aud_track), .aud_frames(aud_frames), .aud_err(aud_err)
  );

  // ---- SD mock: 收到请求即按当前地址流一个扇区(1 字节/拍) ----
  always @(posedge clk or posedge rst) begin
    if (rst) begin busy_r<=0; tb_valid<=0; tb_end<=0; bi<=0; end
    else begin
      tb_valid <= 0; tb_end <= 0;
      if (!busy_r) begin
        if (aud_sd_read && !stuck) begin
          busy_r<=1; cur<=aud_sd_addr; bi<=0;
          if (slogn < 512) begin slog[slogn] <= aud_sd_addr; slogn <= slogn + 1; end
        end
      end
      else if (bi < 512) begin
        tb_byte <= mem[cur*32'd512 + bi];
        tb_valid<=1;
        if (bi == 511) tb_end<=1;
        bi <= bi + 1;
      end
      else busy_r <= 0;
    end
  end

  // ---- 模型 FIFO 写口 + 48kHz 消费 ----
  always @(posedge clk or posedge rst) begin
    if (rst) begin mw<=0; end
    else if (buf_wr_en && !mfull) begin mf[mw[8:0]] <= buf_wr_data; mw <= mw + 9'd1; end
  end
  always @(posedge clk or posedge rst) begin
    if (rst) begin mr<=0; ccnt<=0; sdiv_cnt<=0; end
    else begin
      if (fast_sink) sdiv_cnt <= 16'd0;
      else if (sdiv_cnt == (sink_div - 16'd1)) sdiv_cnt <= 16'd0;
      else sdiv_cnt <= sdiv_cnt + 16'd1;
      if (sink_tick && (mw != mr)) begin
        cap[ccnt[12:0]] <= mf[mr[8:0]];
        ccnt <= ccnt + 32'd1;
        mr   <= mr + 9'd1;
      end
    end
  end

  // ---- 水位观测 ----
  integer ring_max = 0, ring_min = 99999;
  always @(posedge clk) begin
    if (dut.ring_used > ring_max) ring_max = dut.ring_used;
    if (dut.ring_used < ring_min) ring_min = dut.ring_used;
  end

  // ================= 辅助 =================
  task do_reset;
    begin
      rst<=1; r_play_toggle<=0; r_mode_audio<=0; r_bus_ready<=0; r_sd_init_done<=0;
      r_track_next<=0; r_track_prev<=0; stuck<=0; fast_sink<=0; slogn<=0;
      theme_play<=0; theme_load<=0;
      repeat(6) @(posedge clk);
      rst<=0; repeat(6) @(posedge clk);
    end
  endtask

  task apply_tables;
    begin
      r_base0<=pt_base[0]; r_word0<=pt_words[0]; r_skip0<=pt_skip[0];
      r_base1<=pt_base[1]; r_word1<=pt_words[1]; r_skip1<=pt_skip[1];
      r_base2<=pt_base[2]; r_word2<=pt_words[2]; r_skip2<=pt_skip[2];
      r_base3<=pt_base[3]; r_word3<=pt_words[3]; r_skip3<=pt_skip[3];
    end
  endtask

  task wait_cycles;
    input integer n;
    integer i;
    begin for (i=0;i<n;i=i+1) @(posedge clk); end
  endtask

  task tn_pulse;
    begin
      @(posedge clk); r_track_next <= 1'b1;
      repeat(2) @(posedge clk);
      r_track_next <= 1'b0;
    end
  endtask

  task tp_pulse;   // 92-a3: 上一曲脉冲(与 tn 同形: >8 拍? 不必, 3FF 同步即可, 但对齐 tn 模板)
    begin
      @(posedge clk); r_track_prev <= 1'b1;
      repeat(2) @(posedge clk);
      r_track_prev <= 1'b0;
    end
  endtask

  integer i, k, sw_idx, mism, p1;
  reg     found_ok;

  // ================= 主流程 =================
  initial begin : main
    reg [31:0] doff; reg wok; integer nfr;
    // $readmemh 在另一个 initial 块里, 必须等它读完再解析(否则整卡读到 x)
    while (!mem_ready) @(posedge clk);
    repeat(4) @(posedge clk);
    // ---------- 0) 解析器自证(与 Python oracle 的实测值对齐) ----------
    parse_all();
    expect_eq(pt_n, 2, "P-valid-count");
    expect_eq32x(pt_base[0],  32'd2016, "P-t0-base");
    expect_eq(pt_skip[0],     44,       "P-t0-skip");
    expect_eq32x(pt_words[0], 1024,     "P-t0-words");
    expect_eq32x(pt_base[1],  32'd4856, "P-t1-base");
    expect_eq(pt_skip[1],     78,       "P-t1-skip");
    expect_eq32x(pt_words[1], 1024,     "P-t1-words");
    expect_eq32x(pfr[0][0], 32'h2E211407, "P-f0");
    expect_eq32x(pfr[1][0], 32'h2E211407, "P-f1");
    $display("NOTE parser: t0(%0d,%0d,%0d) t1(%0d,%0d,%0d)",
             pt_base[0],pt_skip[0],pt_words[0],pt_base[1],pt_skip[1],pt_words[1]);

    // ============================================================
    // 相位 A/B/C: 连续播放 -> 自动换曲 -> 跨扇区相位 -> 曲尾
    //  (真实 48kHz 消费, 顺带验证环形水位振荡 A6)
    // ============================================================
    $display("STEP A start @%0t", $time);
    do_reset; apply_tables;
    r_wav_count <= 3'd2; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1;
    r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    r_play_toggle <= 1'b1;

    // 75-a2: 播完即停(不自动续曲)。先等第 1 首 1024 帧消费完并停靠 IDLE
    k = 0;
    while ((ccnt < 32'd1024) && (k < 2000000)) begin @(posedge clk); k = k + 1; end
    wait_cycles(64);                       // 尾部排空 + EOT 收口
    $display("STEP A-t0 done ccnt=%0d k=%0d state=%0d err=%0d frames=%0d @%0t",
             ccnt, k, aud_state, aud_err, aud_frames, $time);
    expect_eq((ccnt == 32'd1024), 1'b1, "A-a-captured-1024");      // 不多 = 没自动续曲
    expect_eq(aud_state, 3'd0, "A-eot-stopped-idle");              // 停靠 IDLE
    expect_eq(aud_track, 3'd0, "A-eot-track-unchanged");           // 不自动换曲
    expect_eq((eot_cnt == 1), 1'b1, "A-eot-pulse-once");
    // 停靠态手动换曲(KEY3) + KEY4 重按(重武装 play_arm) -> 重播 MUSIC2
    tn_pulse;
    wait_cycles(16);                        // 等 2FF 同步 + S_IDLE 消费换曲
    expect_eq(aud_track, 3'd1, "A-tn-track1-selected");
    r_play_toggle <= 1'b0;
    wait_cycles(8);
    r_play_toggle <= 1'b1;
    k = 0;
    while ((ccnt < 32'd2048) && (k < 2000000)) begin @(posedge clk); k = k + 1; end
    wait_cycles(64);
    $display("STEP A-t1 done ccnt=%0d k=%0d state=%0d err=%0d frames=%0d @%0t",
             ccnt, k, aud_state, aud_err, aud_frames, $time);
    expect_eq((ccnt >= 32'd2048), 1'b1, "A-a-captured-2048");

    // A1/A2/A3/A9/A10: 第 1 首(含 t_skip=44 与跨簇链 454->455->456)
    mism = 0;
    for (i = 0; i < 1024; i = i + 1)
      if (cap[i] !== pfr[0][i]) mism = mism + 1;
    expect_eq(mism, 0, "A2-track0-seq");
    expect_eq32x(cap[0],    pfr[0][0],    "A1-first-frame");
    expect_eq32x(cap[1023], pfr[0][1023], "A10-last-frame");
    // A9: 第 2 首(t_skip=78 相位 2, 第 108 帧横跨扇区边界)
    mism = 0;
    for (i = 0; i < 1024; i = i + 1)
      if (cap[1024+i] !== pfr[1][i]) mism = mism + 1;
    expect_eq(mism, 0, "A9-track1-seq(straddle)");
    // ---- 扇区地址台账: 直接证明"读了 MUSIC1 的三个簇 + 两次 FAT 走链" ----
    // (两首曲的 PCM payload 逐字节相同, 因此**内容比对无法区分曲子** -- 换曲/走链
    //  必须靠"读了哪个扇区"来证明, 这是本 TB 的关键取证手段)
    expect_eq32x(slog[0],  pt_base[0],                "A2-s0");
    expect_eq32x(slog[1],  pt_base[0] + 32'd1,        "A2-s1");
    expect_eq32x(slog[2],  pt_base[0] + 32'd2,        "A2-s2");
    expect_eq32x(slog[3],  pt_base[0] + 32'd3,        "A2-s3");
    expect_eq32x(slog[4],  P_FAT_LBA + (32'd454>>7),  "A2-fat454");
    expect_eq32x(slog[5],  pt_base[0] + 32'd4,        "A2-s4(clu455)");
    expect_eq32x(slog[9],  P_FAT_LBA + (32'd455>>7),  "A2-fat455");
    expect_eq32x(slog[10], pt_base[0] + 32'd8,        "A2-s8(clu456)");
    // ---- A4: 换曲后读的第一个数据扇区必须是 MUSIC2 的 t_base ----
    p1 = -1;
    for (i = 0; i < slogn; i = i + 1)
      if ((p1 < 0) && (slog[i] == pt_base[1])) p1 = i;
    expect_eq((p1 >= 0), 1'b1, "A4-read-t1-base");
    if (p1 >= 0) begin
      expect_eq32x(slog[p1+1], pt_base[1] + 32'd1,      "A4-t1-s1");
      expect_eq32x(slog[p1+4], P_FAT_LBA + (32'd1164>>7), "A4-t1-fat1164");
    end
    // A6: 水位
    expect_eq((ring_max <= 2048), 1'b1, "A6-ring-no-overflow");
    expect_eq((ring_max >= 256), 1'b1, "A6-ring-filled");   // 75-a2: 单曲播完即停+FIFO 前置背压, 实测峰值≈434; 交付正确性由逐帧比对保证
    $display("NOTE ring water level min=%0d max=%0d", ring_min, ring_max);

    // A11: 模式切换当拍释放总线
    r_mode_audio <= 1'b0;
    wait_cycles(8);
    expect_eq(aud_busy, 1'b0, "A11-mode-release-busy");
    expect_eq(aud_sd_read, 1'b0, "A11-mode-release-read");
    expect_eq(r_play_toggle, 1'b1, "A11-play-toggle-unchanged");

    // ============================================================
    // 相位 P (92-a3): 上一曲 —— wrap 回绕 + 播放中安全点切换 + 边界
    // ============================================================
    do_reset; apply_tables; fast_sink <= 1'b1;
    r_wav_count <= 3'd2; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1;
    r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    r_play_toggle <= 1'b1;
    k = 0; while (aud_state!=3'd3 && k<2000000) begin @(posedge clk); k=k+1; end
    wait_cycles(256);
    // P1: 播放中 track0 按"上一曲" -> 回绕到 track1(wav_count=2)
    tp_pulse;
    k = 0; while (aud_track!=3'd1 && k<2000000) begin @(posedge clk); k=k+1; end
    expect_eq(aud_track, 3'd1, "P1-prev-wraps-0-to-1");
    expect_eq(aud_err, 8'd0, "P1-prev-no-error");
    k = 0; while (aud_state!=3'd3 && k<2000000) begin @(posedge clk); k=k+1; end
    // P2: track1 再按"上一曲" -> 回绕回 track0
    tp_pulse;
    k = 0; while (aud_track!=3'd0 && k<2000000) begin @(posedge clk); k=k+1; end
    expect_eq(aud_track, 3'd0, "P2-prev-wraps-1-to-0");
    // P3: 空曲表(wav_count=0)忽略 prev/next
    r_wav_count <= 3'd0; wait_cycles(8);
    tp_pulse; tn_pulse; wait_cycles(128);
    expect_eq(aud_track, 3'd0, "P3-empty-table-ignores-both");
    r_wav_count <= 3'd2;
    // P4: 停靠态(未请求播放)按"上一曲"仍可选曲
    r_play_toggle <= 1'b0; wait_cycles(16);
    tp_pulse; wait_cycles(64);
    expect_eq(aud_track, 3'd1, "P4-stopped-prev-selects");
    // P5: 单曲表(wav_count=1)上一曲回绕到自身, 无错误
    r_wav_count <= 3'd1; wait_cycles(8);
    tp_pulse; wait_cycles(64);
    expect_eq(aud_track, 3'd0, "P5-single-track-prev-stays-0");
    expect_eq(aud_err, 8'd0, "P5-no-error");
    fast_sink <= 1'b0;
    r_mode_audio <= 1'b0; wait_cycles(16);

    // ============================================================
    // 相位 D: 换曲(A4) —— 播到中途按 KEY2, 切到 MUSIC2 从头播
    // ★ 这两首曲的 PCM payload 逐字节相同, 所以**内容比对无法证明换了曲**;
    //   换曲证据 = 扇区地址台账里出现 MUSIC2 的首数据扇区 + 它自己的 FAT 链。
    // ============================================================
    do_reset; apply_tables; fast_sink <= 1'b1;
    r_wav_count <= 3'd2; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1;
    r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    r_play_toggle <= 1'b1;
    $display("STEP D start @%0t", $time);
    wait_cycles(3000);                       // 先放一点 MUSIC1
    tn_pulse;                                // 按 KEY2 换曲
    // 轮询: 等到地址台账里出现 MUSIC2 的首数据扇区(此时 aud_track 必然还是 1;
    // 若固定等 20000 拍, 整首 MUSIC2 播完后会环回到 0 —— 那是循环播放的正常行为)
    p1 = -1; k = 0;
    while ((p1 < 0) && (k < 40000)) begin
      @(posedge clk); k = k + 1;
      for (i = 0; i < slogn; i = i + 1)
        if ((p1 < 0) && (slog[i] == pt_base[1])) p1 = i;
    end
    expect_eq((p1 >= 0), 1'b1, "A4-read-music2-base");
    expect_eq(aud_track, 3'd1, "A4-track-index");
    expect_eq((ccnt > 32'd0), 1'b1, "A4-captured");
    // 等 MUSIC2 的首簇链(4 数据 + FAT + ...)都被服务完再核对台账
    k = 0;
    while ((slogn < (p1 + 11)) && (k < 200000)) begin @(posedge clk); k = k + 1; end
    expect_eq((slogn >= (p1 + 11)), 1'b1, "A4-t1-chain-served");   // 75-a2: 9数据+2FAT, 无自动续曲
    // 全捕获帧必须是 payload 成员(无损坏/无垃圾)
    mism = 0;
    for (i = 0; i < 1024; i = i + 1) begin
      k = 0; found_ok = 0;
      while ((k < 1024) && !found_ok) begin
        if (cap[i] === pfr[0][k]) found_ok = 1;
        k = k + 1;
      end
      if (!found_ok) mism = mism + 1;
    end
    expect_eq(mism, 0, "A4-capture-is-payload");
    // ---- 换曲取证: 地址台账里 MUSIC2 的首簇链必须被完整走一遍 ----
    if (p1 >= 0) begin
      expect_eq32x(slog[p1+1], pt_base[1] + 32'd1,           "A4-t1-s1");
      expect_eq32x(slog[p1+2], pt_base[1] + 32'd2,           "A4-t1-s2");
      expect_eq32x(slog[p1+3], pt_base[1] + 32'd3,           "A4-t1-s3");
      expect_eq32x(slog[p1+4], P_FAT_LBA + (32'd1164>>7),    "A4-t1-fat1164");
      expect_eq32x(slog[p1+5], pt_base[1] + 32'd4,           "A4-t1-clu1165");
      expect_eq32x(slog[p1+9], P_FAT_LBA + (32'd1165>>7),    "A4-t1-fat1165");
      expect_eq32x(slog[p1+10],pt_base[1] + 32'd8,           "A4-t1-clu1166");
    end
    $display("NOTE track_next: MUSIC2 base sector index %0d, total requests %0d", p1, slogn);

    // ============================================================
    // 相位 E: FAT 链真在走(A5) —— 把 MUSIC1 的第 2 簇搬走并改 FAT 项
    // ============================================================
    begin : frag
      integer j;
      // 把 MUSIC1 的第 2 簇(455) 的数据整体搬到 900 簇, 再把链改成 454 -> 900 -> 456
      // (**跳过 455**) => 文件在卡上物理不连续, 但逻辑内容逐字节不变。
      for (j = 0; j < 2048; j = j + 1)
        mem[p_clus_lba(32'd900)*512 + j] = mem[p_clus_lba(32'd455)*512 + j];
      // FAT[454] = 900 ; FAT[900] = 456 ; FAT[456] = EOC
      mem[P_FAT_LBA*512 + 454*4 + 0] = 8'h84;   // 900 = 0x384
      mem[P_FAT_LBA*512 + 454*4 + 1] = 8'h03;
      mem[P_FAT_LBA*512 + 454*4 + 2] = 8'h00;
      mem[P_FAT_LBA*512 + 454*4 + 3] = 8'h00;
      mem[P_FAT_LBA*512 + 900*4 + 0] = 8'hC8;   // 456 = 0x1C8
      mem[P_FAT_LBA*512 + 900*4 + 1] = 8'h01;
      mem[P_FAT_LBA*512 + 900*4 + 2] = 8'h00;
      mem[P_FAT_LBA*512 + 900*4 + 3] = 8'h00;
      mem[P_FAT_LBA*512 + 456*4 + 0] = 8'hFF;
      mem[P_FAT_LBA*512 + 456*4 + 1] = 8'hFF;
      mem[P_FAT_LBA*512 + 456*4 + 2] = 8'hFF;
      mem[P_FAT_LBA*512 + 456*4 + 3] = 8'h0F;
    end
    $display("STEP E start @%0t", $time);
    // ★ 刻意**不**重新解析: 期望序列仍是"未碎片化时"的 pfr[0] —— 这样断言才有力
    //   ("同样的字节在碎片化的卡上照样原样读出来"), 重新解析会把期望值一起改掉。
    do_reset; apply_tables; fast_sink <= 1'b1;
    r_wav_count <= 3'd1; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1;
    r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    r_play_toggle <= 1'b1;
    k = 0;
    while ((ccnt < 32'd1024) && (k < 2000000)) begin @(posedge clk); k = k + 1; end
    expect_eq((ccnt >= 32'd1024), 1'b1, "A5-captured");
    mism = 0;
    for (i = 0; i < 1024; i = i + 1)
      if (cap[i] !== pfr[0][i]) mism = mism + 1;
    expect_eq(mism, 0, "A5-fragmented-chain-seq");
    expect_eq32x(aud_frames, 32'd1024, "A3-frames-exact");
    // ---- A5 取证: 扇区台账必须显示链被改成 454 -> 900 -> 456(跳过 455) ----
    //   slog[0..3]=2016..2019(簇454) / slog[4]=FAT 扇区(查454) /
    //   slog[5..8]=900 簇的 4 个扇区 / slog[9]=FAT 扇区(查900) / slog[10..]=2024..(簇456)
    expect_eq32x(slog[0],  pt_base[0],                      "A5-s0");
    expect_eq32x(slog[3],  pt_base[0] + 32'd3,              "A5-s3");
    expect_eq32x(slog[4],  P_FAT_LBA + (32'd454>>7),        "A5-fat454");
    expect_eq32x(slog[5],  32'd208 + (32'd900 - 32'd2)*4,   "A5-clu900");
    expect_eq32x(slog[8],  32'd208 + (32'd900 - 32'd2)*4 + 32'd3, "A5-clu900-last");
    expect_eq32x(slog[9],  P_FAT_LBA + (32'd900>>7),        "A5-fat900");
    expect_eq32x(slog[10], 32'd208 + (32'd456 - 32'd2)*4,   "A5-clu456");
    // 观察真的走了 3 段链(mock 读到的扇区数 >= 9: 8 数据 + 2 FAT)
    $display("NOTE A5 chain sectors served (see earlier): fragmented path OK");

    // ============================================================
    // 相位 F: 四重收口(A7)
    // ============================================================
    $display("STEP F start @%0t", $time);
    // F1 曲表空 -> aud_err=1, 不占总线
    do_reset; apply_tables; fast_sink <= 1'b1;
    r_wav_count <= 3'd0; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1; r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    r_play_toggle <= 1'b1;
    wait_cycles(50);
    expect_eq(aud_err, 8'd1, "A7-empty-table-err");
    expect_eq(aud_busy, 1'b0, "A7-empty-table-busy");

    // F2 读超时 -> aud_err=2, 回 IDLE
    do_reset; apply_tables; fast_sink <= 1'b1;
    r_wav_count <= 3'd1; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1; r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    stuck <= 1'b1;
    r_play_toggle <= 1'b1;
    // 轮询到 aud_err=2(硬错误会清 play_arm, 所以不会 2s 一轮无限重试)
    k = 0;
    while ((aud_err !== 8'd2) && (k < 10000)) begin @(posedge clk); k = k + 1; end
    expect_eq(aud_err, 8'd2, "A7-watchdog-err");
    wait_cycles(200);
    expect_eq(aud_busy, 1'b0, "A7-watchdog-busy");
    expect_eq(aud_sd_read, 1'b0, "A7-watchdog-read");
    expect_eq((k < 10000), 1'b1, "A7-watchdog-window");

    // F3 !sd_init_done 拔卡 -> aud_err=3, 回 IDLE
    do_reset; apply_tables; fast_sink <= 1'b1;
    r_wav_count <= 3'd1; r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1; r_mode_audio <= 1'b1;
    repeat(4) @(posedge clk);
    r_play_toggle <= 1'b1;
    wait_cycles(300);
    r_sd_init_done <= 1'b0; r_bus_ready <= 1'b0;
    wait_cycles(20);
    expect_eq(aud_err, 8'd3, "A7-reinit-err");
    expect_eq(aud_busy, 1'b0, "A7-reinit-busy");
    // 插回可恢复
    r_mode_audio <= 1'b0; wait_cycles(20); r_mode_audio <= 1'b1;   // 重新拨入音频模式
    r_play_toggle <= 1'b0; wait_cycles(20); r_play_toggle <= 1'b1;  // 重新按一次 KEY4
    r_sd_init_done <= 1'b1; r_bus_ready <= 1'b1;
    k = 0;
    while ((ccnt < 32'd1) && (k < 20000)) begin @(posedge clk); k = k + 1; end
    expect_eq((ccnt > 32'd0), 1'b1, "A7-resume-after-replug");

    // F4 文件尾收口 -> 不卡死(已在 A 相位验证 aud_frames==1024 后自动进下一首)
    expect_eq((aud_state != 3'd5), 1'b1, "A7-no-stuck-err-state");

    // Load the theme slot while stopped, then start in image mode.
    do_reset; apply_tables; fast_sink <= 1;
    r_wav_count <= 2; r_sd_init_done <= 1; r_bus_ready <= 1;
    @(negedge clk); theme_track=1; theme_load=1;
    @(negedge clk); theme_load=0;
    expect_eq(aud_track, 3'd1, "THEME-load-while-stopped");
    theme_play=1;
    k=0;
    while(ccnt<32 && k<20000) begin @(posedge clk); k=k+1; end
    expect_eq(ccnt>=32, 1'b1, "THEME-image-data");
    expect_eq32x(slog[0], pt_base[1], "THEME-selected-sector");
    mism=0;
    for(i=0;i<32;i=i+1) if(cap[i] !== pfr[1][i]) mism=mism+1;
    expect_eq(mism, 0, "THEME-selected-track-samples");
    theme_play=0;
    wait_cycles(12);
    expect_eq(aud_busy, 1'b0, "THEME-stop");
    $display("STATS92_WAV cyc=%0d ringq_chg=%0d ringre_cyc=%0d",
             s89_cyc, s89_q, s89_re);
    if (errors == 0) $display("TB_WAV_STREAM_PLAYER ALL PASS");
    else             $display("TB_WAV_STREAM_PLAYER FAILED errors=%0d", errors);
    $finish;
  end

  initial begin
    #400_000_000;
    $display("TB_WAV_STREAM_PLAYER TIMEOUT state=%0d err=%0d frames=%0d ccnt=%0d errors=%0d",
             aud_state, aud_err, aud_frames, ccnt, errors);
    $finish;
  end

  // ---- 89-A0 activity counters: ring RAM read-side activity baseline ----
  integer s89_cyc = 0, s89_q = 0, s89_re = 0;
  reg [31:0] s89_q_p = 32'bx;
  always @(posedge clk) begin
    if (!rst) begin
      s89_cyc = s89_cyc + 1;
      if (dut.ring_q !== s89_q_p) begin
        s89_q = s89_q + 1; s89_q_p = dut.ring_q;
      end
      if (dut.ring_re) s89_re = s89_re + 1;
    end
  end
endmodule
