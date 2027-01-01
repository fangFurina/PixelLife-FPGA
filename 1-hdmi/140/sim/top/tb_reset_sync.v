`timescale 1ns/1ps
/*********************************************************************
 * tb_reset_sync.v -- 51-S1 单元 TB: 复位同步器(异步压下 / 同步释放)
 *
 * 被检模块: src/reset_sync.v (讲义第六讲 §2.6.1)
 * 时钟: 20ns 周期(50MHz), 与 clk 域同口径; 时钟可被停摆(A5 用)。
 *
 * A1 复位期间恒 0   : ext_rst_n=0 期间连放 3 拍, 每拍输出都是 0
 * A2 异步压下       : 已释放态下, 在"时钟沿刚过 1ns"落 ext_rst_n -> 1ns 后输出已为 0,
 *                     远早于下一拍(还有 19ns) => 压下走的是异步分支, 不是等时钟
 * A3 释放恰 2 拍    : 释放点居中 -> 释放后第 1 个时钟沿仍为 0, 第 2 个才抬升
 * A4 释放沿贴边     : 释放点分别落在"时钟沿前 1ns"/"沿后 1ns" -> 仍是**恰 2 拍**
 *                     (量化: 不出现 1 拍或 3 拍 —— 这就是消除恢复时间竞争的判据)
 * A5 无时钟也能压下 : clk 钳低停摆后落 ext_rst_n -> 输出照样立刻为 0
 * A5b 释放需时钟    : clk 停摆时抬起 ext_rst_n -> 输出**保持 0**(证明释放路径是寄存器,
 *                     不是组合直通; 否则本模块等价于一根线)
 * A6 恢复时钟可抬升 : 时钟恢复后释放, 仍恰 2 拍; 重复一次验可重复性
 *
 * 判据口径: 用 !== 比较(能抓 X), 采样点统一"@(posedge clk) 后 #1"(NBA 已收敛)。
 *********************************************************************/
module tb_reset_sync;

    reg  clk       = 1'b0;
    reg  clk_en    = 1'b0;      // 1 = 时钟翻转; 0 = 停摆
    reg  ext_rst_n = 1'b0;
    wire rst_n_sync;

    integer errors = 0;
    integer k;

    always #10 if (clk_en) clk = ~clk;

    reset_sync dut (
        .clk        (clk       ),
        .ext_rst_n  (ext_rst_n ),
        .rst_n_sync (rst_n_sync)
    );

    // ---------------- 检查助手 ----------------
    task chk;
        input [255:0] tag;
        input         exp;
        input         got;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%b exp=%b (t=%0t)", tag, got, exp, $time);
            end else begin
                $display("OK   %0s = %b (t=%0t)", tag, got, $time);
            end
        end
    endtask

    // 释放复位并数"释放后第几个时钟沿才抬升"(期望恰 2)
    task rel_measure;
        input integer dly;      // 相对"时钟沿 + 1ns"的释放偏移(ns)
        input [255:0] tag;
        begin
            ext_rst_n = 1'b0;
            repeat (2) @(posedge clk);
            #1;
            if (dly > 0) #(dly);
            ext_rst_n = 1'b1;
            k = 0;
            while ((rst_n_sync !== 1'b1) && (k < 6)) begin
                @(posedge clk);
                #1;
                k = k + 1;
            end
            if (k !== 2) begin
                errors = errors + 1;
                $display("FAIL %0s: release_latency=%0d edges (exp 2) (t=%0t)", tag, k, $time);
            end else begin
                $display("OK   %0s release_latency=2 edges (t=%0t)", tag, $time);
            end
            repeat (2) @(posedge clk);
            #1;
        end
    endtask

    // ---------------- 主体 ----------------
    initial begin
        $display("=== tb_reset_sync start (51-S1) ===");

        // ============ A1 复位期间恒 0 ============
        clk_en    = 1'b1;
        ext_rst_n = 1'b0;
        repeat (3) @(posedge clk);
        #1;
        chk("A1-rst-assert-hold", 1'b0, rst_n_sync);

        // ============ A2 异步压下(不等时钟沿) ============
        ext_rst_n = 1'b1;       // 先释放, 用两拍抬升到"已工作"态
        repeat (2) @(posedge clk);
        #1;                     // 此刻 = 时钟沿 + 1ns, 距下一拍 19ns
        chk("A2-pre-released-high", 1'b1, rst_n_sync);
        ext_rst_n = 1'b0;       // 在"沿 + 1ns"处落下复位(远离时钟沿)
        #1;                     // 只等 1ns(远早于下一拍)
        chk("A2-async-assert", 1'b0, rst_n_sync);

        // ============ A3 释放恰 2 拍(居中) ============
        rel_measure(0, "A3-release-mid");

        // ============ A4 释放沿贴边(前 1ns / 后 1ns) ============
        rel_measure(18, "A4-release-1ns-before-edge");
        rel_measure(20, "A4-release-1ns-after-edge");

        // ============ A5 无时钟也能压下 / 停摆时不抬升 ============
        rel_measure(0, "A5-pre-released");
        clk_en = 1'b0;          // 停摆时钟
        #1;
        clk = 1'b0;             // 直接钳到低电平(不再有沿)
        #50;
        chk("A5-stopped-still-high", 1'b1, rst_n_sync);
        ext_rst_n = 1'b0;
        #1;
        chk("A5-assert-without-clock", 1'b0, rst_n_sync);
        ext_rst_n = 1'b1;       // 抬起, 但时钟仍停摆
        #50;
        chk("A5-release-needs-clock", 1'b0, rst_n_sync);

        // ============ A6 时钟恢复后抬升 + 可重复 ============
        clk_en = 1'b1;
        rel_measure(0, "A6-resume-release");
        rel_measure(0, "A6-repeat-release");

        // ============ 总结 ============
        if (errors == 0) $display("TEST_PASS tb_reset_sync all_checks");
        else             $display("TEST_FAIL tb_reset_sync errors=%0d", errors);
        $finish;
    end

    // 超时保护(TB 自锁时给出可判读的失败码)
    initial begin
        #200000;
        $display("TEST_FAIL tb_reset_sync TIMEOUT");
        $finish;
    end

endmodule
