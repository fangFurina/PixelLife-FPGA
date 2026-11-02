`timescale 1ns/1ps
/*********************************************************************
 * FAT32 BMP reader (N-image, 8 independent registers -- TD-safe)
 * 54-A6-S2[filesystem 成层·消费者侧]: 自带 MBR/BPB 挂载 + 根目录枚举已删,
 *   改吃 fss 条目表 + fss 挂载参数。62-A2 前枚举口径 = attr 过滤(非 LFN/非目录/
 *   非卷标) + first_cluster>=2 + 尺寸档双值(FILE_BYTES_A/B); **62-A2 起改区间
 *   判据**(p=(size-54)/3 整除且落 [400*300, 1023*1023], 讲义 §2.4 口径)。
 *   **不查扩展名**(真卡镜像 ext 字段 ".BM"、合成卡 "MP\0",
 *   严格 ext==BMP 会在真卡枚举 0 张; 尺寸档判据本身已排除 WAV/杂项)。
 * 59-S5[存储讲义收官, 方案卡 §二]: **FAT 簇链走查整段摘除, 数据遍移交
 *   fat32_file_streamer**(wav 侧 58-S4 已落位, 本件后 streamer = 数据通路
 *   唯一 FAT 链遍历; wsp 例外已登记):
 *   - 摘除: ST_FAT/ST_FAT_APPLY 两态 + fat_target_cluster/fat_entry/
 *     fat_byte_offset/sec_byte/file_sector_idx 寄存器组 + 全部扇区地址
 *     加法器 + sd_sec_* 与 mnt_* 总线与挂载口(仲裁器 bmp 通道由 sd_card_bmp
 *     显式 tie 1'b0, 通道摘除另立件);
 *   - 新增 st_* 八口 = streamer 供给契约: st_start/st_cluster/st_size/
 *     st_abort 输出(文件描述 = 既有寄存器透出), st_valid/st_byte/st_done/
 *     st_busy 输入(字节流广播, 消费方以自身状态过滤);
 *   - 两遍契约(旧链路"首扇区读两遍"时序原样保留): 校验遍(dec_parse=1)
 *     头判定出结果(dec_accept/dec_err_hit)即 st_abort 提前收口在飞流 ->
 *     数据遍(dec_parse=0)从文件字节 0 重喂, u_dec 靠 (byte_cnt>=54) 门
 *     自动跳过 54B 头(bmp24_decoder 既有逻辑), 数据遍不再跑头校验;
 *   - **起流门(方案卡条目 0, wav 侧 58-S4 同款教训)**: file_start 只在
 *     streamer ST_IDLE 被受理, abort 收口无 done 脉冲 => 每遍启流前必须
 *     等 !st_busy(独立 ST_PRE 态; 探针的 dec_start 直通属时序巧合成立)。
 *     四处启流点(表枚举收口/WRITE_REQ 应答/IDLE reload/IDLE next)统一
 *     改为锁存文件描述后进 ST_PRE;
 *   - 错误面: streamer 错误一律以 **st_done + 隐含失败** 消费(不采样
 *     fs_error 电平 —— 它在两次流之间保持旧值, 电平检查会误触发): ST_FILE
 *     的 st_done 而解码器未完成 => ERR_TRUNCATED; ST_HEADER 的 st_done 而
 *     无判定 => ERR_HEADER; 均走既有恢复环。解码器 8 码仍映射 ERR_HEADER;
 *   - 看门狗触发源从 sd_sec_read_* 换成 st_valid/st_done(流等待期计数;
 *     ST_PRE 等收口不计 —— streamer/服务层各有看门狗, 2s 先到先收);
 *     fail_and_hold 附带 st_abort_r(看门狗路径的在飞流收口, 正常判定
 *     路径由组合 st_abort 覆盖);
 * - follow FAT cluster chains (fragmented files supported) —— 由 streamer
 *   承担(其终局 FAT 校验使尺寸虚标/链环文件在装载期被拦下走恢复环);
 * - next_req advances image_index 0..count-1 .. 0 cyclic
 * - 48-S1[恢复环]: 失败停靠 ST_IDLE 置 bmp_error + load_error, 恢复环裁决
 *   (reload_req 原地重读 / next_req 跳过 / 整轮连败 skip_cnt 停靠) —— 逐位保留;
 * - 48-S2[哨兵] bmp_trunc / 54-A3 事件 toggle / 48-S5[B] image 层(u_dec):
 *   全部原样保留; file_start 时序 = 每遍启流各一次(现由 ST_PRE 统一发)。
 * 注: 不用 Verilog 内存数组 + 动态下标(下标易被 TD 6.2.1 综合错), 改为
 *     8 个独立寄存器 + case 选择(与 06 两图版同款写法), 保证多图可靠.
 *********************************************************************/
module bmp_read #(
  parameter TABLE_SYNC=0, parameter STRICT_TYPES=0,
  parameter [3:0]  N_IMG=4'd8,
  parameter CONTROLLED_LOAD=0, parameter CANONICAL_THEME=0
)(
  input wire clk,input wire rst,input wire sd_init_done,input wire next_req,
  output wire ready,output reg [3:0] state_code,
  output reg [3:0] image_count,output reg [3:0] image_index,
  output wire [15:0] img_width,output wire [15:0] img_height,  // 48-S5[B]: 由 u_dec 锁存
  output reg  write_req,input wire write_req_ack,
  output wire bmp_data_wr_en,output wire [23:0] bmp_data,      // 48-S5[B]: u_dec 像素流直驱
  // 48-S1: 恢复环机制口(策略在 sd_card_bmp): 失败置码 + 1 拍脉冲; reload_req=原地重读
  output reg [2:0] bmp_error,   // 0=NONE 1=HEADER 2=TRUNCATED 3=TIMEOUT (进 IDLE 清口)
  output reg load_error,        // 失败 1 拍脉冲(wrapper 恢复环消费)
  input  wire reload_req,       // 原地重读当前 target_index(ST_IDLE 消费; 所有例化处必须驱动)
  // 48-S2: 完成时像素不足哨兵(1 拍脉冲; 正常卡恒 0)
  output reg bmp_trunc,
  // 54-A3 装载事件协议(契约 toggle, 跨域消费方在 top 做 2FF+XOR)
  output reg load_req_toggle,
  output reg load_done_toggle,
  // 内部 5bit 状态(WAIT_TBL=0/TBL_SCAN=2/HEADER=4/WRITE_REQ=5/FILE=6/IDLE=7/
  // PRE=8[59-S5 新, 等 !st_busy; 旧 FAT_APPLY 编号沿用]/ERROR=31)
  output wire [4:0] dbg_state,
  output wire [3:0] dbg_skip,
  // ---- 54-A6-S2: filesystem 层服务口(条目表来自 fat32_volume_scanner) ----
  input  wire         tbl_done,        // fss 条目表收口(内容自此稳定)
  input  wire [4:0]   tbl_count,       // 表内条目数(0..16)
  output reg  [4:0]   tbl_addr,        // 表读地址(枚举扫描驱动)
  input  wire [127:0] tbl_rdata,       // 行 = {size[31:0],clus[31:0],attr[7:0],ext[23:0],name[31:0]}
  input  wire         tbl_rvalid,
  input  wire [2:0]   tbl_tid,         // 75-a2: 行伴随主题号(0..3 / 4=非主题; fss 进表时算好)
  output wire         enum_wait,       // = 停在等表态(仲裁器开机首扫放行判据)
  // ---- 59-S5: streamer 供给契约(st_*; 仲裁/复用在 sd_card_bmp owner 层) ----
  output wire         st_start,        // 1 拍: file_start(ST_PRE 统一发出)
  output wire [31:0]  st_cluster,      // first_cluster = 表枚举产物
  output wire [31:0]  st_size,         // file_size
  output wire         st_abort,        // 提前收口在飞流(校验遍判定/看门狗路径)
  input  wire         st_valid,        // file_valid(字节流; 消费方按状态过滤)
  input  wire [7:0]   st_byte,         // file_byte
  input  wire         st_done,         // file_done(EOF 或 错误, 均带脉冲)
  input  wire         st_busy,         // file_busy(起流门)
  input wire load_select,
  input wire [1:0] load_select_index,
  input wire load_abort,
  output wire source_done,
  // 75-a2: 主题图片绑定(准静态, 首次枚举收口后有效)
  output reg [3:0] theme_img_found,
  output reg [3:0] theme_img_dup,
  output reg [1:0] theme_bank0,theme_bank1,theme_bank2,theme_bank3,
  output reg [2:0] bank_theme0,bank_theme1,bank_theme2,bank_theme3
);
  localparam [4:0] ST_WAIT_TBL=0,ST_TBL_SCAN=2,ST_HEADER=4,
                   ST_WRITE_REQ=5,ST_FILE=6,ST_IDLE=7,ST_PRE=8,ST_TBL_WAIT=9,ST_ERROR=31;
  // 48-S1: bmp_error 码表(课程 §2.2 口径的同类语义, 码值为本工程自定)
  localparam [2:0] ERR_NONE=3'd0,ERR_HEADER=3'd1,ERR_TRUNCATED=3'd2,ERR_TIMEOUT=3'd3;
  // ---- 62-A2: 分辨率档放开 = 区间判据(讲义 §2.4"解析真实分辨率"口径) ----
  // 收图: 像素总数 p=(size-54)/3 整除且落缩放包络 [400*300, 1023*1023]。
  // 上限 1023 = 行缓冲 W_SRC=10 的写侧架构固有上限(卡 §一-A#15);真 w/h 与几何
  // 一致性由载入期 bmp24_decoder 互证(54+3wh==size 不符走 0x32+恢复环跳过)。
  // 旧两档尺寸(921,654/1,440,054)均在区间内 ⇒ 既有回归向量枚举结果不变
  // (tb_bmp_read 2 行 / tb_bmp_read_mix 5 行 / 真卡 8 BMP 全同;WAV 4,140/4,174
  // 远低于下界仍被拒 —— 全部向量已逐项核过)。
  localparam [31:0] SZ_MIN = 32'd360054;    // 54 + 3*400*300   (≤2x 放大包络下限)
  localparam [31:0] SZ_MAX = 32'd3139641;   // 54 + 3*1023*1023 (行缓冲上限)
  localparam [27:0] WD_LIMIT=28'd200000000; // ~4s @50MHz last-resort freeze guard

  reg [4:0] state;

  // ---- 54-A6-S2: 条目表行切分(组合, 行格式见端口注释) ----
  // 62-A2: 表行先寄存一拍(枚举流水)——entry_ok 的区间+模3树曾与
  // state→tbl_addr→rdata mux 串在同拍(19ns 底子+3ns 新逻辑 ⇒ 四 seed 全违,
  // 结构性非乐透);寄存后树在寄存器间独占一拍, 扫描每行仍 1 拍、逐位等价
  // (WAIT_TBL 期 tbl_addr=0 已把 row[0] 预捕获, 当拍评估行 = row[tbl_idx])。
  reg [127:0] tbl_row_q;
  reg [2:0]   tbl_tid_q;              // 75-a2: 主题号与行同拍寄存(行流水对齐)
  always @(posedge clk or posedge rst)
    if (rst) begin tbl_row_q <= 128'd0; tbl_tid_q <= 3'd4; end
    else     begin tbl_row_q <= tbl_rdata; tbl_tid_q <= tbl_tid; end
  wire [31:0] t_clus = tbl_row_q[95:64];
  wire [31:0] t_size = tbl_row_q[127:96];
  wire [7:0]  t_attr = tbl_row_q[63:56];
  // 枚举口径 = 旧目录走查逐位等价(非 LFN/非目录/非卷标/簇>=2/尺寸区间+整除);
  // 不查扩展名 —— 真卡 ext 字段 ".BM"/合成卡 "MP\0", 严格 ext 会枚举 0 张(见文件头)
  wire [23:0] t_ext=tbl_row_q[55:32];
  // Canonical FAT BMP plus the two documented historical image aliases.
  // Production rejects BIN/WAV independently of their BMP-like file sizes.
  wire image_type=t_ext==24'h424d50 || t_ext==24'h2e424d || t_ext==24'h4d5000;
  // 103-a1: capture eligibility alongside the row, not after its snapshot.
  // No extra table clock: row_q and eligibility_q describe the same input row.
  // This cuts the 32bit modulo/range tree out of the cluster-register CE path.
  wire [31:0] row_size=tbl_rdata[127:96],row_cluster=tbl_rdata[95:64];
  wire [7:0] row_attr=tbl_rdata[63:56];wire [23:0] row_ext=tbl_rdata[55:32];
  wire row_image_type=row_ext==24'h424d50 || row_ext==24'h2e424d || row_ext==24'h4d5000;
  // Guarded by SZ_MIN>54 and SZ_MAX<2^22: subtract54 does not wrap,
  // and54 is divisible by3. Nibble folding uses16==1(mod3); combining
  // two2-bit residues uses4==1(mod3). Four balanced LUT levels, no divider.
  function [1:0] bmp_mod3_nibble;
    input [3:0] n;
    begin
      case(n)
        4'h0,4'h3,4'h6,4'h9,4'hc,4'hf:bmp_mod3_nibble=2'd0;
        4'h1,4'h4,4'h7,4'ha,4'hd:bmp_mod3_nibble=2'd1;
        4'h2,4'h5,4'h8,4'hb,4'he:bmp_mod3_nibble=2'd2;
        default:bmp_mod3_nibble=2'd0;
      endcase
    end
  endfunction
  wire [1:0] sz_m0=bmp_mod3_nibble(row_size[3:0]);
  wire [1:0] sz_m1=bmp_mod3_nibble(row_size[7:4]);
  wire [1:0] sz_m2=bmp_mod3_nibble(row_size[11:8]);
  wire [1:0] sz_m3=bmp_mod3_nibble(row_size[15:12]);
  wire [1:0] sz_m4=bmp_mod3_nibble(row_size[19:16]);
  wire [1:0] sz_m5=bmp_mod3_nibble({2'd0,row_size[21:20]});
  wire [1:0] sz_n0=bmp_mod3_nibble({sz_m1,sz_m0});
  wire [1:0] sz_n1=bmp_mod3_nibble({sz_m3,sz_m2});
  wire [1:0] sz_n2=bmp_mod3_nibble({sz_m5,sz_m4});
  wire [1:0] sz_p0=bmp_mod3_nibble({sz_n1,sz_n0});
  wire size_divisible3=({sz_p0,sz_n2}==4'h0)||
                       ({sz_p0,sz_n2}==4'h6)||({sz_p0,sz_n2}==4'h9);
  reg eligibility_q;
  always @(posedge clk or posedge rst)
    if(rst)eligibility_q<=0;
    else eligibility_q<=(!STRICT_TYPES || row_image_type) && (row_attr!=8'h0f)&&!row_attr[3]&&!row_attr[4]&&(row_cluster>=32'd2)&&
                        (row_size>=SZ_MIN)&&(row_size<=SZ_MAX)&&size_divisible3;
  wire entry_ok=eligibility_q;


  // ---- 75-a2: 主题图片行匹配(tbl_tid = fss 进表时算好的 "T<d>_" 前缀主题号;
  //      类型判据沿用 entry_ok 的尺寸区间 —— 音乐文件尺寸(~MB 级)远超 BMP 区间
  //      上限, 素材协议内不存在其他 "T#_..." 尺寸合法文件) ----
  wire [2:0]  th_id_raw = tbl_tid_q;
  wire        entry_theme_img = entry_ok && (tbl_tid_q < 3'd4);

  reg [4:0] tbl_idx;              // 54-A6-S2: 表扫描游标

  // 48-S5[B]: 与解码器的互连(解析/拼装/计数已迁出本模块)
  wire        dec_accept, dec_done, dec_trunc;
  wire [7:0]  dec_err;
  reg         commit_ev;      // 54-A3: 提交动作 1 拍脉冲(两处提交点置位, 48-S1 load_error 同款)
  assign source_done = commit_ev;
  reg         dec_start;      // 1 拍: 每遍启流各一次(校验遍/数据遍; 由 ST_PRE 统一发出)
  reg         dec_parse;      // 随启流锁存: 校验遍=1, 数据遍=0

  // 8 张图: 独立寄存器(避免数组动态索引)
  reg [31:0] image_cluster0,image_cluster1,image_cluster2,image_cluster3;
  reg [31:0] image_cluster4,image_cluster5,image_cluster6,image_cluster7;
  reg [31:0] image_size0,image_size1,image_size2,image_size3;
  reg [31:0] image_size4,image_size5,image_size6,image_size7;

  // ---- 75-a2: 主题图片绑定(枚举期一次成型, 准静态; 槽位即 four_bank 装载的 bank) ----
  reg [3:0]  theme_seen;        // 枚举期首见标记
  reg named_seen;
  wire owned_theme=entry_theme_img && th_id_raw<N_IMG;
  wire canonical_mode=CANONICAL_THEME && named_seen;
  wire canonical_accept=owned_theme && !theme_seen[th_id_raw[1:0]];
  // Before the first named image, keep ordinary files in their legacy order.
  // First named image replaces the span and switches permanently to named
  // ownership. Earlier ordinary payloads in holes are never loaded (found mask).
  wire ordinary_accept=entry_ok && image_count<N_IMG &&
      (!CANONICAL_THEME || (!named_seen && !owned_theme));
  wire collect_entry=CANONICAL_THEME ? (canonical_accept || ordinary_accept):ordinary_accept;
  wire [3:0] canonical_span={2'd0,th_id_raw[1:0]}+4'd1;
  wire [3:0] canonical_count=!named_seen || image_count<canonical_span ? canonical_span:image_count;
  wire [3:0] catalog_slot=CANONICAL_THEME && owned_theme ? {2'd0,th_id_raw[1:0]}:image_count;
  wire [3:0] collected_count=CANONICAL_THEME && canonical_accept ? canonical_count:image_count+4'd1;
  wire [4:0] cnt_next=collect_entry ? {1'b0,collected_count}:{1'b0,image_count};

  reg [3:0] target_index;
  reg        enum_seen;          // 59-S6: 0=尚未完成过首次枚举; 1=已完成过。
                                 // 用途: 重枚举(重初始化/换卡后重扫)不再自动起载首图 ——
                                 // 旧行为 = 枚举收口那条尾巴固定 target_index<=0, 于是板上
                                 // 每次 sd_init_done 掉(CMD17 超时→全量重初始化)都把画面打回
                                 // 第一张(2026-09-19 板级判否根因, tb_s5_reinit 复现)。
  reg fail_pend;                 // 48-S1: 本图已失败待裁决(停靠 IDLE 期间持有)
  reg [3:0] skip_cnt;            // consecutive failed images in one pass
  reg [27:0] wd_cnt;             // watchdog: stream-wait counter (st_valid/st_done clears)
  reg [31:0] file_cluster,file_size;   // 文件描述(每遍启流前锁存; 透出为 st_cluster/st_size)
  reg        st_abort_r;         // 59-S5: 看门狗路径的在飞流收口(正常判定路径=组合)
  reg        st_start_hold;      // 59-S5: st_start 保持到受理(见 wav_scan 同款;
                                 // 1 拍脉冲在 episode 边界会被静默丢弃 => ST_FILE
                                 // 永等字节。u_dec 的 file_start(dec_start)仍为
                                 // 1 拍 —— 解码器每遍只准清一次状态。)
                                 // 受理判据 = st_busy 升(streamer 已采到 start)。
  reg        st_seen_q;          // 59-S5: 本遍已见首字节(头判定采样门) —— u_dec 的
                                 // bmp_error 置位保持到下个 file_start 才清, 首拍
                                 // 组合采样会读到上一遍残留 => 误判 ERR_HEADER
                                 // (stale-hit 自愈假象: 残留误判本身触发 u_dec 清零,
                                 // 隔遍又"正常"; TB step5..10 序列实证)。

  assign ready=(state==ST_IDLE);
  assign dbg_state=state;
  assign dbg_skip=skip_cnt;
  assign enum_wait=(state==ST_WAIT_TBL);   // 54-A6-S2: 等表态 = 仲裁器首扫放行判据

  // 59-S5: streamer 供给契约 —— 文件描述 = 既有寄存器透出, 零新增寄存器
  assign st_start   = st_start_hold;
  assign st_cluster = file_cluster;
  assign st_size    = file_size;
  // 校验遍提前收口: 头判定出结果(接受或 8 码任一)当拍中止在飞流;
  // st_abort_r 覆盖看门狗/fail 路径(streamer IDLE 时 abort 被忽略, 双覆盖无害)
  wire dec_err_hit = (dec_err != 8'h00);   // 任一 8 码置位 = 头级失败(映射 coarse ERR_HEADER)
  assign st_abort   = st_abort_r | ((state==ST_HEADER) &&
                        ((st_seen_q && dec_err_hit) || dec_accept));

  wire [3:0] next_idx=(image_index>=image_count-1)?4'd0:(image_index+4'd1);

  // 48-S1[恢复环机制口]: 失败后的前进目标(共享组合选择, ONE mux for all call sites)
  wire [3:0]  next_target  = (target_index >= image_count - 4'd1) ? 4'd0 : (target_index + 4'd1);
  wire [31:0] next_cluster = get_cluster(next_target);
  wire [31:0] next_size    = get_size(next_target);

  // 组合选择函数: 按 4bit 索引取 cluster/size(显式 case, 无数组)
  function [31:0] get_cluster; input [3:0] idx; begin
    case(idx)
      4'd0: get_cluster=image_cluster0;
      4'd1: get_cluster=image_cluster1;
      4'd2: get_cluster=image_cluster2;
      4'd3: get_cluster=image_cluster3;
      4'd4: get_cluster=image_cluster4;
      4'd5: get_cluster=image_cluster5;
      4'd6: get_cluster=image_cluster6;
      default: get_cluster=image_cluster7;
    endcase
  end endfunction
  function [31:0] get_size; input [3:0] idx; begin
    case(idx)
      4'd0: get_size=image_size0;
      4'd1: get_size=image_size1;
      4'd2: get_size=image_size2;
      4'd3: get_size=image_size3;
      4'd4: get_size=image_size4;
      4'd5: get_size=image_size5;
      4'd6: get_size=image_size6;
      default: get_size=image_size7;
    endcase
  end endfunction

  // 48-S5[B]: image 层实例 —— 字节流进/像素流出(课程 §2.11 接口契约)。
  // 62-A2: 档位参数停传 —— 解码器判档已泛化为真头互证(54+3wh==fsz + w/h<=1023),
  // FILE_BYTES_A/B 等参数仅保留在解码器端口表作兼容, 不再参与逻辑。
  bmp24_decoder u_dec (
    .clk(clk), .rst(rst),
    .file_start(dec_start), .file_size(file_size), .parse_only(dec_parse),
    // 只在文件相位喂流(58-S4 前由状态分支屏蔽 FAT 表扇区; 59-S5 起 streamer
    // 只出文件字节, 门保留为防御)
    .file_valid(st_valid && (state==ST_HEADER || state==ST_FILE)),
    .file_byte(st_byte),
    .header_accept(dec_accept),
    .img_width(img_width), .img_height(img_height),
    .px_valid(bmp_data_wr_en), .px_rgb(bmp_data),
    .done(dec_done), .trunc(dec_trunc), .bmp_error(dec_err), .active()
  );

  // 48-S1[恢复环机制口]: 图片加载失败 -> 置错误码 + load_error 1 拍脉冲 +
  // fail_pend, 停靠 ST_IDLE 等 sd_card_bmp 裁决(reload_req 原地重读 / next_req 跳过)。
  // 59-S5: 同时收口在飞流(看门狗路径; 判定路径已有组合 st_abort)。
  task fail_and_hold; input [2:0] code;
    begin
      bmp_error<=code;load_error<=1;fail_pend<=1;st_abort_r<=1;st_start_hold<=0;
      state<=ST_IDLE;state_code<=1;
    end
  endtask

  always @(posedge clk or posedge rst) begin
    if(rst) begin
      state<=ST_WAIT_TBL;named_seen<=0;state_code<=0;image_count<=0;image_index<=0;write_req<=0;
      image_cluster0<=0;image_cluster1<=0;image_cluster2<=0;image_cluster3<=0;
      image_cluster4<=0;image_cluster5<=0;image_cluster6<=0;image_cluster7<=0;
      image_size0<=0;image_size1<=0;image_size2<=0;image_size3<=0;
      image_size4<=0;image_size5<=0;image_size6<=0;image_size7<=0;
      target_index<=0;skip_cnt<=0;wd_cnt<=0;file_cluster<=0;file_size<=0;
      enum_seen<=1'b0;   // 59-S6: 首次枚举标志(仅复位清; 重初始化不清 => 不再自动回首图)
      commit_ev<=0;
      bmp_error<=ERR_NONE;load_error<=0;bmp_trunc<=0;fail_pend<=0;   // 48-S1/S2
      dec_start<=0;dec_parse<=0;st_abort_r<=0;st_seen_q<=0;st_start_hold<=0;  // 48-S5[B]/59-S5
      tbl_idx<=0;tbl_addr<=0;                   // 54-A6-S2
      theme_img_found<=4'd0;theme_img_dup<=4'd0;theme_seen<=4'd0;   // 75-a2
      theme_bank0<=2'd0;theme_bank1<=2'd0;theme_bank2<=2'd0;theme_bank3<=2'd0;
      bank_theme0<=3'd4;bank_theme1<=3'd4;bank_theme2<=3'd4;bank_theme3<=3'd4;
    end else begin
      dec_start<=0;     // 48-S5[B]: file_start 只宽 1 拍(u_dec 每遍恰清一次状态)
      if (st_start_hold && st_busy) st_start_hold<=1'b0;   // 59-S5: 受理即收
      load_error<=0;    // 48-S1: 失败脉冲只宽 1 拍(fail_and_hold 内置位)
      bmp_trunc<=0;     // 48-S2: 哨兵脉冲只宽 1 拍(ST_FILE 完成分支内置位)
      commit_ev<=0;     // 54-A3: 提交脉冲只宽 1 拍(两处提交分支内置位)
      st_abort_r<=0;    // 59-S5: abort 脉冲只宽 1 拍(fail_and_hold 内置位)
      // 看门狗: 流等待期计数, 流数据/收口拍清零。
      // 59-S5: 触发源 sd_sec_read_* -> st_valid/st_done; ST_PRE(等 streamer
      // 收口)不计 —— streamer/服务层看门狗(2s)先到先收, 本层 4s 是最后兜底。
      if(!sd_init_done || state==ST_IDLE || state==ST_ERROR
         || state==ST_WAIT_TBL || state==ST_TBL_SCAN || state==ST_PRE) wd_cnt<=0;
      else if(st_valid || st_done) wd_cnt<=0;
      else if(wd_cnt<WD_LIMIT) wd_cnt<=wd_cnt+28'd1;
      if(!sd_init_done) begin
        state<=ST_WAIT_TBL;named_seen<=0;state_code<=0;image_count<=0;write_req<=0;
        // 59-S6: 重初始化不再把环指针打回 0 —— 否则板级每次 SD 重初始化(CMD17 超时)
        // 都让下一次按键只走到第 1 张, 观感仍是"切图不前进"(板级判否的第二半)。
        // 首次枚举前仍清 0(开机口径不变); next_req 路径另有 image_count!=0 门,
        // 重扫窗口内(image_count 暂 0)不会取到越界槽。
        if(!enum_seen) image_index<=0;
        tbl_idx<=0;tbl_addr<=0;
        theme_img_found<=4'd0;theme_img_dup<=4'd0;theme_seen<=4'd0;   // 75-a2: 重扫重建绑定
        theme_bank0<=2'd0;theme_bank1<=2'd0;theme_bank2<=2'd0;theme_bank3<=2'd0;
        bank_theme0<=3'd4;bank_theme1<=3'd4;bank_theme2<=3'd4;bank_theme3<=3'd4;
        st_abort_r<=1;st_start_hold<=0;   // 59-S5: 在飞流收口 + 撤回未受理 start(wav_scan 同款) —— 否则流霸占 scan 通道
                         // 压过 fss 重扫, 且响应线广播会让 fss 吃到文件字节走查串台
      end else if(wd_cnt>=WD_LIMIT) begin
        // last-resort freeze guard: skip image (header/data stream phases only)
        wd_cnt<=0;
        if(state==ST_HEADER||state==ST_FILE) fail_and_hold(ERR_TIMEOUT);   // 48-S1: 读超时也进恢复环
        else state<=ST_ERROR;
      end else case(state)
        // ---- 54-A6-S2: 等表 -> 表扫描(挂载+目录走查的现存份已在 fss) ----
        ST_WAIT_TBL: begin
          state_code<=0;tbl_addr<=5'd0;
          if(tbl_done) begin
            if(tbl_count==5'd0) begin state<=ST_ERROR;state_code<=4'hb; end  // 空表=枚举失败(同旧空目录口径)
            // 59-S6: 进扫描前清计数 => 重扫幂等(旧代码只在 rst 与 !sd_init_done 分支清,
            // 经 ST_ERROR/default 回环重扫时会在旧计数上累加, 把环撑到 N_IMG 上限)。
            // 环槽高位的残留无害: get_cluster 只会被 next_idx(<image_count)取到。
            else begin named_seen<=0;tbl_idx<=5'd0;tbl_addr<=TABLE_SYNC ? 5'd0 : 5'd1;image_count<=5'd0;
                 theme_img_found<=4'd0;theme_img_dup<=4'd0;theme_seen<=4'd0;   // 75-a2: 环回重扫幂等
                 theme_bank0<=2'd0;theme_bank1<=2'd0;theme_bank2<=2'd0;theme_bank3<=2'd0;
                 bank_theme0<=3'd4;bank_theme1<=3'd4;bank_theme2<=3'd4;bank_theme3<=3'd4;
                 state<=TABLE_SYNC ? ST_TBL_WAIT : ST_TBL_SCAN; end
          end
        end

        ST_TBL_WAIT:if(tbl_rvalid)state<=ST_TBL_SCAN;
        ST_TBL_SCAN: begin
          state_code<=2;
          if(CANONICAL_THEME && owned_theme && theme_seen[th_id_raw[1:0]]) theme_img_dup[th_id_raw[1:0]]<=1'b1;
          if(collect_entry) begin
            if(CANONICAL_THEME && owned_theme)named_seen<=1'b1;
            case(catalog_slot)
              // entry_ok guarantees size <= 3139641 (<2^22).
              4'd0:begin image_cluster0<=t_clus;image_size0<={10'd0,t_size[21:0]};end
              4'd1:begin image_cluster1<=t_clus;image_size1<={10'd0,t_size[21:0]};end
              4'd2:begin image_cluster2<=t_clus;image_size2<={10'd0,t_size[21:0]};end
              4'd3:begin image_cluster3<=t_clus;image_size3<={10'd0,t_size[21:0]};end
              4'd4:begin image_cluster4<=t_clus;image_size4<={10'd0,t_size[21:0]};end
              4'd5:begin image_cluster5<=t_clus;image_size5<={10'd0,t_size[21:0]};end
              4'd6:begin image_cluster6<=t_clus;image_size6<={10'd0,t_size[21:0]};end
              4'd7:begin image_cluster7<=t_clus;image_size7<={10'd0,t_size[21:0]};end
            endcase
            // 75-a2: 主题图片绑定(槽位<4 才记录 —— 生产 FOUR_BANK 只装载前 4 槽)
            if(CANONICAL_THEME ? owned_theme:(entry_theme_img && !image_count[3:2])) begin
              if(theme_seen[th_id_raw[1:0]]) theme_img_dup[th_id_raw[1:0]]<=1'b1;
              else begin
                theme_seen[th_id_raw[1:0]]<=1'b1;
                theme_img_found[th_id_raw[1:0]]<=1'b1;
                case(th_id_raw[1:0])          // 主题 -> 槽位(bank)
                  2'd0: theme_bank0<=catalog_slot[1:0];
                  2'd1: theme_bank1<=catalog_slot[1:0];
                  2'd2: theme_bank2<=catalog_slot[1:0];
                  default: theme_bank3<=catalog_slot[1:0];
                endcase
                case(catalog_slot[1:0])        // 槽位(bank) -> 主题
                  2'd0: bank_theme0<=th_id_raw;
                  2'd1: bank_theme1<=th_id_raw;
                  2'd2: bank_theme2<=th_id_raw;
                  default: bank_theme3<=th_id_raw;
                endcase
              end
            end
            if(CANONICAL_THEME && N_IMG<=3)image_count<={2'd0,collected_count[1:0]};
            else image_count<=collected_count;
          end
          if(tbl_idx+5'd1 >= tbl_count) begin
            // 表扫完: 首图自动起载(与旧目录枚举完成同款路径, 不经 next_req)。
            // 59-S5: 锁存文件描述后进 ST_PRE(起流门), 不原地等 —— 原地等会
            // 重复收同一表行(entry_ok 分支逐拍再入)。
            // 59-S6: 该自动起载只在**首次**枚举生效; 重枚举(重初始化/换卡)改停 IDLE
            // 等控制层, 画面保持当前帧(否则每次 sd_init_done 掉都回第一张)。
            if(cnt_next==5'd0) begin state<=ST_ERROR;state_code<=4'hb; end
            else if(!enum_seen && !CONTROLLED_LOAD) begin
              target_index<=0;file_cluster<=image_cluster0;file_size<=image_size0;
              dec_parse<=1;state<=ST_PRE;
              enum_seen<=1'b1;
            end else begin
              state<=ST_IDLE;state_code<=1;enum_seen<=1'b1;
            end
          end else begin
            // 62-A2 流水: 地址领先索引 1 拍(当拍评已寄存的 row[idx], 同时摆 row[idx+1])
            tbl_idx<=tbl_idx+5'd1;tbl_addr<=tbl_idx+(TABLE_SYNC ? 5'd1 : 5'd2);
            if(TABLE_SYNC)state<=ST_TBL_WAIT;
          end
        end

        // ---- 59-S5: 起流门(方案卡条目 0) —— 等 streamer 空闲再发 file_start。
        // abort 收口无 done 脉冲, 直接发会被 ST_IDLE 之外的态静默忽略 => 数据遍
        // 永远起不来 => 4s 看门狗跳图。dec_parse 锁存于进入前, 此处按它选去向。
        ST_PRE: begin
          if(!st_busy) begin
            st_start_hold<=1'b1;   // 保持到受理(busy 升); 丢失自动重发
            dec_start<=1;st_seen_q<=0;state<=dec_parse ? ST_HEADER : ST_FILE;
          end
        end

        ST_HEADER: begin
          state_code<=2;
          // 48-S5[B]: 头解析/校验在 u_dec —— 本态做"喂流 + 任意拍裁决"。
          // (旧代码等扇区末采样, 59-S5 起流为连续字节流, 逐拍判定; 判定当拍
          // 组合 st_abort 中止在飞流。)
          if(st_valid) st_seen_q<=1;
          if(st_seen_q && dec_err_hit) begin
            fail_and_hold(ERR_HEADER);   // 48-S1/S5[B]: 头败(0x31..0x36 任一) -> 恢复环
          end else if(dec_accept) begin
            state<=ST_WRITE_REQ;state_code<=3;write_req<=1;
          end else if(st_done) begin
            // 文件流收口而无判定 = 头未完流先断 => 恢复环(尺寸档门控下不可达, 防御)
            fail_and_hold(ERR_HEADER);
          end
        end

        ST_WRITE_REQ: begin
          state_code<=3;write_req<=1;
          if(write_req_ack) begin
            write_req<=0;state_code<=4;
            // 59-S5: 数据遍从文件字节 0 重喂(旧链路"首扇区读两遍"时序保留,
            // u_dec 靠 byte_cnt>=54 门跳头); 起流经 ST_PRE。
            file_cluster<=get_cluster(target_index);
            file_size<=get_size(target_index);
            dec_parse<=0;state<=ST_PRE;
          end
        end

        ST_FILE: begin
          state_code<=4;
          // 48-S5[B]: 拼装/计数全部在 u_dec(像素流经 px_valid/px_rgb 直驱输出)。
          // 59-S5: 流收口(st_done)只作"字节不足/错误"兜底 —— 正常完成以
          // dec_done 为准(其时 streamer 正在做终局 FAT 校验, 自行收口)。
          if(dec_done) begin
            // 48-S2[哨兵]: 字节完而像素不足(dec_trunc) -> bmp_trunc 脉冲。
            if(dec_trunc) bmp_trunc<=1;
            image_index<=target_index;state<=ST_IDLE;state_code<=1;commit_ev<=1; // 54-A3
          end else if(st_done) begin
            fail_and_hold(ERR_TRUNCATED);   // 48-S1: 流早断(短链/扇区错) -> 恢复环
          end
        end

        ST_IDLE: begin
          state_code<=1;
          bmp_error<=ERR_NONE;   // 48-S1 卡规格④: 进 IDLE 清口(错误码只可见 1 拍, 采集侧沿检)
          if(CONTROLLED_LOAD && load_select && canonical_mode && (!theme_img_found[load_select_index] || {2'b0,load_select_index}>=image_count)) begin
            fail_and_hold(ERR_HEADER);
          end else if(CONTROLLED_LOAD && load_select && ({2'b0,load_select_index}<image_count)) begin
            target_index<={2'b0,load_select_index};fail_pend<=0;skip_cnt<=0;
            file_cluster<=get_cluster({2'b0,load_select_index});
            file_size<=get_size({2'b0,load_select_index});
            dec_parse<=1;state<=ST_PRE;
          end else if(!CONTROLLED_LOAD && reload_req && fail_pend && (image_count!=0)) begin
            // 48-S1: 原地重读当前 target_index —— 不动 ring 指针, 不清 skip_cnt
            fail_pend<=0;
            file_cluster<=get_cluster(target_index);
            file_size<=get_size(target_index);
            dec_parse<=1;state<=ST_PRE;   // 48-S5[B]: 重试=新校验遍(59-S5 经 ST_PRE)
          end else if(!CONTROLLED_LOAD && next_req && (image_count!=0)) begin
            if(fail_pend) begin
              // 48-S1: 失败后的跳过 —— 必须从 target_index(而非上次提交的
              // image_index)前进: 坏图永不提交, 用 next_idx 会长在同一张坏图上。
              if(skip_cnt >= image_count-4'd1) begin
                skip_cnt<=4'd0;
              end else begin
                skip_cnt<=skip_cnt+4'd1;
                target_index<=next_target;
                file_cluster<=next_cluster;
                file_size<=next_size;
                dec_parse<=1;state<=ST_PRE;   // 48-S5[B]/59-S5
              end
              fail_pend<=0;
            end else begin
            skip_cnt<=4'd0;
            target_index<=next_idx;
            file_cluster<=get_cluster(next_idx);
            file_size<=get_size(next_idx);
            dec_parse<=1;state<=ST_PRE;   // 48-S5[B]/59-S5
            end
          end
        end
        ST_ERROR:begin state<=ST_WAIT_TBL;state_code<=2;write_req<=0;end
        default:begin state<=ST_WAIT_TBL;state_code<=2;write_req<=0;end
      endcase
      // Managed cancellation never resets the display reader or SDRAM core.
      if(CONTROLLED_LOAD && load_abort) begin
        st_abort_r<=1;st_start_hold<=0;write_req<=0;
        state<=ST_IDLE;state_code<=1;commit_ev<=0;fail_pend<=0;
      end
    end
  end

  // ==================== 54-A3: 装载事件契约 toggle ====================
  //   req  = write_req 的 0->1 沿(每轮装载恰一次, ST_WRITE_REQ 持续期不重翻);
  //   done = **提交动作**本身(commit_ev 1 拍脉冲, 在两个提交点置位)。
  // ★ A3 构建01 教训(板级卡 logo): done 原用"image_index 值变化"追踪 —— 首图
  //   提交 0->0 值不变, toggle 永不翻 => active 恒 1 => boot_pic_ready 永假。
  //   协议事件必须锚定**动作**而非**值**(值可能恰好不变, 动作必然发生)。
  reg write_req_q;
  reg px_seen;   // 59-S6b: 本轮写相位已见首像素
  always @(posedge clk or posedge rst) begin
    if (rst) begin
      write_req_q      <= 1'b0;
      px_seen          <= 1'b0;
      load_req_toggle  <= 1'b0;
      load_done_toggle <= 1'b0;
    end else begin
      write_req_q <= write_req;
      if (write_req & ~write_req_q) px_seen <= 1'b0;   // 新一轮写相位: 重置首像素标记
      // 59-S6b: req toggle 改锚**首像素**(原 = write_req 0->1 沿)。
      // 差别: 被 SD 全量重初始化杀掉的装载尝试(write_req 已抬、像素未出)不再翻转
      //   req => req/done 对保持平衡 => 转场引擎收不到幻影 busy_fall。
      //   板级实测(上一件 s5_02): 每次 CODE=10(重初始化)后多一次 tr_swap 且落在下一次
      //   装载中途 => disp_region 奇偶翻转 => "淡入淡出+扫描覆盖同帧混合"复发。
      //   done 侧(commit_ev)不动。局限: 装载若死于首像素之后仍会失配
      //   (当前板级失败面在首遍 header pass, 不触此角)。
      if (!px_seen && bmp_data_wr_en) begin
        px_seen         <= 1'b1;
        load_req_toggle <= ~load_req_toggle;
      end
      // commit_ev 的清零/置位在主 FSM always 块(default 0, 两处提交点置 1);
      // 本块只消费 —— 单一驱动源(TD 对多驱动报 HDL-8007, ModelSim 不报)。
      if (commit_ev) load_done_toggle <= ~load_done_toggle;
    end
  end
endmodule
