`timescale 1ns/1ps
/*********************************************************************
 * wav_stream_player.v -- 38 D09-S1: TF 卡 WAV 流式播放器 (sd_card_clk 域)
 *
 * 职责: 消费 wav_scan 的曲表(t_base 首数据扇区 / t_words PCM 帧数 / t_skip 首扇区
 *       起始字节偏移), 在"独占 SD 读总线"的窗口内按簇链续读扇区, 把字节流按
 *       "4 字节 = 1 帧 {R[15:0],L[15:0]}"装配成帧, 经 2048x32 环形缓冲交给
 *       异步 FIFO(audio_fifo_cdc)送 video 域。
 *
 * ★ 本步刻意**不碰 SDRAM**: 31/32/33 两次上板的死因都在 SDRAM 端口(写端口双死锁 /
 *   App 读端口竞态)。S1 的全部缓冲 = 环形缓冲 2048 帧(42.7ms, 本模块) + 异步 FIFO
 *   512 帧(10.7ms, audio_fifo_cdc), 两条死因整块绕开。
 *
 * 三条硬约束(方案卡 §三):
 *   1) 不落 SDRAM;
 *   2) aud_busy = mode_audio & play_toggle & busy_r —— 不播放时三路总线 mux 与
 *      轮播门控的表达式与 36 基线**逐字相同**(不播放时网表同构);
 *   3) 消费节拍不在这里产生: 由 video 域 hdmi_test_tone 的 48kHz 分数累加器
 *      (tone_strobe, 与 ACR 6144/40000 同源)驱动 audio_src_mux 取帧。
 *
 * 75-a2 主题音画绑定(寄宿改动, 三点):
 *   ① 播放请求 = (mode_audio & play_toggle) | theme_play —— theme_play 是主题
 *      提交 FSM(寄宿 four_bank_load.v)的电平, 越过模式门: 缩略图确认在图像模式
 *      下也能起播主题 WAV(规划 §6.4)。拨回音频模式/KEY4 语义不变。
 *   ② theme_track_load 脉冲直写 aud_track(主题提交与普通模式起播都经此或
 *      theme_track_sel_valid 起播覆盖, 保证起播曲 = 当前主题绑定曲)。
 *   ③ S_EOT 改"播完即停"(规划 §3.1.9: 不自动无限循环): play_arm 自清 +
 *      aud_eot 1 拍脉冲(主题 FSM 收到后撤 theme_play)。KEY3 手动换曲保留。
 *
 * ---- 关键实现约定(每条都有具体后果, 见方案卡 §4.5) ----
 * ① 帧装配的字节相位跨扇区连续: 用"全局载荷字节计数 bcnt(0..3)"决定帧边界, 扇区
 *    边界只换数据源、**不重置相位**。反例(每扇区从 0 对齐)会让 data_off%4 != 0 的
 *    曲目(ffmpeg 产物带 LIST/INFO, t_skip=78)整曲右移 2 字节 = 左右声道互换 + 全程
 *    破音, 而 data_off%4==0 的曲目却完全正常 —— 极难定位。
 * ② aud_busy 含 mode_audio: 拨回图像模式的当拍释放总线。若只看 play_toggle, 用户
 *    播放中拨回图像模式并按 KEY2 切图 -> bmp_read 发请求但 mux 被音频占着 -> 它等不到
 *    数据 -> WD_LIMIT(4s)触发 -> 莫名跳图或进 ST_ERROR。
 * ③ 换曲事件(track_next)只在**安全点**消费: 锁存 tn_lat, 在 S_IDLE / S_PLAY / S_EOT
 *    消费。若在 S_FILL(扇区流正在进来)中途切 SEEK, 会丢掉在途扇区的收尾 —— 驱动在
 *    S_READ 里不理会请求撤销, 会把旧扇区剩下最多 512 字节当新曲载荷喂进装配器。
 * ④ 扇区读的**启动**要保证环形缓冲放得下整个扇区的帧: 一个 512 字节扇区最多产出
 *    128 帧(512/4, 加上前一扇区留下的 0~3 个半帧字节仍然是 128 帧)。因此 RING_LO =
 *    2048-128 = 1920: 只有 ring_used <= RING_LO 才启动新扇区读 —— SD 数据流**无法**
 *    反压(每拍 1 字节), 半路填满就是丢帧(静音缺口)。
 * ⑤ 文件尾以 t_words 为准, **不信 FAT 簇链长度**(t_words 由 wav_parse 按 data 块长度
 *    算出); 簇链提前 EOC 只当异常收口(aud_err=4), 不卡死。
 * ⑥ 曲尾收口不排空、不 flush: 环形缓冲 + 异步 FIFO 天然按序, 下一首的帧排在上一首
 *    尾部之后 —— 既不会截尾(方案卡 §4.5④ 的隐患), 也不会在曲间插入静音缺口。
 * ⑦ 看门狗 / !sd_init_done / 曲表空 / 文件尾 四重收口, 每条都保证 aud_busy 回 0。
 * ⑧ 曲表 4 组参数用**显式 case(aud_track)** 选择, 不用内存数组 + 动态下标(TD 纪律)。
 *
 * 状态编码(S1 定稿, 与方案卡 §4.1 一致):
 *   0 IDLE / 1 SEEK / 2 FILL / 3 PLAY / 4 EOT / 5 ERR
 *********************************************************************/
module wav_stream_player #(
  parameter RAIN_LOOP = 0,
  parameter integer WD_CLKS = 100000000   // 读看门狗: 2s @50MHz(与 wav_scan 同值)
)(
  input  wire        clk,              // sd_card_clk 50MHz
  input  wire        rst,              // 异步复位, 高有效
  // ---- 启动条件与曲表(来自 wav_scan, 准静态) ----
  input  wire        sd_init_done,     // 驱动重初始化检测
  input  wire        bus_ready,        // = reader_ready && wav_scan_done(总线可用)
  input  wire        mode_audio,       // SW1 消抖电平(1=音频模式)
  input  wire        play_toggle,      // 电平: 1=播放 / 0=停止(KEY4 翻转)
  input  wire        track_next,       // 脉冲(顶层已拉宽到 8 个 clk, 便于跨域捕获)
  input  wire        track_prev,       // 92-a3: 脉冲(同上; 音频模式 IR LEFT 上一曲)
  // ---- 75-a2: 主题音画绑定控制(全部 sd_card_clk 域, 来自 theme_player) ----
  input wire loop_enable, // same SD clock; only rain scene enables it
  input  wire        theme_play,       // 电平: 主题提交 FSM 要求播放(越过模式门)
  input  wire [1:0]  theme_track,      // 主题绑定的曲槽号
  input  wire        theme_track_load, // 1 拍: 直写 aud_track(起播前)
  input  wire        theme_track_sel_valid,  // 电平: 普通模式起播时按当前主题选曲
  input  wire [1:0]  theme_track_sel,        // 当前主题(active_theme)的绑定曲槽
  input  wire [2:0]  wav_count,        // 校验通过的曲数 0..4
  input  wire [31:0] t_base0,t_base1,t_base2,t_base3,
  input  wire [31:0] t_words0,t_words1,t_words2,t_words3,
  input  wire [8:0]  t_skip0,t_skip1,t_skip2,t_skip3,
  // ---- BPB 直通(照 wav_scan, 用于 FAT 走链) ----
  input  wire [31:0] bpb_data_lba,
  input  wire [31:0] bpb_fat_lba,
  input  wire [2:0]  bpb_spc_shift,
  // ---- SD 读总线(独占窗口) ----
  output wire        aud_busy,
  output reg         aud_sd_read,
  output reg  [31:0] aud_sd_addr,
  input  wire        sd_sec_read_data_valid,
  input  wire [7:0]  sd_sec_read_data,
  input  wire        sd_sec_read_end,
  // ---- 帧输出(写侧: 环形缓冲 -> 异步 FIFO 写口) ----
  output reg  [31:0] buf_wr_data,      // {R[15:0], L[15:0]}
  output reg         buf_wr_en,
  input  wire        fifo_afull,       // FIFO 写侧 quase-full(AL_FULL_NUM=509)
  // ---- 观测 ----
  output reg  [2:0]  aud_state,
  output reg  [2:0]  aud_track,
  output reg  [31:0] aud_frames,       // 本曲已送出帧数(到点时 == t_words)
  output reg  [7:0]  aud_err,          // 0 无 1 曲表空 2 读超时 3 驱动重初始化 4 簇链提前结束 5 退化曲
  output reg         aud_eot           // 75-a2: 1 拍, 曲尾到(播完即停; 主题 FSM 撤 theme_play)
);

  localparam [2:0] S_IDLE=3'd0, S_SEEK=3'd1, S_FILL=3'd2,
                   S_PLAY=3'd3, S_EOT=3'd4,  S_ERR=3'd5;

  localparam integer RING_DEPTH  = 2048;         // = 2^RING_AW(环形缓冲 2048 帧 = 42.7ms)
  localparam [11:0]  RING_FULL   = 12'd2048;
  localparam [11:0]  RING_LO     = 12'd1920;     // RING_DEPTH - 128(见头注 ④)

  reg [2:0]  state;
  reg        busy_r;
  reg [7:0]  err_hold;

  // ---- 曲参数(SEEK 锁存) ----
  reg [31:0] tb_lat, tw_lat;
  reg [8:0]  ts_lat;
  // ---- 读位置 ----
  reg [31:0] cur_addr;
  reg [31:0] cur_clus;
  reg [6:0]  sec_in_clu;
  reg [8:0]  bo;                // 当前扇区内字节序号 0..511
  reg        first_sec;         // 本曲首个数据扇区(需跳 ts_lat 字节)
  reg        rd_kind;           // 0=数据扇区 1=FAT 扇区
  reg        track_done;        // 本曲 t_words 帧已全部送完
  reg [31:0] fat_entry;
  reg [8:0]  fat_byte_off;
  // ---- 字节装配器(跨扇区连续相位, 见头注 ①) ----
  reg [1:0]  bcnt;              // 载荷字节相位 0..3
  reg [31:0] sh;                // 最近 4 个载荷字节
  // ---- 看门狗 ----
  reg [26:0] wd_cnt;
  // ---- 慢速电平/事件同步(2FF) ----
  reg        ma_s1, ma_s2;
  reg        pt_s1, pt_s2;
  reg        tn_s1, tn_s2, tn_s3;
  reg        tn_lat;            // 换曲事件锁存(见头注 ③)
  reg        tp_s1, tp_s2, tp_s3;
  reg        tp_lat;            // 92-a3: 上一曲事件锁存(与 tn_lat 同安全点消费)
  reg        wav_req_q;
  reg        flush_ev;
  // 播放许可: 收到"播放请求上升沿"才置位; **硬错误**(读看门狗/退化曲)清掉,
  // 要求用户重新按一次 KEY4 —— 否则卡不响应时选手会 2s 一轮无限重试并长期占总线。
  // !sd_init_done(拔卡)属可恢复事件, 不清 play_arm -> 插回后自动续播。
  reg        play_arm;

  wire       wav_req_sd = (ma_s2 & pt_s2) | theme_play;   // 75-a2: 主题播放越过模式门
  wire       tn_ev      = tn_s2 & ~tn_s3;
  wire       tp_ev      = tp_s2 & ~tp_s3;   // 92-a3: 上一曲边沿
  // 注意: 不要写 WD_CLKS[26:0] —— 对 parameter 做位选择不是合法 Verilog-2001,
  // 安路 TD 的 elaborate 会直接 coredump(0xC0000005)。赋给定宽 localparam 即可。
  localparam [26:0] WD_V = WD_CLKS;
  wire       wd_exp     = (wd_cnt >= WD_V);

  // ---- 曲表选择: 显式 case(不用内存数组 + 动态下标) ----
  reg [31:0] cur_base, cur_words;
  reg [8:0]  cur_skip;
  always @(*) begin
    case(aud_track)
      3'd0:    begin cur_base=t_base0;  cur_words=t_words0;  cur_skip=t_skip0;  end
      3'd1:    begin cur_base=t_base1;  cur_words=t_words1;  cur_skip=t_skip1;  end
      3'd2:    begin cur_base=t_base2;  cur_words=t_words2;  cur_skip=t_skip2;  end
      3'd3:    begin cur_base=t_base3;  cur_words=t_words3;  cur_skip=t_skip3;  end
      default: begin cur_base=t_base0;  cur_words=t_words0;  cur_skip=t_skip0;  end
    endcase
  end

  // ---- 首数据扇区在其簇内的位置 & 簇号 ----
  // 簇内扇区号 = (addr - data_lba) mod (1<<spc_shift); 因为
  //   addr = data_lba + (clus-2)*spc + sec_idx  =>  (addr-data_lba) mod spc = sec_idx
  // (spc 是 2 的幂 => 用低位与掩码, 不是位宽截断: spc_mask <= 127)
  wire [31:0] base_off    = cur_base - bpb_data_lba;
  wire [6:0]  spc_mask    = (7'd1 << bpb_spc_shift) - 7'd1;
  wire [6:0]  sec_of_base = base_off[6:0] & spc_mask;
  wire [31:0] clus_of_base= (base_off >> bpb_spc_shift) + 32'd2;

  // ---- 换曲目标(越界回 0) ----
  wire [1:0]  trk_p1       = aud_track[1:0] + 2'd1;
  wire [2:0]  trk_next_idx = ({1'b0,trk_p1} >= wav_count) ? 3'd0 : {1'b0,trk_p1};
  // 92-a3: 上一曲(0 回绕到 wav_count-1; wav_count=0 时不消费, 此处值无意义)
  wire [2:0]  trk_prev_idx = (aud_track[1:0]==2'd0) ? (wav_count - 3'd1)
                                                 : {1'b0, aud_track[1:0] - 2'd1};

  // ---- 环形缓冲(2048 x 32bit, 单域 SDP RAM -> ERAM) ----
  // 模板 = 本工程已验证的 TD 推断写法(scale_line_ram): (* ram_style="bram" *) +
  // 读写在分开的时序块。写 = 装配器, 读 = 搬运器(送异步 FIFO)。
  (* ram_style = "bram" *) reg [31:0] ring_mem [0:RING_DEPTH-1];
  reg [11:0] ring_wp, ring_rp;
  wire [11:0] ring_used = ring_wp - ring_rp;
  reg [31:0] ring_q;
  reg        mover_d1;

  // ---- 字节装配: 只有载荷字节(前 4 拍)进移位器; 每凑满 4 字节出 1 帧 ----
  wire        feed_ok   = (state==S_FILL) && (rd_kind==1'b0) && !track_done &&
                          sd_sec_read_data_valid && (!first_sec || (bo >= ts_lat));
  wire [31:0] sh_next   = {sh[23:0], sd_sec_read_data};
  // 卡上是小端: b0,b1 = L(LE), b2,b3 = R(LE)  ->  帧 = {R[15:0],L[15:0]} = {b3,b2,b1,b0}
  wire [31:0] frame_word= {sh_next[7:0], sh_next[15:8], sh_next[23:16], sh_next[31:24]};
  wire        frame_ok  = feed_ok && (bcnt==2'd3);
  wire        ring_we   = frame_ok && (ring_used < RING_FULL);

  // 搬运器: 环形缓冲 -> 异步 FIFO 写口
  // ★ 水位门用 afull(509) 而不是 full(511): 搬运器到 FIFO 写口有 2 拍流水
  //   (ring_re -> ring_q -> buf_wr_en), 用满标志会在最后 1~2 帧上溢出丢帧。
  wire        mover_go  = (ring_used != 12'd0) && !fifo_afull && !flush_ev;
  wire        ring_re   = mover_go;

  // 播放请求的边沿 = 准静态冲刷点(停止/重新开始); 只清环形缓冲(同域, 安全)。
  // ★ 刻意**不**去异步清异步 FIFO: 那条 rst 要跨到 video 域, 单侧短脉冲有
  //   "断言宽度不足/复位释放亚稳"两类 CDC 风险(见工程记忆·跨域清空)。代价是重新
  //   起播时 FIFO 里最多残留 512 帧(10.7ms)旧音频先播 —— 不可闻。
  wire        flush_only= flush_ev;

  always @(posedge clk) begin
    if (ring_we) ring_mem[ring_wp[10:0]] <= frame_word;
  end
  // 89-A1 P2: read the ring only on a mover beat. ring_q is consumed solely
  // through buf_wr_data on the following cycle (mover_d1 -> buf_wr_en), i.e.
  // exactly when a fresh word was just read; held words never reach the FIFO.
  // Read latency and the mover_d1/buf_wr_en alignment are untouched.
  always @(posedge clk) begin
    if (ring_re) ring_q <= ring_mem[ring_rp[10:0]];
  end
  always @(posedge clk or posedge rst) begin
    if (rst) begin
      ring_wp<=12'd0; ring_rp<=12'd0; mover_d1<=1'b0; buf_wr_en<=1'b0; buf_wr_data<=32'd0;
    end else if (flush_only) begin
      ring_wp<=12'd0; ring_rp<=12'd0; mover_d1<=1'b0; buf_wr_en<=1'b0;
    end else begin
      if (ring_we) ring_wp <= ring_wp + 12'd1;
      if (ring_re) ring_rp <= ring_rp + 12'd1;
      mover_d1   <= ring_re;
      buf_wr_en  <= mover_d1;
      buf_wr_data<= ring_q;
    end
  end

  // ---- 主状态机 ----
  wire start_ok = (state==S_IDLE) && !busy_r && play_arm && bus_ready && (wav_count != 3'd0);

  always @(posedge clk or posedge rst) begin
    if (rst) begin
      state<=S_IDLE; busy_r<=1'b0; err_hold<=8'd0;
      aud_sd_read<=1'b0; aud_sd_addr<=32'd0;
      aud_state<=S_IDLE; aud_track<=3'd0; aud_frames<=32'd0; aud_err<=8'd0;
      tb_lat<=32'd0; tw_lat<=32'd0; ts_lat<=9'd0;
      cur_addr<=32'd0; cur_clus<=32'd0; sec_in_clu<=7'd0; bo<=9'd0;
      first_sec<=1'b1; rd_kind<=1'b0; track_done<=1'b0;
      fat_entry<=32'd0; fat_byte_off<=9'd0;
      bcnt<=2'd0; sh<=32'd0; wd_cnt<=27'd0;
      ma_s1<=1'b0; ma_s2<=1'b0; pt_s1<=1'b0; pt_s2<=1'b0;
      tn_s1<=1'b0; tn_s2<=1'b0; tn_s3<=1'b0; tn_lat<=1'b0;
      tp_s1<=1'b0; tp_s2<=1'b0; tp_s3<=1'b0; tp_lat<=1'b0;
      wav_req_q<=1'b0; flush_ev<=1'b0; play_arm<=1'b0;
      aud_eot<=1'b0;                                        // 75-a2
    end else begin
      // ---- 同步/边沿 ----
      ma_s1<=mode_audio;   ma_s2<=ma_s1;
      pt_s1<=play_toggle;  pt_s2<=pt_s1;
      tn_s1<=track_next;   tn_s2<=tn_s1;   tn_s3<=tn_s2;
      tp_s1<=track_prev;   tp_s2<=tp_s1;   tp_s3<=tp_s2;
      wav_req_q <= wav_req_sd;
      flush_ev  <= (wav_req_sd ^ wav_req_q);
      aud_eot   <= 1'b0;                     // 75-a2: 曲尾脉冲只宽 1 拍
      if (tn_ev) tn_lat <= 1'b1;
      if (tp_ev) tp_lat <= 1'b1;
      // 播放许可(见声明处注释; 下面 case 里的硬错误分支会覆盖为 0)
      if      (!wav_req_sd) play_arm <= 1'b0;
      else if (flush_ev)    play_arm <= 1'b1;

      // ---- 字节装配(与状态机并行, 只在 S_FILL 数据段生效) ----
      if (feed_ok) begin
        sh   <= sh_next;
        bcnt <= (bcnt==2'd3) ? 2'd0 : (bcnt + 2'd1);
      end
      if (frame_ok) begin
        aud_frames <= aud_frames + 32'd1;
        if ((aud_frames + 32'd1) >= tw_lat) track_done <= 1'b1;
      end

      // ---- 优先级: 停止/未请求播放 > 驱动重初始化 > 正常状态机 ----
      if (!wav_req_sd) begin
        state<=S_IDLE; busy_r<=1'b0; aud_sd_read<=1'b0; aud_frames<=32'd0;
        if (tn_lat && (wav_count!=3'd0)) begin tn_lat<=1'b0; aud_track<=trk_next_idx; end
        else if (tp_lat && (wav_count!=3'd0)) begin tp_lat<=1'b0; aud_track<=trk_prev_idx; end
      end
      else if ((state!=S_IDLE) && !sd_init_done) begin
        state<=S_ERR; busy_r<=1'b0; aud_sd_read<=1'b0;
        aud_err<=8'd3; err_hold<=8'd16;
      end
      else begin
        case (state)
          // ---------------------------------------------------------------
          S_IDLE: begin
            aud_sd_read <= 1'b0;
            if (tn_lat && (wav_count!=3'd0)) begin
              tn_lat <= 1'b0; aud_track <= trk_next_idx;
            end
            else if (tp_lat && (wav_count!=3'd0)) begin
              tp_lat <= 1'b0; aud_track <= trk_prev_idx;   // 92-a3
            end
            else if (start_ok) begin
              busy_r<=1'b1; aud_err<=8'd0; wd_cnt<=27'd0; track_done<=1'b0;
              if (theme_track_sel_valid) aud_track<={1'b0,theme_track_sel};  // 75-a2: 普通模式起播 = 当前主题绑定曲
              state<=S_SEEK;
            end
            else if (bus_ready && (wav_count==3'd0)) begin
              aud_err<=8'd1;                       // 曲表空: 不卡死, 不占总线
            end
          end
          // ---------------------------------------------------------------
          S_SEEK: begin
            aud_sd_read <= 1'b0;
            tb_lat<=cur_base; tw_lat<=cur_words; ts_lat<=cur_skip;
            cur_addr<=cur_base;
            cur_clus<=clus_of_base;
            sec_in_clu<=sec_of_base;
            bo<=9'd0; bcnt<=2'd0; sh<=32'd0;
            first_sec<=1'b1; rd_kind<=1'b0; track_done<=1'b0;
            fat_entry<=32'd0; aud_frames<=32'd0; wd_cnt<=27'd0;
            aud_sd_addr<=cur_base;
            if (cur_words==32'd0) begin            // 退化曲(防御): 不空转占总线
              aud_err<=8'd5; busy_r<=1'b0; err_hold<=8'd16; state<=S_ERR; play_arm<=1'b0;
            end else begin
              state<= (RAIN_LOOP && loop_enable) ? S_PLAY : S_FILL;
            end
          end
          // ---------------------------------------------------------------
          // S_FILL: 一个扇区的读窗口(数据扇区或 FAT 扇区, 由 rd_kind 区分)
          S_FILL: begin
            aud_sd_read <= 1'b1;
            // 看门狗: 读等待期计数, 任何数据/结束拍清零
            if (sd_sec_read_data_valid || sd_sec_read_end) wd_cnt<=27'd0;
            else if (wd_cnt < WD_V)                       wd_cnt<=wd_cnt+27'd1;
            if (sd_sec_read_data_valid) begin
              bo <= bo + 9'd1;
              if (rd_kind) begin
                if (bo == fat_byte_off)          fat_entry[7:0]   <= sd_sec_read_data;
                if (bo == fat_byte_off + 9'd1)   fat_entry[15:8]  <= sd_sec_read_data;
                if (bo == fat_byte_off + 9'd2)   fat_entry[23:16] <= sd_sec_read_data;
                if (bo == fat_byte_off + 9'd3)   fat_entry[31:24] <= sd_sec_read_data;
              end
            end
            if (sd_sec_read_end || wd_exp) begin
              aud_sd_read <= 1'b0;
              bo     <= 9'd0;
              wd_cnt <= 27'd0;
              if (wd_exp) begin                      // ① 读看门狗(硬错误: 需重新按 KEY4)
                aud_err<=8'd2; busy_r<=1'b0; err_hold<=8'd16; state<=S_ERR; play_arm<=1'b0;
              end
              else if (rd_kind) begin                // ---- FAT 扇区读完 ----
                if (fat_entry < 32'd2 || fat_entry >= 32'h0FFFFFF8) begin
                  aud_err<=8'd4;                     // ② 簇链提前结束(按 t_words 收口)
                  state<=S_EOT;
                end else begin
                  cur_clus  <= fat_entry;
                  sec_in_clu<= 7'd0;
                  cur_addr  <= bpb_data_lba + ((fat_entry - 32'd2) << bpb_spc_shift);
                  aud_sd_addr<=bpb_data_lba + ((fat_entry - 32'd2) << bpb_spc_shift);
                  rd_kind   <= 1'b0;
                  state     <= track_done ? S_EOT : S_PLAY;
                end
              end
              else begin                             // ---- 数据扇区读完 ----
                first_sec <= 1'b0;
                if (track_done) begin                // ③ 文件尾(t_words 到)
                  state <= S_EOT;
                end
                else if (sec_in_clu == spc_mask) begin // 簇尾 -> 读 FAT 项
                  fat_byte_off <= {cur_clus[6:0], 2'b00};
                  aud_sd_addr  <= bpb_fat_lba + (cur_clus >> 7);
                  rd_kind      <= 1'b1;
                  state        <= S_FILL;
                end
                else begin
                  sec_in_clu <= sec_in_clu + 7'd1;
                  cur_addr   <= cur_addr + 32'd1;
                  aud_sd_addr<= cur_addr + 32'd1;
                  state      <= S_PLAY;
                end
              end
            end
          end
          // ---------------------------------------------------------------
          // S_PLAY: 不读卡, 等环形缓冲有空间 / 处理换曲 / 收口
          S_PLAY: begin
            aud_sd_read <= 1'b0;
            if (tn_lat && (wav_count!=3'd0)) begin
              tn_lat<=1'b0; aud_track<=trk_next_idx;
              aud_frames<=32'd0; wd_cnt<=27'd0; track_done<=1'b0;
              first_sec<=1'b1; bcnt<=2'd0; sh<=32'd0; bo<=9'd0; aud_err<=8'd0;
              state<=S_SEEK;
            end
            else if (tp_lat && (wav_count!=3'd0)) begin
              // 92-a3: 播放中上一曲 = 与换曲同安全点重启新曲
              tp_lat<=1'b0; aud_track<=trk_prev_idx;
              aud_frames<=32'd0; wd_cnt<=27'd0; track_done<=1'b0;
              first_sec<=1'b1; bcnt<=2'd0; sh<=32'd0; bo<=9'd0; aud_err<=8'd0;
              state<=S_SEEK;
            end
            else if (track_done) begin
              state<=S_EOT;
            end
            else if (ring_used <= RING_LO && (!(RAIN_LOOP && loop_enable) || bus_ready)) begin
              state<=S_FILL;                         // 地址已在上一扇区结束时装载
            end
          end
          // ---------------------------------------------------------------
          // S_EOT: 曲尾。75-a2 起"播完即停"(规划 §3.1.9, 不自动无限循环):
          //   环形/FIFO 尾部自然排空(<53ms 拖尾), play_arm 自清(重播需新的
          //   wav_req 上升沿: KEY4 再按 / 下一次主题提交), aud_eot 通知主题
          //   FSM 撤 theme_play。KEY3 在曲尾附近的换曲请求仍被消费(停在选好的曲)。
          S_EOT: begin
            aud_sd_read <= 1'b0;
            wd_cnt <= 27'd0;
            if (tn_lat && (wav_count!=3'd0)) begin
              tn_lat<=1'b0; aud_track<=trk_next_idx;
            end
            else if (tp_lat && (wav_count!=3'd0)) begin
              tp_lat<=1'b0; aud_track<=trk_prev_idx;   // 92-a3
            end
            if(RAIN_LOOP && loop_enable && !tn_lat && !tp_lat) begin
              // Keep ring and async FIFO intact. SEEK->PLAY waits for room
              // before reading the first sector of the next iteration.
              aud_frames<=0;track_done<=0;wd_cnt<=0;state<=S_SEEK;
            end else begin
              aud_eot<=1'b1; busy_r<=1'b0; play_arm<=1'b0;state<=S_IDLE;
            end
          end
          // ---------------------------------------------------------------
          S_ERR: begin
            aud_sd_read <= 1'b0;
            if (err_hold==8'd0) state<=S_IDLE;
            else err_hold<=err_hold-8'd1;
          end
          default: begin
            aud_sd_read<=1'b0; busy_r<=1'b0; state<=S_IDLE;
          end
        endcase
      end
      // The theme controller loads its slot before asserting playback.
      if (theme_track_load) aud_track <= {1'b0, theme_track};

      // 观测
      aud_state <= state;
    end
  end

  assign aud_busy = wav_req_sd & busy_r;

endmodule
