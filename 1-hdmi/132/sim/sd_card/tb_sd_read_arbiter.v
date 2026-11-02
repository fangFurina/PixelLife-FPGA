`timescale 1ns/1ps
/*********************************************************************
 * tb_sd_read_arbiter.v -- 54-A2/A2b/A6-S1 总线仲裁器单元 TB
 * A2b 起允许线(scan_start/aud_bus_ready)为**寄存一拍输出**(15 卡定式:
 * 组合引线当允许 = 高危形状), 总线 mux 仍纯组合。采样纪律: 驱动输入后
 * 等 2 拍再断言允许线(复位释放 1 拍 + 寄存 1 拍), 总线同拍采样。
 * 54-A6-S1: 第 4 主设备 fss —— mux 优先级 scan > audio > fss > bmp;
 * aud_bus_ready 在 fss 窗口内让路; fss_start 一次性允许(fss_tbl_done 熄火,
 * !sd_init_done 重燃), 且音频占用期间不放行。
 *********************************************************************/
module tb_sd_read_arbiter;
    reg clk = 0, rst = 1;
    always #10 clk = ~clk;      // 50 MHz

    reg  sd_init_done, reader_ready, scan_done;
    reg  scan_busy, scan_sd_read, aud_busy, aud_sd_read, bmp_sd_read;
    reg  [31:0] scan_sd_addr, aud_sd_addr, bmp_sd_addr;
    // 54-A6-S1: fss 侧 + 54-A6-S2: bmp 等表态(首扫放行判据)
    reg  fss_busy, fss_sd_read, fss_tbl_done, bmp_enum_wait;
    reg  [31:0] fss_sd_addr;

    wire scan_start, aud_bus_ready, fss_start, sd_sec_read;
    wire [31:0] sd_sec_read_addr;

    sd_read_arbiter dut(
        .clk(clk), .rst(rst),
        .sd_init_done(sd_init_done), .reader_ready(reader_ready), .scan_done(scan_done),
        .scan_busy(scan_busy), .scan_sd_read(scan_sd_read), .scan_sd_addr(scan_sd_addr),
        .aud_busy(aud_busy), .aud_sd_read(aud_sd_read), .aud_sd_addr(aud_sd_addr),
        .bmp_sd_read(bmp_sd_read), .bmp_sd_addr(bmp_sd_addr),
        .fss_busy(fss_busy), .fss_sd_read(fss_sd_read), .fss_sd_addr(fss_sd_addr),
        .fss_tbl_done(fss_tbl_done), .bmp_enum_wait(bmp_enum_wait),
        .scan_start(scan_start), .aud_bus_ready(aud_bus_ready), .fss_start(fss_start),
        .sd_sec_read(sd_sec_read), .sd_sec_read_addr(sd_sec_read_addr)
    );

    integer errors = 0;
    integer i, j, k;

    // 独立 oracle(TB 内另写): 采样纪律 = 输入驱动后等 2 个 posedge(寄存器
    // 必然捕获新输入) + 1 个 negedge(输出稳定), 此刻寄存输出应等于**当前输入**
    // 的组合式; 总线 mux 纯组合同拍比对。fss_ran 为一次性状态: TB 里用
    // fss_ran_m 镜像(上拍 tbl_done 置位 / !init 清零)。
    reg fss_ran_m = 0;
    always @(posedge clk or posedge rst) begin
        if (rst) fss_ran_m <= 1'b0;
        else begin
            if (!sd_init_done)     fss_ran_m <= 1'b0;
            else if (fss_tbl_done) fss_ran_m <= 1'b1;
        end
    end
    reg fss_ran_d = 0;   // 允许线比状态晚一拍(DUT 寄存), oracle 取镜像的上一拍值
    always @(posedge clk or posedge rst) begin
        if (rst) fss_ran_d <= 1'b0;
        else     fss_ran_d <= fss_ran_m;
    end

    task chk;
        input [255:0] tag;
        reg exp_start, exp_aok, exp_fss, exp_req;
        reg [31:0] exp_addr;
        begin
            exp_start = sd_init_done & reader_ready & ~scan_done;
            exp_aok   = reader_ready & scan_done & ~fss_busy;
            // 54-A6-S2: 首扫语义 —— init 后即放行, 不再等 scan_done(会死锁, 见仲裁器文件头)
            exp_fss   = sd_init_done & ~fss_ran_d & ~aud_busy & (reader_ready | bmp_enum_wait);
            if (scan_busy)      begin exp_req = scan_sd_read; exp_addr = scan_sd_addr; end
            else if (aud_busy)  begin exp_req = aud_sd_read;  exp_addr = aud_sd_addr;  end
            else if (fss_busy)  begin exp_req = fss_sd_read;  exp_addr = fss_sd_addr;  end
            else                begin exp_req = bmp_sd_read;  exp_addr = bmp_sd_addr;  end
            if (scan_start !== exp_start || aud_bus_ready !== exp_aok || fss_start !== exp_fss ||
                sd_sec_read !== exp_req || sd_sec_read_addr !== exp_addr) begin
                errors = errors + 1;
                $display("FAIL %0s: start=%b aok=%b fss=%b req=%b addr=%h (exp %b %b %b %b %h)",
                         tag, scan_start, aud_bus_ready, fss_start, sd_sec_read, sd_sec_read_addr,
                         exp_start, exp_aok, exp_fss, exp_req, exp_addr);
            end
        end
    endtask

    task step;
        begin
            repeat (2) @(posedge clk);
            @(negedge clk);
        end
    endtask

    initial begin
        rst = 1;
        repeat(6) @(negedge clk);
        rst = 0;
        repeat(2) @(negedge clk);   // 寄存器脱离复位并装载首拍
        scan_sd_addr = 32'h1111_0000;
        aud_sd_addr  = 32'h2222_0000;
        bmp_sd_addr  = 32'h3333_0000;
        fss_sd_addr  = 32'h4444_0000;
        fss_busy = 0; fss_sd_read = 0; fss_tbl_done = 0; bmp_enum_wait = 0;
        // 允许线 8 向量全遍历(总线保持 bmp 侧; fss 未收口/未占用)
        for (i = 0; i < 2; i = i + 1)
        for (j = 0; j < 2; j = j + 1)
        for (k = 0; k < 2; k = k + 1) begin
            sd_init_done = i[0]; reader_ready = j[0]; scan_done = k[0];
            scan_busy = 0; aud_busy = 0; bmp_sd_read = 1'b1;
            scan_sd_read = 0; aud_sd_read = 0;
            step; chk("perm-sweep-bmp");
        end
        // mux 优先级: scan 压一切(含 fss)
        sd_init_done = 1; reader_ready = 1; scan_done = 1;
        scan_busy = 1; scan_sd_read = 1; aud_busy = 1; aud_sd_read = 1; bmp_sd_read = 1;
        fss_busy = 1; fss_sd_read = 1;
        step; chk("prio-scan-over-all");
        // aud 压 fss 压 bmp
        scan_busy = 0;
        step; chk("prio-aud-over-fss-bmp");
        // fss 压 bmp(A6-S1 关键序: fss 在 bmp 之上, 防 bmp 扇区级抢占串台)
        aud_busy = 0;
        step; chk("prio-fss-over-bmp");
        // bmp 兜底
        fss_busy = 0;
        step; chk("prio-bmp-fallback");
        // scan_busy=1 但 scan_sd_read=0: 总线电平照 passthrough(请求线与窗口电平独立)
        scan_busy = 1; scan_sd_read = 0; aud_busy = 1;
        step; chk("passthrough-zero");
        // 允许线与总线窗口解耦: busy 窗口里 reader_ready 拉低, 允许线(寄存)应掉、总线不跟
        scan_busy = 0; aud_busy = 0; reader_ready = 0;
        step; chk("ready-drop-bus-hold");
        reader_ready = 1;

        // ---- 54-A6-S2: 开机首扫判据 —— bmp 停在等表态(reader_ready=0)也放行 ----
        sd_init_done = 1; reader_ready = 0; scan_done = 0; aud_busy = 0;   // 开机原貌
        bmp_enum_wait = 1;
        step; chk("boot-enumwait-fires");
        bmp_enum_wait = 0;                                                 // 既不等表也不空闲 -> 不放行
        step; chk("no-window-no-start");
        bmp_enum_wait = 1;

        // ---- 54-A6-S1/S2: fss_start 一次性允许的时序 ----
        sd_init_done = 1; reader_ready = 1; scan_done = 1; aud_busy = 0;
        // (先测 aud 门控项 —— 必须在 fss_ran 置位前: 音频占用期间不放行)
        aud_busy = 1; bmp_sd_read = 1;
        step; chk("aud-gates-fss-start");
        aud_busy = 0;
        step; chk("aud-release-fss-start");
        fss_busy = 1; bmp_sd_read = 1;    // fss 窗口内: aud 让路 + fss 占总线
        step; chk("fss-window-aud-yield");
        fss_tbl_done = 1;                 // 收口 -> 下一拍 fss_ran 置位
        step; chk("fss-tbl-done-set");
        fss_busy = 0;                     // 熄火后: fss_start 应掉(一次性)
        step; chk("fss-one-shot-off");
        fss_tbl_done = 0;
        step; chk("fss-stays-off");
        aud_busy = 1;                     // 音频占用期间不放行(在熄火前才可见差异, 此处回归确认 aud 项)
        step; chk("aud-busy-gate");
        aud_busy = 0;
        sd_init_done = 0;                 // 驱动重初始化 -> 一次性条件重燃
        step; chk("reinit-clears-ran");
        sd_init_done = 1;
        step; chk("fss-rearmed");

        if (errors == 0) $display("TB_SD_READ_ARBITER: ALL PASS");
        else             $display("TB_SD_READ_ARBITER: %0d ERRORS", errors);
        $finish;
    end
endmodule
