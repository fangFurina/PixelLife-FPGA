// tb_s5_reinit.v -- 59-S6 回归 TB: SD 重初始化不得把画面打回首图
// ---------------------------------------------------------------------------
// 背景(2026-09-19 板级判否根因): 真卡上 bmp 装载会引起 CMD17 数据令牌超时 ->
// sd_init_done 掉(全量重初始化) -> bmp_read 被打回 ST_WAIT_TBL 重扫表 ->
// **旧代码枚举收口那条尾巴固定 target_index<=0** => 下一次装载必是第 0 张
// => 板上观感"切图有音效有动画, 画面永远停在第一张"。
// 本 TB 就是这条链的最小复现:
//   1) 枚举 2 张->自动载入 0;  2) next_req 切到 1;
//   3) 把 sd_init_done 拉低 200 拍再放高(= 重初始化事件);
//   4) 判据 A: image_index 必须仍为 1(不得跳回 0), 且不得自动起载新图;
//   5) 判据 B: 重扫后 image_count 必须仍是 2(= 幂等, 不累加);
//   6) 判据 C: 重扫之后 next_req 仍能正常换图(1 -> wrap 0)。
// 修前: 4) 失败(索引被打回 0)。
`timescale 1ns/1ps
module tb_s5_reinit;
    reg clk = 0;
    reg rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    reg  sd_init_done = 0;
    reg  next_req = 0;
    reg  reload_req = 0;
    wire ready;
    wire [3:0] state_code, image_count, image_index;
    wire [2:0] bmp_error;
    wire [15:0] img_width, img_height;
    reg  write_req_ack = 0;
    wire write_req_w;      // 59-S6: 先声明后使用(隐式线网坑)

    // ---- fss 条目表 mock(静态两行, 同 tb_bmp_read.v; 行={size,clus,attr,ext,name}) ----
    reg         tbl_done_r  = 1'b1;
    reg  [4:0]  tbl_count_r = 5'd2;
    wire [4:0]  tbl_addr;
    reg  [127:0] tbl_rdata_r;
    always @(*) case (tbl_addr)
        5'd0: tbl_rdata_r = {32'h000e1036, 32'h0000_000A, 8'h20, 24'h424D50, 32'h494D4730};
        5'd1: tbl_rdata_r = {32'h000e1036, 32'h0000_01F4, 8'h20, 24'h424D50, 32'h494D4731};
        default: tbl_rdata_r = 128'd0;
    endcase

    // ---- bmp_read <-> streamer 的 st_* 契约 ----
    wire        st_start, st_abort, st_valid, st_done, st_busy;
    wire [31:0] st_cluster, st_size;
    wire [7:0]  st_byte;
    bmp_read #(.N_IMG(4'd8)) dut (
        .clk(clk), .rst(rst), .sd_init_done(sd_init_done), .next_req(next_req),
        .ready(ready), .state_code(state_code),
        .image_count(image_count), .image_index(image_index),
        .img_width(img_width), .img_height(img_height),
        .write_req(write_req_w), .write_req_ack(write_req_ack),
        .bmp_data_wr_en(), .bmp_data(),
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

    // ---- 卡镜像 + 服务契约 mock ----
    reg [7:0] mem [0:2099199];
    initial $readmemh("fat32_img.hex", mem);

    reg serving = 0; reg [31:0] cur_lba = 0; reg [9:0] cnt = 0;
    reg svc_valid = 0; reg svc_done = 0;
    reg [7:0] svc_byte = 0;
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

    // ---- mock 帧控制器: write_req 拉高 20 拍后应答 ----
    reg [5:0] ack_cnt = 0;
    // write_req 没有引出观测口 -> 用层级引用读内部寄存器(编译加 -voptargs=+acc)
    always @(posedge clk or posedge rst) begin
        if (rst) begin ack_cnt <= 0; write_req_ack <= 0; end
        else if (write_req_w) begin
            if (ack_cnt == 6'd20) begin write_req_ack <= 1; ack_cnt <= 0; end
            else begin ack_cnt <= ack_cnt + 6'd1; write_req_ack <= 0; end
        end else begin write_req_ack <= 0; ack_cnt <= 0; end
    end

    // ---- 判据 ----
    integer errors = 0;
    task expect_eq; input [31:0] got, exp; input [255:0] tag;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%0d exp=%0d", tag, got, exp);
            end
        end
    endtask

    task pulse_next; begin
        @(posedge clk); next_req <= 1;
        @(posedge clk); next_req <= 0;
    end endtask

    // 等一次装载跑完(ready 先落后升); 若已空闲则立刻返回
    task wait_load; input [31:0] maxcyc; integer c;
        begin
            c = 0;
            while (ready && c < 100) begin @(posedge clk); c = c + 1; end
            c = 0;
            while (!ready && c < maxcyc) begin @(posedge clk); c = c + 1; end
            if (!ready) begin
                $display("FAIL wait_load timeout state=%0d code=%0d", dut.state, state_code);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        rst = 1; repeat (6) @(posedge clk); rst = 0;
        sd_init_done = 1;
        // 1) 首次枚举 + 自动载入首图
        wait_load(32'd3000000);
        expect_eq(image_count, 32'd2, "boot-count");
        expect_eq(image_index, 32'd0, "boot-index");
        $display("OK boot: count=2 idx=0");

        // 2) next_req 切到 1
        pulse_next;
        wait_load(32'd3000000);
        expect_eq(image_index, 32'd1, "next-index");
        $display("OK switch: idx=1");

        // 3) 模拟板级 SD 重初始化(sd_init_done 拉低再放高)
        @(posedge clk); sd_init_done <= 0;
        repeat (200) @(posedge clk);
        @(posedge clk); sd_init_done <= 1;
        repeat (4000) @(posedge clk);          // 让重扫/可能的自动起载跑完

        // 4) 判据 A: 不得跳回第 0 张, 也不得自动起载(应停在 IDLE 等控制层)
        expect_eq(image_index, 32'd1, "reinit-index-kept");
        expect_eq(state_code,  32'd1, "reinit-stays-idle");
        // 5) 判据 B: 重扫幂等, 计数不累加
        expect_eq(image_count, 32'd2, "reinit-count-clean");
        $display("OK reinit: idx=%0d count=%0d state=%0d", image_index, image_count, state_code);

        // 6) 判据 C: 重扫后仍能正常换图(1 -> wrap 0)
        pulse_next;
        wait_load(32'd3000000);
        expect_eq(image_index, 32'd0, "after-reinit-next-index");
        $display("OK post-reinit switch: idx=%0d", image_index);

        if (errors == 0) $display("TEST_PASS tb_s5_reinit all_checks");
        else             $display("TEST_FAIL tb_s5_reinit errors=%0d", errors);
        $finish;
    end

    initial begin
        repeat (200) #100_000_000;             // 20s 看门狗
        $display("TB_S5_REINIT TIMEOUT state=%0d code=%0d idx=%0d cnt=%0d",
                 dut.state, state_code, image_index, image_count);
        $finish;
    end
endmodule
