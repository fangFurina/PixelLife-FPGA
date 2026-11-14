`timescale 1ns/1ps
/*********************************************************************
 * tb_theme_switch.v -- 75-a2 主题提交 FSM 单元 TB(theme_player)
 *
 * 纯 FSM 单元(无 SD/显示模型): TB 扮演 four_bank_player(display_busy/
 * display_bank 的升-保持-落)与 wav_stream_player(aud_busy/aud_eot)。
 * 覆盖规划 §六/§九:
 *   S1 确认 T1       : 停音频->等图片事务->theme_track_load(T1 槽)->theme_play
 *                       ->active_theme=1+commit 脉冲
 *   S2 曲尾          : aud_eot -> theme_play 撤(播完即停)
 *   S3 再确认 T3     : 旧 theme_play 已停; 事务正确换槽
 *   S4 缺音频主题 T2 : 图片事务后仅提交主题(err=1), 不拉 theme_play
 *   S5 非主题 bank   : err=2, 状态机不离开 IDLE
 *   S6 普通切图跟随  : 无确认的显示事务完成 -> active_theme 跟 bank_theme
 *   S7 普通模式选曲  : theme_track_sel_valid/track = 当前主题绑定曲
 * 判据: !== 抓 X; FAIL 计数 + TEST_PASS/TEST_FAIL。
 *********************************************************************/
module tb_theme_switch;
    reg  clk = 0, rst = 1;
    always #10 clk = ~clk;

    integer errors = 0;

    // 绑定输入(准静态), 互逆乱序映射: bank0=主题1 bank1=主题0 bank2=主题3 bank3=主题2
    // 主题2 缺音频(audio_valid[2]=0); 槽位 theme0=0 theme1=1 theme3=2
    reg  [3:0] theme_img_found = 4'b1111;
    reg  [1:0] theme_bank0 = 2'd1, theme_bank1 = 2'd0;
    reg  [1:0] theme_bank2 = 2'd3, theme_bank3 = 2'd2;
    reg  [2:0] bank_theme0 = 3'd1, bank_theme1 = 3'd0;
    reg  [2:0] bank_theme2 = 3'd3, bank_theme3 = 3'd2;
    reg  [3:0] theme_audio_valid = 4'b1011;
    reg  [1:0] theme_slot0 = 2'd0, theme_slot1 = 2'd1;
    reg  [1:0] theme_slot2 = 2'd2, theme_slot3 = 2'd2;
    reg  [3:0] bank_valid = 4'b1111;
    reg  [2:0] wav_count = 3'd3;

    reg        confirm_stb = 0;
    reg  [1:0] confirm_bank = 0;
    reg        display_busy = 0;
    reg  [1:0] display_bank = 0;
    reg        aud_busy = 0, aud_eot = 0;

    wire       theme_play, theme_track_load, theme_track_sel_valid;
    wire [1:0] theme_track, theme_track_sel;
    wire [1:0] active_theme, theme_err;
    wire       active_theme_valid, theme_commit;
    wire [3:0] theme_img_ok_mask, theme_aud_ok_mask;

    theme_player dut(
        .clk(clk), .rst(rst), .scene_on(1'b0),
        .theme_img_found(theme_img_found),
        .theme_bank0(theme_bank0), .theme_bank1(theme_bank1),
        .theme_bank2(theme_bank2), .theme_bank3(theme_bank3),
        .bank_theme0(bank_theme0), .bank_theme1(bank_theme1),
        .bank_theme2(bank_theme2), .bank_theme3(bank_theme3),
        .theme_audio_valid(theme_audio_valid),
        .theme_slot0(theme_slot0), .theme_slot1(theme_slot1),
        .theme_slot2(theme_slot2), .theme_slot3(theme_slot3),
        .bank_valid(bank_valid),
        .confirm_stb(confirm_stb), .confirm_bank(confirm_bank),
        .display_busy(display_busy), .display_bank(display_bank),
        .aud_busy(aud_busy), .aud_eot(aud_eot), .wav_count(wav_count),
        .theme_play(theme_play), .theme_track(theme_track),
        .theme_track_load(theme_track_load),
        .theme_track_sel_valid(theme_track_sel_valid),
        .theme_track_sel(theme_track_sel),
        .active_theme(active_theme), .active_theme_valid(active_theme_valid),
        .theme_img_ok_mask(theme_img_ok_mask), .theme_aud_ok_mask(theme_aud_ok_mask),
        .theme_commit(theme_commit), .theme_err(theme_err));

    task chk; input [255:0] tag; input [31:0] exp, got;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got=%h exp=%h (t=%0t)", tag, got, exp, $time);
            end else begin
                $display("OK   %0s = %h (t=%0t)", tag, got, exp, $time);
            end
        end
    endtask
    // 确认脉冲
    task do_confirm; input [1:0] bank;
        begin
            @(posedge clk);
            confirm_stb <= 1; confirm_bank <= bank;
            @(posedge clk);
            confirm_stb <= 0;
        end
    endtask
    // 模拟图片显示事务: busy 升(bank 摆上)->保持 N 拍->落
    task run_display_txn; input [1:0] bank; input integer hold;
        integer i;
        begin
            @(posedge clk); display_busy <= 1; display_bank <= bank;
            for (i = 0; i < hold; i = i + 1) @(posedge clk);
            @(posedge clk); display_busy <= 0;
            repeat (3) @(posedge clk);
        end
    endtask
    // 等待 theme_play 上升(带超时)
    task wait_play; input integer lim;
        integer w;
        begin
            w = 0;
            while (!theme_play && w < lim) begin @(posedge clk); w = w + 1; end
        end
    endtask

    initial begin
        rst = 1;
        repeat (4) @(posedge clk);
        rst = 0;
        repeat (4) @(posedge clk);

        // ---- S6 先验证普通跟随(开机首图 = bank1 = 主题0) ----
        run_display_txn(2'd1, 5);
        chk("S6 active_theme", 32'd0, {30'd0, active_theme});
        chk("S6 active_valid", 32'd1, {31'd0, active_theme_valid});
        chk("S6 sel_valid", 32'd1, {31'd0, theme_track_sel_valid});
        chk("S6 sel_track", 32'd0, {30'd0, theme_track_sel});

        // ---- S1 确认 T1(focus=bank0): 停音频(本就停)->图片事务->起播槽1 ----
        do_confirm(2'd0);
        @(posedge clk);
        chk("S1 err", 32'd0, {30'd0, theme_err});
        fork
            run_display_txn(2'd0, 8);
            wait_play(200);
        join
        chk("S1 theme_play", 32'd1, {31'd0, theme_play});
        chk("S1 theme_track", 32'd1, {30'd0, theme_track});
        chk("S1 active_theme", 32'd1, {30'd0, active_theme});
        chk("S1 img_mask", 32'hF, {28'd0, theme_img_ok_mask});
        chk("S1 aud_mask", 32'hB, {28'd0, theme_aud_ok_mask});

        // ---- S2 曲尾: theme_play 撤 ----
        @(posedge clk); aud_eot <= 1;
        @(posedge clk); aud_eot <= 0;
        repeat (3) @(posedge clk);
        chk("S2 theme_play", 32'd0, {31'd0, theme_play});

        // ---- S3 再确认 T3(focus=bank2): 换槽 2 ----
        do_confirm(2'd2);
        fork
            run_display_txn(2'd2, 8);
            wait_play(200);
        join
        chk("S3 theme_play", 32'd1, {31'd0, theme_play});
        chk("S3 theme_track", 32'd2, {30'd0, theme_track});
        chk("S3 active_theme", 32'd3, {30'd0, active_theme});

        // ---- S2b 曲尾停 + S4 缺音频主题 T2(bank3) ----
        @(posedge clk); aud_eot <= 1;
        @(posedge clk); aud_eot <= 0;
        repeat (3) @(posedge clk);
        chk("S2b theme_play", 32'd0, {31'd0, theme_play});
        do_confirm(2'd3);                    // bank3 -> 主题2(缺音频)
        @(posedge clk);
        chk("S4 err", 32'd1, {30'd0, theme_err});
        fork
            run_display_txn(2'd3, 8);
        join
        repeat (10) @(posedge clk);
        chk("S4 theme_play", 32'd0, {31'd0, theme_play});
        chk("S4 active_theme", 32'd2, {30'd0, active_theme});
        chk("S4 active_valid", 32'd1, {31'd0, active_theme_valid});

        // ---- S5 非主题 bank 确认: err=2, 无事务、主题不换 ----
        bank_theme0 = 3'd4;                  // 临时把 bank0 标为非主题
        do_confirm(2'd0);
        repeat (5) @(posedge clk);
        chk("S5 err", 32'd2, {30'd0, theme_err});
        chk("S5 active_theme", 32'd2, {30'd0, active_theme});   // 未变
        bank_theme0 = 3'd1;

        // Display can start while the previous audio is still stopping.
        aud_busy = 1;
        do_confirm(2'd0);
        fork
            run_display_txn(2'd0, 12);
            begin
                repeat(6) @(posedge clk);
                aud_busy <= 0;
            end
        join
        wait_play(100);
        chk("S8 overlapping stop/display", 32'd1, {31'd0,theme_play});
        chk("S8 correct track", 32'd1, {30'd0,theme_track});
        if (errors == 0) $display("TEST_PASS tb_theme_switch all_checks");
        else             $display("TEST_FAIL tb_theme_switch errors=%0d", errors);
        $finish;
    end
endmodule
