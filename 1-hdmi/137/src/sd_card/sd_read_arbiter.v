`timescale 1ns/1ps
/*********************************************************************
 * sd_read_arbiter -- SD 读总线仲裁器(54-A2 自 sd_card_bmp 收编)
 * 收编三段(表达式逐字迁出, 纯组合, 逐拍等价):
 *   ① 3 路优先读请求 mux:  wav_scan(上电一次) > audio(播放中) > bmp_read
 *   ② scan_start 允许线:   SD 初始化完成 && 读者空闲 && 尚未扫完
 *   ③ aud_bus_ready 允许线: 读者空闲 && 扫描已完成(播放器起读的门槛)
 *   ②③ 原是 bmp_read.reader_ready 在存储子系统内的最后两处组合消费 ——
 *   **A2b(2026-09-18) 起寄存一拍输出**。背景: A2 纯收编件(54_a2_01 构建01)板级
 *   自动轮播计数段复发 2×(15 格→30 格, PRD=03000/0397x/045x1 交替 = 触发间隔
 *   被拉长装载段量级), A1 同码同卡正常、A2 仅布局重掷(seed2) ⇒ 案例13/52-S1
 *   同族"布局敏感组合允许线打折"。处方 = 15 卡定式原文"组合引线当使能/允许
 *   = 高危形状, 一律先寄存一拍" —— 至此 reader_ready 的组合消费全部收口
 *   (控制层三根门控 51-F2 已寄存, 本模块两根允许线 A2b 寄存); busy=～reader_ready
 *   直通口为功能契约(转场/提交/报数)仍不寄存(51-F2 注释口径不变)。
 *   晚一拍影响面: wav_scan.start 晚 1 拍(枚举秒级动作, 无感); wsp.bus_ready
 *   晚 1 拍(wsp 有 2048x32 环形缓冲, 20ns 无感)。
 * ---------------- 扩展契约(加第四消费者的唯一改动点) ----------------
 * 新总线主设备: 加一组 {req, addr} 输入 + 在两段 mux 里插一级优先级 +
 * 按需加允许线; 独占窗口协议不变 —— 响应线(sd_sec_read_data/_valid/_end)
 * 由 sd_card_top 广播给全体主设备, 互斥靠各主设备的 busy 电平窗口
 * (wav_scan.v 文件头同款约定)。扇区为原子窗口(512B, 不可抢占)。
 * ---------------- 54-A6-S1: 第 4 主设备 fss 已按此契约接入 ----------------
 * fat32_volume_scanner(只观测不消费): 优先级 scan > audio > **fss** > bmp ——
 * fss 必须压在 bmp 之上: mux 是逐拍组合, 若放 bmp 之下, bmp 的扇区请求会在
 * fss 扇区中途抢走总线(响应线广播 = fss 会吃到 bmp 的数据 = 走查串台)。
 * fss 独占窗口的闭合 = sd_card_bmp 把 fss_busy 并进 scan_busy 出口, 控制层
 * 照 wav_scan 的既有时序门控暂停轮播(wsp 侧由 aud_bus_ready 让路)。
 * fss_start 允许线(一次性): WAV 扫完 && 读者空闲 && 音频未起 && 尚未收口过;
 * !sd_init_done 重置一次性条件(换卡/驱动重初始化后允许重扫)。
 * ---------------- 54-A6-S2: fss_start 改"开机首扫"语义 ----------------
 * S2 起 bmp_read 的枚举依赖 fss 条目表(自带挂载/目录走查已删) —— 依赖链 =
 * bmp 等表 <- fss 扫描 <- (不能等 wav, wav 的 BPB 又来自 fss)。S1 的
 * "scan_done 后放行"会开机死锁, 改为: SD 初始化完成后立即首扫, 条件 =
 * sd_init_done && !fss_ran && !aud_busy && (reader_ready || bmp_enum_wait)。
 * bmp_enum_wait = bmp_read 停在等表态(开机/重初始化后必然) —— 它替代
 * reader_ready 作为"bmp 未在装载窗"的判据(等表时 reader_ready=0 但无总线活动)。
 * 换卡重初始化后: bmp/wav/fss 全部被 !sd_init_done 打回初始态, fss 重扫 ->
 * bmp 重枚举 -> 首图 -> wav 重扫, 顺序与开机一致。
 * ---------------- 历史锚点(自 sd_card_bmp 迁入) ----------------
 * 38 D09-S1: mux 从 2 路(scan/bmp)扩为 3 路, 三条音频相关改动全部以 aud_busy
 *   为条件 => 不播放时与 36 基线逐位同构(风险控制的核心)。
 *********************************************************************/
module sd_read_arbiter(
    input  wire        clk,             // sd_card_clk(与被允许的四个主设备同域)
    input  wire        rst,             // 高有效, 接 ~rst_sd_n
    // 允许线输入
    input  wire        sd_init_done,    // SD 卡初始化完成(sd_card_top)
    input  wire        reader_ready,    // bmp_read 空闲(=ready, 组合口)
    input  wire        scan_done,       // wav_scan 完成标志
    input  wire        bmp_enum_wait,   // 54-A6-S2: bmp_read 停在等表态(开机首扫放行判据)
    // 三路主设备读请求
    input  wire        scan_busy,       // wav_scan 独占窗口电平
    input  wire        scan_sd_read,
    input  wire [31:0] scan_sd_addr,
    input  wire        aud_busy,        // wav_stream_player 独占窗口电平
    input  wire        aud_sd_read,
    input  wire [31:0] aud_sd_addr,
    input  wire        bmp_sd_read,
    input  wire [31:0] bmp_sd_addr,
    // 54-A6-S1: 第 4 主设备 fss(fat32_volume_scanner, 只观测不消费)
    input  wire        fss_busy,        // fss 独占窗口电平(挂载+目录走查)
    input  wire        fss_sd_read,
    input  wire [31:0] fss_sd_addr,
    input  wire        fss_tbl_done,    // fss 收口(tbl_done) = 一次性允许的熄火条件
    // 收编后的允许线(A2b 起寄存一拍输出 —— 15 卡定式, 见文件头)
    output reg         scan_start,
    output reg         aud_bus_ready,
    // 54-A6-S1: fss 一次性允许线(寄存一拍, 同款定式)
    output reg         fss_start,
    // mux 后的总线(纯组合, 逐拍等价)
    output wire        sd_sec_read,
    output wire [31:0] sd_sec_read_addr
);
    reg fss_ran;   // 54-A6-S1: fss 已收口过(一次性扫描); !sd_init_done 重置

    // A2b: 允许线寄存一拍 —— reader_ready(sd_init_done/scan_done 同理)是组合
    // 译码引线, 直连消费在布局扰动下会打折(计数段 2× 家族, 三次板级实录)。
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            scan_start    <= 1'b0;
            aud_bus_ready <= 1'b0;
            fss_start     <= 1'b0;
            fss_ran       <= 1'b0;
        end else begin
            scan_start    <= sd_init_done && reader_ready && !scan_done;
            // A6-S1: fss 独占窗口内音频让路(≤~150ms, wsp 环形缓冲无感)
            aud_bus_ready <= reader_ready && scan_done && !fss_busy;
            if (!sd_init_done)     fss_ran <= 1'b0;   // 换卡/重初始化后可重扫
            else if (fss_tbl_done) fss_ran <= 1'b1;
            // A6-S2: 开机首扫语义 —— init 后立即放行(等表/空闲均可, 音频未起);
            // 见文件头"S2 首扫"节(S1 的 scan_done 条件会死锁, 已废)
            fss_start    <= sd_init_done && !fss_ran && !aud_busy
                            && (reader_ready || bmp_enum_wait);
        end
    end

    // A6-S1: fss 压 bmp 之上(见文件头: 放 bmp 之下会被扇区级抢占串台)
    assign sd_sec_read      = scan_busy ? scan_sd_read :
                              (aud_busy ? aud_sd_read :
                              (fss_busy ? fss_sd_read : bmp_sd_read));
    assign sd_sec_read_addr = scan_busy ? scan_sd_addr :
                              (aud_busy ? aud_sd_addr :
                              (fss_busy ? fss_sd_addr : bmp_sd_addr));
endmodule

/*********************************************************************
 * sd_sector_service -- 扇区服务层(58-S1, 方案卡 §二 S1"只加不动")
 * 位置(实例化): sd_card_bmp 内 u_arb 与 u_sd 之间 —— 仲裁器输出的
 *   req/addr 本就是纯组合单读者请求 = 讲义 sector_req 语义, 本层**组合直通**
 *   到驱动, 既有四消费者(wav_scan/wsp/fss/bmp_read)的 req/addr 路径逐位不变,
 *   响应广播线也原样保留(四消费者不迁, 仍吃 u_sd 原始线)。
 *
 * 契约四条(方案卡 §三 S1 写死, 任何消费者接入前先对契约评审):
 *  1. sector_valid/byte/done = u_sd 广播线直通(沿用我方既有契约);
 *     sector_byte_index 由本层统一计数 0..511, **只对当前获准者有意义,
 *     非获准者必须忽略**(独占窗口协议见 sd_read_arbiter 文件头)。
 *  2. sector_busy = 本层"在飞"全局电平(req 电平 | 已见请求未收口),
 *     **禁止消费者用于仲裁** —— 仲裁始终 = arbiter 优先级 + 各主设备独占窗口。
 *  3. sector_error 不固定 0, 由本层合成(讲义固定 0 会让 ERR_SECTOR 成死代码):
 *     (a) 请求在飞时 !sd_init_done  (b) 在飞超 WD_LIMIT 拍无 read_end
 *     两种都置 SE_ERR_SECTOR=0x10(讲义语义)。★ 0x10 与 error_collect
 *     ev_code 0x10=SD_REINIT 撞号 —— S3《错误码占用表》必须重编映射行,
 *     **本码禁直通 error_collect**。电平语义: 置位保持到回到空闲且 init 恢复。
 *     本层只置码不复位驱动(既有消费者的看门狗/恢复环照旧先行)。
 *  4. req/addr 组合直通, **不做地址锁存**(锁存改变既有路径时序, 等价也要证明)。
 *
 * 附注(58-S0 预演账 §三): 讲义 streamer 的 sector_req 是 1 拍脉冲, 而本设计
 *   驱动契约 = 请求**保持到收口**(四消费者全同款) —— streamer 接入(58-S3)时
 *   必须改写为保持式发起, 本层不代持(直通原则)。
 * S1 态契约口在整机内暂无消费者(悬空, TD 剪除 = 零贡献, 以 rtl.area SHA
 *   对比取证); 58-S3 streamer 接入后转正。单元证据 = sim/tb_sector_service.v。
 *********************************************************************/
module sd_sector_service #(
    parameter [26:0] WD_LIMIT = 27'd100_000_000   // 2s @50MHz 看门狗上界(与全工程口径同)
)(
    input  wire        clk,
    input  wire        rst,                 // 高有效(与存储域同)
    // ---- arbiter 侧(组合直通, 契约④) ----
    input  wire        arb_req,
    input  wire [31:0] arb_addr,
    output wire        sd_sec_read,
    output wire [31:0] sd_sec_read_addr,
    // ---- sd_card_top 侧 ----
    input  wire        sd_init_done,
    input  wire        sd_sec_read_data_valid,
    input  wire [7:0]  sd_sec_read_data,
    input  wire        sd_sec_read_end,
    // ---- 扇区服务契约(新增读者专用) ----
    output wire        sector_valid,
    output wire [7:0]  sector_byte,
    output wire        sector_done,
    output wire [8:0]  sector_byte_index,
    output wire        sector_busy,
    output wire [7:0]  sector_error
);
    localparam [7:0] SE_ERR_SECTOR = 8'h10;   // 见文件头★: S3 占用表重编, 禁直通 error_collect

    // 契约④: req/addr 直通(本层在这条路径上零逻辑)
    assign sd_sec_read      = arb_req;
    assign sd_sec_read_addr = arb_addr;
    // 契约1(前半): 响应线直通广播
    assign sector_valid     = sd_sec_read_data_valid;
    assign sector_byte      = sd_sec_read_data;
    assign sector_done      = sd_sec_read_end;

    // 契约1(后半): 字节序号统一计数 0..511(与 sector_valid 同拍 = 当前字节序号)
    reg  [8:0] bi_q;
    wire       bi_last = (bi_q == 9'd511);
    always @(posedge clk or posedge rst) begin
        if (rst)                                   bi_q <= 9'd0;
        else if (!sd_init_done || sd_sec_read_end) bi_q <= 9'd0;   // 收口/驱动重初始化即清
        else if (sd_sec_read_data_valid)           bi_q <= bi_last ? 9'd0 : bi_q + 9'd1;
    end
    assign sector_byte_index = bi_q;

    // 契约2: 在飞电平(请求拍起, 收口/重初始化落)
    reg  busy_q;
    wire in_flight = busy_q | arb_req;
    always @(posedge clk or posedge rst) begin
        if (rst)                                   busy_q <= 1'b0;
        else if (!sd_init_done || sd_sec_read_end) busy_q <= 1'b0;
        else if (arb_req)                          busy_q <= 1'b1;
    end
    assign sector_busy = in_flight;

    // 契约3: 看门狗 + error 合成(置码不复位驱动)
    reg  [26:0] wd_q;
    reg         err_q;
    wire        wd_hit = in_flight && (wd_q >= WD_LIMIT);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            wd_q <= 27'd0; err_q <= 1'b0;
        end else begin
            if (!in_flight || sd_sec_read_data_valid || sd_sec_read_end) wd_q <= 27'd0;
            else if (wd_q < WD_LIMIT)                                    wd_q <= wd_q + 27'd1;
            if (in_flight && (!sd_init_done || wd_hit)) err_q <= 1'b1;   // (a)/(b) 同码
            else if (!in_flight && sd_init_done)        err_q <= 1'b0;   // 空闲+init 恢复才清
        end
    end
    assign sector_error = err_q ? SE_ERR_SECTOR : 8'd0;
endmodule
