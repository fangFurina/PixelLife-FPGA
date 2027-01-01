`timescale 1ns/1ps
/*********************************************************************
 * tb_ax_debounce.v -- 45-S1 新增：消抖件单元 TB（本件此前无独立 TB）
 *
 * 为什么要它：S1 把计数器位宽 32 -> 20（阈值 1,000,000 拍仍须可达）。
 * 本 TB 用**默认参数**（N=20 / FREQ=50 / MAX_TIME=20）直接验证：
 *   D1 按下后按下沿出现在 1,000,000 拍附近（窗口 ±15 拍）
 *   D2 阈值之前不得提前产生沿
 *   D3 按下后稳定电平 button_out = 0，保持期间不重复触发
 *   D4 松开沿同样出现在 1,000,000 拍附近
 *   D5 毛刺免疫：0.2ms 窄脉冲不产生任何事件；随后正常按下仍按时出沿
 *********************************************************************/
module tb_ax_debounce;
  localparam integer T = 1000000;        // 20ms @ 50MHz

  reg clk = 0, rst = 1, btn = 1;
  always #10 clk = ~clk;                 // 50MHz

  wire pos, neg, bo;
  ax_debounce dut(.clk(clk), .rst(rst), .button_in(btn),
                  .button_posedge(pos), .button_negedge(neg), .button_out(bo));

  integer cyc = 0;
  integer n_press = 0, n_rel = 0;
  always @(posedge clk) begin
    cyc = cyc + 1;
    if (neg) n_press = n_press + 1;
    if (pos) n_rel   = n_rel + 1;
  end

  integer errors = 0;
  integer t0, dc;
  task chk;
    input        cond;
    input [255:0] tag;
    begin
      if (cond) $display("  PASS %0s", tag);
      else begin errors = errors + 1; $display("  FAIL %0s", tag); end
    end
  endtask

  initial begin
    rst = 1; btn = 1;
    repeat (5) @(posedge clk);
    rst = 0;
    repeat (5) @(posedge clk);

    // ---- D1 / D2 / D3：按下 ----
    @(negedge clk); btn = 1'b0;
    t0 = cyc; n_press = 0;
    while ((cyc - t0) < (T + 5000) && n_press == 0) @(posedge clk);
    dc = cyc - t0;
    $display("  [info] press edge @ %0d cycles (expect %0d)", dc, T);
    chk(n_press == 1, "D1 press edge fired exactly once");
    chk(dc >= (T - 15) && dc <= (T + 15), "D1 press edge at 1,000,000 cycles");
    repeat (100) @(posedge clk);
    chk(bo == 1'b0, "D3 stable level = 0 while held");
    repeat (100) @(posedge clk);
    chk(bo == 1'b0 && n_press == 1, "D3 no retrigger while held");

    // ---- D4：松开 ----
    @(negedge clk); btn = 1'b1;
    t0 = cyc; n_rel = 0;
    while ((cyc - t0) < (T + 5000) && n_rel == 0) @(posedge clk);
    dc = cyc - t0;
    $display("  [info] release edge @ %0d cycles (expect %0d)", dc, T);
    chk(n_rel == 1, "D4 release edge fired exactly once");
    chk(dc >= (T - 15) && dc <= (T + 15), "D4 release edge at 1,000,000 cycles");

    // ---- D5：毛刺免疫 + 重新计时 ----
    repeat (20) @(posedge clk);
    n_press = 0;
    @(negedge clk); btn = 1'b0;          // 0.2ms 窄脉冲
    repeat (10000) @(posedge clk);
    @(negedge clk); btn = 1'b1;
    repeat (T + 5000) @(posedge clk);
    chk(n_press == 0, "D5 0.2ms glitch produces no press event");
    n_press = 0;
    @(negedge clk); btn = 1'b0;
    t0 = cyc;
    while ((cyc - t0) < (T + 5000) && n_press == 0) @(posedge clk);
    dc = cyc - t0;
    chk(n_press == 1 && dc >= (T - 15) && dc <= (T + 15), "D5 normal press after glitch still on time");

    if (errors == 0) $display("TEST_PASS: tb_ax_debounce 8/8");
    else             $display("TEST_FAIL: tb_ax_debounce errors=%0d", errors);
    $finish;
  end
endmodule
