`timescale 1ns/1ps
/*********************************************************************
 * tb_sector_service.v -- 58-S1 单元 TB: 扇区服务层契约四条
 *
 * 被检模块: sd_sector_service(并入 src/sd_card/sd_read_arbiter.v 登记)
 * WD_LIMIT 参数压到 200 拍(看门狗用例不用等 2s)。
 *
 * mock 驱动与真实 sd_card_sec_read_write 同口径(38 D09 定例):
 *   - 数据期逐拍 valid 脉冲(字节流), 末拍 end;
 *   - !sd_init_done 时**中止在途扇区**(不发 end) —— 对齐驱动重初始化,
 *     否则"重扫"用例会拿到上一扇区残留而误判。
 * mock 请求方按既有消费者口径**保持 req 到收口**(58-S3 streamer 接入时
 *   须改保持式, 见服务层文件头附注)。
 *
 * A 组合直通(契约④): 任意拍 sd_sec_read/addr == arb_req/arb_addr(负沿采样)
 * B 响应直通+序号(契约1): 字节流透传; byte_index 与独立参考计数器逐拍相等,
 *                         0..511 回绕; done 末拍; 两连扇区间序号清零
 * C busy 窗口(契约2): req 拍起, end 后 ≤2 拍落; error 恒 0(无异常时)
 * D !init 合成错误(契约3a): 在飞中 init 落 -> sector_error=0x10 电平保持,
 *                         空闲+init 恢复后清; busy 在 req 保持期间不假落
 * E 看门狗合成错误(契约3b): req 挂起无响应超 WD_LIMIT -> 0x10; 驱动迟到
 *                         收口(end)后 busy 落; 空闲后 error 清
 * 判据口径: !== 比较(能抓 X), 采样统一 @(posedge clk) 或 #1 后(NBA 已收敛)。
 *********************************************************************/
module tb_sector_service;

    reg         clk      = 1'b0;
    reg         rst      = 1'b1;
    // mock 请求方(= arbiter 输出形状)
    reg         arb_req  = 1'b0;
    reg  [31:0] arb_addr = 32'd0;
    // mock 驱动
    reg         init_done = 1'b0;
    reg         drv_valid = 1'b0;
    reg  [7:0]  drv_data  = 8'd0;
    reg         drv_end   = 1'b0;

    wire        dut_req;
    wire [31:0] dut_addr;
    wire        sector_valid, sector_done, sector_busy;
    wire [7:0]  sector_byte, sector_error;
    wire [8:0]  sector_byte_index;

    integer errors = 0;
    reg [7:0] cur_seed;         // 本扇区字节流基准(TB 独立参考)
    integer   ref_i;            // 独立字节序号参考(不读 DUT 内部)
    integer   n;

    always #10 clk = ~clk;

    sd_sector_service #(.WD_LIMIT(27'd200)) dut (
        .clk(clk), .rst(rst),
        .arb_req(arb_req), .arb_addr(arb_addr),
        .sd_sec_read(dut_req), .sd_sec_read_addr(dut_addr),
        .sd_init_done(init_done),
        .sd_sec_read_data_valid(drv_valid),
        .sd_sec_read_data(drv_data),
        .sd_sec_read_end(drv_end),
        .sector_valid(sector_valid), .sector_byte(sector_byte),
        .sector_done(sector_done), .sector_byte_index(sector_byte_index),
        .sector_busy(sector_busy), .sector_error(sector_error)
    );

    // ---------------- 检查助手 ----------------
    task chk;
        input [255:0] tag;
        input [31:0]  exp;
        input [31:0]  got;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%h exp=%h (t=%0t)", tag, got, exp, $time);
            end else begin
                $display("OK   %0s = %h (t=%0t)", tag, got, $time);
            end
        end
    endtask

    // A: 组合直通(负沿采样 = 中拍稳态; rst 期间免检)
    always @(negedge clk) begin
        if (!rst) begin
            if (dut_req   !== arb_req)  begin errors = errors + 1; $display("FAIL A-passthru-req t=%0t", $time); end
            if (dut_addr  !== arb_addr) begin errors = errors + 1; $display("FAIL A-passthru-addr t=%0t", $time); end
            if (sector_valid !== drv_valid) begin errors = errors + 1; $display("FAIL A-passthru-valid t=%0t", $time); end
            if (sector_byte  !== drv_data)  begin errors = errors + 1; $display("FAIL A-passthru-byte t=%0t", $time); end
            if (sector_done  !== drv_end)   begin errors = errors + 1; $display("FAIL A-passthru-done t=%0t", $time); end
        end
    end

    // B: 独立参考序号/字节流监视(done 清零, valid 推进)
    always @(posedge clk) begin
        if (rst) ref_i <= 0;
        else if (sector_done) ref_i <= 0;
        else if (sector_valid) begin
            if (sector_byte_index !== ref_i[8:0]) begin
                errors = errors + 1;
                $display("FAIL B-idx: dut=%0d ref=%0d (t=%0t)", sector_byte_index, ref_i, $time);
            end
            if (sector_byte !== (cur_seed ^ ref_i[7:0])) begin
                errors = errors + 1;
                $display("FAIL B-byte: dut=%h exp=%h (t=%0t)", sector_byte, cur_seed ^ ref_i[7:0], $time);
            end
            ref_i <= ref_i + 1;
        end
    end

    // ---------------- mock 驱动任务 ----------------
    // 对一个保持式请求回一整扇区(512 valid + 1 end); seed 决定字节流;
    // !init 中止在途(不发 end, 对齐真实驱动重初始化)
    task respond_sector;
        input [7:0] seed;
        integer i;
        begin
            while (dut_req !== 1'b1) @(posedge clk);
            #1;
            for (i = 0; i < 512; i = i + 1) begin
                drv_valid <= 1'b1;
                drv_data  <= seed ^ i[7:0];
                @(posedge clk); #1;
                if (!init_done) begin
                    drv_valid <= 1'b0;
                    i = 511;                     // 跳出(for 自增到 512)
                end
            end
            if (init_done) begin
                drv_valid <= 1'b0;
                drv_end   <= 1'b1;
                @(posedge clk); #1;
                drv_end   <= 1'b0;
            end
        end
    endtask

    // ---------------- 主体 ----------------
    initial begin
        $display("=== tb_sector_service start (58-S1) ===");
        ref_i = 0; cur_seed = 8'h00;
        repeat (3) @(posedge clk);
        #1 rst = 1'b0;
        init_done = 1'b1;
        repeat (2) @(posedge clk); #1;

        // ============ B/C: 正常扇区 + busy 窗口 ============
        cur_seed = 8'hA5;
        arb_req = 1'b1; arb_addr = 32'h0000_1234;
        fork
            respond_sector(8'hA5);
            begin
                wait (dut_req === 1'b1); #1;
                chk("C-busy-at-req", 32'h1, sector_busy);
                chk("C-err-still-0", 32'h0, sector_error);
                wait (sector_done === 1'b1); @(posedge clk); #1;
                chk("B-ref-cleared-by-done", 32'd0, ref_i);
                arb_req = 1'b0;                    // 消费者在 end 后一拍撤 req(真实同款)
                @(posedge clk); #1; @(posedge clk); #1;
                chk("C-busy-falls-after-end", 32'h0, sector_busy);
                chk("C-err-0-after-sector", 32'h0, sector_error);
            end
        join
        arb_req = 1'b0;                                        // 收口撤请求(消费者同款)
        repeat (1) @(posedge clk); #1;

        // ============ B: 两连扇区(序号回绕/清零) ============
        cur_seed = 8'h5A;
        arb_req = 1'b1; arb_addr = 32'h0000_2345;
        fork
            respond_sector(8'h5A);
            begin
                wait (dut_req === 1'b1);
                wait (sector_valid === 1'b1); #1;
                chk("B-first-idx-0", 32'd0, sector_byte_index);
            end
        join
        arb_req = 1'b0;
        repeat (2) @(posedge clk); #1;

        // ============ D: 在飞中 !init -> 0x10, 空闲恢复后清 ============
        cur_seed = 8'h11;
        arb_req = 1'b1; arb_addr = 32'h0000_3456;
        fork
            respond_sector(8'h11);
            begin
                wait (dut_req === 1'b1);
                wait (sector_valid === 1'b1);     // 扇区已在飞
                repeat (10) @(posedge clk); #1;
                init_done = 1'b0;                 // 驱动重初始化 -> mock 中止(无 end)
                repeat (3) @(posedge clk); #1;
                chk("D-err-init-drop", 32'h10, sector_error);
                chk("D-busy-held-with-req", 32'h1, sector_busy);   // req 保持期间 busy 不得假落
                arb_req = 1'b0; arb_addr = 32'd0; // 请求方放弃(消费侧 !init 同款收口)
                repeat (2) @(posedge clk); #1;
                chk("D-busy-falls-idle", 32'h0, sector_busy);
                init_done = 1'b1;                 // init 恢复 + 空闲 -> 清错
                repeat (2) @(posedge clk); #1;
                chk("D-err-clears", 32'h0, sector_error);
            end
        join

        // ============ E: 看门狗(WD_LIMIT=200 拍无响应) ============
        arb_req = 1'b1; arb_addr = 32'h0000_9ABC;
        n = 0;
        while (sector_error === 8'h00 && n < 1000) begin
            @(posedge clk); #1; n = n + 1;
        end
        if (n >= 1000) chk("E-wd-armed", 32'h10, 32'h0);       // 没等到 = 失败
        else           chk("E-wd-err-0x10", 32'h10, sector_error);
        chk("E-wd-busy-held", 32'h1, sector_busy);
        // 驱动侧迟到收口(真实驱动 = 自身 2s 看门狗 S_ERR 中止路径), busy 才落
        drv_valid <= 1'b0; drv_end <= 1'b1;
        @(posedge clk); #1;
        drv_end <= 1'b0;
        arb_req = 1'b0;                                        // 请求方放弃
        repeat (2) @(posedge clk); #1;
        chk("E-busy-falls-after-late-end", 32'h0, sector_busy);
        chk("E-err-clears-idle", 32'h0, sector_error);

        // ============ 总结 ============
        if (errors == 0) $display("TEST_PASS tb_sector_service all_checks");
        else             $display("TEST_FAIL tb_sector_service errors=%0d", errors);
        $finish;
    end

    // 超时保护
    initial begin
        #300000;
        $display("TEST_FAIL tb_sector_service TIMEOUT");
        $finish;
    end

endmodule
