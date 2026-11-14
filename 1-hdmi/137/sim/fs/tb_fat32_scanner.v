`timescale 1ns/1ps
/*********************************************************************
 * tb_fat32_scanner.v -- 37 工程 D04-S1: fat32_volume_scanner 等价性取证 TB
 *
 * 本步没有板级现象(不接 SD 总线 / 不进比特流), 所以这个 TB 就是验收本体。
 * 8 条断言(方案卡 5.1):
 *   A1 挂载字段等价   scanner mnt_* == 独立解析器
 *   (54-A6-S2 改版: bmp_read 不再自带挂载, 挂载单源 = scanner; A1b 改验"重扫确定性")
 *   A2 条目标数等价   tbl_count == 独立解析器给出的「非删除/非 LFN」条目数
 *   A3 条目内容逐条等价 128bit 行逐位 == 独立解析器; 且 count 之后的行恒 0
 *   A4 选图结果等价   按 bmp_read 规则(attr 骨架 + 长度 921654/1440054)过滤 tbl
 *                     == bmp_read 实测 image_count / image_clusterN / image_sizeN
 *   A5 选曲结果等价   按 wav_scan 规则(attr 骨架 + ext==WAV)过滤 tbl
 *                     == wav_scan 实测 t_base*(集合与个数), 并与解析器 WAV 表一致
 *   A6 四重收口       目录尾 0x00 / 簇链 EOC / 看门狗超时 / !sd_init_done 都
 *                     tbl_done=1 且 scan_busy=0(不卡死), 并给出对应 mnt_err
 *   A7 LFN 计数       lfn_cnt == 解析器, 且 LFN 槽不进表(无 attr==0x0F 行)
 *   A8 SCAN_EN=0 折叠 整模块输出恒为复位值
 *
 * 向量: 直接复用工程既有 4 份卡镜像(不新造向量)
 *   fat32_img.hex       2 张 640x480 BMP
 *   fat32_img_mix.hex   3x640 + 2x800 混合(超软盘, 单簇目录)
 *   fat32_img_wav.hex   BMP + 4 首 WAV(2 首合法 2 首坏) 混合卡
 *   fat32_img_real.hex  写实卡: 卷标 + 8 张 BMP(每张带 LFN 长名) + 3 首 WAV
 *                       + 删除项 + 0x00 标记, 目录 30 项 = 跨 2 扇区
 *
 * ★ 独立解析器(防「期望与实现同错」, 009 七 / 开发11 硬要求):
 *   parse_card 不复用 RTL 任何逻辑, 按 FAT32 规范直接从同一份 hex 逐字节走查
 *   (BPB -> MBR/超级软盘判别 -> data_lba/fat_lba -> 目录簇链 -> 32 字节条目),
 *   算出「应该有哪些条目」。期望模型与 RTL 同错 = 假验证, 故此处刻意重写一遍。
 *
 * 参考模型: 同 TB 内实例化**既有** bmp_read / wav_scan(未改一行), 与 scanner 喂
 *           同一份卡镜像, 用它们的实测结论做逐条目比对; SD 读总线按 sd_card_bmp
 *           同款 mux 分时(扫描期独占)。bmp_read 的 write_req_ack 恒 0, 枚举完成
 *           后停在 ST_WRITE_REQ 不占总线, 因此 TB 不需要跑完整帧加载(快)。
 *********************************************************************/
module tb_fat32_scanner;
  reg clk = 0;
  reg rst = 1;
  always #10 clk = ~clk;      // 50 MHz SD 域

  integer errors = 0;
  integer wc;
  integer k;

  // ===================== DUT1: 主 scanner =====================
  reg         sd_init_done = 0;
  reg         scan_start   = 0;
  reg  [4:0]  tb_tbl_addr  = 0;             // 54-A6-S2: 阶段1 TB 读表地址(原 tbl_addr)
  wire [4:0]  bmp_tbl_addr;                 // 54-A6-S2: 阶段2+ bmp_read 表读地址
  reg         tbl_owner_bmp = 0;            // 0=TB 驱动(阶段1) 1=bmp 驱动(阶段2+) — 分相防多驱动
  reg         tbl_owner_wav = 0;            // 58-S2: 阶段3 wav_scan 吃表(优先级 wav > tb, bmp 相已让出)
  wire [4:0]  ws_tbl_addr;                  // 58-S2: wav_scan 表读地址
  wire [4:0]  tbl_addr = tbl_owner_wav ? ws_tbl_addr :
                        (tbl_owner_bmp ? bmp_tbl_addr : tb_tbl_addr);
  wire [7:0]  mnt_spc;                      // 54-A6-S2: fss 新增扇区/簇出口
  reg  [7:0]  sd_byte      = 0;
  reg         sd_valid     = 0;
  wire        sd_end;
  wire        scan_busy, scan_sd_read;
  wire [31:0] scan_sd_addr;
  wire [31:0] mnt_data_lba, mnt_fat_lba, mnt_root_clus;
  wire [2:0]  mnt_spc_shift;
  wire [3:0]  mnt_state;
  wire        mnt_ok;
  wire [7:0]  mnt_err;
  wire        tbl_done;
  wire [4:0]  tbl_count, lfn_cnt;
  wire [127:0] tbl_rdata;

  fat32_volume_scanner #(.SCAN_EN(1), .N_ENT(16), .WD_CLKS(100000000)) u_scan(
    .clk(clk), .rst(rst), .start(scan_start), .sd_init_done(sd_init_done),
    .scan_busy(scan_busy), .scan_sd_read(scan_sd_read), .scan_sd_addr(scan_sd_addr),
    .sd_sec_read_data_valid(sd_valid), .sd_sec_read_data(sd_byte), .sd_sec_read_end(sd_end),
    .mnt_data_lba(mnt_data_lba), .mnt_fat_lba(mnt_fat_lba), .mnt_root_clus(mnt_root_clus),
    .mnt_spc_shift(mnt_spc_shift), .mnt_spc(mnt_spc),
    .mnt_state(mnt_state), .mnt_ok(mnt_ok), .mnt_err(mnt_err),
    .tbl_done(tbl_done), .tbl_count(tbl_count), .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata),
    .lfn_cnt(lfn_cnt));

  // S_FAT 是否真的走到过(用于证明 EOC 收口不是 0x00 收口)
  reg fs_seen = 0;
  always @(posedge clk) if(u_scan.state == 4'd4) fs_seen <= 1'b1;

  // ===================== DUT2: 看门狗实例(WD_CLKS 极小) =====================
  reg  dead_start = 0;
  wire d_busy, d_read, d_done, d_ok;
  wire [31:0] d_addr, d_dl, d_fl, d_rc;
  wire [2:0]  d_spc;
  wire [3:0]  d_mst;
  wire [7:0]  d_err;
  wire [4:0]  d_cnt, d_lfn;
  wire [127:0] d_rdata;

  fat32_volume_scanner #(.SCAN_EN(1), .N_ENT(16), .WD_CLKS(200)) u_wd(
    .clk(clk), .rst(rst), .start(dead_start), .sd_init_done(sd_init_done),
    .scan_busy(d_busy), .scan_sd_read(d_read), .scan_sd_addr(d_addr),
    .sd_sec_read_data_valid(1'b0), .sd_sec_read_data(8'h00), .sd_sec_read_end(1'b0),
    .mnt_data_lba(d_dl), .mnt_fat_lba(d_fl), .mnt_root_clus(d_rc),
    .mnt_spc_shift(d_spc), .mnt_state(d_mst), .mnt_ok(d_ok), .mnt_err(d_err),
    .tbl_done(d_done), .tbl_count(d_cnt), .tbl_addr(5'd0), .tbl_rdata(d_rdata),
    .lfn_cnt(d_lfn));

  // ===================== DUT3: SCAN_EN=0 折叠实例 =====================
  reg  off_start = 0;
  reg  off_valid = 0, off_end = 0;
  reg  [7:0] off_byte = 8'h5a;
  reg  [4:0] off_addr = 5'd0;
  wire o_busy, o_read, o_done, o_ok;
  wire [31:0] o_addr, o_dl, o_fl, o_rc;
  wire [2:0]  o_spc;
  wire [3:0]  o_mst;
  wire [7:0]  o_err;
  wire [4:0]  o_cnt, o_lfn;
  wire [127:0] o_rdata;

  fat32_volume_scanner #(.SCAN_EN(0), .N_ENT(16), .WD_CLKS(100000000)) u_off(
    .clk(clk), .rst(rst), .start(off_start), .sd_init_done(sd_init_done),
    .scan_busy(o_busy), .scan_sd_read(o_read), .scan_sd_addr(o_addr),
    .sd_sec_read_data_valid(off_valid), .sd_sec_read_data(off_byte), .sd_sec_read_end(off_end),
    .mnt_data_lba(o_dl), .mnt_fat_lba(o_fl), .mnt_root_clus(o_rc),
    .mnt_spc_shift(o_spc), .mnt_state(o_mst), .mnt_ok(o_ok), .mnt_err(o_err),
    .tbl_done(o_done), .tbl_count(o_cnt), .tbl_addr(off_addr), .tbl_rdata(o_rdata),
    .lfn_cnt(o_lfn));

  // ===================== 参考模型: 既有 bmp_read + wav_scan =====================
  // 59-S5: bmp_read 摘总线口, 数据遍经 streamer(与阶段3 wav 分时复用 u_str)
  wire        b_st_start, b_st_abort, b_st_done, b_st_busy;
  wire [31:0] b_st_cluster, b_st_size;
  wire        fs_valid2, fs_done2, fs_busy2;       // (后置声明前移: 防隐式线网)
  wire [7:0]  fs_byte2;
  reg         tb_own_wav = 0;    // 阶段3 置位: 文件流参数路由(bmp 枚举期=0)
  wire        bmp_ready;
  wire [3:0]  bmp_code, bmp_icnt, bmp_iidx;
  wire        bmp_wr;
  wire [23:0] bmp_rgb;
  wire [15:0] bmp_w, bmp_h;
  bmp_read #(.N_IMG(4'd8)) u_bmp(
    .clk(clk), .rst(rst), .sd_init_done(sd_init_done), .next_req(1'b0),
    .ready(bmp_ready), .state_code(bmp_code),
    .image_count(bmp_icnt), .image_index(bmp_iidx),
    .img_width(bmp_w), .img_height(bmp_h),
    .write_req(), .write_req_ack(1'b0),        // 不应答 -> 枚举完停在 ST_WRITE_REQ
    .bmp_data_wr_en(bmp_wr), .bmp_data(bmp_rgb),
    .dbg_state(), .dbg_skip(),
    .bmp_error(), .load_error(), .bmp_trunc(),
    .reload_req(1'b0),      // 48-S1: 新输入必须驱动(42 教训: 悬空 -> X 扩散)
    .tbl_done(tbl_done), .tbl_count(tbl_count),
    .tbl_addr(bmp_tbl_addr), .tbl_rdata(tbl_rdata), .enum_wait(),
    .st_start(b_st_start), .st_cluster(b_st_cluster),
    .st_size(b_st_size), .st_abort(b_st_abort),
    .st_valid(fs_valid2), .st_byte(fs_byte2),
    .st_done(fs_done2), .st_busy(fs_busy2));

  reg         ws_start = 0;
  wire        ws_busy, ws_done;
  wire [2:0]  ws_count;
  wire [31:0] ws_tb0, ws_tb1, ws_tb2, ws_tb3;
  wire [31:0] ws_tw0, ws_tw1, ws_tw2, ws_tw3;
  wire [8:0]  ws_ts0, ws_ts1, ws_ts2, ws_ts3;
  // 58-S4: 头扫描流化互连(wav_scan <-> streamer 握手 + 扇区服务层转正)
  wire        ws_start2, ws_abort2, str_req2;
  wire [31:0] ws_clus2, ws_size2, str_lba2;
  wire        svc_valid2, svc_done2, svc_busy2;
  wire [7:0]  svc_byte2, svc_err2;
  wire [8:0]  svc_bidx2;

  wav_scan u_ws(
    .clk(clk), .rst(rst), .start(ws_start), .sd_init_done(sd_init_done),
    .scan_busy(ws_busy),
    .bpb_data_lba(mnt_data_lba), .bpb_spc_shift(mnt_spc_shift),
    .ws_start(ws_start2), .ws_cluster(ws_clus2),
    .ws_size(ws_size2), .ws_abort(ws_abort2),
    .fs_valid(fs_valid2), .fs_byte(fs_byte2),
    .fs_done(fs_done2), .fs_busy(fs_busy2),
    .tbl_done(tbl_done), .tbl_count(tbl_count),                 // 58-S2: 目录走查摘除, 改吃 scanner 表
    .tbl_addr(ws_tbl_addr), .tbl_rdata(tbl_rdata),
    .wav_count(ws_count),
    .t_base0(ws_tb0), .t_base1(ws_tb1), .t_base2(ws_tb2), .t_base3(ws_tb3),
    .t_words0(ws_tw0), .t_words1(ws_tw1), .t_words2(ws_tw2), .t_words3(ws_tw3),
    .t_skip0(ws_ts0), .t_skip1(ws_ts1), .t_skip2(ws_ts2), .t_skip3(ws_ts3),
    .scan_done(ws_done));

  // 58-S4: 扇区服务层 + 文件流层(与 sd_card_bmp 同构的最小栈; 挂载参数单源 =
  // u_scan 的 mnt_* 出口, 与整机 fss 单源同位)
  wire        fs_start2   = tb_own_wav ? ws_start2  : b_st_start;
  wire [31:0] fs_clus2    = tb_own_wav ? ws_clus2   : b_st_cluster;
  wire [31:0] fs_size2    = tb_own_wav ? ws_size2   : b_st_size;
  wire        fs_abort2   = (tb_own_wav & ws_abort2) | ((~tb_own_wav) & b_st_abort);
  fat32_file_streamer u_str(
    .clk(clk), .rst(rst),
    .file_start(fs_start2), .first_cluster(fs_clus2),
    .file_size(fs_size2), .file_abort(fs_abort2),
    .spc_shift(mnt_spc_shift), .fat_lba(mnt_fat_lba), .data_lba(mnt_data_lba),
    .sector_busy(svc_busy2), .sector_req(str_req2), .sector_lba(str_lba2),
    .sector_valid(svc_valid2), .sector_byte(svc_byte2), .sector_done(svc_done2),
    .sector_byte_index(svc_bidx2), .sector_error(svc_err2),
    .file_busy(fs_busy2), .file_done(fs_done2), .file_valid(fs_valid2),
    .file_byte(fs_byte2), .file_byte_offset(), .fs_error());

  // ===================== SD 读总线 mux(照 sd_card_bmp; 58-S4: 窗内请求源 =
  // u_streamer; 59-S5: bmp 数据遍亦经 streamer => 非扫描窗统一 str_req2) =====
  wire        sd_read = scan_busy ? scan_sd_read : str_req2;
  wire [31:0] sd_addr = scan_busy ? scan_sd_addr : str_lba2;
  // 58-S4: 服务层插在 mux 与 mock SD 之间(同 sd_card_bmp 的 u_arb->u_svc->u_sd 位次)
  wire        drv_read;
  wire [31:0] drv_addr;
  sd_sector_service u_svc2(
    .clk(clk), .rst(rst),
    .arb_req(sd_read), .arb_addr(sd_addr),
    .sd_sec_read(drv_read), .sd_sec_read_addr(drv_addr),
    .sd_init_done(sd_init_done),
    .sd_sec_read_data_valid(sd_valid), .sd_sec_read_data(sd_byte), .sd_sec_read_end(sd_end),
    .sector_valid(svc_valid2), .sector_byte(svc_byte2), .sector_done(svc_done2),
    .sector_byte_index(svc_bidx2), .sector_busy(svc_busy2), .sector_error(svc_err2));

  // ===================== 卡镜像 =====================
  reg [7:0] mem [0:19_999_999];

  // ===================== mock SD 驱动(与 tb_bmp_read 同款时序) =====================
  reg        busy = 0;
  reg [31:0] cur;
  integer    bi = 0;
  reg        mock_dead = 0;
  always @(posedge clk or posedge rst) begin
    if (rst || !sd_init_done) begin busy <= 0; sd_valid <= 0; bi <= 0; end
    else begin
      sd_valid <= 0;
      if (mock_dead) begin busy <= 0; bi <= 0; end
      else if (!busy) begin
        if (drv_read && sd_init_done) begin busy <= 1; cur <= drv_addr; bi <= 0; end
      end else if (bi < 512) begin
        sd_byte  <= mem[cur*32'd512 + bi];
        sd_valid <= 1;
        if (bi == 511) bi <= 512; else bi <= bi + 1;
      end else begin
        busy <= 0; bi <= 0;
      end
    end
  end
  assign sd_end = (bi == 32'd512);   // 与既有 TB 同款: 末字节所在拍的下一拍为 end

  // ===================== 独立解析器(不复用 RTL 逻辑) =====================
  reg [31:0] exp_data_lba, exp_fat_lba, exp_root_clus;
  reg [2:0]  exp_spc_shift;
  reg        exp_ok;
  reg [4:0]  exp_count, exp_lfn;
  reg [31:0] exp_name [0:15];
  reg [23:0] exp_ext  [0:15];
  reg [7:0]  exp_attr [0:15];
  reg [31:0] exp_clus [0:15];
  reg [31:0] exp_size [0:15];
  integer    p_vol, p_res, p_nfat, p_fatsz, p_bps, p_spc, p_shift;
  integer    p_off, p_entry, p_e, p_s, p_cur, p_next, p_base, p_guard, p_cnt;
  reg [31:0] p_rootcl;

  function [31:0] rd32; input integer o; begin
    rd32 = {mem[o+3], mem[o+2], mem[o+1], mem[o]};
  end endfunction
  function [15:0] rd16; input integer o; begin
    rd16 = {mem[o+1], mem[o]};
  end endfunction

  task parse_card;
    begin
      p_vol = 0;
      p_bps  = rd16(p_vol*512 + 11);
      p_spc  = mem[p_vol*512 + 13];
      p_res  = rd16(p_vol*512 + 14);
      p_nfat = mem[p_vol*512 + 16];
      p_fatsz= rd32(p_vol*512 + 36);
      p_rootcl = rd32(p_vol*512 + 44);
      exp_ok = (p_bps==512) && (p_res!=0) && (p_nfat!=0) && (p_fatsz!=0) &&
               (p_rootcl>=2) &&
               ((p_spc==1)||(p_spc==2)||(p_spc==4)||(p_spc==8)||
                (p_spc==16)||(p_spc==32)||(p_spc==64)||(p_spc==128));
      if (!exp_ok) begin
        if (rd32(454) != 0) begin
          p_vol = rd32(454);
          p_bps  = rd16(p_vol*512 + 11);
          p_spc  = mem[p_vol*512 + 13];
          p_res  = rd16(p_vol*512 + 14);
          p_nfat = mem[p_vol*512 + 16];
          p_fatsz= rd32(p_vol*512 + 36);
          p_rootcl = rd32(p_vol*512 + 44);
          exp_ok = (p_bps==512) && (p_res!=0) && (p_nfat!=0) && (p_fatsz!=0) &&
                   (p_rootcl>=2) &&
                   ((p_spc==1)||(p_spc==2)||(p_spc==4)||(p_spc==8)||
                    (p_spc==16)||(p_spc==32)||(p_spc==64)||(p_spc==128));
        end
      end
      exp_count = 0; exp_lfn = 0; p_cnt = 0;
      if (!exp_ok) begin
        exp_data_lba = 0; exp_fat_lba = 0; exp_root_clus = 0; exp_spc_shift = 3'd0;
      end else begin
        p_shift = (p_spc==1)?0:(p_spc==2)?1:(p_spc==4)?2:(p_spc==8)?3:
                  (p_spc==16)?4:(p_spc==32)?5:(p_spc==64)?6:7;
        exp_fat_lba   = p_vol + p_res;
        exp_data_lba  = p_vol + p_res + ((p_nfat==2) ? (p_fatsz*2) : p_fatsz);
        exp_root_clus = p_rootcl;
        exp_spc_shift = p_shift;
        // ---- 目录簇链走查 ----
        p_cur = p_rootcl; p_s = 0; p_guard = 0;
        while (p_guard < 4096) begin
          p_guard = p_guard + 1;
          p_base = (exp_data_lba + ((p_cur-2) << p_shift) + p_s) * 512;
          p_entry = 0;
          while (p_entry < 16) begin
            p_off = p_base + p_entry*32;
            if (mem[p_off] == 8'h00) begin
              p_entry = 16; p_guard = 4096;      // 目录尾 0x00: 收口
            end else if (mem[p_off] == 8'hE5) begin
              p_entry = p_entry + 1;             // 删除项: 不进表
            end else if (mem[p_off+11] == 8'h0F) begin
              exp_lfn = exp_lfn + 1;             // LFN 槽: 不进表, 只计数
              p_entry = p_entry + 1;
            end else begin
              if (p_cnt < 16) begin
                exp_name[p_cnt] = {mem[p_off], mem[p_off+1], mem[p_off+2], mem[p_off+3]};
                exp_ext [p_cnt] = {mem[p_off+8], mem[p_off+9], mem[p_off+10]};
                exp_attr[p_cnt] = mem[p_off+11];
                exp_clus[p_cnt] = {mem[p_off+21], mem[p_off+20], mem[p_off+27], mem[p_off+26]};
                exp_size[p_cnt] = {mem[p_off+31], mem[p_off+30], mem[p_off+29], mem[p_off+28]};
              end
              p_cnt = p_cnt + 1;
              p_entry = p_entry + 1;
            end
          end
          if (p_guard < 4096) begin
            p_s = p_s + 1;
            if (p_s >= p_spc) begin
              p_s = 0;
              p_off = (exp_fat_lba + (p_cur >> 7))*512 + ((p_cur & 127)*4);
              p_next = {mem[p_off+3], mem[p_off+2], mem[p_off+1], mem[p_off]} & 32'h0fffffff;
              if ((p_next < 2) || (p_next >= 32'h0ffffff8)) p_guard = 4096;
              else p_cur = p_next;
            end
          end
        end
        exp_count = (p_cnt > 16) ? 5'd16 : p_cnt[4:0];   // N_ENT 封顶, 与 RTL 同口径
      end
    end
  endtask

  // ===================== 参考模型内部寄存器抓取 =====================
  function [31:0] bclus; input [3:0] i; begin
    case (i)
      4'd0: bclus = u_bmp.image_cluster0; 4'd1: bclus = u_bmp.image_cluster1;
      4'd2: bclus = u_bmp.image_cluster2; 4'd3: bclus = u_bmp.image_cluster3;
      4'd4: bclus = u_bmp.image_cluster4; 4'd5: bclus = u_bmp.image_cluster5;
      4'd6: bclus = u_bmp.image_cluster6; default: bclus = u_bmp.image_cluster7;
    endcase
  end endfunction
  function [31:0] bsize; input [3:0] i; begin
    case (i)
      4'd0: bsize = u_bmp.image_size0; 4'd1: bsize = u_bmp.image_size1;
      4'd2: bsize = u_bmp.image_size2; 4'd3: bsize = u_bmp.image_size3;
      4'd4: bsize = u_bmp.image_size4; 4'd5: bsize = u_bmp.image_size5;
      4'd6: bsize = u_bmp.image_size6; default: bsize = u_bmp.image_size7;
    endcase
  end endfunction

  // ===================== 断言辅助 =====================
  task ck; input [63:0] got, exp; input [255:0] tag; begin
    if (got !== exp) begin
      errors = errors + 1;
      $display("TB-FSS FAIL %0s: got=%0d(0x%0h) exp=%0d(0x%0h)", tag, got, got, exp, exp);
    end
  end endtask

  // 过滤后序列(DUT 表 -> 消费侧规则), 存 TB 数组供跨模块比对
  reg [31:0] s_bmp_c [0:15]; reg [31:0] s_bmp_s [0:15]; integer s_bmp_n;
  reg [31:0] s_wav_c [0:15]; reg [31:0] s_wav_s [0:15]; integer s_wav_n;
  reg [31:0] e_wav_c [0:15]; reg [31:0] e_wav_s [0:15]; integer e_wav_n;
  reg [31:0] cap_dl, cap_fl, cap_rc, cap_spc;
  reg [31:0] cap_bmp_cnt;
  reg [4:0]  cap_tbl_cnt, cap_lfn;
  reg [127:0] row;
  reg [31:0] g_name, g_clus, g_size;
  reg [23:0] g_ext;
  reg [7:0]  g_attr;

  task wait_tbl_done; input integer maxc; begin
    wc = 0;
    while (!tbl_done && wc < maxc) begin @(posedge clk); wc = wc + 1; end
    if (!tbl_done) begin
      errors = errors + 1;
      $display("TB-FSS FAIL: wait tbl_done timeout (state=%0d busy=%b)", u_scan.state, scan_busy);
    end
  end endtask

  task scan_reset_and_go; begin
    rst = 1; scan_start = 0; ws_start = 0;
    tb_own_wav = 0;                        // 59-S5: 每向量复位文件流路由(bmp 先, wav 后)
    repeat (4) @(posedge clk);
    rst = 0; sd_init_done = 1; fs_seen = 0;
    @(posedge clk);
    scan_start = 1;
  end endtask

  // ===================== 单向量主流程 =====================
  task run_vector; input [1023:0] fname; input integer nwords; input [255:0] tag;
    begin
      $display("=== TB-FSS vector %0s (words=%0d) ===", tag, nwords);
      $readmemh(fname, mem, 0, nwords-1);
      parse_card;

      // ---------------- 阶段 1: scanner ----------------
      scan_reset_and_go;
      wait_tbl_done(200000);

      // A1 挂载字段等价(解析器)
      ck(exp_ok,            1'b1,           "A1-parser-mount-ok");
      ck(mnt_ok,            1'b1,           "A1-dut-mount-ok");
      ck(mnt_data_lba,      exp_data_lba,   "A1-data-lba");
      ck(mnt_fat_lba,       exp_fat_lba,    "A1-fat-lba");
      ck(mnt_root_clus,     exp_root_clus,  "A1-root-clus");
      ck(mnt_spc_shift,     exp_spc_shift,  "A1-spc-shift");
      ck(mnt_state,         4'd4,           "A1-mnt-state-done");
      ck(mnt_err,           8'd0,           "A1-mnt-err-none");
      ck(tbl_done,          1'b1,           "A1-tbl-done");
      ck(scan_busy,         1'b0,           "A1-busy-released");

      // A2 条目标数
      tbl_owner_bmp = 0; tbl_owner_wav = 0;   // 54-A6-S2/S8-S2: 多轮迭代防漏, phase1 先还给 TB
      ck(tbl_count, exp_count, "A2-tbl-count");

      // A3 条目内容逐条 + 越界行恒 0
      s_bmp_n = 0; s_wav_n = 0;
      for (k = 0; k < 16; k = k + 1) begin
        tb_tbl_addr = k; #1; row = tbl_rdata;
        g_name = row[31:0];  g_ext  = row[55:32];
        g_attr = row[63:56]; g_clus = row[95:64]; g_size = row[127:96];
        if (k < exp_count) begin
          if (row !== {exp_size[k], exp_clus[k], exp_attr[k], exp_ext[k], exp_name[k]}) begin
            errors = errors + 1;
            $display("TB-FSS FAIL A3 row%0d: got %h exp %h (name %h/%h ext %h/%h attr %h/%h clus %h/%h size %h/%h)",
                     k, row, {exp_size[k],exp_clus[k],exp_attr[k],exp_ext[k],exp_name[k]},
                     g_name, exp_name[k], g_ext, exp_ext[k], g_attr, exp_attr[k],
                     g_clus, exp_clus[k], g_size, exp_size[k]);
          end
          // A7: LFN 槽绝不进表
          if (g_attr === 8'h0F) begin
            errors = errors + 1; $display("TB-FSS FAIL A7 row%0d has LFN attr", k);
          end
          // 消费侧过滤(bmp_read 规则 / wav_scan 规则)
          if ((g_attr[3]===1'b0) && (g_attr[4]===1'b0) && (g_clus>=32'd2) &&
              ((g_size==32'd921654) || (g_size==32'd1440054))) begin
            s_bmp_c[s_bmp_n] = g_clus; s_bmp_s[s_bmp_n] = g_size; s_bmp_n = s_bmp_n + 1;
          end
          if ((g_attr[3]===1'b0) && (g_attr[4]===1'b0) && (g_clus>=32'd2) &&
              (g_ext==24'h574156)) begin
            s_wav_c[s_wav_n] = g_clus; s_wav_s[s_wav_n] = g_size; s_wav_n = s_wav_n + 1;
          end
        end else begin
          if (row !== 128'd0) begin
            errors = errors + 1;
            $display("TB-FSS FAIL A3 row%0d beyond count is not zero: %h", k, row);
          end
        end
      end
      tb_tbl_addr = 5'd0;
      for (k = 0; k < 16; k = k + 1) begin
        if (k < tbl_count) begin
          tb_tbl_addr = k; #1; row = tbl_rdata;
          $display("    tbl[%0d] name='%s' ext='%s' attr=%02h clus=%0d size=%0d",
                   k, row[31:0], row[55:32], row[63:56], row[95:64], row[127:96]);
        end
      end
      tb_tbl_addr = 5'd0;

      // A7 LFN 计数
      ck(lfn_cnt, exp_lfn, "A7-lfn-count");

      // 解析器侧的 WAV 期望表
      e_wav_n = 0;
      for (k = 0; k < 16; k = k + 1) begin
        if (k < exp_count) begin
          if ((exp_attr[k][3]===1'b0) && (exp_attr[k][4]===1'b0) && (exp_clus[k]>=32'd2) &&
              (exp_ext[k]==24'h574156)) begin
            e_wav_c[e_wav_n] = exp_clus[k]; e_wav_s[e_wav_n] = exp_size[k];
            e_wav_n = e_wav_n + 1;
          end
        end
      end
      // A5a 选曲集合与解析器一致
      ck(s_wav_n, e_wav_n, "A5a-wav-count-vs-parser");
      for (k = 0; k < 16; k = k + 1) begin
        if (k < s_wav_n) begin
          ck(s_wav_c[k], e_wav_c[k], "A5a-wav-clus");
          ck(s_wav_s[k], e_wav_s[k], "A5a-wav-size");
        end
      end

      // 抓 scanner 结论(phase2/3 会把 DUT 复位)
      cap_dl = mnt_data_lba; cap_fl = mnt_fat_lba; cap_rc = mnt_root_clus;
      cap_spc = mnt_spc_shift; cap_tbl_cnt = tbl_count; cap_lfn = lfn_cnt;
      scan_start = 0;

      // ---------------- 阶段 2: bmp_read 枚举(54-A6-S2 改版: 吃 scanner 表) ----------------
      rst = 1; repeat (4) @(posedge clk); rst = 0; sd_init_done = 1;
      tbl_owner_bmp = 1;                 // 表地址所有权交 bmp(TB 的 A3 读表已结束)
      scan_start = 1;                    // 复位清了 tbl_done -> 重扫一次再生成表
      wc = 0;
      while (!tbl_done && (wc < 400000)) begin @(posedge clk); wc = wc + 1; end
      wc = 0;
      while ((u_bmp.state !== 5'd4) && (wc < 200000)) begin @(posedge clk); wc = wc + 1; end
      if (u_bmp.state !== 5'd4) begin
        errors = errors + 1;
        $display("TB-FSS FAIL: bmp_read enumeration did not finish (state=%0d)", u_bmp.state);
      end
      cap_bmp_cnt = bmp_icnt;
      // A1b(54-A6-S2 改版): bmp_read 自带挂载已删(bpb 口随之消失), 挂载单源=scanner。
      //   原三向对照改为"重扫确定性": 阶段1 捕获的 mnt_* == 阶段2 重扫后的 mnt_*
      ck(cap_dl,  mnt_data_lba,  "A1b-rescan-data-lba");
      ck(cap_fl,  mnt_fat_lba,   "A1b-rescan-fat-lba");
      ck(cap_rc,  mnt_root_clus, "A1b-rescan-root-clus");
      ck(cap_spc, mnt_spc_shift, "A1b-rescan-spc-shift");
      // A4 选图结果等价
      ck(s_bmp_n, cap_bmp_cnt, "A4-bmp-count-vs-bmpread");
      for (k = 0; k < 8; k = k + 1) begin
        if (k < s_bmp_n) begin
          ck(s_bmp_c[k], bclus(k[3:0]), "A4-bmp-clus");
          ck(s_bmp_s[k], bsize(k[3:0]), "A4-bmp-size");
        end
      end

      // ---------------- 阶段 3: wav_scan 头扫描(既有实现) ----------------
      wc = 0;
      while ((u_bmp.state !== 5'd5) && (wc < 200000)) begin @(posedge clk); wc = wc + 1; end
      if (u_bmp.state !== 5'd5) begin
        errors = errors + 1;
        $display("TB-FSS FAIL: bmp_read did not park in ST_WRITE_REQ (state=%0d)", u_bmp.state);
      end
      tbl_owner_bmp = 0; tbl_owner_wav = 1;   // 58-S2: bmp 已停 ST_WRITE_REQ, 表地址交 wav_scan
      tb_own_wav = 1;                          // 59-S5: 文件流参数路由交 wav
      ws_start = 1;
      wc = 0;
      while (!ws_done && (wc < 400000)) begin @(posedge clk); wc = wc + 1; end
      if (!ws_done) begin
        errors = errors + 1; $display("TB-FSS FAIL: wav_scan did not finish");
      end
      // A5b: wav_scan 实测曲表的每条 t_base 都能在 DUT 的 WAV 行里找到, 且个数一致
      begin : a5b
        integer n_hit; integer j; integer b;
        n_hit = 0;
        for (j = 0; j < 4; j = j + 1) begin
          if (j < ws_count) begin
            b = 0;
            case (j)
              0: b = ws_tb0; 1: b = ws_tb1; 2: b = ws_tb2; default: b = ws_tb3;
            endcase
            for (k = 0; k < 16; k = k + 1) begin
              if ((k < s_wav_n) && ((cap_dl + ((s_wav_c[k]-32'd2) << cap_spc)) === b)) n_hit = n_hit + 1;
            end
          end
        end
        ck(n_hit, ws_count, "A5b-wavsel-vs-wavscan");
      end
      $display("=== TB-FSS %0s: mount dl=%0d fl=%0d rc=%0d spc=%0d | tbl=%0d lfn=%0d bmp=%0d wav(tbl)=%0d wav(scan)=%0d ===",
               tag, cap_dl, cap_fl, cap_rc, cap_spc, cap_tbl_cnt, cap_lfn, s_bmp_n, s_wav_n, ws_count);
    end
  endtask

  // ===================== 主流程 =====================
  initial begin
    rst = 1; sd_init_done = 0;
    repeat (6) @(posedge clk);
    rst = 0;

    // ---- 4 份既有卡镜像 ----
    run_vector("fat32_img.hex",      2099200, "basic");
    run_vector("fat32_img_mix.hex",  5763067, "mix");
    run_vector("fat32_img_wav.hex",  2498560, "wav");
    run_vector("fat32_img_real.hex", 9536487, "real");

    // ---- A6: 四重收口 ----
    // A6a 目录尾 0x00 收口: 上面 4 个向量全部由 0x00 标记收口(tbl_done 已断言)
    // A6b 簇链 EOC 收口: 把目录整簇填满「首字节 0x41」项(无 0x00 标记) ->
    //      走查必须穿过整簇 -> 读 FAT -> EOC 收口; 同时验证 N_ENT=16 封顶
    $display("=== TB-FSS A6b: EOC closure (fill whole root cluster) ===");
    $readmemh("fat32_img.hex", mem, 0, 2099199);
    parse_card;
    p_base = (exp_data_lba + ((exp_root_clus-2) << exp_spc_shift)) * 512;
    for (k = 0; k < 64; k = k + 1) mem[p_base + k*32] = 8'h41;
    parse_card;
    scan_reset_and_go;
    wait_tbl_done(200000);
    ck(tbl_done,   1'b1,  "A6b-tbl-done");
    ck(scan_busy,  1'b0,  "A6b-busy-released");
    ck(fs_seen,    1'b1,  "A6b-fat-walk-happened");
    ck(tbl_count,  5'd16, "A6b-table-cap");
    ck(exp_count,  5'd16, "A6b-parser-cap");
    ck(tbl_count,  exp_count, "A6b-count-vs-parser");
    ck(mnt_state,  4'd4,  "A6b-state-done");
    ck(mnt_err,    8'd0,  "A6b-err-none");
    ck(lfn_cnt,    5'd0,  "A6b-lfn-none");
    scan_start = 0;

    // A6c MBR 分区 + 空目录收口(mnt_err=2): 把 sector0 的 BPB 复制到 8000 扇区,
    //     并把 sector0 的 BPB 字段清零 + 分区表项指向 8000 -> 走 MBR 分支
    $display("=== TB-FSS A6c: MBR partition branch + empty-dir closure ===");
    $readmemh("fat32_img.hex", mem, 0, 2099199);
    for (k = 0; k < 512; k = k + 1) mem[8000*512 + k] = mem[k];
    for (k = 0; k < 4*512; k = k + 1) mem[(8000+208)*512 + k] = 8'h00;  // 数据区首簇清零
    for (k = 11; k < 17; k = k + 1) mem[k] = 8'h00;                     // 破坏 sector0 的 BPB
    mem[454] = 8'h40; mem[455] = 8'h1F; mem[456] = 8'h00; mem[457] = 8'h00;  // LBA=8000
    parse_card;
    scan_reset_and_go;
    wait_tbl_done(200000);
    ck(exp_ok,       1'b1,            "A6c-parser-mount-ok");
    ck(mnt_ok,       1'b1,            "A6c-mount-ok");
    ck(mnt_data_lba, exp_data_lba,    "A6c-data-lba");
    ck(mnt_fat_lba,  exp_fat_lba,     "A6c-fat-lba");
    ck(mnt_root_clus,exp_root_clus,   "A6c-root-clus");
    ck(mnt_spc_shift,exp_spc_shift,   "A6c-spc-shift");
    ck(tbl_count,    exp_count,       "A6c-count-vs-parser");
    ck(tbl_count,    5'd0,            "A6c-empty-table");
    ck(mnt_err,      8'd2,            "A6c-err-empty");
    ck(mnt_state,    4'd4,            "A6c-state-done");
    ck(tbl_done,     1'b1,            "A6c-tbl-done");
    scan_start = 0;

    // A6d 看门狗收口: WD_CLKS=200 的实例, 响应线恒 0 -> 必须 tbl_done=1/mnt_err=3
    $display("=== TB-FSS A6d: watchdog closure ===");
    rst = 1; repeat (4) @(posedge clk); rst = 0;
    sd_init_done = 1; dead_start = 1;
    wc = 0;
    while (!d_done && (wc < 5000)) begin @(posedge clk); wc = wc + 1; end
    ck(d_done,    1'b1, "A6d-tbl-done");
    ck(d_busy,    1'b0, "A6d-busy-released");
    ck(d_err,     8'd3, "A6d-err-watchdog");
    ck(d_mst,     4'd5, "A6d-state-err");
    dead_start = 0;

    // A6e !sd_init_done 收口: 扫描中途拉低 -> tbl_done=1/mnt_err=4/总线释放, 且可恢复
    $display("=== TB-FSS A6e: driver-reinit abort closure ===");
    $readmemh("fat32_img_real.hex", mem, 0, 9536486);
    parse_card;
    scan_reset_and_go;
    repeat (600) @(posedge clk);          // 走到目录走查中途
    sd_init_done = 0;
    repeat (4) @(posedge clk);
    ck(tbl_done,  1'b1, "A6e-tbl-done");
    ck(scan_busy, 1'b0, "A6e-busy-released");
    ck(mnt_err,   8'd4, "A6e-err-abort");
    ck(mnt_state, 4'd5, "A6e-state-err");
    scan_start = 0;
    // 恢复: sd_init_done 拉高后可重新完整扫描
    sd_init_done = 1; repeat (2) @(posedge clk);
    scan_start = 1;
    @(posedge clk); @(posedge clk);     // 让 start 分支先清 tbl_done 再等收口
    wait_tbl_done(200000);
    ck(tbl_count, exp_count, "A6e-rescan-count");
    ck(mnt_err,   8'd0,     "A6e-rescan-err-none");
    scan_start = 0;

    // A8: SCAN_EN=0 折叠 -> 整模块输出恒复位值
    $display("=== TB-FSS A8: SCAN_EN=0 folding ===");
    rst = 1; repeat (4) @(posedge clk); rst = 0;
    off_start = 1; sd_init_done = 1;
    off_valid = 1; off_end = 1; off_byte = 8'h5a;
    repeat (100) @(posedge clk);
    ck(o_busy,  1'b0,  "A8-busy-zero");
    ck(o_read,  1'b0,  "A8-read-zero");
    ck(o_addr,  32'd0, "A8-addr-zero");
    ck(o_done,  1'b0,  "A8-done-zero");
    ck(o_cnt,   5'd0,  "A8-count-zero");
    ck(o_lfn,   5'd0,  "A8-lfn-zero");
    ck(o_ok,    1'b0,  "A8-ok-zero");
    ck(o_err,   8'd0,  "A8-err-zero");
    ck(o_mst,   4'd0,  "A8-state-zero");
    ck(o_dl,    32'd0, "A8-dl-zero");
    ck(o_fl,    32'd0, "A8-fl-zero");
    ck(o_rc,    32'd0, "A8-rc-zero");
    ck(o_spc,   3'd0,  "A8-spc-zero");
    for (k = 0; k < 32; k = k + 1) begin
      off_addr = k[4:0]; #1;
      if (o_rdata !== 128'd0) begin
        errors = errors + 1; $display("TB-FSS FAIL A8 tbl_rdata[%0d]=%h", k, o_rdata);
      end
    end
    off_start = 0; off_valid = 0; off_end = 0;

    if (errors == 0) $display("TB-FSS ALL PASS (A1..A8)");
    else             $display("TB-FSS FAILED errors=%0d", errors);
    $finish;
  end

  initial begin
    #1_000_000_000;
    $display("TB-FSS TIMEOUT errors=%0d scan_state=%0d bmp_state=%0d", errors, u_scan.state, u_bmp.state);
    $finish;
  end
endmodule
