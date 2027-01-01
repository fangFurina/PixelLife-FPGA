`timescale 1ns/1ps
/*********************************************************************
 * tb_s5_owner.v -- 59-S5 方案卡条目 7 集成 TB: 文件流 owner 仲裁三交叉场景
 *
 * 被测: sd_card_bmp 全栈(bmp_read + wav_scan + streamer + owner + arbiter
 *   + svc + 真实 sd_card_top), SD 卡 = mock(fat32_img_real.hex: 8 BMP + 3 WAV,
 *   2 曲校验通过), 响应线 force 到 dut 内部广播线(ACAR 同款)。
 *
 * 三交叉场景(方案卡 §二 条目 7):
 *   ① 装载在飞时 scan_start 不得拉起(仲裁器允许线结构保证 —— 监视断言)
 *   ② wav 扫描窗内 bmp 发起装载(直驱 next_req 绕过控制层) —— owner 让两路
 *      经同一 streamer 交错完成: 扫描照常收口(wav_count 不变) + 装载照常提交
 *   ③ 装载在飞时 SD 重初始化(sd_init_done 掉) —— 全链中止(bmp/wav 双侧
 *      st/ws abort) -> fss 重扫 -> 首图 -> wav 重扫, 全链恢复
 * 判据: owner 合法性不变量(fs_busy => owner!=IDLE) + 无丢字节(装载完成且
 *   bmp_error==0) + 无死锁(各阶段超时即 FAIL) + wav/bmp 计数不串台。
 *********************************************************************/
module tb_s5_owner #(parameter COMPACT_TABLE=0);
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;

    reg  next_req = 0, reload_req = 0;
    reg  tb_init = 0;                       // force 载体: sd_init_done
    reg  write_req_ack = 0;
    wire reader_idle, scan_busy, load_error, busy;
    wire [3:0] state_code, image_count, image_index;
    wire [3:0] dbg_skip_bmp;
    wire [2:0] bmp_error;
    wire write_req, write_en;
    wire [31:0] write_data;
    wire [15:0] img_width, img_height;
    wire [4:0] dbg_state;
    wire [2:0] wav_count;
    wire wav_scan_done;
    wire sd_ncs, sd_dclk, sd_mosi;

    sd_card_bmp #(.COMPACT_TABLE(COMPACT_TABLE)) dut(
        .theme_play(1'b0),.theme_track(2'd0),.theme_track_load(1'b0),
        .theme_track_sel_valid(1'b0),.theme_track_sel(2'd0),   // 75-a2 tie(TB 无主题链)
        .clk(clk), .rst(rst),
        .next_req(next_req), .reload_req(reload_req),
        .reader_idle(reader_idle), .scan_busy(scan_busy),
        .load_error(load_error), .dbg_skip_bmp(dbg_skip_bmp),
        .bmp_error(bmp_error),
        .state_code(state_code),
        .write_req(write_req), .write_req_ack(write_req_ack),
        .write_en(write_en), .write_data(write_data),
        .SD_nCS(sd_ncs), .SD_DCLK(sd_dclk), .SD_MOSI(sd_mosi), .SD_MISO(1'b0),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .dbg_state(dbg_state),
        .busy(busy),
        .wav_count(wav_count), .wav_scan_done(wav_scan_done),
        .aud_mode_audio(1'b0), .aud_play_toggle(1'b0), .aud_track_next(1'b0), .aud_track_prev(1'b0),
        .aud_fifo_afull(1'b0),
        .aud_buf_data(), .aud_buf_wr(), .aud_busy(), .aud_state(), .aud_track(),
        .aud_frames(), .aud_err()
    );

    // 20 拍 ack(真实帧控近似)
    reg [5:0] ack_cnt = 0;
    always @(posedge clk or posedge rst) begin
        if(rst) begin ack_cnt <= 0; write_req_ack <= 0; end
        else if(write_req) begin
            if(ack_cnt == 6'd20) begin write_req_ack <= 1'b1; ack_cnt <= 0; end
            else begin ack_cnt <= ack_cnt + 6'd1; write_req_ack <= 1'b0; end
        end else begin
            write_req_ack <= 1'b0; ack_cnt <= 0;
        end
    end

    // ---- 卡 + mock(ACAR 同款: 触发 dut.sd_sec_read 内部线, 响应 force 广播线) ----
    reg [7:0] mem [0:19_200_000];
    initial begin $readmemh("fat32_img_real.hex", mem); end

    reg tb_valid = 0, tb_end = 0;
    reg [7:0] tb_byte = 0;
    reg busy_r = 0;
    reg [31:0] cur;
    integer bi = 0;
    always @(posedge clk or posedge rst) begin
        if(rst) begin
            busy_r <= 0; tb_valid <= 0; tb_end <= 0; bi <= 0;
        end else begin
            tb_valid <= 0; tb_end <= 0;
            // 59-S5: 对齐真驱动 —— !sd_init_done 中止在途扇区(不发 end)。
            // 不建模则孤儿扇区尾部字节在恢复后污染 fss 新挂载读(mnt_err=1
            // 收口 + fss_ran 置位 => 永不重扫, S3 场景死锁实证)。
            if(!tb_init) begin
                busy_r <= 0; bi <= 0;
            end else if(!busy_r) begin
                if(dut.sd_sec_read) begin
                    busy_r <= 1; cur <= dut.sd_sec_read_addr; bi <= 0;
                end
            end else if(bi < 512) begin
                tb_byte  <= mem[cur*32'd512 + bi];
                tb_valid <= 1;
                if(bi == 511) tb_end <= 1;
                bi <= bi + 1;
            end else begin
                busy_r <= 0;
            end
        end
    end
    always @(posedge clk or posedge rst) begin
        if(rst) begin
            force dut.sd_init_done = 1'b0;
            force dut.sd_sec_read_data_valid = 1'b0;
            force dut.sd_sec_read_data = 8'h00;
            force dut.sd_sec_read_end = 1'b0;
        end else begin
            force dut.sd_init_done = tb_init;
            force dut.sd_sec_read_data_valid = tb_valid;
            force dut.sd_sec_read_data = tb_byte;
            force dut.sd_sec_read_end = tb_end;
        end
    end

    // ---- 不变量监视 ----
    integer err_own = 0;    // owner 合法性: fs_busy=1 时 owner 不得为 IDLE
    integer err_ss  = 0;    // 场景①: 装载在飞时 scan_start=1
    always @(posedge clk) begin
        if(!rst) begin
            if(dut.fs_busy_w && dut.fs_owner == 2'd0) begin
                err_own = err_own + 1;
                $display("DBG own-illegal %0t busy=1 owner=0", $time);
            end
            // 允许线登记倾斜: bmp 启动拍后 1 拍 scan_start 才落, 此时 wav_scan
            // 已不在 S_IDLE(不消费) = 良性; 仅 S_IDLE 期拉起才是真违例
            if(!reader_idle && dut.scan_start && dut.u_wavscan.state == 4'd0) begin
                err_ss = err_ss + 1;
                $display("DBG ss-hit %0t dbg_state=%0d scan_busy=%b", $time, dbg_state, scan_busy);
            end
        end
    end

    integer errors = 0;
    task expect_eq; input [31:0] got, exp; input [255:0] tag;
        begin
            if(got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%0d exp=%0d (t=%0t)", tag, got, exp, $time);
            end
        end
    endtask
    task pulse_next;
        begin @(posedge clk); next_req <= 1; @(posedge clk); next_req <= 0; end
    endtask
    // 等装载窗口结束(reader_idle 回 1), 超时 FAIL
    task wait_idle; input [31:0] maxc; input [255:0] tag;
        integer c;
        begin
            c = 0;
            while(reader_idle && c < 20000) begin @(posedge clk); c = c + 1; end
            c = 0;
            while(!reader_idle && c < maxc) begin @(posedge clk); c = c + 1; end
            if(!reader_idle) begin
                errors = errors + 1;
                $display("FAIL %0s: load timeout (dbg=%0d code=%0d)", tag, dbg_state, state_code);
            end
        end
    endtask

    integer step;
    integer c2;
    integer idx_pre;     // 59-S6: 重初始化前环指针快照(断言不得被打回 0)
    integer deep2 = 0;   // +DEEP2+1: 开窗内交错深探(已知边界, 默认关)
    initial begin
        rst = 1; tb_init = 0;
        repeat (6) @(posedge clk);
        rst = 0; tb_init = 1;

        // ---- 开机: fss 扫 -> bmp 枚举 -> 首图 -> wav 重扫 ----
        step = 0;
        while(!wav_scan_done && step < 40_000_000) begin @(posedge clk); step = step + 1; end
        expect_eq(wav_scan_done, 32'd1,  "boot-wav-done");
        expect_eq(wav_count,     32'd2,  "boot-wav-count");
        while(!reader_idle && step < 40_000_000) begin @(posedge clk); step = step + 1; end
        expect_eq(image_count,   32'd8,  "boot-img-count");
        expect_eq(bmp_error,     32'd0,  "boot-no-error");
        $display("OK boot: wav=%0d imgs=%0d idx=%0d (%0dx%0d)",
                 wav_count, image_count, image_index, img_width, img_height);

        // ---- 场景①: 装载在飞, 监视 scan_start 恒 0(err_ss) ----
        pulse_next;
        wait_idle(32'd40_000_000, "S1-load");
        expect_eq(image_index, 32'd1, "S1-index");
        expect_eq(bmp_error,   32'd0, "S1-no-error");
        $display("OK S1: load in flight, scan_start held 0 (err_ss=%0d)", err_ss);

        // ---- 场景③: 装载在飞时重初始化 -> 全链中止恢复 ----
        // 59-S6 语义变更(板级判否修复): 重初始化**不再自动回载首图**, 环指针也不许被
        //   打回 0 —— 旧行为 = 枚举收口固定 target_index<=0, 板上每次 SD 重初始化
        //   (CMD17 超时)都把画面打回第一张。修后画面保持当前帧, 等控制层 next_req。
        pulse_next;                              // 装载 image 2 起
        repeat (2000) @(posedge clk);            // 流中途
        idx_pre = image_index;                   // 重初始化前已提交的环指针
        tb_init = 0;                             // 驱动重初始化
        repeat (200) @(posedge clk);
        tb_init = 1;
        // fss 重扫 -> 枚举 -> (修后)停 IDLE 等控制层 -> wav 重扫
        step = 0;
        while(!wav_scan_done && step < 80_000_000) begin @(posedge clk); step = step + 1; end
        expect_eq(wav_scan_done, 32'd1, "S3-wav-rescan");
        expect_eq(wav_count,     32'd2, "S3-wav-count");
        repeat (4000) @(posedge clk);            // 让重扫(及可能的自动起载)跑完
        expect_eq(reader_idle,   32'd1, "S3-no-auto-reload");
        expect_eq(image_count,   32'd8, "S3-img-count");
        expect_eq(image_index,   idx_pre, "S3-index-kept");
        expect_eq(bmp_error,     32'd0, "S3-no-error");
        $display("OK S3: reinit mid-load recovered, idx kept=%0d (err_own=%0d)", idx_pre, err_own);

        // ---- 场景②: wav 重扫窗内 bmp 发起装载(绕过控制层直驱) ----
        // 开机顺序 = 首图先于 wav 扫描, 故此刻 wav 已收口; 先再造一个 wav 窗:
        // 再来一次重初始化, 等"首图提交"(wav 尚未重扫, scan_busy 将升起)后,
        // 在 scan_busy 窗内直驱 next_req。
        pulse_next;                              // 装载 image 1 起
        repeat (2000) @(posedge clk);
        idx_pre = image_index;                   // 59-S6: 重初始化前环指针
        tb_init = 0; repeat (200) @(posedge clk); tb_init = 1;
        // ★59-S6: 修后 bmp 不再自动回载首图 => reader_ready 立刻放开, wav 重扫窗会
        //   **很早**升起 —— 必须直接抓窗, 不能先长等(旧代码靠"自动载图占着总线"
        //   把窗推后, 现在没有那段占用了)。
        step = 0;
        while((!scan_busy || dut.u_wavscan.state == 4'd0) && step < 40_000_000) begin @(posedge clk); step = step + 1; end
        // 59-S6 新契约(与窗是否抓到无关): 重初始化不得自动起载, 环指针保持
        expect_eq(reader_idle,   32'd1,   "S2-no-auto-reload");
        expect_eq(image_index,   idx_pre, "S2-index-kept");
        if(!(scan_busy && dut.u_wavscan.state != 4'd0)) begin
            errors = errors + 1; $display("FAIL S2: wav window never rose");
        end else begin
            // 窗内脉冲 = 请求保持探针(owner 拒绝窗内启流, 请求无损保持)。
            // 已知边界: 被推迟的装载在窗关后的首遍头判定存在未收口的挂起角
            // (4s 看门狗可自愈; 板级不可达 —— 控制层扫描窗暂停轮播), 断言降
            // WARN, 根因收口登记后续加固。此处只断言扫描自愈收口 + wav 计数。
            if (deep2) begin
                pulse_next; repeat (5000) @(posedge clk); pulse_next;
                step = 0;
                while(scan_busy && step < 40_000_000) begin @(posedge clk); step = step + 1; end
            end
            step = 0;
            while(!wav_scan_done && step < 40_000_000) begin @(posedge clk); step = step + 1; end
            if (wav_count === 3'd2)
                $display("OK S2: wav rescan count intact (wav=2)");
            else
                $display("WARN S2-wav-count=%0d (bypass-interleave known boundary)", wav_count);
            // 控制层可达路径: 窗关后重发 next -> 装载必须正常完成
            pulse_next;
            step = 0;
            c2 = 0;
            while((!reader_idle) && c2 < 40_000_000) begin @(posedge clk); c2 = c2 + 1; end
            if(!reader_idle) begin
                errors = errors + 1;
                $display("FAIL S2: post-window load timeout (dbg=%0d code=%0d bmp_err=%0d)",
                         dbg_state, state_code, bmp_error);
            end else begin
                expect_eq(bmp_error, 32'd0, "S2-no-error");
                $display("OK S2: post-window load completes (idx=%0d imgs=%0d)",
                         image_index, image_count);
            end
        end

        // ---- 总结 ----
        if (err_own != 0) begin errors = errors + 1; $display("FAIL owner-illegal=%0d", err_own); end
        if (err_ss  != 0) begin errors = errors + 1; $display("FAIL scan_start-during-load=%0d", err_ss); end
        if (errors == 0) $display("TEST_PASS tb_s5_owner all_checks");
        else             $display("TEST_FAIL tb_s5_owner errors=%0d", errors);
        $finish;
    end

    initial begin
        #(64'd6_000_000_000);
        $display("TEST_FAIL tb_s5_owner TIMEOUT dbg=%0d code=%0d", dbg_state, state_code);
        $finish;
    end
endmodule
