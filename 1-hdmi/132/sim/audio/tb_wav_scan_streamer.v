`timescale 1ns/1ps
/*********************************************************************
 * tb_wav_scan_streamer.v -- 58-S4 集成 TB: wav_scan 头扫描 <-> streamer 全链
 *
 * 被检链(与 sd_card_bmp 同构的最小栈):
 *   wav_scan(内嵌 wav_parse) -> fat32_file_streamer -> sd_sector_service
 *   -> mock SD 驱动(tb_fat32_scanner 同款时序 + 挂死/迟到收口模式)
 *   表口(tbl_*)由 TB 直接供表(枚举侧已由 FSS 组覆盖, 此处不重复)。
 *
 * 用例(方案卡 §二 S4 "1024B 窗口语义与 S_TRK_ADV 判定逐位保留" 的证据面):
 *   V1 常规扫卡   : 4 行表 = 合法44 / 坏采样率 / 短文件合法 / 垃圾内容
 *                   -> wav_count=2, t_base/t_words/t_skip 全部 == TB 独立期望
 *                   (期望由 TB 自建的 WAV 头布局直接计算, 不复用 RTL 逻辑)
 *   V2 驱动重初始化: 流中途 !sd_init_done -> 关窗+收口+可重扫, 结果同 V1
 *                   (streamer 58-S4 补口: 错误电平无 done 时的退出路径)
 *   V3 驱动挂死   : mock 停摆 -> 服务层看门狗(WD=2000)错误电平 -> streamer
 *                   0x22 收口跳曲 -> 迟到 end(真实驱动自身看门狗同款)后
 *                   后续曲继续 -> scan_done, 无死锁
 *   V4 空表       : tbl_count=0 -> 立即 scan_done, wav_count=0
 *   V5 表封顶     : 5 行 WAV(含 LIST 头变体) -> ent_count 封顶 4, 只扫 4 曲
 *   V6 真卡簇参数 : spc_shift=6(32KB/簇, Windows FAT32 大卡典型) — 58-S4 板级
 *                   判否根因(streamer 入口守卫 spc_shift>3 误杀真卡)的回归用例
 * 卡模型: spc_shift=3(4096B/簇) data_lba=100 fat_lba=32, FAT 由 TB 直写。
 * 判据口径: !== 抓 X; FAIL 计数 + TEST_PASS/TEST_FAIL。
 *********************************************************************/
module tb_wav_scan_streamer;
    reg  clk = 0, rst = 1;
    always #10 clk = ~clk;

    integer errors = 0;
    integer w;

    // ---- 表口(TB 直接供表) ----
    reg         tbl_done = 1'b1;
    reg  [4:0]  tbl_count = 5'd0;
    wire [4:0]  tbl_addr;
    reg [127:0] rows [0:15];
    reg  [4:0]  rows_n = 5'd0;
    wire [127:0] tbl_rdata;
    assign tbl_rdata = (tbl_addr < rows_n) ? rows[tbl_addr] : 128'd0;

    // ---- BPB 直通(spc_sh 可变: V6 用真卡典型 32KB 簇; 卡模型同源) ----
    localparam [31:0] DATA_LBA = 32'd100;
    localparam [31:0] FAT_LBA  = 32'd32;
    reg  [2:0]  spc_sh = 3'd3;
    integer     clust_sect = 8;      // 1<<spc_sh, 生成器寻址用

    // ---- DUT 链互连 ----
    reg         sd_init_done = 1'b0;
    reg         start = 1'b0;
    wire        ws_busy, ws_done;
    wire        ws_start2, ws_abort2, fs_valid2, fs_done2, fs_busy2, str_req2;
    wire [31:0] ws_clus2, ws_size2, str_lba2;
    wire [7:0]  fs_byte2;
    wire        svc_valid2, svc_done2, svc_busy2;
    wire [7:0]  svc_byte2, svc_err2;
    wire [8:0]  svc_bidx2;
    // mock SD 信号(先声明后用; sd_end = 迟到收口脉冲)
    reg        sd_valid = 0;
    reg [7:0]  sd_byte = 8'h00;
    reg        end_q = 0;
    reg        stall_arm = 0;
    integer    stall_wait = 0;
    reg [9:0]  bi_r = 0;
    reg        busy = 0;
    reg [31:0] cur = 0;
    reg [31:0] cur_lba;
    localparam integer LATE_END = 3000;   // 迟到收口时刻 > 服务层 WD(2000)
    wire       sd_end = end_q || (bi_r == 10'd512);   // 正常末字节下一拍 + 迟到收口脉冲
    wire [2:0]  wav_count;
    wire [31:0] t_base0,t_base1,t_base2,t_base3;
    wire [31:0] t_words0,t_words1,t_words2,t_words3;
    wire [8:0]  t_skip0,t_skip1,t_skip2,t_skip3;

    wav_scan u_ws(
        .clk(clk), .rst(rst), .start(start), .sd_init_done(sd_init_done),
        .scan_busy(ws_busy),
        .bpb_data_lba(DATA_LBA), .bpb_spc_shift(spc_sh),
        .ws_start(ws_start2), .ws_cluster(ws_clus2),
        .ws_size(ws_size2), .ws_abort(ws_abort2),
        .fs_valid(fs_valid2), .fs_byte(fs_byte2),
        .fs_done(fs_done2), .fs_busy(fs_busy2),
        .tbl_done(tbl_done), .tbl_count(tbl_count),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata), .tbl_tid(3'd4),
        .wav_count(wav_count),
        .t_base0(t_base0), .t_base1(t_base1), .t_base2(t_base2), .t_base3(t_base3),
        .t_words0(t_words0), .t_words1(t_words1), .t_words2(t_words2), .t_words3(t_words3),
        .t_skip0(t_skip0), .t_skip1(t_skip1), .t_skip2(t_skip2), .t_skip3(t_skip3),
        .scan_done(ws_done));

    fat32_file_streamer u_str(
        .clk(clk), .rst(rst),
        .file_start(ws_start2), .first_cluster(ws_clus2),
        .file_size(ws_size2), .file_abort(ws_abort2),
        .spc_shift(spc_sh), .fat_lba(FAT_LBA), .data_lba(DATA_LBA),
        .sector_busy(svc_busy2), .sector_req(str_req2), .sector_lba(str_lba2),
        .sector_valid(svc_valid2), .sector_byte(svc_byte2), .sector_done(svc_done2),
        .sector_byte_index(svc_bidx2), .sector_error(svc_err2),
        .file_busy(fs_busy2), .file_done(fs_done2), .file_valid(fs_valid2),
        .file_byte(fs_byte2), .file_byte_offset(), .fs_error());

    // ---- 总线 mux(照 sd_card_bmp/u_arb: wav 窗口门控 streamer 请求) ----
    wire        bus_read = ws_busy ? str_req2 : 1'b0;
    wire [31:0] bus_addr = ws_busy ? str_lba2 : 32'd0;
    wire        drv_read;
    wire [31:0] drv_addr;
    // WD_LIMIT=2000: V3 挂死用例不等真实 2s(正常扇区 <1000 拍完成, 不误伤)
    sd_sector_service #(.WD_LIMIT(27'd2000)) u_svc(
        .clk(clk), .rst(rst),
        .arb_req(bus_read), .arb_addr(bus_addr),
        .sd_sec_read(drv_read), .sd_sec_read_addr(drv_addr),
        .sd_init_done(sd_init_done),
        .sd_sec_read_data_valid(sd_valid), .sd_sec_read_data(sd_byte),
        .sd_sec_read_end(sd_end),
        .sector_valid(svc_valid2), .sector_byte(svc_byte2), .sector_done(svc_done2),
        .sector_byte_index(svc_bidx2), .sector_busy(svc_busy2),
        .sector_error(svc_err2));

    // ---- mock SD 驱动(tb_fat32_scanner 同款 + 挂死/迟到收口) ----
    // (信号声明提前到 DUT 互连块, 防隐式线网冲突)
    reg  [7:0] mem [0:262143];
    always @(posedge clk or posedge rst) begin
        if (rst || !sd_init_done) begin
            busy <= 0; sd_valid <= 0; bi_r <= 0; end_q <= 0; stall_wait <= 0;
        end else begin
            sd_valid <= 0;
            end_q    <= 0;
            if (!busy) begin
                if (drv_read && !stall_arm) begin
                    busy <= 1; cur <= drv_addr; bi_r <= 0;
                end
            end else if (bi_r < 512) begin
                sd_byte  <= mem[cur*32'd512 + bi_r];
                sd_valid <= 1;
                bi_r     <= bi_r + 1;
            end else begin
                busy <= 0; bi_r <= 0;
            end
            // 挂死模拟: 使能期间不受理任何请求, 计满发迟到 end
            // (真实驱动 = 自身看门狗 S_ERR 中止路径, 总会收口; 见 E 用例口径)
            if (stall_arm) begin
                if (stall_wait < LATE_END) stall_wait <= stall_wait + 1;
                else begin end_q <= 1; stall_arm <= 0; stall_wait <= 0; end
            end
        end
    end

    // ---- WAV 头生成(TB 自建; 期望偏移同步产出, 独立于 RTL) ----
    integer hb_off;                 // 生成的字节游标
    integer hb_data_off;            // data 载荷首字节偏移(TB 期望)
    task hb_byte; input [7:0] b;
        begin
            mem[cur_lba*512 + hb_off] = b;
            hb_off = hb_off + 1;
        end
    endtask
    // Verilog 字符串字面量首字符在 MSB, 逐字节按大端取(字符串只作可读字面量,
    // 解析器按字节流校验, 与块内 LE 数值字段无关)
    task hb_str; input [31:0] s;
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1) hb_byte(s >> (8*(3-i)));
        end
    endtask
    task hb_w16; input [15:0] v;
        begin
            hb_byte(v[7:0]); hb_byte(v[15:8]);
        end
    endtask
    task hb_w32; input [31:0] v;
        begin
            hb_byte(v[7:0]); hb_byte(v[15:8]); hb_byte(v[23:16]); hb_byte(v[31:24]);
        end
    endtask
    // 生成一个 WAV 头到簇 c 的首扇区; list_len>0 时在 fmt 后插 LIST 块
    // (list_len 为载荷字节数); 返回 data_off 到 hb_data_off
    task build_wav; input [31:0] c; input rate_ok; input integer list_len;
        integer i;
        reg [31:0] riff_sz;
        begin
            cur_lba = DATA_LBA + (c - 2)*clust_sect;
            hb_off = 0;
            riff_sz = 36 + 100;                 // 不被解析器校验, 任意正值
            hb_str("RIFF"); hb_w32(riff_sz); hb_str("WAVE");
            hb_str("fmt "); hb_w32(32'd16);
            hb_w16(16'd1);                      // PCM (tag)
            hb_w16(16'd2);                      // 2ch
            hb_w32(rate_ok ? 32'd48000 : 32'd44100);
            hb_w32(32'd192000);                 // byte rate (canonical 顺序:
            hb_w16(16'd4);                      //  byterate 在前, align 次之,
            hb_w16(16'd16);                     //  bits 最后 = 解析器 14,15 字节)
            if (list_len > 0) begin
                hb_str("LIST"); hb_w32(list_len);
                for (i = 0; i < list_len; i = i + 1) hb_byte(8'h41);
                if (list_len & 1) hb_byte(8'h00);   // 奇数块填充
            end
            hb_str("data"); hb_w32(32'd100);
            hb_data_off = hb_off;
            for (i = 0; i < 64; i = i + 1) hb_byte((i*11 + 7) & 255);  // 数据样例
        end
    endtask
    // 垃圾内容(非 RIFF)
    task build_garbage; input [31:0] c;
        integer i;
        begin
            cur_lba = DATA_LBA + (c - 2)*clust_sect;
            for (i = 0; i < 512; i = i + 1) mem[cur_lba*512 + i] = (i*13 + 5) & 255;
        end
    endtask
    task fat_wr; input [31:0] c; input [31:0] v;
        begin
            mem[FAT_LBA*512 + c*4 + 0] = v[7:0];
            mem[FAT_LBA*512 + c*4 + 1] = v[15:8];
            mem[FAT_LBA*512 + c*4 + 2] = v[23:16];
            mem[FAT_LBA*512 + c*4 + 3] = v[31:24];
        end
    endtask
    task set_row; input integer i; input [31:0] clus; input [31:0] size;
        begin
            rows[i] = {size, clus, 8'h20, 24'h574156, 32'h415AAAA1};  // attr=存档 ext=WAV
            if (i >= rows_n) rows_n = i + 1;
        end
    endtask

    // ---- 检查助手 ----
    task chk; input [255:0] tag; input [31:0] exp, got;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%h exp=%h (t=%0t)", tag, got, exp, $time);
            end else begin
                $display("OK   %0s = %h (t=%0t)", tag, got, $time);
            end
        end
    endtask
    // 场景复位: 短暂拉低 sd_init_done(与真实换卡恢复同形, 清 scan_done/
    // wav_scan 状态/streamer), 不用 rst 以覆盖"运行中复位"以外的路径
    task init_reset;
        begin
            sd_init_done = 0;
            repeat (6) @(posedge clk);
            sd_init_done = 1;
            repeat (4) @(posedge clk);
        end
    endtask

    task wait_scan_done; input integer maxc;
        begin
            w = 0;
            while (!ws_done && w < maxc) begin @(posedge clk); w = w + 1; end
            if (!ws_done) begin
                errors = errors + 1;
                $display("FAIL scan-done timeout (busy=%b str_busy=%b)", ws_busy, fs_busy2);
            end
        end
    endtask

    // ---- 卡内容(一次构建, 各场景复用) ----
    localparam [31:0] E_A1   = 32'd2;    // 合法44, 2 簇
    localparam [31:0] E_BAD  = 32'd7;    // 坏采样率
    localparam [31:0] E_SHRT = 32'd5;    // 短文件合法(300B)
    localparam [31:0] E_GARB = 32'd9;    // 垃圾内容
    localparam [31:0] E_LIST = 32'd25;   // LIST 头变体
    localparam [31:0] E_V5   = 32'd20;   // V5 合法44(2 簇)
    localparam [31:0] E_V5S  = 32'd32;   // V5 短文件
    integer expA1_off, expLIST_off, expV5_off, expV5L_off;
    reg [31:0] exp_v1_base0, exp_v1_words0, exp_v1_base1, exp_v1_words1;
    reg [31:0] exp_v5_base0, exp_v5_words0, exp_v5_base1, exp_v5_words1;

    initial begin
        $display("=== tb_wav_scan_streamer start (58-S4) ===");
        for (w = 0; w < 262144; w = w + 1) mem[w] = 8'h00;
        // FAT
        fat_wr(E_A1,   E_A1+1);  fat_wr(E_A1+1, 32'h0ffffff8);
        fat_wr(E_BAD,  32'h0ffffff8);
        fat_wr(E_SHRT, 32'h0ffffff8);
        fat_wr(E_GARB, 32'h0ffffff8);
        fat_wr(E_LIST, 32'h0ffffff8);
        fat_wr(E_V5,   E_V5+1);  fat_wr(E_V5+1, 32'h0ffffff8);
        fat_wr(E_V5S,  32'h0ffffff8);
        // 文件内容 + TB 期望偏移
        build_wav(E_A1,   1'b1, 0);     expA1_off   = hb_data_off;   // 44
        build_wav(E_BAD,  1'b0, 0);
        build_wav(E_SHRT, 1'b1, 0);
        build_garbage(E_GARB);
        build_wav(E_LIST, 1'b1, 26);    expLIST_off = hb_data_off;
        build_wav(E_V5,   1'b1, 0);     expV5_off   = hb_data_off;
        build_wav(E_V5S,  1'b1, 0);
        // V1/V2 期望: A1 -> slot0, SHRT -> slot1
        exp_v1_base0  = DATA_LBA + ((E_A1-2)*8)   + (expA1_off >> 9);
        exp_v1_words0 = (32'd5000 - expA1_off) >> 2;
        exp_v1_base1  = DATA_LBA + ((E_SHRT-2)*8) + (expA1_off >> 9);
        exp_v1_words1 = (32'd300 - expA1_off) >> 2;
        // V5 期望: V5(6000B) -> slot0, LIST(800B) -> slot1
        exp_v5_base0  = DATA_LBA + ((E_V5-2)*8)   + (expV5_off >> 9);
        exp_v5_words0 = (32'd6000 - expV5_off) >> 2;
        exp_v5_base1  = DATA_LBA + ((E_LIST-2)*8) + (expLIST_off >> 9);
        exp_v5_words1 = (32'd800 - expLIST_off) >> 2;

        repeat (4) @(posedge clk);
        rst = 0; sd_init_done = 1;
        repeat (2) @(posedge clk);

        // ============ V1 常规扫卡 ============
        $display("--- V1 normal scan ---");
        rows_n = 0;
        set_row(0, E_A1,   32'd5000);
        set_row(1, E_BAD,  32'd2000);
        set_row(2, E_SHRT, 32'd300);
        set_row(3, E_GARB, 32'd1000);
        tbl_count = 5'd4;
        start = 1;
        wait_scan_done(200000);
        chk("V1-count",    32'd2, {29'd0, wav_count});
        chk("V1-base0",    exp_v1_base0,  t_base0);
        chk("V1-words0",   exp_v1_words0, t_words0);
        chk("V1-skip0",    32'd44,        {23'd0, t_skip0});
        chk("V1-base1",    exp_v1_base1,  t_base1);
        chk("V1-words1",   exp_v1_words1, t_words1);
        chk("V1-skip1",    32'd44,        {23'd0, t_skip1});
        chk("V1-busy-off", 32'h0, ws_busy);
        start = 0;

        // ============ V2 驱动重初始化(流中途) ============
        $display("--- V2 driver reinit mid-scan ---");
        init_reset;
        tbl_count = 5'd4;
        start = 1;
        w = 0;
        while (!fs_busy2 && w < 200000) begin @(posedge clk); w = w + 1; end
        if (!fs_busy2) begin errors = errors + 1; $display("FAIL V2-never-started"); end
        repeat (20) @(posedge clk);         // 流中途
        sd_init_done = 0;
        repeat (10) @(posedge clk);
        chk("V2-busy-off",  32'h0, ws_busy);     // 窗关
        chk("V2-str-idle",  32'h0, fs_busy2);    // streamer 收口(补口路径)
        chk("V2-done-clr",  32'h0, ws_done);
        sd_init_done = 1;
        repeat (20) @(posedge clk);              // start 仍 1 -> 自动重扫
        wait_scan_done(200000);
        chk("V2-count",    32'd2, {29'd0, wav_count});
        chk("V2-base0",    exp_v1_base0,  t_base0);
        chk("V2-words1",   exp_v1_words1, t_words1);
        start = 0;

        // ============ V3 驱动挂死(服务层看门狗 + 迟到收口) ============
        $display("--- V3 driver stall (svc watchdog -> skip, no deadlock) ---");
        init_reset;
        rows_n = 0;
        set_row(0, E_A1,   32'd5000);
        set_row(1, E_BAD,  32'd2000);
        set_row(2, E_SHRT, 32'd300);
        tbl_count = 5'd3;
        stall_arm = 1;
        start = 1;
        wait_scan_done(400000);
        chk("V3-count",    32'd1, {29'd0, wav_count});   // A1 挂死跳过, 剩 SHRT
        chk("V3-base0",    exp_v1_base1,  t_base0);
        chk("V3-words0",   exp_v1_words1, t_words0);
        chk("V3-busy-off", 32'h0, ws_busy);
        chk("V3-str-idle", 32'h0, fs_busy2);
        start = 0;

        // ============ V4 空表 ============
        $display("--- V4 empty table ---");
        init_reset;
        tbl_count = 5'd0; rows_n = 0;
        start = 1;
        wait_scan_done(10000);
        chk("V4-count", 32'd0, {29'd0, wav_count});
        chk("V4-busy-off", 32'h0, ws_busy);
        start = 0;

        // ============ V5 表封顶(4 曲上限 + LIST 头变体) ============
        $display("--- V5 table cap 4 (LIST header variant) ---");
        init_reset;
        rows_n = 0;
        set_row(0, E_V5,   32'd6000);
        set_row(1, E_LIST, 32'd800);
        set_row(2, E_BAD,  32'd2000);
        set_row(3, E_GARB, 32'd1000);
        set_row(4, E_V5S,  32'd300);              // 第 5 行: 不得被扫到
        tbl_count = 5'd5;
        start = 1;
        wait_scan_done(300000);
        chk("V5-count",    32'd2, {29'd0, wav_count});
        chk("V5-base0",    exp_v5_base0,  t_base0);
        chk("V5-words0",   exp_v5_words0, t_words0);
        chk("V5-skip0",    32'd44,        {23'd0, t_skip0});
        chk("V5-base1",    exp_v5_base1,  t_base1);
        chk("V5-words1",   exp_v5_words1, t_words1);
        chk("V5-skip1",    expLIST_off[8:0], {23'd0, t_skip1});
        chk("V5-busy-off", 32'h0, ws_busy);
        start = 0;

        // ============ V6 真卡簇参数(spc_shift=6 = 32KB/簇) ============
        // ★58-S4 板级判否教训: streamer 入口守卫原为 spc_shift>3 把真卡
        // 8/16/32KB 簇全判 CLOOB => wav_count=0; TB 卡此前全用 shift3 漏检
        $display("--- V6 real-card cluster size (spc_shift=6, 32KB/cluster) ---");
        init_reset;
        spc_sh = 3'd6; clust_sect = 64;
        rows_n = 0;
        set_row(0, 32'd2, 32'd5000);            // 单簇合法(5000 < 32KB)
        set_row(1, 32'd3, 32'd300);             // 单簇短文件合法
        tbl_count = 5'd2;
        fat_wr(32'd2, 32'h0ffffff8);
        fat_wr(32'd3, 32'h0ffffff8);
        build_wav(32'd2, 1'b1, 0);
        build_wav(32'd3, 1'b1, 0);
        start = 1;
        wait_scan_done(200000);
        chk("V6-count",    32'd2, {29'd0, wav_count});
        chk("V6-base0",    DATA_LBA,              t_base0);
        chk("V6-words0",   (32'd5000 - expA1_off) >> 2, t_words0);
        chk("V6-skip0",    32'd44,                {23'd0, t_skip0});
        chk("V6-base1",    DATA_LBA + 32'd64,     t_base1);
        chk("V6-words1",   (32'd300 - expA1_off) >> 2,  t_words1);
        chk("V6-skip1",    32'd44,                {23'd0, t_skip1});
        chk("V6-busy-off", 32'h0, ws_busy);
        start = 0;
        spc_sh = 3'd3; clust_sect = 8;

        if (errors == 0) $display("TEST_PASS tb_wav_scan_streamer all_checks");
        else             $display("TEST_FAIL tb_wav_scan_streamer errors=%0d", errors);
        $finish;
    end

    initial begin
        #40_000_000;
        $display("TEST_FAIL tb_wav_scan_streamer TIMEOUT ws_busy=%b str_busy=%b",
                 ws_busy, fs_busy2);
        $finish;
    end
endmodule
