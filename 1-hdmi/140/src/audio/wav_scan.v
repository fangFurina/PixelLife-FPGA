`timescale 1ns/1ps
/*********************************************************************
 * wav_scan.v -- WAV 枚举+头扫描 (P5a Step3[变体 E] 立项; 58-S2 表化; 58-S4 流化)
 *
 * 58-S2[存储架构讲义看齐, 方案卡 §二 S2]: **目录走查整段摘除, 改吃 fss 条目表**
 *   (bmp_read 54-A6-S2 同款先例, 存储域自此目录走查唯一份 = fss):
 *   - 摘除: S_DIR_RD 整段(目录扇区走查 + 8.3 条目字节收集) + S_FAT_RD/
 *     S_FAT_APPLY(目录簇链走查) + dir_cluster/dir_steps/fat_entry/fat_byte_off/
 *     fat_next/ent_* 寄存器组 + DIR_CHAIN_MAX 步数守卫 + scan_guard 观测口
 *     (链已不存在, 环防护归 fss 侧 FLOOP 组, 与 bmp_read 54-A6-S2 同口径);
 *   - 新增: tbl_* 口吃 fat32_volume_scanner 条目表(行={size,clus,attr,ext,name}
 *     128bit), 自带过滤 attr 卷标(0x08)/目录(0x10)/LFN(0x0F) + ext=="WAV" +
 *     first_cluster>=2。0xE5 已删项无需查 —— fss 进表条件已排除(对源核实,
 *     fat32_volume_scanner.v 进表过滤; 方案卡 S2 条目按此收窄)。
 *   - 表读口分时复用: sd_card_bmp 内 tbl_addr 由 mux 选择(bmp_read 枚举态
 *     dbg_state==0/2 优先; 两者时间不相交 —— wav_scan 仅在 reader_ready 后
 *     启动, bmp_read 仅在枚举态碰表), 详见 sd_card_bmp.v。
 *
 * 58-S4[方案卡 §二 S4]: **头扫描(S_TRK_*)整段移交 fat32_file_streamer** ——
 *   本模块不再自持 SD 读总线窗口, 改为 streamer 的第一个消费者(方案卡 §〇:
 *   "streamer 成唯一 FAT 链遍历 = 本卡最终形状"的 wav 侧落位; bmp 侧 = S5):
 *   - 每曲 file_start(first_cluster=wcl, file_size=wsz) -> 流式吃
 *     file_valid/byte 喂 wav_parse(契约与旧逐字节窗口同口径);
 *   - 收口三路(全部转 file_abort 提前收口在飞流, streamer abort 语义见其
 *     文件头): ①parse_done(定位成功/失败都算解析终局, 立即收口 —— 旧实现
 *     只在扇区尾查 parse_done, 脉冲在扇区中间会错过 ⇒ 每曲实际读满 1024B
 *     窗口靠锁存的 ok/off 出结果; 新实现定位即收口, 记录结果逐位相同,
 *     每曲省一次多余扇区读); ②窗口耗尽(1024B 计满 = 旧 ws_bytes<1024 判据)
 *     或文件耗尽(streamer file_done = 旧 ws_bytes>=ws_size 判据), 补发
 *     window_end 让解析器走 fail 收口(旧 ws_winend 同款); ③!sd_init_done
 *     全量中止(关窗 + abort, 与旧同刻); 另有本模块 2s 看门狗兜底(旧
 *     WD_LIMIT 保留, 复位源改为流活动 —— 正常流间隙 ≤1 扇区读, 远小于阈);
 *   - **逐曲起流前必须 !file_busy**(abort 收口要等在飞扇区读完, streamer
 *     在 ST_ABORT 期间忽略 file_start), S_TRK_WAIT 加此门; 收尾同理:
 *     S_TRK_TAIL 等 !file_busy 才关 scan_busy 窗 —— 窗口内 req 被仲裁器
 *     mux 放行, 中途关窗会把在飞扇区请求从总线上掩掉(驱动行为未定 义,
 *     且 sd_sector_service.busy_q 永不清 ⇒ 下一曲死锁), 两者都是硬约束;
 *   - t_base/t_words/t_skip 计算与 S_TRK_ADV 判定**逐字保留**(含
 *     parse_off[15:9] 连续布局假设: 头窗口 1024B 在簇内连续, spc>=1 的卡
 *     窗口永不跨簇; spc=1(512B 簇)且碎片文件的窗口第二扇区由 streamer 按
 *     链供给正确字节, 但 t_base 仍按连续算 —— 与旧实现同样误判, 如实记档,
 *     连续卡/spc>=1 全部逐位等价);
 *   - 错误面: streamer 错误(0x21~0x26)与旧 WD/截断路径同样"跳过该曲",
 *     不上报 error_collect(S6 可选件再直通); 附带收益 = 尺寸虚标文件
 *     (链早断)被 streamer 终局 FAT 校验拦下, 旧实现会照记 t_words。
 *   - 总线: 本模块输出 scan_busy 独占窗(轮播门控语义不变), 窗内全部扇区
 *     请求来自 streamer 的 sector_req/lba(sd_card_bmp 内直接进仲裁器 scan
 *     通道, 本模块不再有 scan_sd_read/scan_sd_addr 口)。
 * 历史(30 工程切图卡死重构): 原 Step3 把 WAV 条目收集塞进 bmp_read 的 ST_DIR
 *   块(合并/拆分两形式均板级确定性卡死) => 本模块自 bmp_read 迁出独立立项。
 *
 * 总线契约: scan_busy=1 期间独占 SD 读总线(顶层 mux), 期间轮播/手动切图请求
 *   被门控(bmp 停在 IDLE), 响应线广播仅经扇区服务层供 streamer 消费。
 * 触发: start = sd_init_done && reader_ready && !scan_done(仲裁器允许线, 电平);
 *   表就绪门 = tbl_done(与 bmp_read 同款 fss_tbl_done && mnt_ok 门控)。
 * 鲁棒性: ①看门狗(见上); ②!sd_init_done 即中止并清 scan_done => 重枚举后
 *   重扫; ③头扫描窗口 1024B 上界(本模块计数 + wav_parse 自保双份)。
 *
 * 75-a2 主题音画绑定(寄宿, 无新文件): S_TBL_SCAN 枚举每个 WAV 行时按 8.3 短名
 *   解析主题号 —— 匹配 "T<d>_M*"+WAV(卡上 9 字符长名 T#_MUSIC0 的短名即
 *   T#_MUS~1, fss 条目表存主名前 4 字节 "T#_M", 主题位在字节 1); S_TRK_ADV
 *   头校验通过时把该曲的**校验槽位** ws_slot 记为该主题的 theme_slot。首次
 *   出现的主题占用绑定; 同名主题第二件置 theme_dup(粘滞, UART 报告用)。
 *   输出只在 scan_done 后有效(准静态)。字节序: name[31:24]=主名 byte0。
 *********************************************************************/
module wav_scan #(parameter MAX_TRACKS=4, parameter TABLE_SYNC=0) (
  input  wire        clk,
  input  wire        rst,
  input  wire        start,                 // sd_init_done && reader_ready && !scan_done
  input  wire        sd_init_done,          // 驱动重初始化检测(中止+允许重扫)
  output reg         scan_busy,             // 1=本模块独占总线窗(顶层 mux 选择+轮播门控)
  // BPB 直通(t_base 计算仍需; 表化后 fat_lba/root_clus 已不需要)
  input  wire [31:0] bpb_data_lba,
  input  wire [2:0]  bpb_spc_shift,
  // ---- 58-S4: 头扫描 = streamer 文件流(实例在 sd_card_bmp, 窗口内分时) ----
  output reg         ws_start,              // 1 拍: streamer file_start
  output reg  [31:0] ws_cluster,            // streamer first_cluster = 表枚举 wcl
  output reg  [31:0] ws_size,               // streamer file_size    = 表枚举 wsz
  output reg         ws_abort,              // 1 拍: streamer file_abort(收口三路)
  input  wire        fs_valid,              // streamer file_valid(字节流出)
  input  wire [7:0]  fs_byte,               // streamer file_byte
  input  wire        fs_done,               // streamer file_done(EOF/错误, 1 拍)
  input  wire        fs_busy,               // streamer file_busy(起流前必须空闲)
  // ---- 58-S2: fss 条目表(与 bmp_read 分时复用, mux 在 sd_card_bmp) ----
  input  wire         tbl_done,              // fss 条目表收口 && mnt_ok(门控同 bmp_read)
  input  wire [4:0]   tbl_count,             // 表内条目数(0..16, 未过滤目录/卷标)
  output reg  [4:0]   tbl_addr,              // 表读地址(枚举扫描驱动)
  input  wire [127:0] tbl_rdata,             // 行 = {size,clus,attr,ext,name}
  input  wire         tbl_rvalid,
  input  wire [2:0]   tbl_tid,               // 75-a2: 行伴随主题号(0..3 / 4=非主题)
  // 结果
  output wire [2:0]  wav_count,             // 校验通过的曲数 0..4 (= ws_slot)
  output reg  [31:0] t_base0,t_base1,t_base2,t_base3,   // 首数据扇区 LBA
  output reg  [31:0] t_words0,t_words1,t_words2,t_words3,// PCM 32bit 字数
  output reg  [8:0]  t_skip0,t_skip1,t_skip2,t_skip3,   // 首扇区内起始字节
  output reg         scan_done,
  // 75-a2: 主题音频绑定(准静态, scan_done 后有效)
  output reg  [3:0]  theme_audio_valid,     // [t]=主题 t 的 WAV 校验通过且已绑定槽位
  output reg  [3:0]  theme_dup,             // [t]=同名主题 WAV 出现过第二件(粘滞)
  output reg  [1:0]  theme_slot0,theme_slot1,theme_slot2,theme_slot3  // 主题 t -> 播放器曲槽
);

  // ---- 状态编码 ----
  localparam [3:0] S_IDLE=4'd0, S_TBL_SCAN=4'd1, S_TBL_WAIT=4'd2,
                   S_TRK_WAIT=4'd4, S_TRK_PRE=4'd5, S_TRK_RUN=4'd6,
                   S_TRK_ADV=4'd7, S_TRK_RSTP=4'd8, S_TRK_TAIL=4'd9, S_DONE=4'd10;
  reg [3:0] state;

  // ---- 条目表行切分(组合; 行格式见 fat32_volume_scanner.v 文件头) ----
  wire [31:0] t_clus = tbl_rdata[95:64];
  wire [31:0] t_size = tbl_rdata[127:96];
  wire [7:0]  t_attr = tbl_rdata[63:56];
  wire [23:0] t_ext  = tbl_rdata[55:32];
  // 枚举口径 = 旧目录走查逐位等价: 卷标(0x08)/目录(0x10)/LFN(0x0F)/簇>=2/扩展名 WAV。
  // 0xE5 已删项 fss 进表时已排除(对源核实), 此处不重复。
  wire entry_wav_ok = (t_attr!=8'h0f) && !t_attr[3] && !t_attr[4] &&
                      (t_clus>=32'd2) &&
                      (t_ext[23:16]==8'h57) && (t_ext[15:8]==8'h41) && (t_ext[7:0]==8'h56);

  // ---- 75-a2: 主题音频行匹配(tbl_tid = fss 进表时算好的 "T<d>_" 前缀主题号;
  //      类型判据沿用 entry_wav_ok 的 ext==WAV —— 卡上 T#_MUS~1.WAV 短名第 4 字节
  //      恰为 'M', 但不再显式比较它: 素材协议内不存在 "T#_???" 的其他 WAV) ----
  wire [2:0]  th_id_raw = tbl_tid;
  wire        entry_theme_aud = entry_wav_ok && (tbl_tid < 3'd4);

  reg [4:0]  tbl_idx;                 // 表扫描游标
  reg [2:0]  ent_count;               // 表阶段收集到的 WAV 条目数(含校验会败的)

  // ---- 收集表 ----
  reg [31:0] wcl0,wcl1,wcl2,wcl3;    // WAV 首簇
  reg [31:0] wsz0,wsz1,wsz2,wsz3;    // 文件字节数

  // ---- 75-a2: 主题绑定表(枚举槽 -> 主题号; 校验槽 <- 主题号) ----
  reg [2:0]  ent_theme0,ent_theme1,ent_theme2,ent_theme3;  // 枚举槽的主题号, 4=非主题
  reg [3:0]  theme_seen;                                    // 枚举期首见标记

  // ---- 头扫描(58-S4 起 = streamer 文件流消费) ----
  reg [2:0]  trk_idx;                // 已派发扫描的曲目数 0..4 (含饱和)
  reg [2:0]  ws_slot;                // 有效曲槽位
  reg [10:0] ws_bytes;               // 窗口字节计数(数 fs_valid 拍; 11 位 ——
                                     // 十位字面量 1024 回绕为 0, 旧代码同坑致判据恒假)
  reg        ws_winend;
  // ws_cluster/ws_size(输出=streamer first_cluster/file_size)每曲在 S_TRK_WAIT
  // 写一次、整曲稳定, S_TRK_ADV 的 t_base 判定直接复用同寄存器(零副本)。

  // ---- 看门狗 ----
  localparam WD_LIMIT = 27'd100_000_000;   // 2s @50M
  reg [26:0] wd_cnt;

  function [31:0] get_wcl; input [1:0] idx; begin
    case(idx)
      2'd0: get_wcl=wcl0; 2'd1: get_wcl=wcl1; 2'd2: get_wcl=wcl2; default: get_wcl=wcl3;
    endcase
  end endfunction
  function [31:0] get_wsz; input [1:0] idx; begin
    case(idx)
      2'd0: get_wsz=wsz0; 2'd1: get_wsz=wsz1; 2'd2: get_wsz=wsz2; default: get_wsz=wsz3;
    endcase
  end endfunction
  wire [31:0] cluster_scaled;barrel_dsp32 wav_math(clk,ws_cluster-32'd2,bpb_spc_shift,cluster_scaled);
  wire in_stream = (state==S_TRK_RUN);
  wire [2:0] trk_next = trk_idx + 3'd1;
  // 75-a2: 当前扫描曲的主题号(4=非主题)。显式三目, 不走 function-in-wire
  //  (ModelSim 10.6e 实测: 同式 case 函数在连续赋值里 idx=0 拍误取 default 项)。
  wire [2:0] trk_theme_w = (trk_idx[1:0]==2'd0) ? ent_theme0 :
                           (trk_idx[1:0]==2'd1) ? ent_theme1 :
                           (trk_idx[1:0]==2'd2) ? ent_theme2 : ent_theme3;

  // ---- 内嵌 wav_parse: 头扫描字节流走查 ----
  // 复位时机: S_IDLE(扫描前) 与 S_TRK_RSTP(曲目间过渡拍)。不得在 S_TRK_ADV 复位
  // ——异步复位会赶在采样 parse_ok/data_off 之前把结果清掉(竞态, TB 实证)。
  // 字节源 58-S4 起 = streamer 文件流(fs_valid/fs_byte), 旧为原始总线广播线。
  assign wav_count = ws_slot;   // 输出=校验通过曲数(非目录条目数)
  wire parse_rst = rst | (state==S_IDLE) | (state==S_TRK_RSTP);
  wire parse_be  = in_stream && fs_valid;
  wire parse_done, parse_ok;
  wire [15:0] parse_off;
  wav_parse u_parse(
    .clk(clk), .rst(parse_rst),
    .byte_en(parse_be), .byte_data(fs_byte),
    .window_end(ws_winend),
    .done(parse_done), .ok(parse_ok), .data_off(parse_off));

  // ---- 主 FSM ----
  always @(posedge clk or posedge rst) begin
    if(rst) begin
      state<=S_IDLE; scan_busy<=1'b0;
      ws_start<=1'b0; ws_abort<=1'b0; ws_cluster<=32'd0; ws_size<=32'd0;
      wcl0<=0;wcl1<=0;wcl2<=0;wcl3<=0; wsz0<=0;wsz1<=0;wsz2<=0;wsz3<=0;
      trk_idx<=3'd0; ws_slot<=3'd0; ws_bytes<=11'd0;
      ws_winend<=1'b0;
      wd_cnt<=27'd0;
      ent_count<=3'd0;
      t_base0<=0;t_base1<=0;t_base2<=0;t_base3<=0;
      t_words0<=0;t_words1<=0;t_words2<=0;t_words3<=0;
      t_skip0<=0;t_skip1<=0;t_skip2<=0;t_skip3<=0;
      scan_done<=1'b0;
      tbl_idx<=5'd0;tbl_addr<=5'd0;
      ent_theme0<=3'd4;ent_theme1<=3'd4;ent_theme2<=3'd4;ent_theme3<=3'd4;
      theme_seen<=4'd0;theme_audio_valid<=4'd0;theme_dup<=4'd0;
      theme_slot0<=2'd0;theme_slot1<=2'd0;theme_slot2<=2'd0;theme_slot3<=2'd0;
    end else begin
      ws_winend<=1'b0;               // 逐拍自动清零(漏掉则窗口终止后解析器恒 fail)
      ws_abort<=1'b0;                // 1 拍脉冲口(file_abort)
      // 59-S5: ws_start = 保持到受理(file_start 电平) —— 1 拍脉冲在 episode
      // 边界会与另一消费者的受理竞态而被静默丢弃(owner TB 实证)。受理判据 =
      // streamer fs_busy 升(其 ST_IDLE 采到 file_start 才会转忙)。
      if (ws_start && fs_busy) ws_start<=1'b0;
      // 看门狗: 流等待期计数, 任何流活动(字节/收口)清零; 起流拍清零
      if(state==S_TRK_PRE)                  wd_cnt<=27'd0;
      else if(in_stream && (fs_valid||fs_done)) wd_cnt<=27'd0;
      else if(in_stream && wd_cnt<WD_LIMIT) wd_cnt<=wd_cnt+27'd1;
      // 驱动重初始化: 全量中止(关窗+streamer abort), 允许重扫
      if(!sd_init_done && state!=S_IDLE) begin
        state<=S_IDLE; scan_busy<=1'b0; scan_done<=1'b0;
        ws_abort<=1'b1;
        ent_count<=3'd0; ws_slot<=3'd0; trk_idx<=3'd0;
        ent_theme0<=3'd4;ent_theme1<=3'd4;ent_theme2<=3'd4;ent_theme3<=3'd4;
        theme_seen<=4'd0;theme_audio_valid<=4'd0;theme_dup<=4'd0;
        theme_slot0<=2'd0;theme_slot1<=2'd0;theme_slot2<=2'd0;theme_slot3<=2'd0;
      end else begin
      case(state)
        // ---- 触发(表就绪门控, 与 bmp_read 同款) ----
        S_IDLE: begin
          if(start && tbl_done) begin
            if(tbl_count==5'd0) begin
              scan_done<=1'b1; state<=S_DONE;          // 空表(真空卡) = 0 曲收口
            end else begin
              tbl_idx<=5'd0; tbl_addr<=5'd0;
              ent_count<=3'd0; ws_slot<=3'd0; trk_idx<=3'd0;
              wcl0<=0;wcl1<=0;wcl2<=0;wcl3<=0; wsz0<=0;wsz1<=0;wsz2<=0;wsz3<=0;
              ent_theme0<=3'd4;ent_theme1<=3'd4;ent_theme2<=3'd4;ent_theme3<=3'd4;
              theme_seen<=4'd0;theme_audio_valid<=4'd0;theme_dup<=4'd0;
              theme_slot0<=2'd0;theme_slot1<=2'd0;theme_slot2<=2'd0;theme_slot3<=2'd0;
              scan_busy<=1'b1;
              state<=TABLE_SYNC ? S_TBL_WAIT : S_TBL_SCAN;
            end
          end
        end
        // ---- 58-S2: 表枚举(替代旧目录扇区走查+簇链; 口径与原 entry_wav_ok 等价) ----
        S_TBL_WAIT:if(tbl_rvalid)state<=S_TBL_SCAN;
        S_TBL_SCAN: begin
          if(entry_wav_ok && (ent_count<MAX_TRACKS)) begin
            case(ent_count[1:0])
              2'd0:begin wcl0<=t_clus; wsz0<=t_size; ent_theme0<=th_id_raw; end
              2'd1:begin wcl1<=t_clus; wsz1<=t_size; ent_theme1<=th_id_raw; end
              2'd2:begin wcl2<=t_clus; wsz2<=t_size; ent_theme2<=th_id_raw; end
              default:begin wcl3<=MAX_TRACKS==3 ? 32'd0 : t_clus;
                  wsz3<=MAX_TRACKS==3 ? 32'd0 : t_size;
                  ent_theme3<=MAX_TRACKS==3 ? 3'd4 : th_id_raw; end
            endcase
            // 75-a2: 主题首见占用, 第二件只记 dup(不覆盖首见绑定)
            if(entry_theme_aud) begin
              if(theme_seen[th_id_raw[1:0]]) theme_dup[th_id_raw[1:0]]<=1'b1;
              else theme_seen[th_id_raw[1:0]]<=1'b1;
            end
            ent_count<=ent_count+3'd1;
          end
          if(tbl_idx+5'd1 >= tbl_count) begin
            trk_idx<=3'd0;
            state<=S_TRK_WAIT;
          end else begin
            tbl_idx<=tbl_idx+5'd1; tbl_addr<=tbl_idx+5'd1;
            if(TABLE_SYNC)state<=S_TBL_WAIT;
          end
        end
        // ---- 头扫描: 曲目遍历(58-S4 起 = streamer 文件流) ----
        S_TRK_WAIT: begin
          if(trk_idx < ent_count) begin
            // 起流门: 上一曲 abort 收口要等在飞扇区读完, streamer 在 ST_ABORT
            // 期间忽略 file_start => 必须 !fs_busy 才派发
            if(!fs_busy) begin
              ws_cluster<=get_wcl(trk_idx[1:0]); ws_size<=get_wsz(trk_idx[1:0]);
              ws_bytes<=11'd0;
              state<=S_TRK_PRE;
            end
          end else begin
            scan_busy<=1'b0;
            scan_done<=1'b1;
            state<=S_DONE;
          end
        end
        // cluster/size 已稳定 1 拍后才发 file_start(streamer 在 ST_IDLE 采样;
        // 59-S5 起 ws_start 保持到受理, 见顶部清除逻辑)
        S_TRK_PRE: begin
          ws_start<=1'b1;
          state<=S_TRK_RUN;
        end
        S_TRK_RUN: begin
          if(fs_valid) ws_bytes<=ws_bytes+11'd1;
          if(parse_done) begin
            // 解析终局(定位成功/失败): 立即收口在飞流(旧实现只查扇区尾,
            // 中间脉冲会错过 => 读满 1024B; 新实现记录结果逐位相同, 见文件头)
            ws_abort<=1'b1;
            wd_cnt<=27'd0;
            state<=S_TRK_ADV;
          end else if(fs_done) begin
            // 文件耗尽(streamer EOF/错误)仍未定位 => 窗口终止(旧 ws_winend 同款)
            ws_winend<=1'b1;
            wd_cnt<=27'd0;
            state<=S_TRK_ADV;
          end else if(ws_bytes>=11'd1024) begin
            // 1024B 窗口计满仍未定位 => 窗口耗尽(旧 ws_bytes<1024 续读判据取反)
            ws_abort<=1'b1; ws_winend<=1'b1;
            wd_cnt<=27'd0;
            state<=S_TRK_ADV;
          end else if(wd_cnt>=WD_LIMIT) begin
            // 看门狗兜底(正常由扇区服务层看门狗->streamer 错误收口先到)
            ws_abort<=1'b1; ws_winend<=1'b1;
            wd_cnt<=27'd0;
            state<=S_TRK_ADV;
          end
        end
        S_TRK_ADV: begin
          if(parse_ok && ws_size > {22'b0,parse_off} && ((ws_size-{22'b0,parse_off})>=32'd4)) begin
            case(ws_slot[1:0])
              2'd0: begin t_base0<=bpb_data_lba+cluster_scaled+{22'b0,parse_off[15:9]};
                          t_words0<=(ws_size-{22'b0,parse_off})>>2; t_skip0<=parse_off[8:0]; end
              2'd1: begin t_base1<=bpb_data_lba+cluster_scaled+{22'b0,parse_off[15:9]};
                          t_words1<=(ws_size-{22'b0,parse_off})>>2; t_skip1<=parse_off[8:0]; end
              2'd2: begin t_base2<=bpb_data_lba+cluster_scaled+{22'b0,parse_off[15:9]};
                          t_words2<=(ws_size-{22'b0,parse_off})>>2; t_skip2<=parse_off[8:0]; end
              default: begin t_base3<=MAX_TRACKS==3 ? 32'd0 : bpb_data_lba+cluster_scaled+{22'b0,parse_off[15:9]};
                             t_words3<=MAX_TRACKS==3 ? 32'd0 : (ws_size-{22'b0,parse_off})>>2;
                             t_skip3<=MAX_TRACKS==3 ? 9'd0 : parse_off[8:0]; end
            endcase
            // 75-a2: 校验通过的主题曲占用绑定(首个校验通过的主题件; 槽位 = ws_slot)
            if((trk_theme_w<3'd4) && !theme_audio_valid[trk_theme_w[1:0]]) begin
              theme_audio_valid[trk_theme_w[1:0]]<=1'b1;
              case(trk_theme_w[1:0])
                2'd0: theme_slot0<=ws_slot[1:0];
                2'd1: theme_slot1<=ws_slot[1:0];
                2'd2: theme_slot2<=ws_slot[1:0];
                default: theme_slot3<=ws_slot[1:0];
              endcase
            end
            ws_slot<=(ws_slot>=MAX_TRACKS)?MAX_TRACKS:(ws_slot+3'd1);
          end
          if(trk_next >= ent_count || trk_next==MAX_TRACKS) begin
            state<=S_TRK_TAIL;               // 等 streamer 收口再关窗(见 TAIL)
          end else begin
            trk_idx<=trk_next;
            state<=S_TRK_RSTP;
          end
        end
        S_TRK_RSTP: state<=S_TRK_WAIT;
        // 收尾: 窗内最后一段在飞流必须读完才能关 scan_busy 窗 —— 中途关窗会把
        // streamer 保持式 req 从仲裁器 mux 掩掉(在飞扇区收不了口, busy_q 永置
        // => 死锁)。正常路径 abort 收口 ≤1 扇区读, 此处只多等几百拍。
        S_TRK_TAIL: begin
          if(!fs_busy) begin
            scan_busy<=1'b0;
            scan_done<=1'b1;
            state<=S_DONE;
          end
        end
        S_DONE: begin
          scan_busy<=1'b0;
          scan_done<=1'b1;
        end
        default: begin
          scan_busy<=1'b0;
          state<=S_IDLE;
        end
      endcase
      end
    end
  end

endmodule
