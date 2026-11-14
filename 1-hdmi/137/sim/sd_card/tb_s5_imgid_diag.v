// tb_bmp_read.v -- unit test for bmp_read multi-image switching.
// 59-S5: bmp_read 数据遍移交 fat32_file_streamer —— 本 TB 升级为最小栈集成
//   (bmp_read + streamer + 服务契约 mock); 卡镜像/10 步场景/像素 oracle 不变。
// Mock SD driver serves a synthetic FAT32 image (fat32_img.hex) with 2 valid
// 640x480 top-down BMPs. Scenario:
//   1) enumerate -> image_count==2, load image 0
//   2) switch to image 1 (valid)          -> must load
//   3) CORRUPT image-1 BMP header height to bottom-up (+480), like MS Paint
// 48-S1 恢复环语义(失败停靠 ST_IDLE 等裁决, 不再自行前进):
//   4) switch (committed 1) -> normal wrap to good 0 (正常路径零变化)
//   5) switch -> target bad 1 -> PARK in IDLE: index stays 0, bmp_error==ERR_HEADER
//   6) reload -> re-read SAME image 1 -> still bad -> park again (2 load_error pulses)
//   7) repair header; reload -> retry SUCCEEDS: index commits to 1, 307200 px
//   8) re-corrupt; switch -> normal wrap to good 0
//   9) switch -> park on bad 1 again (3rd load_error pulse)
//  10) switch -> failure-skip advances from TARGET (1 -> 0): image 0 loads
// Watchdog: every load must finish within 3M cycles or test fails.
`timescale 1ns/1ps
module tb_s5_imgid_diag;
    reg clk = 0;
    reg rst = 1;
    always #10 clk = ~clk;      // 50 MHz SD domain

    reg  sd_init_done = 0;
    reg  next_req = 0;
    reg  reload_req = 0;        // 48-S1: 原地重读请求(所有例化必须驱动)
    wire ready;
    wire [3:0] state_code, image_count, image_index;
    wire [2:0] bmp_error;       // 48-S1
    reg  write_req_ack = 0;
    wire write_req;
    wire bmp_wr;
    wire [23:0] bmp_rgb;
    wire [15:0] img_width, img_height;   // E4: 信息头分辨率输出

    // ---- 54-A6-S2: fss 条目表 mock(静态两行 = fat32_img.hex 根目录实况;
    //      行 = {size, clus, attr, ext, name}; mnt 常数 = 该镜像 BPB 实况) ----
    reg         tbl_done_r  = 1'b1;
    reg  [4:0]  tbl_count_r = 5'd2;
    wire [4:0]  tbl_addr;
    reg  [127:0] tbl_rdata_r;
    always @(*) case (tbl_addr)
        5'd0: tbl_rdata_r = {32'h000e1036, 32'h0000_000A, 8'h20, 24'h424D50, 32'h494D4730};
        5'd1: tbl_rdata_r = {32'h000e1036, 32'h0000_01F4, 8'h20, 24'h424D50, 32'h494D4731};
        default: tbl_rdata_r = 128'd0;
    endcase

    // 59-S5: st_* 契约互连(bmp_read <-> streamer; 服务契约 mock 见下)
    wire        st_start, st_abort, st_valid, st_done, st_busy;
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

    // ---- 59-S5: 卡镜像(先声明再使用) ----
    reg [7:0] mem [0:2099199];
    initial begin
        $readmemh("fat32_img.hex", mem);
        $display("BPB check: bps=%0d spc=%0d reserved=%0d nfats=%0d fatsz=%0d rootcl=%0d",
                 {mem[12],mem[11]}, mem[13], {mem[15],mem[14]}, mem[16],
                 {mem[39],mem[38],mem[37],mem[36]}, {mem[47],mem[46],mem[45],mem[44]});
    end

    // ---- 59-S5: 服务契约 mock(sd_sector_service 同口径; 供卡扇区) ----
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

    // ---- 59-S5: fat32_file_streamer(挂载常数 = fat32_img.hex BPB 实况) ----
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


    // 54-A6-S2: 旧挂载/目录走查监视器随该逻辑删除(BPB/BOOT0 监视不再适用)

    // ---- mock frame controller: ack write_req after 20 cycles ----
    reg [5:0] ack_cnt = 0;
    always @(posedge clk or posedge rst) begin
        if (rst) begin ack_cnt <= 0; write_req_ack <= 0; end
        else if (write_req) begin
            if (ack_cnt == 6'd20) begin write_req_ack <= 1; ack_cnt <= 0; end
            else begin ack_cnt <= ack_cnt + 6'd1; write_req_ack <= 0; end
        end else begin
            write_req_ack <= 0; ack_cnt <= 0;
        end
    end

    // ---- helpers ----
    integer pixels = 0;
    always @(posedge clk) if (bmp_wr) pixels = pixels + 1;

    // ---- 48-S5[B]: 每次成功装载的像素流校验(oracle = gen_bmp48_pxcheck.py 独立解析卡图) ----
    reg [31:0] exp_chk [0:5];   // 2 图 x {sum,xor,cnt}
    reg ready_q = 0;
    integer load_sum = 0, load_xor = 0, load_cnt = 0, pxchk_err = 0;
    initial $readmemh("bmp_px_expect.hex", exp_chk);
    always @(posedge clk) begin
        ready_q <= ready;
        if (ready_q && !ready) begin load_sum = 0; load_xor = 0; load_cnt = 0; end
        if (bmp_wr) begin
            load_sum = load_sum + bmp_rgb;
            load_xor = load_xor ^ bmp_rgb;
            load_cnt = load_cnt + 1;
        end
        if (!ready_q && ready && load_cnt != 0) begin
            if (load_cnt !== exp_chk[image_index*3+2] ||
                load_sum !== exp_chk[image_index*3]   ||
                load_xor !== exp_chk[image_index*3+1]) begin
                pxchk_err = pxchk_err + 1;
                $display("TB-BMP PXCHECK FAIL img%0d: cnt=%0d sum=%08x xor=%08x exp cnt=%0d sum=%08x xor=%08x",
                         image_index, load_cnt, load_sum, load_xor,
                         exp_chk[image_index*3+2], exp_chk[image_index*3], exp_chk[image_index*3+1]);
            end else begin
                $display("TB-BMP PXCHECK PASS img%0d (cnt=%0d sum=%08x)", image_index, load_cnt, load_sum);
            end
        end
    end

    // ---- 59-S5 诊断件: 每次装载的像素流首像素指纹 ----
    // 卡镜像两张 mock 图的像素多重集完全相同(渐变相位平移) => sum/xor 同值,
    // 唯一可靠判别 = 首像素。img0 fp0 期望 848B92, img1 fp0 期望 6E757C
    // (由 _script_logs/an59_img_diff_profile.py 独立解析 fat32_img.hex 得出)。
    reg [23:0] fp0r, fp1r, fp2r, fp3r;
    integer fp_n = 0;
    always @(posedge clk) begin
        if (ready_q && !ready) fp_n = 0;
        if (bmp_wr) begin
            if (fp_n == 0) fp0r <= bmp_rgb;
            else if (fp_n == 1) fp1r <= bmp_rgb;
            else if (fp_n == 2) fp2r <= bmp_rgb;
            else if (fp_n == 3) fp3r <= bmp_rgb;
            fp_n = fp_n + 1;
        end
        if (!ready_q && ready && fp_n != 0)
            $display("IMGID committed_idx=%0d px=%0d fp=%06x %06x %06x %06x",
                     image_index, fp_n, fp0r, fp1r, fp2r, fp3r);
    end

    integer le_cnt = 0;         // 48-S1: load_error 脉冲计数(每次失败恰 +1)
    // negedge 计数: 1 拍脉冲恰含一个 negedge, 且先于 posedge 采样, 消除同沿竞态
    always @(negedge clk) if (dut.load_error) le_cnt = le_cnt + 1;

    task pulse_next;
        begin
            @(posedge clk); next_req <= 1;
            @(posedge clk); next_req <= 0;
        end
    endtask

    task pulse_reload;          // 48-S1: 原地重读请求
        begin
            @(posedge clk); reload_req <= 1;
            @(posedge clk); reload_req <= 0;
        end
    endtask

    // wait for a load cycle to complete: ready must FALL (load starts) then RISE
    task wait_ready;
        input [31:0] maxcyc;
        integer c;
        begin
            c = 0;
            while (ready && c < 2000) begin
                @(posedge clk); c = c + 1;
            end
            if (ready) begin
                $display("TB-BMP FAIL: load never started (next_req ignored?)");
                $finish;
            end
            c = 0;
            while (!ready && c < maxcyc) begin
                @(posedge clk); c = c + 1;
            end
            if (!ready) begin
                $display("TB-BMP FAIL: timeout waiting ready (state=%0d code=%0d after %0d cyc)", dut.state, state_code, c);
                $finish;
            end
        end
    endtask

    integer errors = 0;
    task expect_eq;
        input [31:0] got, exp;
        input [255:0] tag;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("TB-BMP FAIL %0s: got=%0d exp=%0d", tag, got, exp);
            end
        end
    endtask

    integer step;
    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        rst = 0;
        sd_init_done = 1;

        // 1) enumeration + first load
        wait_ready(32'd3000000);
        expect_eq(image_count, 32'd2, "count");
        expect_eq(image_index, 32'd0, "first-index");
        expect_eq(pixels, 32'd307200, "first-pixels");
        expect_eq(img_width, 32'd640, "img-width");    // E4: header-parsed resolution
        expect_eq(img_height, 32'd480, "img-height");
        $display("TB-BMP step1 PASS: enumerated 2, loaded image 0 (%0d px, %0dx%0d)", pixels, img_width, img_height);

        // 2) switch to image 1 (still valid)
        pixels = 0;
        pulse_next;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd1, "second-index");
        expect_eq(pixels, 32'd307200, "second-pixels");
        $display("TB-BMP step2 PASS: switched to image 1");

        // 3) corrupt image-1 header height to bottom-up (+480)
        //    header height at file base + 22, file1 base LBA = 208 + (500-2)*4 = 2200
        mem[32'd2200 * 512 + 22] = 8'hE0;
        mem[32'd2200 * 512 + 23] = 8'h01;
        mem[32'd2200 * 512 + 24] = 8'h00;
        mem[32'd2200 * 512 + 25] = 8'h00;
        $display("TB-BMP image-1 header corrupted to bottom-up (+480)");

        // 4) switch (from committed index 1) -> normal wrap to good image 0
        //    (正常路径零变化: 无失败时不进恢复环, next_idx 照常绕回)
        pixels = 0;
        pulse_next;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd0, "wrap-index");
        expect_eq(pixels,      32'd307200, "wrap-pixels");
        expect_eq(bmp_error,   32'd0, "wrap-err-clear");
        $display("TB-BMP step4 PASS: normal advance wraps 1 -> good 0 (path unchanged)");

        // 5) switch (from committed 0) -> targets bad image 1 -> PARK in IDLE
        //    (48-S1: 不再自行跳图, 等 wrapper 裁决)
        pixels = 0;
        pulse_next;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd0, "park-index-stays");   // 坏图未提交, index 不动
        expect_eq(bmp_error,   32'd1, "park-err-header");    // ERR_HEADER
        expect_eq(pixels,      32'd0, "park-no-pixels");
        expect_eq(le_cnt,      32'd1, "park-one-pulse");
        $display("TB-BMP step5 PASS: bad image 1 PARKED with ERR_HEADER (no auto-skip)");

        // 6) reload -> re-read SAME image 1 -> still bad -> park again
        pulse_reload;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd0, "reload-index-stays");
        expect_eq(bmp_error,   32'd1, "reload-err-header");
        expect_eq(le_cnt,      32'd2, "reload-second-pulse");
        expect_eq(pixels,      32'd0, "reload-no-pixels");
        $display("TB-BMP step5/6 PASS: reload re-read image 1 in place (failed again)");

        // 7) repair header; reload -> transient-fault recovery: retry SUCCEEDS
        mem[32'd2200 * 512 + 22] = 8'h20;   // -480 = 0xFFFFFE20 (little-endian)
        mem[32'd2200 * 512 + 23] = 8'hFE;
        mem[32'd2200 * 512 + 24] = 8'hFF;
        mem[32'd2200 * 512 + 25] = 8'hFF;
        pixels = 0;
        pulse_reload;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd1, "retry-success-index");  // 本轮提交
        expect_eq(pixels,      32'd307200, "retry-success-pixels");
        expect_eq(bmp_error,   32'd0, "retry-success-err-clear");
        expect_eq(le_cnt,      32'd2, "retry-success-no-new-pulse");
        $display("TB-BMP step7 PASS: reload after repair SUCCEEDS (recovered, no skip)");

        // 8) re-corrupt; switch (from committed 1) -> normal wrap to good 0
        mem[32'd2200 * 512 + 22] = 8'hE0;
        mem[32'd2200 * 512 + 23] = 8'h01;
        mem[32'd2200 * 512 + 24] = 8'h00;
        mem[32'd2200 * 512 + 25] = 8'h00;
        pixels = 0;
        pulse_next;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd0, "wrap2-index");
        expect_eq(pixels,      32'd307200, "wrap2-pixels");
        expect_eq(bmp_error,   32'd0, "wrap2-err-clear");
        $display("TB-BMP step8 PASS: re-corrupted, normal wrap 1 -> good 0");

        // 9) switch (from committed 0) -> targets bad 1 -> PARK again
        pixels = 0;
        pulse_next;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd0, "park2-index-stays");
        expect_eq(bmp_error,   32'd1, "park2-err-header");
        expect_eq(pixels,      32'd0, "park2-no-pixels");
        expect_eq(le_cnt,      32'd3, "park2-third-pulse");
        $display("TB-BMP step9 PASS: bad image 1 parks again (3rd load_error)");

        // 10) switch again -> failure-skip: advances from TARGET (1 -> 0), image 0 loads
        pixels = 0;
        pulse_next;
        wait_ready(32'd3000000);
        expect_eq(image_index, 32'd0, "skip-after-fail-index");
        expect_eq(pixels,      32'd307200, "skip-after-fail-pixels");
        expect_eq(bmp_error,   32'd0, "skip-err-clear");
        $display("TB-BMP step10 PASS: failure-skip advances from target (bad 1 -> good 0)");

        if (errors == 0 && pxchk_err == 0) $display("TB-BMP ALL PASS");
        else $display("TB-BMP FAILED errors=%0d pxchk=%0d", errors, pxchk_err);
        $finish;
    end

    // global watchdog
    initial begin
        #600_000_000;   // 600 ms sim
        $display("TB-BMP TIMEOUT state=%0d code=%0d", dut.state, state_code);
        $finish;
    end
endmodule
