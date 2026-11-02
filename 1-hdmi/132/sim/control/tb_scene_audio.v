`timescale 1ns/1ps
/*********************************************************************
 * tb_scene_audio.v -- 83-a2 夜景动态场景 WAV 联动单元 TB(theme_player)
 *
 * 83-a2 最终实现 = 最小门数组合式: theme_play = theme_play_fsm |
 * (scene_q & scene_aud_ok)。TB 扮演 night_scene_ctrl 的 dyn_active(直接
 * 驱动 scene_on)与 wav_stream_player(aud_busy/aud_eot)。合同(81 交接 §9):
 *   A1 场景提交(音频有效)  : theme_play 场景分量随 scene_on(经一级同步)
 *                            置 1 并保持; 选曲口 theme_track_sel_valid=1 且
 *                            sel=当前主题(T2)绑定槽(player 起播=从头)
 *   A2 曲尾 aud_eot        : 请求电平不撤(player 内 play_arm 自清即停,
 *                            动画继续循环不重启曲; EOT 行为由
 *                            tb_wav_stream_player 覆盖, 此处只锁合同)
 *   A3 场景退出(fall)      : theme_play 立即(<=2 拍)随场景撤销
 *   A4 重入                : 新边沿再次置 1(player 新 flush 从头)
 *   A5 aud_busy 高         : 场景分量照常置 1(电平设计无等待门)
 *   A6 缺音频主题          : 场景分量恒 0, 不放别曲
 *   A7 wav_count=0         : 同 A6
 *   A8 起播期取消          : 场景分量跟脚退出, 无残留 1
 *   A9 极速脉冲            : 1 拍场景脉冲 -> 至多 2 拍请求毛刺后回 0
 *   A10 confirm 回归       : scene_on=0 时确认事务原行为不变(FSM 分量)
 * 判据: !== 抓 X; FAIL 计数 + TEST_PASS/TEST_FAIL。
 *********************************************************************/
module tb_scene_audio;
    reg  clk = 0, rst = 1;
    always #10 clk = ~clk;

    integer errors = 0; integer scene_theme;

    // 绑定输入(准静态): 主题2=夜景(本 TB 的场景主题), 默认音频有效
    reg  [3:0] theme_img_found = 4'b1111;
    reg  [1:0] theme_bank0 = 2'd0, theme_bank1 = 2'd1;
    reg  [1:0] theme_bank2 = 2'd2, theme_bank3 = 2'd3;
    reg  [2:0] bank_theme0 = 3'd0, bank_theme1 = 3'd1;
    reg  [2:0] bank_theme2 = 3'd2, bank_theme3 = 3'd3;
    reg  [3:0] theme_audio_valid = 4'b1111;
    reg  [1:0] theme_slot0 = 2'd0, theme_slot1 = 2'd1;
    reg  [1:0] theme_slot2 = 2'd2, theme_slot3 = 2'd3;
    reg  [3:0] bank_valid = 4'b1111;
    reg  [2:0] wav_count = 3'd3;

    reg        confirm_stb = 0;
    reg  [1:0] confirm_bank = 0;
    reg        display_busy = 0;
    reg  [1:0] display_bank = 0;
    reg        aud_busy = 0, aud_eot = 0;
    reg        scene_on = 0;

    wire       theme_play, theme_track_load, theme_track_sel_valid;
    wire [1:0] theme_track, theme_track_sel;
    wire [1:0] active_theme, theme_err;
    wire       active_theme_valid, theme_commit;
    wire [3:0] theme_img_ok_mask, theme_aud_ok_mask;

    theme_player dut(
        .clk(clk), .rst(rst),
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
        .scene_on(scene_on),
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
                $display("OK   %0s = %h (t=%0t)", tag, got, $time);
            end
        end
    endtask

    // ★ task input 按值拷贝一次, 条件不能当参数传 —— 专用 task 引用活信号
    task wait_play; input [255:0] tag; input integer lim;
        integer i;
        begin
            for(i=0;i<lim;i=i+1) begin
                if (theme_play) i = lim + 1;
                else @(posedge clk);
            end
            if (!theme_play) begin
                errors = errors + 1;
                $display("FAIL %0s: timeout waiting play (t=%0t)", tag, $time);
            end
        end
    endtask
    task wait_no_play; input [255:0] tag; input integer lim;
        integer i;
        begin
            for(i=0;i<lim;i=i+1) begin
                if (!theme_play) i = lim + 1;
                else @(posedge clk);
            end
            if (theme_play) begin
                errors = errors + 1;
                $display("FAIL %0s: timeout waiting play fall (t=%0t)", tag, $time);
            end
        end
    endtask

    task pulse_aud_eot;
        begin
            @(negedge clk); aud_eot = 1; @(negedge clk); aud_eot = 0;
        end
    endtask

    // 建立夜景静态前提: 一次跟随 bank2 的显示事务 -> active_theme=2
    task night_static_txn;
        begin
            @(negedge clk); display_bank = 2'd2; display_busy = 1;
            repeat (3) @(negedge clk); display_busy = 0;
            repeat (2) @(negedge clk);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk); rst = 0;
        repeat (2) @(negedge clk);

        // 前提: 夜景静态已提交(active_theme=2)
        night_static_txn;
        chk("pre theme", 32'd2, {30'd0, active_theme});
        chk("pre sel_valid", 32'd1, {31'd0, theme_track_sel_valid});
        chk("pre sel slot", 32'd2, {30'd0, theme_track_sel});

        // ---- A1: 场景提交 -> 场景分量置 1 并保持 ----
        scene_on = 1;
        wait_play("A1 rise", 4);
        chk("A1 sel slot", 32'd2, {30'd0, theme_track_sel});
        repeat (5) @(negedge clk);
        chk("A1 held", 32'd1, {31'd0, theme_play});

        // ---- A2: 曲尾 -> 请求电平保持(player 内部自停) ----
        pulse_aud_eot;
        repeat (3) @(negedge clk);
        chk("A2 request held", 32'd1, {31'd0, theme_play});

        // ---- A3: 场景退出 -> 请求撤销 ----
        scene_on = 0;
        wait_no_play("A3 fall", 4);

        // ---- A4: 重入 -> 再次置 1 ----
        scene_on = 1;
        wait_play("A4 rise", 4);
        scene_on = 0;
        wait_no_play("A4 fall", 4);

        // ---- A5: aud_busy 高时照常置 1(电平设计无等待门) ----
        aud_busy = 1; scene_on = 1;
        wait_play("A5 rise while busy", 4);
        scene_on = 0; aud_busy = 0;
        wait_no_play("A5 fall", 4);

        // ---- A6: 缺音频主题 -> 场景分量恒 0 ----
        @(negedge clk); theme_audio_valid = 4'b1011;   // bit2=0
        scene_on = 1;
        repeat (8) @(negedge clk);
        chk("A6 no play", 32'd0, {31'd0, theme_play});
        scene_on = 0;
        repeat (2) @(negedge clk);
        @(negedge clk); theme_audio_valid = 4'b1111;

        // ---- A7: wav_count=0 -> 同 A6 ----
        @(negedge clk); wav_count = 3'd0;
        scene_on = 1;
        repeat (8) @(negedge clk);
        chk("A7 no play", 32'd0, {31'd0, theme_play});
        scene_on = 0;
        repeat (2) @(negedge clk);
        @(negedge clk); wav_count = 3'd3;

        // ---- A8: 起播期取消(aud_busy 高时退出) ----
        aud_busy = 1; scene_on = 1;
        wait_play("A8 rise", 4);
        scene_on = 0;                                  // 场景退出
        wait_no_play("A8 fall", 4);
        repeat (4) @(negedge clk); aud_busy = 0;
        repeat (4) @(negedge clk);
        chk("A8 stays off", 32'd0, {31'd0, theme_play});

        // ---- A9: 1 拍场景脉冲 -> 至多 2 拍毛刺后回 0 ----
        scene_on = 1;
        @(negedge clk); scene_on = 0;
        repeat (6) @(negedge clk);
        chk("A9 no stuck play", 32'd0, {31'd0, theme_play});

        // ---- A10: confirm 回归(scene_on=0): 确认 T1 -> FSM 分量原行为 ----
        @(negedge clk); confirm_bank = 2'd1; confirm_stb = 1;
        @(negedge clk); confirm_stb = 0;
        @(negedge clk); display_bank = 2'd1; display_busy = 1;
        repeat (3) @(negedge clk); display_busy = 0;
        wait_play("A10 confirm play", 20);
        chk("A10 theme", 32'd1, {30'd0, active_theme});
        pulse_aud_eot;
        wait_no_play("A10 eot stop", 4);

        // 95: all three scenes use their own audio validity and binding.
        for(scene_theme=0;scene_theme<3;scene_theme=scene_theme+1) begin
            scene_on=0;theme_audio_valid=4'b1111;
            @(negedge clk);display_bank=scene_theme;display_busy=1;
            repeat(3)@(negedge clk);display_busy=0;repeat(3)@(negedge clk);
            theme_audio_valid=(4'b0001 << scene_theme);scene_on=1;
            repeat(3)@(negedge clk);
            chk("95 own audio without others",1,{31'd0,theme_play});
            chk("95 own slot",scene_theme,{30'd0,theme_track_sel});
            theme_audio_valid=4'b1111 & ~(4'b0001 << scene_theme);
            repeat(3)@(negedge clk);
            chk("95 missing own audio",0,{31'd0,theme_play});
            scene_on=0;repeat(3)@(negedge clk);
        end
        theme_audio_valid=4'b1111;
        if (errors == 0) $display("TEST_PASS tb_scene_audio all_checks");
        else             $display("TEST_FAIL tb_scene_audio errors=%0d", errors);
        $finish;
    end

    initial begin
        #200000;
        $display("TEST_FAIL tb_scene_audio TIMEOUT");
        $finish;
    end
endmodule
