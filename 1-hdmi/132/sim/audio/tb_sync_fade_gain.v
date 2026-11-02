`timescale 1ns/1ps
/*********************************************************************
 * tb_sync_fade_gain.v -- 61-S1: 起播软启动单元 TB(蓝本 003/49废物 同名 TB)
 * 同文件两个顶层: FADE_EN=1 行为版 + FADE_EN=0 恒等旁路版(参数分支
 * 常量折叠, 无 generate, 单库两 vsim)。
 * 断言(行为版):
 *   FD2 触发静默: trig 后 96 节拍 out=0。
 *   FD3 斜坡: ramp 4..0 每级 24 节拍, out === 拼接符号扩展真值(TB 手写)。
 *   FD4 valid 穿透。
 *   FD5 触发后 192 节拍回满幅。
 *   FD6 晚触发护栏(61-S1 缺陷专属): 样本先流动、trig 后到 -- 复现
 *       "wav_req 先抬、契约层攒满 384 样本后 wav_active 才抬"的桥级时序:
 *       trig 之前流过的样本逐位直通(相位不受影响), trig 之后恰 96 节拍
 *       静默, 随后 96 节拍斜坡, 淡入窗**覆盖 trig 之后的首个真样本**。
 *   FD7 重触发: 斜坡进行中再次 trig -> 重新从静默起步(欠载恢复语义)。
 * 断言(旁路版): 全程 out === in(含 trig 期间)。
 *********************************************************************/
module tb_sync_fade_gain;
  reg clk = 0, rst_n = 0;
  always #12.5 clk = ~clk;
  reg [15:0] stk = 0;
  reg        a48_strobe = 0;
  always @(posedge clk) begin
    if (stk == 16'd19) begin stk <= 0; a48_strobe <= 1'b1; end
    else begin stk <= stk + 16'd1; a48_strobe <= 1'b0; end
  end
  reg        in_valid = 0;
  reg signed [15:0] in_l = 16'sd12000, in_r = -16'sd8000;
  reg        trig = 0;
  wire       out_valid;
  wire signed [15:0] out_l, out_r;
  sync_fade_gain #(.FADE_EN(1)) dut(
    .clk_pixel(clk), .rst_n(rst_n), .a48_strobe(a48_strobe), .trig(trig),
    .in_valid(in_valid), .in_l(in_l), .in_r(in_r),
    .out_valid(out_valid), .out_l(out_l), .out_r(out_r));

  task wait_strobes(input integer n);
    integer t;
    begin
      t = 0;
      while (t < n) begin
        @(posedge clk);
        if (a48_strobe) t = t + 1;
      end
    end
  endtask

  // 期望真值(TB 手写, 与 RTL 拼接口径一致)
  reg signed [15:0] exp_l;
  always @* begin
    if (dut.in_blank || trig)      exp_l = 16'sd0;
    else if (dut.ramp == 3'd0)     exp_l = in_l;
    else if (dut.ramp == 3'd1)     exp_l = {in_l[15], in_l[15:1]};
    else if (dut.ramp == 3'd2)     exp_l = {in_l[15], in_l[15], in_l[15:2]};
    else if (dut.ramp == 3'd3)     exp_l = {in_l[15], in_l[15], in_l[15], in_l[15:3]};
    else                           exp_l = {in_l[15], in_l[15], in_l[15], in_l[15], in_l[15:4]};
  end

  // FD8 独立节拍计数模型(反空洞护栏, 不引用任何 dut 内部状态):
  //   trig 后第 n 个节拍(1 起): n<=96 静默 / 97..120 > >4 / 121..144 > >3 /
  //   145..168 > >2 / 169..192 > >1 / 193 起满幅。
  function [15:0] exp_by_n; input integer n; input signed [15:0] s;
    begin
      if (n <= 96)       exp_by_n = 16'sd0;
      else if (n <= 120) exp_by_n = {s[15], s[15], s[15], s[15], s[15:4]};
      else if (n <= 144) exp_by_n = {s[15], s[15], s[15], s[15:3]};
      else if (n <= 168) exp_by_n = {s[15], s[15], s[15:2]};
      else if (n <= 192) exp_by_n = {s[15], s[15:1]};
      else               exp_by_n = s;
    end
  endfunction

  integer errors = 0;
  integer k, n;
  initial begin
    rst_n = 0; repeat(5) @(posedge clk); rst_n = 1; repeat(5) @(posedge clk);

    // FD4 valid 穿透
    in_valid = 1;
    wait_strobes(10);
    if (out_valid !== 1'b1) begin errors=errors+1; $display("FAIL FD4 valid"); end

    // FD2/FD3: 触发后逐节拍比对(96 blank + 96 ramp = 192 节拍)
    trig = 1; @(posedge clk); trig = 0;
    for (k = 0; k < 250; k = k + 1) begin
      wait_strobes(1);
      if (out_l !== exp_l) begin
        errors = errors + 1;
        $display("FAIL FD2/3 @%0d: out=%0d exp=%0d (blank=%b ramp=%0d)",
                 k, out_l, exp_l, dut.in_blank, dut.ramp);
      end
    end
    $display("NOTE FD2/FD3 done");

    // FD5: 之后保持满幅
    wait_strobes(100);
    if (dut.ramp !== 3'd0) begin errors=errors+1; $display("FAIL FD5 ramp!=0"); end
    if (out_l !== in_l)    begin errors=errors+1; $display("FAIL FD5 out!=in"); end
    $display("NOTE FD5 done");

    // FD6: 晚触发护栏 -- 样本先流动(trig 未到, 逐位直通), trig 后到:
    //   静默窗恰 96 节拍且覆盖 trig 之后的首个真样本, 窗后 192 节拍回满幅。
    wait_strobes(20);
    for (k = 0; k < 15; k = k + 1) begin          // trig 前: 样本在流, 必须直通
      wait_strobes(1);
      if (out_l !== in_l) begin
        errors = errors + 1; $display("FAIL FD6 pre-trig passthrough @%0d", k);
      end
    end
    trig = 1; @(posedge clk); trig = 0;
    n = 0;
    for (k = 0; k < 96; k = k + 1) begin          // trig 后 96 节拍: 恒 0(含首个真样本)
      wait_strobes(1); n = n + 1;
      if (out_l !== 16'sd0) begin
        errors = errors + 1;
        $display("FAIL FD6 blank @%0d: out=%0d (淡入窗未覆盖 trig 后首个真样本)", n, out_l);
      end
    end
    for (k = 0; k < 96; k = k + 1) begin          // 96 节拍斜坡
      wait_strobes(1);
      if (out_l !== exp_l) begin
        errors = errors + 1; $display("FAIL FD6 ramp @%0d: out=%0d exp=%0d", k, out_l, exp_l);
      end
    end
    wait_strobes(10);
    if (out_l !== in_l) begin errors=errors+1; $display("FAIL FD6 post out!=in"); end
    $display("NOTE FD6 done");

    // FD7: 斜坡进行中重触发 -> 重新从静默起步(欠载恢复语义)
    trig = 1; @(posedge clk); trig = 0;
    wait_strobes(120);                            // 第 120 节拍: 斜坡最轻档(> >4)
    if (dut.in_blank !== 1'b0) begin errors=errors+1; $display("FAIL FD7 setup: still blank"); end
    if (dut.ramp != 3'd4)    begin errors=errors+1; $display("FAIL FD7 setup: ramp=%0d exp 4", dut.ramp); end
    if (out_l === in_l)      begin errors=errors+1; $display("FAIL FD7 setup: full amp in ramp phase (49 版死斜坡症状)"); end
    trig = 1; @(posedge clk); trig = 0;           // 重触发
    wait_strobes(1);
    if (dut.in_blank !== 1'b1) begin errors=errors+1; $display("FAIL FD7 retrigger not blanking"); end
    for (k = 0; k < 95; k = k + 1) begin          // 前 1 拍预检 + 95 = 96 节拍静默
      wait_strobes(1);
      if (out_l !== 16'sd0) begin
        errors = errors + 1; $display("FAIL FD7 re-blank @%0d: out=%0d", k, out_l);
      end
    end
    $display("NOTE FD7 done");

    // FD8: 独立节拍计数模型抽查(反空洞) -- 各档边界 + 中点, 期望值只由
    // "trig 后第几个节拍"算出, 不引用 dut 状态(49 版 TB 在此处全绿的教训)。
    trig = 1; @(posedge clk); trig = 0;
    for (k = 1; k <= 210; k = k + 1) begin
      wait_strobes(1);
      if (k == 1 || k == 96 || k == 97 || k == 110 || k == 120 || k == 121 ||
          k == 130 || k == 144 || k == 145 || k == 160 || k == 168 || k == 169 ||
          k == 180 || k == 192 || k == 193 || k == 210) begin
        if (out_l !== $signed(exp_by_n(k, in_l))) begin
          errors = errors + 1;
          $display("FAIL FD8 @n=%0d: out=%0d exp=%0d", k, out_l, $signed(exp_by_n(k, in_l)));
        end
      end
    end
    $display("NOTE FD8 done (independent strobe-count model)");

    if (errors == 0) $display("TB_SYNC_FADE_GAIN ALL PASS");
    else             $display("TB_SYNC_FADE_GAIN FAILED errors=%0d", errors);
    $finish;
  end
  initial begin
    #50_000_000;
    $display("TB_SYNC_FADE_GAIN TIMEOUT errors=%0d", errors);
    $finish;
  end
endmodule

module tb_sync_fade_gain_byp;
  reg clk = 0, rst_n = 0;
  always #12.5 clk = ~clk;
  reg [15:0] stk = 0;
  reg        a48_strobe = 0;
  always @(posedge clk) begin
    if (stk == 16'd19) begin stk <= 0; a48_strobe <= 1'b1; end
    else begin stk <= stk + 16'd1; a48_strobe <= 1'b0; end
  end
  reg        in_valid = 0;
  reg signed [15:0] in_l = 16'sd12345, in_r = -16'sd20000;
  reg        trig = 0;
  wire       out_valid;
  wire signed [15:0] out_l, out_r;
  sync_fade_gain #(.FADE_EN(0)) dut(
    .clk_pixel(clk), .rst_n(rst_n), .a48_strobe(a48_strobe), .trig(trig),
    .in_valid(in_valid), .in_l(in_l), .in_r(in_r),
    .out_valid(out_valid), .out_l(out_l), .out_r(out_r));
  integer errors = 0;
  integer k;
  initial begin
    rst_n = 0; repeat(5) @(posedge clk); rst_n = 1;
    in_valid = 1;
    for (k = 0; k < 500; k = k + 1) begin
      @(posedge clk);
      #1;   // 让连续赋值稳定后再采样(避免与刺激同沿竞态)
      if (out_valid !== in_valid || out_l !== in_l || out_r !== in_r) begin
        errors = errors + 1;
        $display("FAIL FD1 bypass @k=%0d: v=%b l=%0d r=%0d in=(%0d,%0d)", k, out_valid, out_l, out_r, in_l, in_r);
      end
      if (k == 250) begin trig = 1; in_l = -16'sd30000; end
      if (k == 251) trig = 0;
    end
    if (errors == 0) $display("TB_SYNC_FADE_GAIN_BYP ALL PASS");
    else             $display("TB_SYNC_FADE_GAIN_BYP FAILED errors=%0d", errors);
    $finish;
  end
endmodule
