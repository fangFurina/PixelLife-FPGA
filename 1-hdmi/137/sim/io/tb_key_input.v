`timescale 1ns/1ps
/*********************************************************************
 * tb_key_input.v -- 45-S2 新增: 按键输入层单元 TB(新模块必须有自己的 TB)
 *
 * 79-a1-05 重写: SW1 释放后 mode_audio 是**输入**(top.v IR-'#' 翻转 FF),
 * 本 TB 直接驱动该电平; SW1 消抖跟随用例全部退役。覆盖:
 *   K1 复位态: 三沿与事件全 0
 *   K2 图像模式(ma=0)按 KEY2: k2_press 恰一次且 ~1e6 拍处; k2_img_ev 恰一次、
 *      高电平持续恰 8 拍(跨域拉宽口径)
 *   K3 音频模式按 KEY2: k2_press 出沿, k2_img_ev 恒 0
 *   K4 ★R5 边缘行为: 音频模式按住 KEY2 不松手, 模式翻回图像
 *      -> 不得出现 k2_img_ev(遗留 bug 已修); 松开后图像模式再按 -> 正常出事件
 *   K5 KEY3/KEY4 按下沿各恰一次
 *   K6 0.2ms 毛刺不产生任何沿/事件
 *   K7 模式翻转本身(无按键沿)不产生任何事件
 *********************************************************************/
module tb_key_input;
  localparam integer T = 1000000;        // 20ms @ 50MHz

  reg clk = 0, rst_n = 0;
  always #10 clk = ~clk;                 // 50MHz

  reg ma = 1'b0;                         // 79-a1-05: 模式输入(默认图像, 同 top 复位值)
  reg k2 = 1'b1, k3 = 1'b1, k4 = 1'b1;   // 低有效: 1=松开

  wire k2_press, k3_press, k4_press, k2_img_ev;
  key_input dut(.clk(clk), .rst_n(rst_n),
                .mode_audio(ma),
                .key2_in(k2), .key3_in(k3), .key4_in(k4),
                .k2_press(k2_press), .k3_press(k3_press), .k4_press(k4_press),
                .k2_img_ev(k2_img_ev));

  integer cyc = 0;
  integer n_k2 = 0, n_k3 = 0, n_k4 = 0, n_ev = 0, ev_len = 0, ev_max = 0;
  reg ev_d = 0;
  always @(posedge clk) begin
    cyc = cyc + 1;
    if (k2_press) n_k2 = n_k2 + 1;
    if (k3_press) n_k3 = n_k3 + 1;
    if (k4_press) n_k4 = n_k4 + 1;
    if (k2_img_ev) begin
      if (!ev_d) n_ev = n_ev + 1;             // 沿计数: 8 拍脉冲只算一次事件
      ev_len = ev_len + 1;
      if (ev_len > ev_max) ev_max = ev_len;   // 记录最长连续高电平(期望 8)
    end else begin
      ev_len = 0;
    end
    ev_d = k2_img_ev;
  end

  integer errors = 0;
  integer t0, dc;
  task chk;
    input          cond;
    input [511:0] tag;
    begin
      if (cond) $display("  PASS %0s", tag);
      else begin errors = errors + 1; $display("  FAIL %0s", tag); end
    end
  endtask

  initial begin
    rst_n = 0; ma = 1'b0;
    repeat (5) @(posedge clk);
    rst_n = 1;
    repeat (5) @(posedge clk);

    // ---- K1 复位态 ----
    chk(n_k2 == 0 && n_k3 == 0 && n_k4 == 0 && n_ev == 0, "K1 no edges/events after reset");

    // ---- K7 模式翻转本身不产生事件 ----
    @(negedge clk); ma = 1'b1;
    repeat (50) @(posedge clk);
    @(negedge clk); ma = 1'b0;
    repeat (50) @(posedge clk);
    chk(n_ev == 0, "K7 mode flip alone produces no img event");

    // ---- K2 图像模式按 KEY2: 沿时刻 + 事件 8 拍 ----
    @(negedge clk); k2 = 1'b0;
    t0 = cyc; n_k2 = 0; n_ev = 0;
    while ((cyc - t0) < (T + 5000) && n_k2 == 0) @(posedge clk);
    dc = cyc - t0;
    $display("  [info] k2 press edge @ %0d cycles (expect %0d)", dc, T);
    chk(n_k2 == 1 && dc >= (T - 15) && dc <= (T + 15), "K2 k2_press once at ~1e6");
    // 事件应紧随其后 2 拍内出现, 事件恰一次, 整段高电平恰 8 拍
    t0 = cyc;
    while ((cyc - t0) < 100 && n_ev == 0) @(posedge clk);
    chk(n_ev == 1, "K2 k2_img_ev fired in image mode");
    t0 = cyc;
    while ((cyc - t0) < 100 && ev_len != 0) @(posedge clk);
    chk(ev_len == 0, "K2 k2_img_ev ended");
    chk(ev_max == 8, "K2 k2_img_ev width = 8 cycles");
    @(negedge clk); k2 = 1'b1;
    repeat (T + 5000) @(posedge clk);                 // 松开消抖, 计数清干净
    chk(n_ev == 1, "K2 release produces no extra img event");

    // ---- K3 音频模式按 KEY2 ----
    @(negedge clk); ma = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk); k2 = 1'b0;
    t0 = cyc; n_k2 = 0; n_ev = 0;
    while ((cyc - t0) < (T + 5000) && n_k2 == 0) @(posedge clk);
    chk(n_k2 == 1, "K3 k2_press fired in audio mode");
    repeat (200) @(posedge clk);
    chk(n_ev == 0, "K3 no k2_img_ev in audio mode");

    // ---- K4 ★R5 边缘: 音频模式按住 KEY2 -> 模式翻回图像 -> 不得切图 ----
    // (此刻 k2 仍按住, 无新沿)
    @(negedge clk); ma = 1'b0;
    repeat (3000) @(posedge clk);
    chk(n_ev == 0, "K4 NO img event after mode flip with k2 held (R5 fixed)");
    @(negedge clk); k2 = 1'b1;                        // 松手(松开沿不产生按下事件)
    repeat (T + 5000) @(posedge clk);
    chk(n_ev == 0, "K4 release after flip produces no event");
    // 图像模式重新按下 -> 正常出事件
    n_ev = 0;
    @(negedge clk); k2 = 1'b0;
    t0 = cyc;
    while ((cyc - t0) < (T + 5000) && n_ev == 0) @(posedge clk);
    chk(n_ev == 1, "K4 fresh press in image mode still fires");
    @(negedge clk); k2 = 1'b1;
    repeat (T + 5000) @(posedge clk);

    // ---- K5 KEY3/KEY4 按下沿 ----
    n_k3 = 0; n_k4 = 0;
    @(negedge clk); k3 = 1'b0;
    t0 = cyc;
    while ((cyc - t0) < (T + 5000) && n_k3 == 0) @(posedge clk);
    @(negedge clk); k3 = 1'b1;
    @(negedge clk); k4 = 1'b0;
    t0 = cyc;
    while ((cyc - t0) < (T + 5000) && n_k4 == 0) @(posedge clk);
    @(negedge clk); k4 = 1'b1;
    repeat (T + 5000) @(posedge clk);
    chk(n_k3 == 1, "K5 k3_press once");
    chk(n_k4 == 1, "K5 k4_press once");
    chk(n_ev == 1, "K5 k3/k4 produce no img event");

    // ---- K6 毛刺免疫 ----
    n_k2 = 0; n_ev = 0;
    @(negedge clk); k2 = 1'b0;                        // 0.2ms 窄脉冲
    repeat (10000) @(posedge clk);
    @(negedge clk); k2 = 1'b1;
    repeat (T + 5000) @(posedge clk);
    chk(n_k2 == 0 && n_ev == 0, "K6 0.2ms glitch produces nothing");

    if (errors == 0) $display("TEST_PASS: tb_key_input all_checks");
    else             $display("TEST_FAIL: tb_key_input errors=%0d", errors);
    $finish;
  end

  initial begin
    #600_000_000;   // 600ms 看门狗(全程 ~14M 拍, 见 K1~K7 各段 20ms 级等待)
    $display("TEST_FAIL: tb_key_input TIMEOUT errors=%0d", errors);
    $finish;
  end
endmodule
