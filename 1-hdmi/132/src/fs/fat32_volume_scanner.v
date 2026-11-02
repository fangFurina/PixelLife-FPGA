`timescale 1ns/1ps
/*********************************************************************
 * fat32_volume_scanner.v -- 37 工程 D04-S1: FAT32 只读卷挂载 + 根目录走查 + 条目表
 *
 * 目的(009 优化文档 五 D04 P1-1): 把 bmp_read(挂载 + 目录走查) 与 wav_scan
 * (目录走查 + FAT 簇链) 里两份重复实现收敛成一个可复用的文件系统层。本模块只做
 * 「挂载 + 根目录走查 + 如实列出目录里有什么」, 选图/选曲/长度过滤交给消费者。
 *
 * 本步(37 D04-S1)不接 SD 总线、不上板: top.v 以 SCAN_EN=0 例化(常量折叠, 对位流
 * 零贡献), 等价性证据全部在 sim/tb_fat32_scanner.v(独立解析器 + 逐条目比对)。
 *
 * 接口契约: 与 wav_scan 同款(scan_busy / scan_sd_read / scan_sd_addr 独占窗口 +
 * 响应线广播由顶层 mux), 便于 D04-S2 替换 bmp_read 挂载/目录阶段时共存。
 *
 * ---- 条目表 (本步核心产出物) ----
 * 128 bit/行 = {size[31:0], first_cluster[31:0], attr[7:0], ext[23:0], name[31:0]}
 *   name[31:0]        = 目录项字节 0..3 (8.3 主名的前 4 字节, 右补空格):
 *                       [31:24]=byte0, [23:16]=byte1, [15:8]=byte2, [7:0]=byte3
 *                       注: 方案卡 4.3 表里 name 说明写「8 字节」与 32bit 位宽自相
 *                       矛盾; 本实现按端口契约的 128bit 行宽取主名前 4 字节, 需要
 *                       全 11 字节 8.3 名时 S2 再扩行宽(本步消费者只按 ext/长度选)。
 *   ext[23:0]         = 目录项字节 8..10 (扩展名, 右补空格) [23:16]=byte8
 *   attr[7:0]         = 原样透出(0x0F=LFN 不进表; 0x10=目录 / 0x08=卷标 都进表)
 *   first_cluster     = 目录项字节 20..21(高 16) 与 26..27(低 16), 小端
 *   size              = 目录项字节 28..31, 小端
 * 进表条件: 未被删除(首字节 != 0xE5) 且 非 LFN(attr != 0x0F); 不过滤目录/卷标/长度。
 * LFN 槽不进表, 但计入 lfn_cnt(观测口)。表满(N_ENT)后停止收集, 但继续走查目录
 * 直到收口, 以保证 lfn_cnt 与目录形态观测完整。
 *
 * ---- 五重收口(照 wav_scan 的鲁棒性设计 + 54-A6-S0 环防护, 五条都不许省) ----
 *   1) 目录尾 0x00 标记  -> tbl_done=1, mnt_state=DONE (tbl_count==0 时 mnt_err=2)
 *   2) 目录簇链 EOC/坏簇 -> 同上
 *   3) 读看门狗 WD_CLKS 拍无读数 -> tbl_done=1, mnt_err=3
 *   4) !sd_init_done 驱动重初始化 -> 全量中止, tbl_done=1, mnt_err=4, 回 IDLE 可重扫
 *   5) (54-A6-S0) 目录簇链步数守卫 DIR_CHAIN_MAX -> tbl_done=1, mnt_err=5
 *      (FAT 成环时读数不断, 收口 3 的"无读数"型看门狗永不触发; 守卫按链尾收口)
 *   五种收口都保证 scan_busy=0 且 tbl_done=1(不卡死)。
 *
 * mnt_err  : 0=无 1=BPB 非法 2=目录空/无条目 3=看门狗超时 4=驱动重初始化中止
 *            5=目录簇链环守卫截断(54-A6-S0; mnt_ok 仍=1, 挂载本身成功)
 * mnt_state: 0=IDLE 1=MOUNT 2=DIR 3=FAT 4=DONE 5=ERR
 *
 * ---- TD 6.2.1 纪律 ----
 *   - 条目表不用内存数组 + 动态下标(本项目实测综合错乱): 16 个独立寄存器 + 显式
 *     case 写口与显式 case 读口(照 bmp_read 8 图 / wav_scan 4 曲先例);
 *   - 地址/偏移运算全位宽(不做隐式截断);
 *   - 不用 generate, 不用 function(避开 TD elaborate coredump 家族);
 *   - SCAN_EN=0 时整模块走复位分支, 综合可常量折叠。
 *
 * 参数: SCAN_EN=1(本步 top.v 以 0 例化) / N_ENT=16(条目表深度, 必须 <= 16) /
 *       WD_CLKS=100_000_000 (2s @50MHz, 与 wav_scan 同值) /
 *       DIR_CHAIN_MAX=1024 (54-A6-S0 目录簇链步数上限; TB 用小值加速)
 *********************************************************************/
module fat32_volume_scanner #(
  parameter integer SCAN_EN  = 1,
  parameter integer COMPACT_TABLE = 0,
  parameter integer MEDIA_THEME_SWAP12 = 0,
  parameter integer N_ENT    = 16,
  parameter integer WD_CLKS  = 100_000_000,
  parameter integer DIR_CHAIN_MAX = 1024
)(
  input  wire         clk,
  input  wire         rst,
  input  wire         start,                  // 与 wav_scan 同款触发语义(电平, 收口后可自清)
  input  wire         sd_init_done,
  // ---- SD 读总线(独占窗口内) ----
  output reg          scan_busy,
  output reg          scan_sd_read,
  output reg  [31:0]  scan_sd_addr,
  input  wire         sd_sec_read_data_valid,
  input  wire [7:0]   sd_sec_read_data,
  input  wire         sd_sec_read_end,
  // ---- 挂载结果(与 bmp_read 的 4 根直通口同义) ----
  output reg  [31:0]  mnt_data_lba,
  output reg  [31:0]  mnt_fat_lba,
  output reg  [31:0]  mnt_root_clus,
  output reg  [2:0]   mnt_spc_shift,
  output reg  [7:0]   mnt_spc,         // 54-A6-S2: sectors_per_cluster(挂载成功后有效; 消费者单源)
  output reg  [3:0]   mnt_state,
  output reg          mnt_ok,
  output reg  [7:0]   mnt_err,
  // ---- 条目表 ----
  output reg          tbl_done,
  output reg  [4:0]   tbl_count,
  input  wire [4:0]   tbl_addr,
  output reg  [127:0] tbl_rdata,
  output reg  [4:0]   lfn_cnt,
  // 75-a2: 主题号伴随口(进表时算好; 行 = "T<d>_..." 前缀 -> 0..3, 否则 4)。
  // 只为省 name 32 位 x16 读出 mux 的复活面积(消费者读 3 位代替 32 位)。
  output reg  [2:0]   tbl_tid,
  output wire         tbl_rvalid
);

  // ---- 状态编码 ----
  localparam [3:0] S_IDLE=4'd0, S_BOOT0=4'd1, S_BOOT_PART=4'd2, S_DIR=4'd3,
                   S_FAT=4'd4, S_FAT_APPLY=4'd5, S_DONE=4'd6;
  localparam [3:0] S_FAT_SETTLE=4'd8;
  localparam [3:0] MST_IDLE=4'd0, MST_MOUNT=4'd1, MST_DIR=4'd2, MST_FAT=4'd3,
                   MST_DONE=4'd4, MST_ERR=4'd5;
  localparam [7:0] ERR_NONE=8'd0, ERR_BPB=8'd1, ERR_EMPTY=8'd2,
                   ERR_WD=8'd3, ERR_ABORT=8'd4, ERR_CHAIN=8'd5;

  reg [3:0]  state;
  reg [9:0]  sec_byte;

  // ---- 挂载阶段 ----
  reg [31:0] volume_lba, part_lba, fat_lba, data_lba, fat_size, root_cluster;
  reg [15:0] bytes_per_sector, reserved_sectors;
  reg [7:0]  sectors_per_cluster, num_fats, spc_shift;
  reg [31:0] bpb_fat_size, bpb_root_cluster;

  // ---- 目录走查 ----
  reg [31:0] dir_cluster, dir_sec_idx;
  reg        dir_end_pending;
  reg [7:0]  ent_first, ent_n1, ent_n2, ent_n3;
  reg [7:0]  ent_ext0, ent_ext1, ent_ext2, ent_attr;
  reg [15:0] ent_cl_hi, ent_cl_lo;
  reg [23:0] ent_size_lo;

  // ---- FAT 簇链 ----
  reg [31:0] fat_entry;
  reg [8:0]  fat_byte_off;
  reg [9:0]  dir_steps;            // 54-A6-S0: 目录簇链已推进步数(start 清零)

  // ---- 读看门狗 ----
  reg [31:0] wd_cnt;

  // ---- 条目表: 16 个独立寄存器(禁内存数组动态下标) ----
  reg [31:0] t00_name;
  reg [23:0] t00_ext;
  reg [7:0]  t00_attr;
  reg [31:0] t00_clus;
  reg [31:0] t00_size;
  reg [31:0] t01_name;
  reg [23:0] t01_ext;
  reg [7:0]  t01_attr;
  reg [31:0] t01_clus;
  reg [31:0] t01_size;
  reg [31:0] t02_name;
  reg [23:0] t02_ext;
  reg [7:0]  t02_attr;
  reg [31:0] t02_clus;
  reg [31:0] t02_size;
  reg [31:0] t03_name;
  reg [23:0] t03_ext;
  reg [7:0]  t03_attr;
  reg [31:0] t03_clus;
  reg [31:0] t03_size;
  reg [31:0] t04_name;
  reg [23:0] t04_ext;
  reg [7:0]  t04_attr;
  reg [31:0] t04_clus;
  reg [31:0] t04_size;
  reg [31:0] t05_name;
  reg [23:0] t05_ext;
  reg [7:0]  t05_attr;
  reg [31:0] t05_clus;
  reg [31:0] t05_size;
  reg [31:0] t06_name;
  reg [23:0] t06_ext;
  reg [7:0]  t06_attr;
  reg [31:0] t06_clus;
  reg [31:0] t06_size;
  reg [31:0] t07_name;
  reg [23:0] t07_ext;
  reg [7:0]  t07_attr;
  reg [31:0] t07_clus;
  reg [31:0] t07_size;
  reg [31:0] t08_name;
  reg [23:0] t08_ext;
  reg [7:0]  t08_attr;
  reg [31:0] t08_clus;
  reg [31:0] t08_size;
  reg [31:0] t09_name;
  reg [23:0] t09_ext;
  reg [7:0]  t09_attr;
  reg [31:0] t09_clus;
  reg [31:0] t09_size;
  reg [31:0] t10_name;
  reg [23:0] t10_ext;
  reg [7:0]  t10_attr;
  reg [31:0] t10_clus;
  reg [31:0] t10_size;
  reg [31:0] t11_name;
  reg [23:0] t11_ext;
  reg [7:0]  t11_attr;
  reg [31:0] t11_clus;
  reg [31:0] t11_size;
  reg [31:0] t12_name;
  reg [23:0] t12_ext;
  reg [7:0]  t12_attr;
  reg [31:0] t12_clus;
  reg [31:0] t12_size;
  reg [31:0] t13_name;
  reg [23:0] t13_ext;
  reg [7:0]  t13_attr;
  reg [31:0] t13_clus;
  reg [31:0] t13_size;
  reg [31:0] t14_name;
  reg [23:0] t14_ext;
  reg [7:0]  t14_attr;
  reg [31:0] t14_clus;
  reg [31:0] t14_size;
  reg [31:0] t15_name;
  reg [23:0] t15_ext;
  reg [7:0]  t15_attr;
  reg [31:0] t15_clus;
  reg [31:0] t15_size;
  // 75-a2: 每行 3 位主题号(独立于 128bit 行, 读口窄 mux)
  reg [2:0]  tid00, tid01, tid02, tid03, tid04, tid05, tid06, tid07;
  reg [2:0]  tid08, tid09, tid10, tid11, tid12, tid13, tid14, tid15;

  // ---- 组合辅助 ----
  wire [2:0] parsed_spc_shift = (sectors_per_cluster==8'd1)?3'd0:(sectors_per_cluster==8'd2)?3'd1:
                                (sectors_per_cluster==8'd4)?3'd2:(sectors_per_cluster==8'd8)?3'd3:
                                (sectors_per_cluster==8'd16)?3'd4:(sectors_per_cluster==8'd32)?3'd5:
                                (sectors_per_cluster==8'd64)?3'd6:3'd7;
  wire bpb_valid = (bytes_per_sector==16'd512)&&(reserved_sectors!=16'd0)&&(num_fats!=8'd0)&&
                   (bpb_fat_size!=32'd0)&&(bpb_root_cluster>=32'd2)&&
                   ((sectors_per_cluster==8'd1)||(sectors_per_cluster==8'd2)||
                    (sectors_per_cluster==8'd4)||(sectors_per_cluster==8'd8)||
                    (sectors_per_cluster==8'd16)||(sectors_per_cluster==8'd32)||
                    (sectors_per_cluster==8'd64)||(sectors_per_cluster==8'd128));
  wire [31:0] calc_fat_lba  = volume_lba + {16'd0, reserved_sectors};
  wire [31:0] calc_data_lba = volume_lba + {16'd0, reserved_sectors} +
                              ((num_fats==8'd2) ? (bpb_fat_size<<1) : bpb_fat_size);
  wire [31:0] fat_next      = fat_entry & 32'h0fffffff;
  wire        fat_eoc       = (fat_next >= 32'h0ffffff8);
  wire mounting=(state==S_BOOT0 || state==S_BOOT_PART);
  wire [31:0] lba_cluster=mounting ? bpb_root_cluster:state==S_DIR ? dir_cluster:fat_next;
  wire [2:0] lba_shift=mounting ? parsed_spc_shift:spc_shift[2:0];
  reg [31:0] cluster_minus_two;
  always @(posedge clk or posedge rst)if(rst)cluster_minus_two<=0;else cluster_minus_two<=lba_cluster-32'd2;
  reg [2:0] lba_shift_q;
  always @(posedge clk or posedge rst)if(rst)lba_shift_q<=0;else lba_shift_q<=lba_shift;
  wire [31:0] cluster_scaled;barrel_dsp32 cluster_math(clk,cluster_minus_two,lba_shift_q,cluster_scaled);
  wire        in_read       = (state==S_BOOT0)||(state==S_BOOT_PART)||(state==S_DIR)||(state==S_FAT);
  wire        wd_hit        = (wd_cnt >= WD_CLKS);
  wire [31:0] ent_clus      = {ent_cl_hi, ent_cl_lo};
  // 75-a2: 进表拍的主题号(主名 byte0='T' + byte1 数字0..3 + byte2='_')
  wire       tid_digit_ok = (ent_n1 >= 8'h30) && (ent_n1 <= 8'h33);
  wire [2:0] tid_raw = (ent_first==8'h54 && ent_n2==8'h5F && tid_digit_ok)
                        ? {1'b0, ent_n1[1:0]} : 3'd4;
  wire [23:0] entry_extension={ent_ext0,ent_ext1,ent_ext2};
  wire entry_regular=ent_attr!=8'h0f && !ent_attr[3] && !ent_attr[4];
  wire entry_bmp=entry_extension==24'h424d50 || entry_extension==24'h2e424d || entry_extension==24'h4d5000;
  wire [1:0] entry_kind=!entry_regular ? 2'd0 : entry_bmp ? 2'd1 :
       entry_extension==24'h574156 ? 2'd2 : entry_extension==24'h42494e ? 2'd3 : 2'd0;
  // Existing user card: T1 BMP/WAV are NIGHT; T2 BMP/WAV are RAIN.
  // Normalize media identity here, once, independently of enumeration order.
  // PXAN BINs already use canonical IDs (T2_ANIM=night): never remap them.
  wire [2:0] tid_calc = MEDIA_THEME_SWAP12 && (entry_kind==1 || entry_kind==2) ?
      (tid_raw==3'd1 ? 3'd2 : tid_raw==3'd2 ? 3'd1 : tid_raw) : tid_raw;
  wire [31:0] ent_size      = {sd_sec_read_data, ent_size_lo};   // 仅在第 31 字节拍有效

  always @(posedge clk or posedge rst) begin
    if(rst || (SCAN_EN==0)) begin
      state<=S_IDLE; scan_busy<=1'b0; scan_sd_read<=1'b0; scan_sd_addr<=32'd0;
      sec_byte<=10'd0;
      volume_lba<=32'd0; part_lba<=32'd0; fat_lba<=32'd0; data_lba<=32'd0;
      fat_size<=32'd0; root_cluster<=32'd0;
      bytes_per_sector<=16'd0; reserved_sectors<=16'd0;
      sectors_per_cluster<=8'd0; num_fats<=8'd0; spc_shift<=3'd0;
      bpb_fat_size<=32'd0; bpb_root_cluster<=32'd0;
      dir_cluster<=32'd0; dir_sec_idx<=32'd0; dir_end_pending<=1'b0;
      ent_first<=8'd0; ent_n1<=8'd0; ent_n2<=8'd0; ent_n3<=8'd0;
      ent_ext0<=8'd0; ent_ext1<=8'd0; ent_ext2<=8'd0; ent_attr<=8'd0;
      ent_cl_hi<=16'd0; ent_cl_lo<=16'd0; ent_size_lo<=24'd0;
      fat_entry<=32'd0; fat_byte_off<=9'd0; wd_cnt<=32'd0;
      dir_steps<=10'd0;                                                     // 54-A6-S0
      t00_name<=32'd0; t00_ext<=24'd0; t00_attr<=8'd0; t00_clus<=32'd0; t00_size<=32'd0;
      t01_name<=32'd0; t01_ext<=24'd0; t01_attr<=8'd0; t01_clus<=32'd0; t01_size<=32'd0;
      t02_name<=32'd0; t02_ext<=24'd0; t02_attr<=8'd0; t02_clus<=32'd0; t02_size<=32'd0;
      t03_name<=32'd0; t03_ext<=24'd0; t03_attr<=8'd0; t03_clus<=32'd0; t03_size<=32'd0;
      t04_name<=32'd0; t04_ext<=24'd0; t04_attr<=8'd0; t04_clus<=32'd0; t04_size<=32'd0;
      t05_name<=32'd0; t05_ext<=24'd0; t05_attr<=8'd0; t05_clus<=32'd0; t05_size<=32'd0;
      t06_name<=32'd0; t06_ext<=24'd0; t06_attr<=8'd0; t06_clus<=32'd0; t06_size<=32'd0;
      t07_name<=32'd0; t07_ext<=24'd0; t07_attr<=8'd0; t07_clus<=32'd0; t07_size<=32'd0;
      t08_name<=32'd0; t08_ext<=24'd0; t08_attr<=8'd0; t08_clus<=32'd0; t08_size<=32'd0;
      t09_name<=32'd0; t09_ext<=24'd0; t09_attr<=8'd0; t09_clus<=32'd0; t09_size<=32'd0;
      t10_name<=32'd0; t10_ext<=24'd0; t10_attr<=8'd0; t10_clus<=32'd0; t10_size<=32'd0;
      t11_name<=32'd0; t11_ext<=24'd0; t11_attr<=8'd0; t11_clus<=32'd0; t11_size<=32'd0;
      t12_name<=32'd0; t12_ext<=24'd0; t12_attr<=8'd0; t12_clus<=32'd0; t12_size<=32'd0;
      t13_name<=32'd0; t13_ext<=24'd0; t13_attr<=8'd0; t13_clus<=32'd0; t13_size<=32'd0;
      t14_name<=32'd0; t14_ext<=24'd0; t14_attr<=8'd0; t14_clus<=32'd0; t14_size<=32'd0;
      t15_name<=32'd0; t15_ext<=24'd0; t15_attr<=8'd0; t15_clus<=32'd0; t15_size<=32'd0;
      tid00<=3'd4;tid01<=3'd4;tid02<=3'd4;tid03<=3'd4;tid04<=3'd4;tid05<=3'd4;tid06<=3'd4;tid07<=3'd4;
      tid08<=3'd4;tid09<=3'd4;tid10<=3'd4;tid11<=3'd4;tid12<=3'd4;tid13<=3'd4;tid14<=3'd4;tid15<=3'd4;
      mnt_data_lba<=32'd0; mnt_fat_lba<=32'd0; mnt_root_clus<=32'd0; mnt_spc_shift<=3'd0;
      mnt_spc<=8'd0;                                                            // 54-A6-S2
      mnt_state<=MST_IDLE; mnt_ok<=1'b0; mnt_err<=ERR_NONE;
      tbl_done<=1'b0; tbl_count<=5'd0; lfn_cnt<=5'd0;
    end else begin
      // 读看门狗: 读取等待期计数, 任何数据/结束拍清零
      if(in_read && (sd_sec_read_data_valid || sd_sec_read_end)) wd_cnt<=32'd0;
      else if(in_read && (wd_cnt < WD_CLKS)) wd_cnt<=wd_cnt+32'd1;
      else if(!in_read) wd_cnt<=32'd0;

      if(!sd_init_done) begin
        // ---- 收口 4: 驱动重初始化 -> 全量中止 + 报告; 回 IDLE 等重新 start ----
        state<=S_IDLE; scan_busy<=1'b0; scan_sd_read<=1'b0; wd_cnt<=32'd0;
        tbl_done<=1'b1; mnt_ok<=1'b0; mnt_state<=MST_ERR; mnt_err<=ERR_ABORT;
      end else if(wd_hit) begin
        // ---- 收口 3: 读看门狗超时 -> 收口(挂载已成功则报 DONE, 否则 ERR) ----
        state<=S_DONE; scan_busy<=1'b0; scan_sd_read<=1'b0; wd_cnt<=32'd0;
        tbl_done<=1'b1; mnt_err<=ERR_WD;
        mnt_state<=mnt_ok ? MST_DONE : MST_ERR;
      end else case(state)

        // ---- 触发 ----
        S_IDLE: begin
          scan_busy<=1'b0; scan_sd_read<=1'b0;
          if(start) begin
            tbl_done<=1'b0; mnt_ok<=1'b0; mnt_err<=ERR_NONE; mnt_state<=MST_MOUNT;
            tbl_count<=5'd0; lfn_cnt<=5'd0; sec_byte<=10'd0;
            volume_lba<=32'd0; part_lba<=32'd0; fat_lba<=32'd0; data_lba<=32'd0;
            fat_size<=32'd0; root_cluster<=32'd0;
            bytes_per_sector<=16'd0; reserved_sectors<=16'd0;
            sectors_per_cluster<=8'd0; num_fats<=8'd0; spc_shift<=3'd0;
            bpb_fat_size<=32'd0; bpb_root_cluster<=32'd0;
            dir_cluster<=32'd0; dir_sec_idx<=32'd0; dir_end_pending<=1'b0;
            ent_first<=8'd0; ent_n1<=8'd0; ent_n2<=8'd0; ent_n3<=8'd0;
            ent_ext0<=8'd0; ent_ext1<=8'd0; ent_ext2<=8'd0; ent_attr<=8'd0;
            ent_cl_hi<=16'd0; ent_cl_lo<=16'd0; ent_size_lo<=24'd0;
            fat_entry<=32'd0; fat_byte_off<=9'd0;
            dir_steps<=10'd0;                     // 54-A6-S0
            scan_busy<=1'b1; scan_sd_addr<=32'd0;   // 读 0 扇区: 超级软盘 BPB 或 MBR
            state<=S_BOOT0;
          end
        end

        // ---- 挂载段 1/2: 读卷首扇区(MBR/超级软盘) 与 BPB 解析 ----
        S_BOOT0, S_BOOT_PART: begin
          mnt_state<=MST_MOUNT;
          if(sd_sec_read_data_valid) begin
            sec_byte<=sec_byte+10'd1;
            case(sec_byte)
              10'd11: bytes_per_sector[7:0]<=sd_sec_read_data;
              10'd12: bytes_per_sector[15:8]<=sd_sec_read_data;
              10'd13: sectors_per_cluster<=sd_sec_read_data;
              10'd14: reserved_sectors[7:0]<=sd_sec_read_data;
              10'd15: reserved_sectors[15:8]<=sd_sec_read_data;
              10'd16: num_fats<=sd_sec_read_data;
              10'd36: bpb_fat_size[7:0]<=sd_sec_read_data;
              10'd37: bpb_fat_size[15:8]<=sd_sec_read_data;
              10'd38: bpb_fat_size[23:16]<=sd_sec_read_data;
              10'd39: bpb_fat_size[31:24]<=sd_sec_read_data;
              10'd44: bpb_root_cluster[7:0]<=sd_sec_read_data;
              10'd45: bpb_root_cluster[15:8]<=sd_sec_read_data;
              10'd46: bpb_root_cluster[23:16]<=sd_sec_read_data;
              10'd47: bpb_root_cluster[31:24]<=sd_sec_read_data;
              10'd454: if(state==S_BOOT0) part_lba[7:0]<=sd_sec_read_data;
              10'd455: if(state==S_BOOT0) part_lba[15:8]<=sd_sec_read_data;
              10'd456: if(state==S_BOOT0) part_lba[23:16]<=sd_sec_read_data;
              10'd457: if(state==S_BOOT0) part_lba[31:24]<=sd_sec_read_data;
              default: ;
            endcase
          end
          if(sd_sec_read_end) begin
            scan_sd_read<=1'b0; sec_byte<=10'd0;
            if(bpb_valid) begin
              // ---- 挂载成功: 导出 fat_lba/data_lba/root_clus/spc_shift ----
              fat_lba<=calc_fat_lba; data_lba<=calc_data_lba;
              fat_size<=bpb_fat_size; root_cluster<=bpb_root_cluster;
              spc_shift<=parsed_spc_shift;
              mnt_fat_lba<=calc_fat_lba; mnt_data_lba<=calc_data_lba;
              mnt_root_clus<=bpb_root_cluster; mnt_spc_shift<=parsed_spc_shift;
              mnt_spc<=sectors_per_cluster;                       // 54-A6-S2
              mnt_ok<=1'b1; mnt_state<=MST_DIR;
              dir_cluster<=bpb_root_cluster; dir_sec_idx<=32'd0; dir_end_pending<=1'b0;
              scan_sd_addr<=calc_data_lba+cluster_scaled;
              state<=S_DIR;
            end else if((state==S_BOOT0)&&(part_lba!=32'd0)) begin
              // MBR 分区表项非 0 -> 以该 LBA 为卷首扇区重读
              volume_lba<=part_lba; scan_sd_addr<=part_lba; state<=S_BOOT_PART;
              bytes_per_sector<=16'd0; reserved_sectors<=16'd0; sectors_per_cluster<=8'd0;
              num_fats<=8'd0; bpb_fat_size<=32'd0; bpb_root_cluster<=32'd0;
            end else begin
              mnt_err<=ERR_BPB; mnt_ok<=1'b0; mnt_state<=MST_ERR;
              tbl_done<=1'b1; scan_busy<=1'b0; scan_sd_read<=1'b0;
              state<=S_DONE;
            end
          end else scan_sd_read<=1'b1;
        end

        // ---- 目录走查: 32 字节条目切分 + 字段解析 + 收存 ----
        S_DIR: begin
          mnt_state<=MST_DIR;
          if(sd_sec_read_data_valid) begin
            sec_byte<=sec_byte+10'd1;
            case(sec_byte[4:0])
              5'd0: begin
                ent_first<=sd_sec_read_data;
                ent_n1<=8'd0; ent_n2<=8'd0; ent_n3<=8'd0;
                ent_ext0<=8'd0; ent_ext1<=8'd0; ent_ext2<=8'd0; ent_attr<=8'd0;
                ent_cl_hi<=16'd0; ent_cl_lo<=16'd0; ent_size_lo<=24'd0;
                if(sd_sec_read_data==8'h00) dir_end_pending<=1'b1;
              end
              5'd1: ent_n1<=sd_sec_read_data;
              5'd2: ent_n2<=sd_sec_read_data;
              5'd3: ent_n3<=sd_sec_read_data;
              5'd8:  ent_ext0<=sd_sec_read_data;
              5'd9:  ent_ext1<=sd_sec_read_data;
              5'd10: ent_ext2<=sd_sec_read_data;
              5'd11: ent_attr<=sd_sec_read_data;
              5'd20: ent_cl_hi[7:0]<=sd_sec_read_data;
              5'd21: ent_cl_hi[15:8]<=sd_sec_read_data;
              5'd26: ent_cl_lo[7:0]<=sd_sec_read_data;
              5'd27: ent_cl_lo[15:8]<=sd_sec_read_data;
              5'd28: ent_size_lo[7:0]<=sd_sec_read_data;
              5'd29: ent_size_lo[15:8]<=sd_sec_read_data;
              5'd30: ent_size_lo[23:16]<=sd_sec_read_data;
              5'd31: begin
                if(!dir_end_pending) begin
                  if(ent_attr==8'h0f) begin
                    lfn_cnt<=lfn_cnt+5'd1;          // LFN 槽: 不进表, 只计数
                  end else if((ent_first!=8'he5) && (tbl_count < N_ENT)) begin
                    if (!COMPACT_TABLE) case(tbl_count)
                      5'd0: begin t00_name<={ent_first,ent_n1,ent_n2,ent_n3}; t00_ext<={ent_ext0,ent_ext1,ent_ext2}; t00_attr<=ent_attr; t00_clus<=ent_clus; t00_size<=ent_size; tid00<=tid_calc; end
                      5'd1: begin t01_name<={ent_first,ent_n1,ent_n2,ent_n3}; t01_ext<={ent_ext0,ent_ext1,ent_ext2}; t01_attr<=ent_attr; t01_clus<=ent_clus; t01_size<=ent_size; tid01<=tid_calc; end
                      5'd2: begin t02_name<={ent_first,ent_n1,ent_n2,ent_n3}; t02_ext<={ent_ext0,ent_ext1,ent_ext2}; t02_attr<=ent_attr; t02_clus<=ent_clus; t02_size<=ent_size; tid02<=tid_calc; end
                      5'd3: begin t03_name<={ent_first,ent_n1,ent_n2,ent_n3}; t03_ext<={ent_ext0,ent_ext1,ent_ext2}; t03_attr<=ent_attr; t03_clus<=ent_clus; t03_size<=ent_size; tid03<=tid_calc; end
                      5'd4: begin t04_name<={ent_first,ent_n1,ent_n2,ent_n3}; t04_ext<={ent_ext0,ent_ext1,ent_ext2}; t04_attr<=ent_attr; t04_clus<=ent_clus; t04_size<=ent_size; tid04<=tid_calc; end
                      5'd5: begin t05_name<={ent_first,ent_n1,ent_n2,ent_n3}; t05_ext<={ent_ext0,ent_ext1,ent_ext2}; t05_attr<=ent_attr; t05_clus<=ent_clus; t05_size<=ent_size; tid05<=tid_calc; end
                      5'd6: begin t06_name<={ent_first,ent_n1,ent_n2,ent_n3}; t06_ext<={ent_ext0,ent_ext1,ent_ext2}; t06_attr<=ent_attr; t06_clus<=ent_clus; t06_size<=ent_size; tid06<=tid_calc; end
                      5'd7: begin t07_name<={ent_first,ent_n1,ent_n2,ent_n3}; t07_ext<={ent_ext0,ent_ext1,ent_ext2}; t07_attr<=ent_attr; t07_clus<=ent_clus; t07_size<=ent_size; tid07<=tid_calc; end
                      5'd8: begin t08_name<={ent_first,ent_n1,ent_n2,ent_n3}; t08_ext<={ent_ext0,ent_ext1,ent_ext2}; t08_attr<=ent_attr; t08_clus<=ent_clus; t08_size<=ent_size; tid08<=tid_calc; end
                      5'd9: begin t09_name<={ent_first,ent_n1,ent_n2,ent_n3}; t09_ext<={ent_ext0,ent_ext1,ent_ext2}; t09_attr<=ent_attr; t09_clus<=ent_clus; t09_size<=ent_size; tid09<=tid_calc; end
                      5'd10: begin t10_name<={ent_first,ent_n1,ent_n2,ent_n3}; t10_ext<={ent_ext0,ent_ext1,ent_ext2}; t10_attr<=ent_attr; t10_clus<=ent_clus; t10_size<=ent_size; tid10<=tid_calc; end
                      5'd11: begin t11_name<={ent_first,ent_n1,ent_n2,ent_n3}; t11_ext<={ent_ext0,ent_ext1,ent_ext2}; t11_attr<=ent_attr; t11_clus<=ent_clus; t11_size<=ent_size; tid11<=tid_calc; end
                      5'd12: begin t12_name<={ent_first,ent_n1,ent_n2,ent_n3}; t12_ext<={ent_ext0,ent_ext1,ent_ext2}; t12_attr<=ent_attr; t12_clus<=ent_clus; t12_size<=ent_size; tid12<=tid_calc; end
                      5'd13: begin t13_name<={ent_first,ent_n1,ent_n2,ent_n3}; t13_ext<={ent_ext0,ent_ext1,ent_ext2}; t13_attr<=ent_attr; t13_clus<=ent_clus; t13_size<=ent_size; tid13<=tid_calc; end
                      5'd14: begin t14_name<={ent_first,ent_n1,ent_n2,ent_n3}; t14_ext<={ent_ext0,ent_ext1,ent_ext2}; t14_attr<=ent_attr; t14_clus<=ent_clus; t14_size<=ent_size; tid14<=tid_calc; end
                      5'd15: begin t15_name<={ent_first,ent_n1,ent_n2,ent_n3}; t15_ext<={ent_ext0,ent_ext1,ent_ext2}; t15_attr<=ent_attr; t15_clus<=ent_clus; t15_size<=ent_size; tid15<=tid_calc; end
                      default: ;
                    endcase
                    tbl_count<=tbl_count+5'd1;
                  end
                end
              end
              default: ;
            endcase
          end
          if(sd_sec_read_end) begin
            scan_sd_read<=1'b0; sec_byte<=10'd0;
            if(dir_end_pending) begin
              // ---- 收口 1: 目录尾 0x00 标记 ----
              tbl_done<=1'b1; scan_busy<=1'b0; mnt_state<=MST_DONE;
              if(tbl_count==5'd0) mnt_err<=ERR_EMPTY;
              state<=S_DONE;
            end else if(dir_sec_idx+32'd1 < {24'd0, sectors_per_cluster}) begin
              dir_sec_idx<=dir_sec_idx+32'd1;
              scan_sd_addr<=data_lba+cluster_scaled+dir_sec_idx+32'd1;
            end else begin
              fat_byte_off<={dir_cluster[6:0],2'b00};
              scan_sd_addr<=fat_lba+(dir_cluster>>7);
              state<=S_FAT;
            end
          end else scan_sd_read<=1'b1;
        end

        // ---- 目录簇链: 取 FAT 项 ----
        S_FAT: begin
          mnt_state<=MST_FAT;
          if(sd_sec_read_data_valid) begin
            sec_byte<=sec_byte+10'd1;
            if(!sec_byte[9] && sec_byte[8:2]==fat_byte_off[8:2])case(sec_byte[1:0])
             0:fat_entry[7:0]<=sd_sec_read_data;
             1:fat_entry[15:8]<=sd_sec_read_data;
             2:fat_entry[23:16]<=sd_sec_read_data;
             3:fat_entry[31:24]<=sd_sec_read_data;
            endcase
          end
          if(sd_sec_read_end) begin
            scan_sd_read<=1'b0; sec_byte<=10'd0; state<=S_FAT_SETTLE;
          end else scan_sd_read<=1'b1;
        end

        S_FAT_SETTLE: begin mnt_state<=MST_FAT;scan_sd_read<=0;state<=S_FAT_APPLY;end

        S_FAT_APPLY: begin
          mnt_state<=MST_FAT;
          if(fat_eoc || fat_next<32'd2) begin
            // ---- 收口 2: 目录簇链 EOC / 坏簇 ----
            tbl_done<=1'b1; scan_busy<=1'b0; mnt_state<=MST_DONE;
            if(tbl_count==5'd0) mnt_err<=ERR_EMPTY;
            state<=S_DONE;
          end else if(dir_steps >= DIR_CHAIN_MAX-1) begin
            // ---- 收口 5 (54-A6-S0): 目录簇链环守卫(环链读数不断, 收口 3 触发不了) ----
            tbl_done<=1'b1; scan_busy<=1'b0; mnt_state<=MST_DONE; mnt_err<=ERR_CHAIN;
            state<=S_DONE;
          end else begin
            dir_steps<=dir_steps+10'd1;
            dir_cluster<=fat_next; dir_sec_idx<=32'd0; dir_end_pending<=1'b0;
            scan_sd_addr<=data_lba+cluster_scaled;
            state<=S_DIR;
          end
        end

        // ---- 收口态: 保持 tbl_done, start 落低后回 IDLE 重新武装 ----
        S_DONE: begin
          scan_busy<=1'b0; scan_sd_read<=1'b0;
          if(!start) state<=S_IDLE;
        end

        default: begin
          state<=S_IDLE; scan_busy<=1'b0; scan_sd_read<=1'b0;
        end
      endcase
    end
  end

  // 81 A1: full 128-bit row stored as eight 16-bit words. RAM is never
  // reset; count/done/response-valid prevent stale rows from being consumed.
  wire table_insert = COMPACT_TABLE && SCAN_EN && !rst && sd_init_done &&
      !wd_hit && state==S_DIR && sd_sec_read_data_valid && sec_byte[4:0]==31 &&
      ent_first!=0 && ent_first!=8'he5 && ent_attr!=8'h0f && tbl_count<N_ENT;
  wire [127:0] compact_row;
  wire compact_valid;
  generate if (COMPACT_TABLE) begin: compact_table
    fat32_catalog_ram catalog(.clk(clk),.rst(rst || !sd_init_done),.sealed(tbl_done),
      .insert(table_insert),.insert_index(tbl_count[3:0]),
      .insert_row({ent_size,ent_clus,56'd0,3'd0,entry_kind,tid_calc}),
      .count(tbl_count),.addr(tbl_addr),.row(compact_row),.valid(compact_valid));
    always @* begin
      // Production consumers need size, cluster, resource type and theme.
      // Raw names/attributes are retained by the legacy table only.
      tbl_rdata={compact_row[127:64],
        (compact_row[4:3]==0 ? 8'h10 : 8'h00),
        (compact_row[4:3]==1 ? 24'h424d50 : compact_row[4:3]==2 ? 24'h574156 :
         compact_row[4:3]==3 ? 24'h42494e : 24'd0),32'd0};
      tbl_tid=compact_row[2:0];
    end
    assign tbl_rvalid=compact_valid;
  end else begin: legacy_table
    assign compact_row=128'd0;
    assign compact_valid=1'b0;
    assign tbl_rvalid=1'b1;
  // ---- 条目表读口(组合, 显式 case, 无数组动态下标) ----
  always @(*) begin
    case(tbl_addr)
      5'd0: tbl_rdata = {t00_size, t00_clus, t00_attr, t00_ext, t00_name};
      5'd1: tbl_rdata = {t01_size, t01_clus, t01_attr, t01_ext, t01_name};
      5'd2: tbl_rdata = {t02_size, t02_clus, t02_attr, t02_ext, t02_name};
      5'd3: tbl_rdata = {t03_size, t03_clus, t03_attr, t03_ext, t03_name};
      5'd4: tbl_rdata = {t04_size, t04_clus, t04_attr, t04_ext, t04_name};
      5'd5: tbl_rdata = {t05_size, t05_clus, t05_attr, t05_ext, t05_name};
      5'd6: tbl_rdata = {t06_size, t06_clus, t06_attr, t06_ext, t06_name};
      5'd7: tbl_rdata = {t07_size, t07_clus, t07_attr, t07_ext, t07_name};
      5'd8: tbl_rdata = {t08_size, t08_clus, t08_attr, t08_ext, t08_name};
      5'd9: tbl_rdata = {t09_size, t09_clus, t09_attr, t09_ext, t09_name};
      5'd10: tbl_rdata = {t10_size, t10_clus, t10_attr, t10_ext, t10_name};
      5'd11: tbl_rdata = {t11_size, t11_clus, t11_attr, t11_ext, t11_name};
      5'd12: tbl_rdata = {t12_size, t12_clus, t12_attr, t12_ext, t12_name};
      5'd13: tbl_rdata = {t13_size, t13_clus, t13_attr, t13_ext, t13_name};
      5'd14: tbl_rdata = {t14_size, t14_clus, t14_attr, t14_ext, t14_name};
      5'd15: tbl_rdata = {t15_size, t15_clus, t15_attr, t15_ext, t15_name};
      default: tbl_rdata = 128'd0;
    endcase
  end

  // ---- 75-a2: 主题号读口(3 位窄 mux; 消费者 = wav_scan/bmp_read 主题解析) ----
  always @(*) begin
    case(tbl_addr)
      5'd0: tbl_tid = tid00; 5'd1: tbl_tid = tid01; 5'd2: tbl_tid = tid02; 5'd3: tbl_tid = tid03;
      5'd4: tbl_tid = tid04; 5'd5: tbl_tid = tid05; 5'd6: tbl_tid = tid06; 5'd7: tbl_tid = tid07;
      5'd8: tbl_tid = tid08; 5'd9: tbl_tid = tid09; 5'd10: tbl_tid = tid10; 5'd11: tbl_tid = tid11;
      5'd12: tbl_tid = tid12; 5'd13: tbl_tid = tid13; 5'd14: tbl_tid = tid14; default: tbl_tid = tid15;
    endcase
  end
  end endgenerate

endmodule

// Explicit multi-cycle catalog response; no asynchronous RAM read or
// runtime array of register descriptors. One SDP block RAM, 128 x 16 bits.
module fat32_catalog_ram (
  input wire clk,rst,sealed,insert,
  input wire [3:0] insert_index,
  input wire [127:0] insert_row,
  input wire [4:0] count,addr,
  output reg [127:0] row,
  output wire valid
);
  (* ram_style="bram" *) reg [15:0] words[0:127];
  reg [127:0] write_row;
  reg [3:0] write_index;
  reg [2:0] write_word;
  reg write_active;
  wire [6:0] write_addr=insert ? {insert_index,3'b000} : {write_index,write_word};
  reg [15:0] write_data;
  always @* begin
    case(write_word)
      1:write_data=write_row[31:16];2:write_data=write_row[47:32];
      3:write_data=write_row[63:48];4:write_data=write_row[79:64];
      5:write_data=write_row[95:80];6:write_data=write_row[111:96];
      default:write_data=write_row[127:112];
    endcase
    if(insert)write_data=insert_row[15:0];
  end
  always @(posedge clk) begin
    if(insert || write_active) words[write_addr]<=write_data;
  end
  always @(posedge clk or posedge rst) begin
    if(rst) begin write_row<=0;write_index<=0;write_word<=0;write_active<=0;end
    else if(insert) begin
      write_row<=insert_row;write_index<=insert_index;write_word<=1;write_active<=1;
    end else if(write_active) begin
      if(write_word==7)write_active<=0;
      else write_word<=write_word+1'b1;
    end
  end
  reg [4:0] response_addr;
  reg [2:0] read_word;
  reg [1:0] read_state;
  reg ready;
  reg [15:0] read_data;
  always @(posedge clk)read_data<=words[{response_addr[3:0],read_word}];
  assign valid=sealed && ready && response_addr==addr && addr<count;
  always @(posedge clk or posedge rst) begin
    if(rst)begin response_addr<=0;read_word<=0;read_state<=0;ready<=0;row<=0;end
    else if(!sealed)begin read_state<=0;ready<=0;end
    else case(read_state)
      0:if(!ready || response_addr!=addr)begin
        response_addr<=addr;read_word<=0;ready<=0;read_state<=1;
      end
      1:read_state<=2; // full cycle for the synchronous RAM address
      2:begin
        case(read_word)
          0:row[15:0]<=read_data;1:row[31:16]<=read_data;
          2:row[47:32]<=read_data;3:row[63:48]<=read_data;
          4:row[79:64]<=read_data;5:row[95:80]<=read_data;
          6:row[111:96]<=read_data;7:row[127:112]<=read_data;
        endcase
        if(read_word==7)begin ready<=1;read_state<=0;end
        else begin read_word<=read_word+1'b1;read_state<=1;end
      end
      default:read_state<=0;
    endcase
  end
endmodule

// =====================================================================
// fat32_file_streamer -- 58-S3: 文件流层(讲义第七 §4.2 七态机, 我方写法变体)
// 方案卡 §二 S3; 写法选型证据 = run_td/58-S0_预演账.md §三。
// 讲义原版的三处 deviation(均有预演/排查实证):
//   1. (cluster-2)*spc 簇号乘法  =>  (cluster-2)<<spc_shift(讲义原版落 4 DSP,
//      DSP 预算红线判否; shift 版 862 LUT/0 DSP);
//   2. 新增 file_abort 口: 讲义原版只能整文件流完, 而我方两处消费者都要提前
//      收口在飞流(bmp 校验遍"首扇区读两遍"契约 / wav 头扫描 1024B 窗口);
//   3. sector_req = **保持到 sector_done**(本工程驱动契约, 四消费者全同款;
//      讲义 1 拍脉冲式发起与本驱动不符, 58-S0 预演账 §三已写死)。
// 错误码表(《错误码占用表》定稿, error_collect ev_code 已占
//   {01,02,04,0A,0B,10,11,20,30,51}, 零撞车; S6 映射行 = 直通):
//   0x00 NONE / 0x21 ABORT / 0x22 SECTOR(讲义 0x10 重挂) / 0x23 FAT_LOOP /
//   0x24 CLUSTER_RANGE / 0x25 EARLY_EOF / 0x26 VISITED_EXHAUSTED。
// 讲义 max_cluster 越界检查不吸收: 本工程无盘容量单源(引入即新增挂载字段),
//   簇合法性由 <2 + EOC + MAX_VISITED 三守卫承担, 消费者另有尺寸档校验。
// 语义备注: file_size==0 = 立即 file_done 无错误; abort = 无 done 脉冲,
//   file_busy 保持到在飞扇区收口(总线释放), fs_error 不变。
// 58-S4 补口(接线时对契约复核发现): sd_sector_service 的 sector_error 是
//   **电平**且不伴随 sector_done —— 看门狗命中/驱动重初始化时在飞扇区永远
//   不会有 read_end, 只在 sector_done 采样错误的 S3 版会带 req 永久卡死在
//   ST_DATA_WAIT/ST_FAT_WAIT/ST_ABORT。补: 三态见非零 sector_error 即清 req
//   收口(FS_ERR_SECTOR 经 file_done 上报), ST_ABORT 同样放行(错误码不变)。
//   单元 TB T10 覆盖(错误电平无 done -> 收口可重启)。
module fat32_file_streamer #(
    parameter [13:0] MAX_VISITED_CLUSTERS = 14'd8192
) (
    input  wire        clk,
    input  wire        rst,               // 高有效(存储域)
    // ---- 文件描述(消费者供给) ----
    input  wire        file_start,        // 1 拍脉冲
    input  wire [31:0] first_cluster,
    input  wire [31:0] file_size,
    input  wire        file_abort,        // 1 拍脉冲: 提前收口在飞流
    // ---- 挂载参数(fss 单源直通) ----
    input  wire [2:0]  spc_shift,
    input  wire [31:0] fat_lba,
    input  wire [31:0] data_lba,
    // ---- 扇区服务契约(sd_sector_service, 58-S1) ----
    input  wire        sector_busy,
    output reg         sector_req,        // 保持到 sector_done(契约, 见文件头 3)
    output reg  [31:0] sector_lba,
    input  wire        sector_valid,
    input  wire [7:0]  sector_byte,
    input  wire        sector_done,
    input  wire [8:0]  sector_byte_index,
    input  wire [7:0]  sector_error,
    // ---- 文件流输出(讲义 §4.2 契约 + abort 语义) ----
    output wire        file_busy,
    output reg         file_done,         // 1 拍脉冲(仅正常 EOF)
    output reg         file_valid,
    output reg  [7:0]  file_byte,
    output reg  [31:0] file_byte_offset,
    output reg  [7:0]  fs_error
);
    localparam [7:0] FS_ERR_NONE     = 8'h00;
    localparam [7:0] FS_ERR_ABORT    = 8'h21;
    localparam [7:0] FS_ERR_SECTOR   = 8'h22;   // 讲义 0x10 重挂(占用表)
    localparam [7:0] FS_ERR_FAT_LOOP = 8'h23;
    localparam [7:0] FS_ERR_CLOOB    = 8'h24;   // cluster out-of-range
    localparam [7:0] FS_ERR_EOF      = 8'h25;   // early EOF
    localparam [7:0] FS_ERR_VISITED  = 8'h26;

    localparam [3:0] ST_IDLE      = 4'd0;
    localparam [3:0] ST_DATA_REQ  = 4'd1;
    localparam [3:0] ST_DATA_WAIT = 4'd2;
    localparam [3:0] ST_FAT_REQ   = 4'd3;
    localparam [3:0] ST_FAT_WAIT  = 4'd4;
    localparam [3:0] ST_FAT_PARSE = 4'd5;
    localparam [3:0] ST_ABORT     = 4'd6;      // 等在飞扇区收口后释放总线
    localparam [3:0] ST_FINISH    = 4'd7;

    localparam [3:0] ST_ADDR_PREP = 4'd8;
    reg [3:0] state;
    reg [31:0] current_cluster;
    reg [31:0] remaining;
    reg [7:0]  sector_in_cluster;
    reg [8:0]  fat_entry_offset;
    reg [7:0]  fat_b0, fat_b1, fat_b2, fat_b3;
    reg [13:0] chain_count;
    reg        final_chain_check;
    reg        abort_q;

    wire [31:0] fat_next = {4'd0, fat_b3[3:0], fat_b2, fat_b1, fat_b0};
    wire [31:0] cluster_scaled;
    barrel_dsp32 stream_math(clk,current_cluster-32'd2,spc_shift,cluster_scaled);
    wire        fat_eoc  = (fat_next >= 32'h0ffffff8);
    wire        in_flight = sector_req | sector_busy;

    assign file_busy = (state != ST_IDLE);

    task finish_err; input [7:0] code;
        begin
            fs_error <= code;
            state <= ST_FINISH;
        end
    endtask

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= ST_IDLE; file_done <= 1'b0; file_valid <= 1'b0;
            file_byte <= 8'd0; file_byte_offset <= 32'd0; fs_error <= FS_ERR_NONE;
            sector_req <= 1'b0; sector_lba <= 32'd0;
            current_cluster <= 32'd0; remaining <= 32'd0; sector_in_cluster <= 8'd0;
            fat_entry_offset <= 9'd0;
            fat_b0 <= 8'd0; fat_b1 <= 8'd0; fat_b2 <= 8'd0; fat_b3 <= 8'd0;
            chain_count <= 14'd0; final_chain_check <= 1'b0; abort_q <= 1'b0;
        end else begin
            file_done <= 1'b0;
            file_valid <= 1'b0;
            // ---- 字节流发射(讲义契约: offset = file_size - remaining) ----
            if (state == ST_DATA_WAIT && sector_valid && remaining != 0 && !abort_q) begin
                file_valid       <= 1'b1;
                file_byte        <= sector_byte;
                file_byte_offset <= file_size - remaining;
                remaining        <= remaining - 1'b1;
            end
            // ---- FAT 表项四字节捕获(服务层 byte_index 0..511) ----
            if (state == ST_FAT_WAIT && sector_valid) begin
                if(sector_byte_index[8:2]==fat_entry_offset[8:2])case(sector_byte_index[1:0])
                 0:fat_b0<=sector_byte;
                 1:fat_b1<=sector_byte;
                 2:fat_b2<=sector_byte;
                 3:fat_b3<=sector_byte;
                endcase
            end
            // ---- abort 采样 ----
            if (file_abort && state != ST_IDLE) abort_q <= 1'b1;

            case (state)
                ST_IDLE: begin
                    if (file_start) begin
                        fs_error <= FS_ERR_NONE;
                        abort_q <= 1'b0;
                        final_chain_check <= 1'b0;
                        remaining <= file_size;
                        sector_in_cluster <= 8'd0;
                        chain_count <= 14'd1;
                        if (file_size == 32'd0) begin
                            state <= ST_FINISH;              // 空文件 = 立即 done
                        end else if (first_cluster < 32'd2 || spc_shift > 3'd7) begin
                            // 上界 7 = fss bpb_valid 的 1..128 扇区/簇语义(防御性;
                            // ★58-S4 板级判否教训: 原为 >3'd3, 把真卡 8/16/32KB 簇
                            // (shift 4/5/6)全判 CLOOB => wav_count=0; S3 货架态此路
                            // 从未执行 + TB 卡只用 shift3, 三重证据全漏)
                            finish_err(FS_ERR_CLOOB);
                        end else begin
                            current_cluster <= first_cluster;
                            state <= ST_ADDR_PREP;
                        end
                    end
                end
                // 请求发起 = 保持式: 拉起后原样保持到 sector_done(见文件头 3)
                ST_ADDR_PREP: begin
                    if (abort_q) state <= in_flight ? ST_ABORT : ST_IDLE;
                    else begin
                        sector_lba <= data_lba + cluster_scaled;
                        state <= ST_DATA_REQ;
                    end
                end
                ST_DATA_REQ: begin
                    if (abort_q) begin
                        state <= in_flight ? ST_ABORT : ST_IDLE;
                    end else if (!sector_busy) begin
                        sector_req <= 1'b1;
                        state <= ST_DATA_WAIT;
                    end
                end
                ST_DATA_WAIT: begin
                    if (abort_q) begin
                        state <= ST_ABORT;                   // req 保持, 等在飞扇区收口
                    end else if (sector_done) begin
                        sector_req <= 1'b0;
                        if (sector_error != 8'h00) begin
                            finish_err(FS_ERR_SECTOR);
                        end else if (remaining == 32'd0) begin
                            // 本簇数据已出完 -> 终局 FAT 校验(链尾=正常 EOF)
                            final_chain_check <= 1'b1;
                            sector_in_cluster <= 8'd0;
                            fat_entry_offset <= {current_cluster[6:0], 2'b00};
                            sector_lba <= fat_lba + (current_cluster >> 7);
                            state <= ST_FAT_REQ;
                        end else if (sector_in_cluster + 8'd1 < (8'd1 << spc_shift)) begin
                            sector_in_cluster <= sector_in_cluster + 8'd1;
                            sector_lba <= sector_lba + 32'd1;
                            state <= ST_DATA_REQ;
                        end else begin
                            sector_in_cluster <= 8'd0;
                            fat_entry_offset <= {current_cluster[6:0], 2'b00};
                            sector_lba <= fat_lba + (current_cluster >> 7);
                            state <= ST_FAT_REQ;
                        end
                    end else if (sector_error != 8'h00) begin
                        // 58-S4 补口: 错误电平不伴随 done(看门狗/重初始化时在飞
                        // 扇区永无 read_end), 带 req 等下去 = 死锁 -> 清 req 收口
                        sector_req <= 1'b0;
                        finish_err(FS_ERR_SECTOR);
                    end
                end
                ST_FAT_REQ: begin
                    if (abort_q) begin
                        state <= in_flight ? ST_ABORT : ST_IDLE;
                    end else if (!sector_busy) begin
                        sector_req <= 1'b1;
                        state <= ST_FAT_WAIT;
                    end
                end
                ST_FAT_WAIT: begin
                    if (abort_q) begin
                        state <= ST_ABORT;
                    end else if (sector_done) begin
                        sector_req <= 1'b0;
                        if (sector_error != 8'h00) finish_err(FS_ERR_SECTOR);
                        else state <= ST_FAT_PARSE;
                    end else if (sector_error != 8'h00) begin
                        // 58-S4 补口: 同 ST_DATA_WAIT(错误电平无 done 防死锁)
                        sector_req <= 1'b0;
                        finish_err(FS_ERR_SECTOR);
                    end
                end
                ST_FAT_PARSE: begin
                    if (final_chain_check) begin
                        // 终局校验: 数据出完 -> 链尾=正常 EOF; 非 EOC=尺寸/链不符
                        if (fat_eoc) state <= ST_FINISH;
                        else if (fat_next < 32'd2) finish_err(FS_ERR_CLOOB);
                        else finish_err(FS_ERR_FAT_LOOP);
                    end else if (fat_eoc) begin
                        finish_err(FS_ERR_EOF);              // 文件没出完链就断了
                    end else if (fat_next < 32'd2) begin
                        finish_err(FS_ERR_CLOOB);
                    end else if (chain_count >= MAX_VISITED_CLUSTERS) begin
                        finish_err(FS_ERR_VISITED);
                    end else if (fat_next == current_cluster) begin
                        finish_err(FS_ERR_FAT_LOOP);
                    end else begin
                        chain_count <= chain_count + 14'd1;
                        current_cluster <= fat_next;
                        state <= ST_ADDR_PREP;
                    end
                end
                ST_ABORT: begin
                    // 在飞扇区收口后释放总线; abort 无 done 脉冲、错误码不变。
                    // 58-S4 补口: 错误电平(看门狗/重初始化)时在飞扇区不会再有
                    // done, 同样清 req 放行(错误码不变, 依旧无 done 脉冲)。
                    if (sector_done || !in_flight || sector_error != 8'h00) begin
                        sector_req <= 1'b0;
                        state <= ST_IDLE;
                    end
                end
                ST_FINISH: begin
                    file_done <= 1'b1;
                    state <= ST_IDLE;
                end
                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule

module barrel_dsp32(input clk,input [31:0] value,input [2:0] amount,output [31:0] result);
wire [7:0] coefficient=8'd1<<amount;wire [35:0] low_product,high_product;
EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("DISABLE"),.MODE("MULT18X18C")) low_dsp(
 .a(value[17:0]),.b({10'd0,coefficient}),.p(low_product),.signeda(1'b0),.signedb(1'b0),.acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),
 .cea(1'b1),.ceb(1'b1),.cepd(1'b1),.rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk),.acout(),.bcout());
EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("DISABLE"),.MODE("MULT18X18C")) high_dsp(
 .a({4'd0,value[31:18]}),.b({10'd0,coefficient}),.p(high_product),.signeda(1'b0),.signedb(1'b0),.acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),
 .cea(1'b1),.ceb(1'b1),.cepd(1'b1),.rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk),.acout(),.bcout());
wire [13:0] upper=low_product[31:18]+high_product[13:0];assign result={upper,low_product[17:0]};endmodule
