`timescale 1ns/1ps
/*********************************************************************
 * tb_key_route.v -- P5a Step2 定稿门 TB (29 工程) / 45-S3 扩展为策略层 TB
 * 一、模式路由矩阵(原样保留): 2 模式 × 4 键, 逐事件断言(脉冲=1 且其余=0, 下一拍全 0):
 *   KEY1(复位): 复位期间任意按键 -> 事件全 0(不响应);
 *   KEY2: 图像=无路由事件(切图事件门在 key_input.k2_img_ev) / 音频=aud_next_ev;
 *   KEY3: image=param_bump / audio=无路由(79-a1-01 起空闲);
 *   KEY4: 图像=tone_trig(非交互兼容) / 音频=aud_play_ev;
 *   IR数字1(ir_tone_req): 任意模式=测试音触发(79-a1-02 免模式门, 窗口仅超时自关)。
 * 二、45-S3 策略断言(自 top.v 收拢的四段映射, 逐寄存器等价):
 *   P1 复位态: bright/contrast=5/5 中性, play_toggle=0, track_next=0, tone_en=0;
 *   P2 图像+param_sel=0: KEY3 -> bright 递增, 10 环绕到 0, contrast 不动;
 *   P3 图像+param_sel=1: KEY3 -> contrast 递增, bright 不动;
 *   P4 音频 KEY4: play_toggle 翻转 0->1->0; 拨回图像 -> 立即清;
 *   P5 音频 KEY2: track_next 拉宽恰 8 拍、每事件一次;
 *   P6 图像 KEY4: tone_en 拉起, TONE_CYCLES(缩时参数)后自动关断。
 * seg_mux_mode: 图像 digit5/3/1=index/auto/state + digit0=1; 音频 digit3=WAV 数 + digit0=2。
 *********************************************************************/
module tb_key_route;
    localparam [27:0] TONE_TEST_CYCLES = 28'd1000;   // 仿真缩时: 20us 窗口

    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;      // 50 MHz

    reg  mode_audio = 0;
    reg  k2_press = 0, k3_press = 0, k4_press = 0;
    reg  ir_tone_req = 0;
    reg  ir_param_up = 0, ir_param_dn = 0, ir_param_obj = 0;   // 92-a3
    reg  ir_trk_next = 0, ir_trk_prev = 0;                     // 92-a3
    reg  param_sel = 0;
    wire [3:0] bright_lvl, contrast_lvl;
    wire aud_play_toggle, aud_track_next, tone_en_3s;
    wire aud_track_prev;                                       // 92-a3
    wire param_bump, tone_trig;
    wire aud_next_ev, aud_test_ev, aud_play_ev;
    wire aud_prev_ev;                                          // 92-a3

    key_route #(.TONE_CYCLES(TONE_TEST_CYCLES)) dut(
        .clk(clk), .rst_n(rst_n), .mode_audio(mode_audio),
        .k2_press(k2_press), .k3_press(k3_press), .k4_press(k4_press),
        .ir_tone_req(ir_tone_req),
        .ir_param_up(ir_param_up), .ir_param_dn(ir_param_dn), .ir_param_obj(ir_param_obj),
        .ir_trk_next(ir_trk_next), .ir_trk_prev(ir_trk_prev),
        .param_sel(param_sel),
        .bright_lvl(bright_lvl), .contrast_lvl(contrast_lvl),
        .aud_play_toggle(aud_play_toggle), .aud_track_next(aud_track_next),
        .aud_track_prev(aud_track_prev),
        .tone_en_3s(tone_en_3s),
        .param_bump(param_bump), .tone_trig(tone_trig),
        .aud_next_ev(aud_next_ev), .aud_test_ev(aud_test_ev), .aud_play_ev(aud_play_ev),
        .aud_prev_ev(aud_prev_ev));

    // ---- seg_mux_mode 并联检查(45-S1 修: seg_wav 给独特码型, 漏接必被抓) ----
    reg  [6:0] seg_index = 7'b101_0101, seg_auto = 7'b010_1010, seg_state = 7'b001_0011;
    reg  [6:0] seg_wav = 7'b011_0110;
    wire [6:0] d5,d4,d3,d2,d1,d0;
    seg_mux_mode dutm(.mode_audio(mode_audio),
                      .seg_index(seg_index), .seg_auto(seg_auto), .seg_state(seg_state),
                      .seg_wav(seg_wav),
                      .d5(d5), .d4(d4), .d3(d3), .d2(d2), .d1(d1), .d0(d0));

    integer errors = 0;

    task pulse_key(input integer k);    // 丝印 KEYk press 脉冲 1 拍
        begin
            @(posedge clk);
            if(k==2) k2_press <= 1'b1;
            if(k==3) k3_press <= 1'b1;
            if(k==4) k4_press <= 1'b1;
            @(posedge clk);
            k2_press <= 1'b0; k3_press <= 1'b0; k4_press <= 1'b0;
            @(posedge clk);   // 事件寄存器输出拍(在本拍 active 区读事件)
        end
    endtask

    task pulse_ir(input integer kind);   // 92-a3: 1拍 IR 脉冲 (1=tone 2=up 3=dn 4=obj 5=trk_next 6=trk_prev)
        begin
            @(posedge clk);
            if(kind==1) ir_tone_req <= 1'b1;
            if(kind==2) ir_param_up <= 1'b1;
            if(kind==3) ir_param_dn <= 1'b1;
            if(kind==4) ir_param_obj <= 1'b1;
            if(kind==5) ir_trk_next <= 1'b1;
            if(kind==6) ir_trk_prev <= 1'b1;
            @(posedge clk);
            ir_tone_req <= 1'b0; ir_param_up <= 1'b0; ir_param_dn <= 1'b0;
            ir_param_obj <= 1'b0; ir_trk_next <= 1'b0; ir_trk_prev <= 1'b0;
            @(posedge clk);
        end
    endtask

    task pulse_ir1;                  // IR 数字1 请求脉冲 1 拍(79-a1-01)
        begin
            @(posedge clk); ir_tone_req <= 1'b1;
            @(posedge clk); ir_tone_req <= 1'b0;
            @(posedge clk);
        end
    endtask

    // 事件向量 {param,tone,anext,avol,aplay} 期望值逐一断言
    task expect_ev(input ep, input et, input ean, input eav, input eap, input [255:0] tag);
        begin
            if(param_bump!==ep)  begin errors=errors+1; $display("FAIL %0s: param=%b exp=%b", tag, param_bump, ep); end
            if(tone_trig!==et)   begin errors=errors+1; $display("FAIL %0s: tone=%b exp=%b", tag, tone_trig, et); end
            if(aud_next_ev!==ean)begin errors=errors+1; $display("FAIL %0s: anext=%b exp=%b", tag, aud_next_ev, ean); end
            if(aud_test_ev!==eav) begin errors=errors+1; $display("FAIL %0s: atest=%b exp=%b", tag, aud_test_ev, eav); end
            if(aud_play_ev!==eap)begin errors=errors+1; $display("FAIL %0s: aplay=%b exp=%b", tag, aud_play_ev, eap); end
        end
    endtask

    task chk(input cond, input [255:0] tag);
        begin
            if (cond) $display("  PASS %0s", tag);
            else begin errors = errors + 1; $display("  FAIL %0s", tag); end
        end
    endtask

    task chk_seg;
        begin
            if(!mode_audio) begin
                if(d5!==seg_index||d4!==7'b111_1111||d3!==seg_auto||d2!==7'b111_1111||
                   d1!==seg_state||d0!==7'b111_1001) begin
                    errors = errors + 1;
                    $display("FAIL seg-image: d=%b %b %b %b %b %b", d5,d4,d3,d2,d1,d0);
                end
            end else begin
                if(d5!==7'b100_0000||d4!==7'b111_1111||d3!==seg_wav||d2!==7'b111_1111||
                   d1!==7'b100_0000||d0!==7'b010_0100) begin
                    errors = errors + 1;
                    $display("FAIL seg-audio: d=%b %b %b %b %b %b", d5,d4,d3,d2,d1,d0);
                end
            end
        end
    endtask

    integer k, tn_len, tn_max, tn_ev, tn_d;
    initial begin
        // ---- KEY1 行: 复位期间任意键不响应 + P1 复位态 ----
        k2_press = 1; k3_press = 1; k4_press = 1;
        repeat(4) @(posedge clk);
        expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "reset-row-all-keys");
        k2_press = 0; k3_press = 0; k4_press = 0;
        rst_n = 1;
        repeat(2) @(posedge clk);
        chk(bright_lvl===4'd5 && contrast_lvl===4'd5, "P1 reset levels 5/5");
        chk(aud_play_toggle===1'b0 && aud_track_next===1'b0 && tone_en_3s===1'b0, "P1 reset policies idle");

        // ---- 默认图像模式 ----
        mode_audio = 1'b0;
        repeat(2) @(posedge clk);
        chk_seg();

        // ---- 图像模式矩阵: KEY2=无路由事件(切图门在 key_input) / KEY3=param / KEY4=tone ----
        pulse_key(2);
        expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "image-KEY2-no-event");
        @(posedge clk);
        pulse_key(3);
        expect_ev(1'b1,1'b0,1'b0,1'b0,1'b0, "image-KEY3-matrix");
        @(posedge clk); expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "image-KEY3-clear");
        pulse_key(4);
        expect_ev(1'b0,1'b1,1'b0,1'b0,1'b0, "image-KEY4-matrix");
        @(posedge clk); expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "image-KEY4-clear");

        // ---- P2: 图像 + param_sel=0 -> bright 递增, contrast 不动 ----
        // 注意: 上面矩阵段的 image-KEY3-matrix 按键本身也是一次真实调参(策略在
        // key_route 内), bright 已被推到 6 —— 期望值从这里续算。
        param_sel = 1'b0;
        pulse_key(3); repeat(2) @(posedge clk);
        chk(bright_lvl===4'd7 && contrast_lvl===4'd5, "P2 bright 6->7");
        pulse_key(3); repeat(2) @(posedge clk);
        chk(bright_lvl===4'd8, "P2 bright 7->8");
        // 推到 10 再按一次 -> 环绕 0
        repeat(2) begin pulse_key(3); repeat(2) @(posedge clk); end   // 9,10
        chk(bright_lvl===4'd10, "P2 bright reaches 10");
        pulse_key(3); repeat(2) @(posedge clk);
        chk(bright_lvl===4'd0 && contrast_lvl===4'd5, "P2 bright wraps 10->0");

        // ---- P3: param_sel=1 -> contrast 递增, bright 不动 ----
        param_sel = 1'b1;
        pulse_key(3); repeat(2) @(posedge clk);
        chk(contrast_lvl===4'd6 && bright_lvl===4'd0, "P3 contrast 5->6");

        // ---- 音频模式矩阵 + P4/P5 ----
        mode_audio = 1'b1;
        repeat(2) @(posedge clk);
        chk_seg();
        pulse_key(2);
        expect_ev(1'b0,1'b0,1'b1,1'b0,1'b0, "audio-KEY2-matrix");
        @(posedge clk); expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "audio-KEY2-clear");
        pulse_key(3);
        expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "audio-KEY3-freed");
        repeat(2) @(posedge clk);
        chk(bright_lvl===4'd0 && contrast_lvl===4'd6, "P4 audio-KEY3 does not bump levels");
        // ---- 79-a1-01: IR 数字1 -> 音频测试音窗口 ----
        pulse_ir1;
        expect_ev(1'b0,1'b1,1'b0,1'b1,1'b0, "audio-IR1-matrix");
        @(posedge clk); expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "audio-IR1-clear");
        chk(tone_en_3s===1'b1, "IR1 tone window rises");
        repeat(TONE_TEST_CYCLES + 20) @(posedge clk);
        chk(tone_en_3s===1'b0, "IR1 tone window expires");
        pulse_key(4);
        expect_ev(1'b0,1'b0,1'b0,1'b0,1'b1, "audio-KEY4-matrix");
        @(posedge clk); expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "audio-KEY4-clear");
        repeat(2) @(posedge clk);
        chk(aud_play_toggle===1'b1, "P4 play_toggle 0->1");
        pulse_key(4); repeat(2) @(posedge clk);
        chk(aud_play_toggle===1'b0, "P4 play_toggle 1->0 (second press)");
        // P5: 音频 KEY2 -> track_next 拉宽 8 拍(监视器逐拍计宽, 不受采样起点影响)
        tn_len = 0; tn_max = 0; tn_ev = 0; tn_d = 0;
        @(posedge clk); k2_press = 1'b1;
        @(posedge clk); k2_press = 1'b0;
        repeat(20) begin
            @(posedge clk);
            if (aud_track_next === 1'b1) begin
                tn_len = tn_len + 1;
                if (!tn_d) tn_ev = tn_ev + 1;
                if (tn_len > tn_max) tn_max = tn_len;
            end else tn_len = 0;
            tn_d = aud_track_next;
        end
        chk(tn_ev === 1, "P5 track_next fired once");
        chk(tn_max === 8, "P5 track_next width = 8");
        // P4b: 播放中拨回图像 -> play_toggle 立即清
        pulse_key(4); repeat(2) @(posedge clk);
        chk(aud_play_toggle===1'b1, "P4b playing");
        mode_audio = 1'b0;
        repeat(2) @(posedge clk);
        chk(aud_play_toggle===1'b0, "P4b mode flip clears play_toggle");

        // ---- P6: 图像 KEY4 -> tone_en 拉起, TONE_CYCLES 后自动关 ----
        repeat(2) @(posedge clk);
        pulse_key(4); repeat(2) @(posedge clk);
        chk(tone_en_3s===1'b1, "P6 tone_en rises");
        repeat(TONE_TEST_CYCLES + 20) @(posedge clk);
        chk(tone_en_3s===1'b0, "P6 tone_en expires after TONE_CYCLES");
        // ---- 图像模式 IR 数字1 亦可触发(79-a1-02 免模式门) ----
        pulse_ir1;
        expect_ev(1'b0,1'b1,1'b0,1'b1,1'b0, "image-IR1-works");
        @(posedge clk);
        chk(tone_en_3s===1'b1, "image-IR1 tone window rises");
        repeat(TONE_TEST_CYCLES + 20) @(posedge clk);
        chk(tone_en_3s===1'b0, "image-IR1 tone window expires");

        // ---- P7 (92-a3): IR ↑/↓ 档位增减(夹取不回绕) + '5' 对象切换(与 SW4 并联) ----
        // 前情: P4b 后 bright=0 contrast=6(P3 段), mode_audio=0
        chk(bright_lvl===4'd0 && contrast_lvl===4'd6, "P7 entry levels 0/6");
        pulse_ir(4); repeat(2) @(posedge clk);          // '5' -> 对象翻转(SW4=1 ^ tgl=1 -> 亮度)
        pulse_ir(2); repeat(2) @(posedge clk);          // ↑ 亮度 0->1(夹取下限之上)
        chk(bright_lvl===4'd1 && contrast_lvl===4'd6, "P7 IR up bright 0->1");
        pulse_ir(3); repeat(2) @(posedge clk);          // ↓ 亮度回 0, 再夹在 0
        pulse_ir(3); repeat(2) @(posedge clk);
        chk(bright_lvl===4'd0, "P7 IR down clamps at 0");
        pulse_ir(4); repeat(2) @(posedge clk);          // '5' 再翻 -> 对象回对比度(SW4=1 ^ tgl=0)
        pulse_ir(2); repeat(2) @(posedge clk);
        chk(contrast_lvl===4'd7 && bright_lvl===4'd0, "P7 object back to contrast");
        repeat(4) begin pulse_ir(2); repeat(2) @(posedge clk); end   // 7,8,9,10
        chk(contrast_lvl===4'd10, "P7 contrast reaches 10");
        pulse_ir(2); repeat(2) @(posedge clk);          // 上限夹取(不回绕)
        chk(contrast_lvl===4'd10, "P7 IR up clamps at 10 (no wrap)");
        // 音频模式下 ↑/↓ 同样可调(表 §二)
        mode_audio = 1'b1; repeat(2) @(posedge clk);
        pulse_ir(3); repeat(2) @(posedge clk);
        chk(contrast_lvl===4'd9, "P7 audio-mode IR down works");
        mode_audio = 1'b0; repeat(2) @(posedge clk);

        // ---- P8 (92-a3): IR 换曲事件 = 音频模式 RIGHT(经 keymap 门), prev 同模板 8 拍 ----
        mode_audio = 1'b1; repeat(2) @(posedge clk);
        pulse_ir(5);
        expect_ev(1'b0,1'b0,1'b1,1'b0,1'b0, "audio-IR-RIGHT-next-ev");
        @(posedge clk); expect_ev(1'b0,1'b0,1'b0,1'b0,1'b0, "audio-IR-RIGHT-clear");
        pulse_ir(6);
        chk(aud_prev_ev===1'b1, "audio-IR-LEFT prev ev fires");
        @(posedge clk); chk(aud_prev_ev===1'b0, "audio-IR-LEFT ev clears");
        // prev 输出拉宽恰 8 拍(与 next 同模板)
        tn_len = 0; tn_max = 0; tn_ev = 0; tn_d = 0;
        pulse_ir(6);
        repeat(20) begin
            @(posedge clk);
            if (aud_track_prev === 1'b1) begin
                tn_len = tn_len + 1;
                if (!tn_d) tn_ev = tn_ev + 1;
                if (tn_len > tn_max) tn_max = tn_len;
            end else tn_len = 0;
            tn_d = aud_track_prev;
        end
        chk(tn_ev === 1, "P8 track_prev fired once");
        chk(tn_max === 8, "P8 track_prev width = 8");
        mode_audio = 1'b0; repeat(2) @(posedge clk);

        // ---- 模式切换中按住按键: 事件跟随切换后模式(准静态路由, 无串扰) ----
        mode_audio = 1'b0; repeat(2) @(posedge clk);
        k4_press = 1'b1;
        @(posedge clk); mode_audio = 1'b1;   // 按住期间切模式
        @(posedge clk); k4_press = 1'b0;
        @(posedge clk);
        expect_ev(1'b0,1'b0,1'b0,1'b0,1'b1, "switch-hold-KEY4-routed-audio");

        if(errors==0) $display("TB_KEY_ROUTE ALL PASS");
        else          $display("TB_KEY_ROUTE FAILED errors=%0d", errors);
        $finish;
    end

    initial begin
        #1_000_000;
        $display("TB_KEY_ROUTE TIMEOUT");
        $finish;
    end
endmodule
