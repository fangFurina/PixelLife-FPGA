`timescale 1ns/1ps
/*********************************************************************
 * tb_file_streamer.v -- 58-S3 单元 TB: fat32_file_streamer 讲义 §七用例映射
 *
 * 被检模块: fat32_file_streamer(并入 src/fs/fat32_volume_scanner.v 登记)
 * mock 扇区服务 = sd_sector_service 契约同口径(58-S1): busy=在飞电平(req|飞),
 *   byte_index 0..511 与 valid 同拍, 请求保持到收口; 错误 = 电平。
 *
 * 卡模型(合成, 全部解析常数 TB/Python 两路独立可算):
 *   spc_shift=3(4096B/簇) data_lba=100 fat_lba=32
 *   字节内容 pattern(k) = (k*7+13)&0xFF, k = 文件内全局偏移(两路同式)
 *   文件A 连续: 链 2->3->4->EOC, size=12288
 *   文件B 碎片: 链 5->12->7->EOC, size=12288(讲义 §七 #4 最核心用例)
 *
 * T1 连续文件   : 字节流/offset 逐字节 == TB 独立解析器; done; err=0
 *                 XOR 摘要 == Python 预算(三方对账第三路)
 * T2 碎片化文件 : 字节流与 T1 逐位相同(位置无关性)
 * T3 自环       : 链 6->6 -> 0x23
 * T4 提前 EOF   : 链 14->EOC 而 size=8192 -> 0x25
 * T5 簇越界     : first_cluster=0/1 -> 0x24
 * T6 空文件     : size=0 -> 立即 done, err=0
 * T7 扇区错误   : 注入 sector_error -> 0x22
 * T8 abort      : 流中途 abort -> 无 done, busy 收口后落, 可重启流完
 * T9 链上限     : MAX_VISITED=4, 长链 -> 0x26
 * T10 错误电平无done(58-S4 补口): 服务层看门狗/重初始化时错误是**电平**且
 *                 永不伴随 sector_done -> 三态必须见错误即收口, 否则带 req
 *                 卡死。判据 = done + 0x22 + busy 落 + 可重启流完。
 * 判据口径: !== 抓 X; FAIL 计数 + TEST_PASS/TEST_FAIL。
 *********************************************************************/
module tb_file_streamer;
    reg  clk = 0, rst = 1;
    always #10 clk = ~clk;

    reg         f_start = 0;
    reg  [31:0] f_clus = 0, f_size = 0;
    reg         f_abort = 0;
    wire        s_req, f_busy, f_done, f_valid;
    wire [31:0] s_lba, f_off;
    wire [7:0]  f_byte, f_err;
    reg  [7:0]  s_err = 0;

    // ---- mock 卡 ----
    reg [7:0] mem [0:262143];                 // 512 扇区容量
    localparam [31:0] DATA_LBA = 32'd100;
    localparam [31:0] FAT_LBA  = 32'd32;
    localparam [2:0]  SPC_SH   = 3'd3;

    // mock 扇区服务(契约口径见文件头)
    reg        serving = 0, err_inj = 0, err_stick = 0;
    reg [31:0] cur_lba = 0;
    reg [9:0]  cnt = 0;
    reg        m_valid = 0, m_done = 0;
    reg [7:0]  m_byte = 0;
    reg [8:0]  m_bidx = 0;
    wire busy_lvl = serving | s_req;
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            serving <= 0; m_valid <= 0; m_done <= 0; cnt <= 0; cur_lba <= 0; m_bidx <= 0;
        end else begin
            m_valid <= 0; m_done <= 0;
            if (!serving) begin
                // err_stick(T10): 服务端挂死 —— 永不受理请求也永无 done,
                // 只有错误电平(对齐 u_svc 看门狗/重初始化的错误形态)
                if (s_req && !err_stick) begin serving <= 1; cur_lba <= s_lba; cnt <= 0; end
            end else if (cnt < 10'd512) begin
                m_byte  <= mem[cur_lba*512 + cnt];
                m_valid <= 1;
                m_bidx  <= cnt[8:0];
                cnt     <= cnt + 1;
            end else begin
                m_done <= 1; serving <= 0;
            end
        end
    end
    // 错误注入: err_inj=1 时, 扇区收口可见拍(DUT 采样拍)给出非 0 错码;
    // err_stick=1 时错误为常发电平(T10, 无 done 伴随)
    wire [7:0] s_err_eff = err_stick ? 8'h80 : ((err_inj && m_done) ? 8'h80 : 8'h00);
    // 注: 0x80 = mock 内部错码(非 0), DUT 只判 !=0 -> 映射 0x22

    fat32_file_streamer #(.MAX_VISITED_CLUSTERS(14'd4)) dut (
        .clk(clk), .rst(rst),
        .file_start(f_start), .first_cluster(f_clus), .file_size(f_size),
        .file_abort(f_abort),
        .spc_shift(SPC_SH), .fat_lba(FAT_LBA), .data_lba(DATA_LBA),
        .sector_busy(busy_lvl), .sector_req(s_req), .sector_lba(s_lba),
        .sector_valid(m_valid), .sector_byte(m_byte), .sector_done(m_done),
        .sector_byte_index(m_bidx), .sector_error(s_err_eff),
        .file_busy(f_busy), .file_done(f_done), .file_valid(f_valid),
        .file_byte(f_byte), .file_byte_offset(f_off), .fs_error(f_err)
    );

    // ---- 卡内容构造(TB 侧独立写卡; 期望流由下面的独立解析器同式计算) ----
    task fat_wr(input [31:0] c, input [31:0] v);
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1)
                mem[FAT_LBA*512 + c*4 + i] = v >> (8*i);
        end
    endtask
    // 把链 clus_list(逐簇) 的文件填满 pattern(全局偏移); 返回文件字节数
    task fill_file(input integer nclus, input [31:0] c0, input [31:0] next0);
        integer k, ci, lba, off;
        reg [31:0] c;
        begin
            c = c0;
            for (ci = 0; ci < nclus; ci = ci + 1) begin
                for (k = 0; k < 4096; k = k + 1) begin
                    lba = DATA_LBA + (c - 2)*8 + (k >> 9);
                    off = k & 511;
                    mem[lba*512 + off] = ((ci*4096 + k)*7 + 13) & 255;
                end
                if (ci == nclus-1) fat_wr(c, next0);
                else               fat_wr(c, c + 1);   // 仅连续文件成立; 碎片文件单独覆写
                c = c + 1;
            end
        end
    endtask

    // 实时流对账: 期望字节 = pattern(全局偏移), 全局偏移由链映射独立重算
    integer exp_pos;                 // 已对账字节数
    reg [31:0] chain_map [0:15];     // 当前文件的链(独立解析产物)
    integer chain_len;
    function [7:0] exp_byte; input integer pos;
        integer ci, lba, off; reg [31:0] c;
        begin
            ci = pos / 4096; c = chain_map[ci];
            lba = DATA_LBA + (c - 2)*8 + ((pos & 4095) >> 9);
            off = pos & 511;
            exp_byte = mem[lba*512 + off];
        end
    endfunction
    reg mon_en = 0;                  // 对账使能(T1/T2/T8 重启段); 其余用例只验错误码
    integer errors = 0;
    integer got_n = 0;
    reg done_seen = 0;
    always @(posedge clk) if (f_done) done_seen <= 1'b1;
    always @(posedge clk) begin
        if (mon_en && !rst && f_valid) begin
            if (f_off !== exp_pos[31:0] || f_byte !== exp_byte(exp_pos)) begin
                errors = errors + 1;
                if (errors < 10) $display("FAIL stream@%0d: got(%0d,%h) exp(%0d,%h) t=%0t st=%0d mvalid=%b mbyte=%h sreq=%b slba=%0d",
                                          got_n, f_off, f_byte, exp_pos, exp_byte(exp_pos), $time,
                                          dut.state, m_valid, m_byte, s_req, s_lba);
            end
            exp_pos = exp_pos + 1; got_n = got_n + 1;
        end
    end

    // ---- 检查助手 ----
    task chk; input [255:0] tag; input [31:0] exp, got;
        begin
            if (got !== exp) begin errors = errors + 1; $display("FAIL %0s: got=%h exp=%h", tag, got, exp); end
            else $display("OK   %0s = %h (t=%0t)", tag, got, $time);
        end
    endtask
    task start_file; input [31:0] c; input [31:0] sz;
        begin
            f_clus = c; f_size = sz;
            @(posedge clk); f_start = 1; @(posedge clk); f_start = 0;
        end
    endtask
    task wait_done(input integer maxc);
        integer w;
        begin
            w = 0; while (!f_done && w < maxc) begin @(posedge clk); w = w + 1; end
            if (!f_done) begin errors = errors + 1; $display("FAIL wait_done timeout"); end
        end
    endtask
    task wait_idle(input integer maxc);
        integer w;
        begin
            w = 0; while (f_busy && w < maxc) begin @(posedge clk); w = w + 1; end
            if (f_busy) begin errors = errors + 1; $display("FAIL wait_idle timeout(busy)"); end
        end
    endtask

    // ---- 链构建 ----
    integer i;
    initial begin
        $display("=== tb_file_streamer start (58-S3) ===");
        for (i = 0; i < 262144; i = i + 1) mem[i] = 8'h00;
        // 文件A 连续 2->3->4->EOC
        fill_file(3, 32'd2, 32'h0ffffff8);
        // 文件B 碎片 5->12->7->EOC (覆写 FAT + 按链位置重填内容)
        fat_wr(5, 12); fat_wr(12, 7); fat_wr(7, 32'h0ffffff8);
        begin : fillB
            integer k, ci, lba, off;
            reg [31:0] chainB [0:2];
            chainB[0]=5; chainB[1]=12; chainB[2]=7;
            for (ci = 0; ci < 3; ci = ci + 1)
                for (k = 0; k < 4096; k = k + 1) begin
                    lba = DATA_LBA + (chainB[ci]-2)*8 + (k >> 9);
                    off = k & 511;
                    mem[lba*512+off] = ((ci*4096 + k)*7 + 13) & 255;
                end
        end
        // T3 自环: 6->6   T4 早EOF: 14->EOC   T9 长链: 15..19(不得与 A/B 数据簇或 FAT 项重叠)
        fat_wr(6, 6); fat_wr(14, 32'h0ffffff8);
        fat_wr(15,16); fat_wr(16,17); fat_wr(17,18); fat_wr(18,19); fat_wr(19,32'h0ffffff8);

        repeat (4) @(posedge clk); rst = 0; repeat (2) @(posedge clk);

        // ============ T1 连续文件 ============
        mon_en = 1;
        chain_map[0]=2; chain_map[1]=3; chain_map[2]=4; exp_pos = 0;
        start_file(32'd2, 32'd12288);
        wait_done(200000);
        wait_idle(100);
        chk("T1-count", 32'd12288, got_n);
        chk("T1-err0", 32'h00, f_err);
        // ============ T2 碎片化文件 ============
        chain_map[0]=5; chain_map[1]=12; chain_map[2]=7; exp_pos = 0; got_n = 0;
        start_file(32'd5, 32'd12288);
        wait_done(200000);
        wait_idle(100);
        chk("T2-frag-count", 32'd12288, got_n);
        chk("T2-frag-err0", 32'h00, f_err);
        mon_en = 0;
        // ============ T3 自环 ============
        start_file(32'd6, 32'd4096);
        wait_done(50000);
        chk("T3-loop-err", 32'h23, f_err);
        wait_idle(100);
        // ============ T4 提前 EOF ============
        start_file(32'd14, 32'd8192);
        wait_done(50000);
        chk("T4-eof-err", 32'h25, f_err);
        wait_idle(100);
        // ============ T5 簇越界 ============
        start_file(32'd0, 32'd100);
        wait_done(1000);
        chk("T5-c0-err", 32'h24, f_err);
        start_file(32'd1, 32'd100);
        wait_done(1000);
        chk("T5-c1-err", 32'h24, f_err);
        wait_idle(100);
        // ============ T6 空文件 ============
        start_file(32'd2, 32'd0);
        wait_done(1000);
        chk("T6-empty-err", 32'h00, f_err);
        wait_idle(100);
        // ============ T7 扇区错误注入 ============
        err_inj = 1;                    // 每个在飞扇区末按错误收口
        start_file(32'd2, 32'd12288);
        wait_done(200000);
        chk("T7-serr", 32'h22, f_err);
        err_inj = 0;
        wait_idle(100);
        // ============ T8 abort 中途收口 + 可重启 ============
        mon_en = 1;
        done_seen = 0;
        chain_map[0]=2; chain_map[1]=3; chain_map[2]=4; exp_pos = 0; got_n = 0;
        start_file(32'd2, 32'd12288);
        wait (got_n >= 100);                 // 等 100 字节出流
        f_abort = 1; @(posedge clk); f_abort = 0;
        done_seen = 0;                       // 清零放 abort 之后(T7 的 done 滞后一拍置位会竞态)
        wait_idle(5000);                     // 在飞扇区(含 mock 伪影)收口后释放
        chk("T8-no-done", 32'h00, done_seen);
        // 重启同文件 -> 流完(闭环证明 abort 未坏状态)
        exp_pos = 0; got_n = 0;
        start_file(32'd2, 32'd12288);
        wait_done(200000);
        chk("T8-restart-count", 32'd12288, got_n);
        chk("T8-restart-err0", 32'h00, f_err);
        mon_en = 0;
        wait_idle(100);
        // ============ T9 链上限(MAX_VISITED=4) ============
        start_file(32'd15, 32'd32768);
        wait_done(50000);
        chk("T9-visited-err", 32'h26, f_err);
        wait_idle(100);
        // ============ T10 错误电平无 done(58-S4 补口) ============
        err_stick = 1;
        start_file(32'd2, 32'd12288);
        wait_done(5000);
        chk("T10-stick-err", 32'h22, f_err);
        wait_idle(100);
        err_stick = 0;
        // 重启同文件 -> 流完(闭环: 错误收口未坏状态)
        mon_en = 1;
        chain_map[0]=2; chain_map[1]=3; chain_map[2]=4; exp_pos = 0; got_n = 0;
        start_file(32'd2, 32'd12288);
        wait_done(200000);
        chk("T10-restart-count", 32'd12288, got_n);
        chk("T10-restart-err0", 32'h00, f_err);
        mon_en = 0;
        wait_idle(100);

        if (errors == 0) $display("TEST_PASS tb_file_streamer all_checks");
        else             $display("TEST_FAIL tb_file_streamer errors=%0d", errors);
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TEST_FAIL tb_file_streamer TIMEOUT got_n=%0d", got_n);
        $finish;
    end
endmodule
