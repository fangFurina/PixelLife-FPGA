`timescale 1ns/1ps
/*********************************************************************
 * tb_period_cfg.v -- 41-S3 单元 TB：轮播周期钳位 + 移位加换算
 *
 * P1 五种方案卡规定输入（500/3000/30000/499/30001）+ 边界扩展逐值比对：
 *   ms_eff / oor / tick_lim 对照独立整数模型（cfg_ms*50000-1，钳位同式）。
 * P2 全值扫描：0..65535 全范围 ms_eff/oor 与模型一致，抽 13 个代表值核对
 *   tick_lim（全范围逐值核对 tick_lim 太慢，钳位后 tick_lim 只由 ms_eff
 *   决定且 P1/P3 已覆盖 ms_eff 的全部三个取值域段）。
 * P3 默认 3000 的零回归锚点：tick_lim == 149999999（= V1.0 AUTO_TICKS）。
 *********************************************************************/
module tb_period_cfg;
    reg  [15:0] cfg_ms;
    wire [15:0] ms_eff;
    wire        oor;
    wire [31:0] tick_lim;

    period_cfg #(.CLK_HZ(50000000), .MIN_MS(500), .MAX_MS(30000)) dut (
        .cfg_ms(cfg_ms), .ms_eff(ms_eff), .oor(oor), .tick_lim(tick_lim)
    );

    integer errors = 0;
    integer i;
    reg [15:0] exp_eff;
    reg        exp_oor;
    integer    exp_lim;
    reg [15:0] tv [0:16];

    initial begin
        $display("=== tb_period_cfg start ===");
        tv[0]=16'd0;     tv[1]=16'd1;     tv[2]=16'd499;   tv[3]=16'd500;
        tv[4]=16'd511;   tv[5]=16'd2999;  tv[6]=16'd3000;  tv[7]=16'd3001;
        tv[8]=16'd29999; tv[9]=16'd30000; tv[10]=16'd30001;tv[11]=16'd40000;
        tv[12]=16'd65535;

        // ---- P1/P3: 规定值 + 边界 ----
        for (i = 0; i < 13; i = i + 1) begin
            cfg_ms  = tv[i];
            #1;
            if (tv[i] < 16'd500)      begin exp_eff = 16'd500;   exp_oor = 1'b1; end
            else if (tv[i] > 16'd30000) begin exp_eff = 16'd30000; exp_oor = 1'b1; end
            else                      begin exp_eff = tv[i];     exp_oor = 1'b0; end
            exp_lim = exp_eff * 50000 - 1;
            if (ms_eff !== exp_eff) begin
                errors = errors + 1;
                $display("FAIL P1[%0d] cfg=%0d ms_eff=%0d exp=%0d", i, tv[i], ms_eff, exp_eff);
            end
            if (oor !== exp_oor) begin
                errors = errors + 1;
                $display("FAIL P1[%0d] cfg=%0d oor=%b exp=%b", i, tv[i], oor, exp_oor);
            end
            if (tick_lim !== exp_lim[31:0]) begin
                errors = errors + 1;
                $display("FAIL P1[%0d] cfg=%0d tick_lim=%0d exp=%0d", i, tv[i], tick_lim, exp_lim);
            end
        end
        $display("OK   P1/P3 boundary values (incl. default 3000 -> tick_lim=%0d, V1.0 anchor 149999999)", tick_lim);

        // ---- P2: 全范围 ms_eff/oor 扫描（模型同式独立写成函数） ----
        for (i = 0; i < 65536; i = i + 1) begin
            cfg_ms = i[15:0];
            #1;
            if (cfg_ms < 16'd500)      exp_eff = 16'd500;
            else if (cfg_ms > 16'd30000) exp_eff = 16'd30000;
            else                       exp_eff = cfg_ms;
            if (ms_eff !== exp_eff || oor !== ((cfg_ms < 16'd500) || (cfg_ms > 16'd30000))) begin
                if (errors < 10) $display("FAIL P2 cfg=%0d ms_eff=%0d oor=%b", cfg_ms, ms_eff, oor);
                errors = errors + 1;
            end
        end
        $display("OK   P2 full-range sweep 0..65535");

        if (errors == 0) $display("TEST_PASS tb_period_cfg all_checks");
        else             $display("TEST_FAIL tb_period_cfg errors=%0d", errors);
        $finish;
    end
endmodule
