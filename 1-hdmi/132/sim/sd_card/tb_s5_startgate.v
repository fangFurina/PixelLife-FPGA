`timescale 1ns/1ps
/*********************************************************************
 * tb_s5_startgate.v -- 59-S5 方案卡条目 0 负例 TB: 起流门(abort→重启)
 *
 * 背景(方案卡 §二 条目 0, P0): fat32_file_streamer 的 file_start 只在
 *   ST_IDLE 受理, abort 收口无 done 脉冲 —— 校验遍 file_abort 后立即重启
 *   数据遍, 该 file_start 会被静默忽略 => 数据遍永远起不来 => 看门狗跳图。
 *   bmp_read 的 ST_PRE 态(等 !st_busy 再发 st_start)是本件的修复本体。
 *
 * 负例构造: write_req_ack = write_req 组合应答(0 延迟) —— 头判定 dec_accept
 *   当拍 st_abort 收口在飞流(streamer 进 ST_ABORT 等扇区排干, 数百拍),
 *   数据遍的 file_start 恰在排干窗口内发出。若无起流门, 数据遍丢失且
 *   ST_FILE 永等字节 => 4s 看门狗 => 停靠; 有门则 ST_PRE 等收口后正常起遍。
 * 判据: 两张图各完成两遍契约装载, 像素计数 == 档位精确值, 零 load_error,
 *   streamer 的 file_start 次数 = 每图恰 2(校验遍+数据遍, 无丢失重试)。
 *********************************************************************/
module tb_s5_startgate;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;

    reg  sd_init_done = 0;
    reg  next_req = 0, reload_req = 0;
    wire ready;
    wire [3:0] state_code, image_count, image_index;
    wire [2:0] bmp_error;
    wire write_req;
    wire write_req_ack;   // 59-S5 负例: 组合 0 延迟应答(数据遍起流尝试落入 abort 排干窗)
    wire bmp_wr; wire [23:0] bmp_rgb;
    wire [15:0] img_width, img_height;

    // ---- fss 条目表 mock(两行, 同 tb_bmp_read 口径) ----
    reg         tbl_done_r = 1'b1;
    reg  [4:0]  tbl_count_r = 5'd2;
    wire [4:0]  tbl_addr;
    reg [127:0] tbl_rdata_r;
    always @(*) case (tbl_addr)
        5'd0: tbl_rdata_r = {32'h000e1036, 32'h0000_000A, 8'h20, 24'h424D50, 32'h494D4730};
        5'd1: tbl_rdata_r = {32'h000e1036, 32'h0000_01F4, 8'h20, 24'h424D50, 32'h494D4731};
        default: tbl_rdata_r = 128'd0;
    endcase

    wire st_start, st_abort, st_valid, st_done, st_busy;
    wire [31:0] st_cluster, st_size;
    wire [7:0]  st_byte;

    bmp_read #(.N_IMG(4'd8)) dut (
        .clk(clk), .rst(rst), .sd_init_done(sd_init_done), .next_req(next_req),
        .ready(ready), .state_code(state_code),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .write_req(write_req), .write_req_ack(write_req_ack),
        .bmp_data_wr_en(bmp_wr), .bmp_data(bmp_rgb),
        .bmp_error(bmp_error), .load_error(), .bmp_trunc(),
        .reload_req(reload_req),
        .tbl_done(tbl_done_r), .tbl_count(tbl_count_r),
        .tbl_addr(tbl_addr), .tbl_rdata(tbl_rdata_r),
        .tbl_tid(3'd4),   // 101-a2-05: tid port now steers theme slots; tie to non-theme
        .st_start(st_start), .st_cluster(st_cluster),
        .st_size(st_size), .st_abort(st_abort),
        .st_valid(st_valid), .st_byte(st_byte),
        .st_done(st_done), .st_busy(st_busy)
    );

    // ---- 卡镜像 + 服务契约 mock(挂载常数 = fat32_img.hex BPB 实况) ----
    reg [7:0] mem [0:2099199];
    initial begin $readmemh("fat32_img.hex", mem); end

    reg serving = 0; reg [31:0] cur_lba = 0; reg [9:0] cnt = 0;
    reg svc_valid = 0; reg [7:0] svc_byte = 0; reg svc_done = 0;
    reg [8:0] svc_bidx = 0;
    wire [7:0] svc_err = 8'h00;
    wire       str_req; wire [31:0] str_lba;
    wire       svc_busy = serving | str_req;
    always @(posedge clk or posedge rst) begin
        if (rst) begin serving<=0; svc_valid<=0; svc_done<=0; cnt<=0; end
        else begin
            svc_valid <= 0; svc_done <= 0;
            if (!serving) begin
                if (str_req) begin serving<=1; cur_lba<=str_lba; cnt<=0; end
            end else if (cnt < 10'd512) begin
                svc_byte <= mem[cur_lba*32'd512 + cnt];
                svc_valid <= 1; svc_bidx <= cnt[8:0]; cnt <= cnt + 1'b1;
            end else begin
                svc_done <= 1; serving <= 0;
            end
        end
    end

    fat32_file_streamer u_str (
        .clk(clk), .rst(rst),
        .file_start(st_start), .first_cluster(st_cluster),
        .file_size(st_size), .file_abort(st_abort),
        .spc_shift(3'd2), .fat_lba(32'd8), .data_lba(32'd208),
        .sector_busy(svc_busy), .sector_req(str_req), .sector_lba(str_lba),
        .sector_valid(svc_valid), .sector_byte(svc_byte), .sector_done(svc_done),
        .sector_byte_index(svc_bidx), .sector_error(svc_err),
        .file_busy(st_busy), .file_done(st_done), .file_valid(st_valid),
        .file_byte(st_byte), .file_byte_offset(), .fs_error()
    );

    // ---- 负例核心: 0 延迟 ack(数据遍起流尝试落在 abort 排干窗内) ----
    assign write_req_ack = write_req;

    // streamer file_start 受理计数(每图恰 2: 校验遍+数据遍)。
    // 59-S5 起 st_start 为保持到受理的电平, 受理判据 = streamer 离开 ST_IDLE。
    integer starts = 0;
    reg str_idle_q = 1;
    always @(posedge clk) begin
        str_idle_q <= (u_str.state == 3'd0);
        if (str_idle_q && (u_str.state != 3'd0)) starts = starts + 1;
    end

    integer pixels = 0;
    always @(posedge clk) if (bmp_wr) pixels = pixels + 1;

    integer le_cnt = 0;
    always @(negedge clk) if (dut.load_error) le_cnt = le_cnt + 1;

    integer errors = 0;
    task expect_eq; input [31:0] got, exp; input [255:0] tag;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%0d exp=%0d", tag, got, exp);
            end
        end
    endtask

    task pulse_next;
        begin @(posedge clk); next_req <= 1; @(posedge clk); next_req <= 0; end
    endtask

    task wait_load; input [31:0] exp_px; input [31:0] maxcyc;
        integer c;
        begin
            c = 0;
            while (ready && c < 5000) begin @(posedge clk); c = c + 1; end
            c = 0;
            while (!ready && c < maxcyc) begin @(posedge clk); c = c + 1; end
            if (!ready) begin
                errors = errors + 1;
                $display("FAIL wait_load timeout (state=%0d code=%0d)", dut.state, state_code);
            end
        end
    endtask

    integer step;
    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        rst = 0; sd_init_done = 1;

        // 图 0: 枚举收口 -> ST_PRE(头遍) -> 头判定 abort(在飞排干) -> 0 延迟 ack
        // -> ST_PRE(数据遍, 必须等排干) -> 307200 px。起流门缺失 = 永等/看门狗。
        wait_load(307200, 32'd3000000);
        expect_eq(image_count, 32'd2,      "img0-count");
        expect_eq(image_index, 32'd0,      "img0-index");
        expect_eq(pixels,      32'd307200, "img0-pixels");
        expect_eq(le_cnt,      32'd0,      "img0-no-error");
        expect_eq(starts,      32'd2,      "img0-starts-2");
        $display("OK img0 gate-passed (starts=%0d px=%0d)", starts, pixels);

        // 图 1: 同路径再来一遍(跨图第二组两遍契约)
        pixels = 0;
        pulse_next;
        wait_load(307200, 32'd3000000);
        expect_eq(image_index, 32'd1,      "img1-index");
        expect_eq(pixels,      32'd307200, "img1-pixels");
        expect_eq(le_cnt,      32'd0,      "img1-no-error");
        expect_eq(starts,      32'd4,      "img1-starts-4");
        $display("OK img1 gate-passed (starts=%0d px=%0d)", starts, pixels);

        if (errors == 0) $display("TEST_PASS tb_s5_startgate all_checks");
        else             $display("TEST_FAIL tb_s5_startgate errors=%0d", errors);
        $finish;
    end

    initial begin
        #600_000_000;
        $display("TEST_FAIL tb_s5_startgate TIMEOUT state=%0d", dut.state);
        $finish;
    end
endmodule
