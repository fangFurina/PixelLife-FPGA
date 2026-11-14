`timescale 1ns/1ps
module tb_thumbnail_ui;
    reg sysclk=0,sdclk=0,pixclk=0,rst_n=0;
    always #10 sysclk=~sysclk;
    always #11 sdclk=~sdclk;
    always #12.5 pixclk=~pixclk;
    reg ma=0,k2=0,k3=0,k4=0,param_sel=0,aud_busy=0,ir_dig1=0;
    reg [3:0] valid_mask=15;
    reg [15:0] period_ms=1000;
    wire image_toggle,image_ack,locked,req,view,ack,busy;
    wire [2:0] cmd;
    wire [1:0] focus,bank,read_bank,active_bank;
    wire ft,fa,cancel,theme_busy;
    wire [31:0] meta,active_meta;
    wire read_view,active_view,have,commit;
    wire [8:0] alpha;
    wire [3:0] bright,contrast;
    wire play,tone,next_track,next_ev;
    wire [15:0] last_period;
    wire confirm_stb, theme_play;
    wire [1:0] confirm_bank, theme_track;
    reg [5:0] phase=0;
    always @(posedge pixclk)if(!rst_n)phase<=0;else phase<=phase+1'b1;
    key_route #(.INTERACTIVE(1),.TONE_CYCLES(28'd199)) keys(
        .clk(sysclk),.rst_n(rst_n),.mode_audio(ma),
        .k2_press(k2),.k3_press(k3),.k4_press(k4),.param_sel(param_sel),
        .browse_mode(view),.image_busy(locked),.image_ack(image_ack),
        .image_toggle(image_toggle),.image_command(cmd),
        .image_cancel(cancel),.ir_action_valid(1'b0),.ir_action(3'd7),.ir_ui_status(),
        .ir_tone_req(ir_dig1),
        .ir_param_up(1'b0),.ir_param_dn(1'b0),.ir_param_obj(1'b0),.ir_trk_next(1'b0),.ir_trk_prev(1'b0),   // 92-a3
        .bright_lvl(bright),.contrast_lvl(contrast),
        .aud_play_toggle(play),.aud_track_next(next_track),.tone_en_3s(tone),
        .param_bump(),.tone_trig(),.aud_next_ev(next_ev),.aud_test_ev(),.aud_play_ev());
    four_bank_player #(.THUMBNAIL(1),.INTERACTIVE(1),.MS_DIV_LAST(16'd4)) player(
        .clk(sdclk),.rst(!rst_n),.sw_mode(1'b1),.key_next(1'b0),
        .aud_busy(aud_busy),.preload_done(1'b1),.period_ms(period_ms),.bank_valid(valid_mask),
        .meta0(32'h03200258),.meta1(32'h028001e0),.meta2(32'h03c002d0),.meta3(32'h03200258),
        .select_valid(1'b0),.select_bank(2'd0),.select_view(1'b0),
        .image_toggle(image_toggle),.image_command(cmd),.mode_audio(ma),
        .image_ack(image_ack),.image_locked(locked),.focus_gray(focus),
        .image_cancel(cancel),.focus_toggle(ft),.focus_ack(fa),.theme_busy(theme_busy),
        .confirm_stb(confirm_stb),.confirm_bank(confirm_bank),
        .ack_toggle(ack),.request_toggle(req),.request_bank(bank),.request_meta(meta),
        .request_view(view),.auto_mode(),.busy(busy),.last_period_ms(last_period));
    four_bank_display #(.THUMBNAIL(1)) display_ctrl(
        .clk(pixclk),.rst(!rst_n),.vs(phase<4),.prepare_tick(phase==32),
        .read_ack(!read_view && phase>=6 && phase<12),
        .request_toggle(req),.request_bank(bank),.request_meta(meta),
        .request_view(view),.thumbnail_ready(read_view),.ack_toggle(ack),
        .read_bank(read_bank),.active_bank(active_bank),.active_meta(active_meta),
        .read_thumbnail(read_view),.active_thumbnail(active_view),
        .have_image(have),.alpha(alpha),.commit(commit),.debug_state());
    thumbnail_focus focus_ctrl(.clk(pixclk),.rst(!rst_n),.frame_start(phase==0),
        .focus_gray(focus),.focus_toggle(ft),.focus_ack(fa),
        .view(active_view),.de(1'b0),.x(11'd0),.y(11'd0),.border());
    theme_player theme_ctrl(
        .scene_on(1'b0),
        .clk(sdclk),.rst(!rst_n),.theme_img_found(4'hf),
        .theme_bank0(2'd0),.theme_bank1(2'd1),.theme_bank2(2'd2),.theme_bank3(2'd3),
        .bank_theme0(3'd0),.bank_theme1(3'd1),.bank_theme2(3'd2),.bank_theme3(3'd3),
        .theme_audio_valid(4'hf),.theme_slot0(2'd2),.theme_slot1(2'd0),
        .theme_slot2(2'd3),.theme_slot3(2'd1),.bank_valid(valid_mask),
        .confirm_stb(confirm_stb),.confirm_bank(confirm_bank),
        .display_busy(busy),.display_bank(bank),.aud_busy(aud_busy),
        .aud_eot(1'b0),.wav_count(3'd4),
        .theme_play(theme_play),.theme_track(theme_track),
        .theme_track_load(),.theme_track_sel_valid(),.theme_track_sel(),
        .active_theme(),.active_theme_valid(),.theme_img_ok_mask(),.theme_aud_ok_mask(),
        .theme_commit(),.theme_err(),.transaction_busy(theme_busy));
    integer errors=0,commits=0,track_events=0;
    reg saved_req;
    time resumed;
    task check;input c;input [255:0] label;
        begin if(c!==1'b1)begin $display("FAIL %s t=%0t",label,$time);errors=errors+1;end end
    endtask
    always @(negedge pixclk)if(commit)commits=commits+1;
    always @(negedge sysclk)if(next_ev)track_events=track_events+1;
    task idle;
        begin wait(have && alpha==256 && !locked);repeat(10)@(negedge sysclk);end
    endtask
    task press;input integer n;
        begin
            @(negedge sysclk);k2=n==2;k3=n==3;k4=n==4;
            @(negedge sysclk);k2=0;k3=0;k4=0;
            repeat(100)@(negedge sdclk);
        end
    endtask
    task ir_tone;   // 79-a1-01: IR 数字1 请求脉冲(测试音已自音频 KEY3 迁至红外)
        begin
            @(negedge sysclk);ir_dig1=1;
            @(negedge sysclk);ir_dig1=0;
            @(negedge sysclk);
        end
    endtask
    initial begin
        #1000;@(negedge sysclk);rst_n=1;idle;
        check(!view && !active_view && active_bank==0,"default fullscreen");
        press(3);check(bright==6 && contrast==5,"fullscreen parameter adjustment");
        press(4);check(view && busy,"KEY4 starts entry");
        saved_req=req;
        press(2);press(3);press(4);
        check(req==saved_req && focus==0 && bright==6,"transition keys ignored");
        idle;check(active_view && focus==0,"entry focuses current image");
        press(3);idle;
        check(!active_view && active_bank==0,"confirm same image exits grid");
        repeat(10) @(negedge sdclk);
        check(theme_play && theme_track==2,"same-bank theme starts correct WAV");
        press(4);idle;
        press(2);check(focus==1,"focus binary one");
        press(2);check(focus==3,"focus binary two");
        valid_mask=4'b1011;repeat(5)@(negedge sdclk);
        saved_req=req;press(3);
        check(view && !busy && req==saved_req,"invalid focus cannot confirm");
        press(2);check(focus==2,"focus binary three");
        press(3);idle;
        check(!active_view && active_bank==3,"confirm selects bank3");
        repeat(10) @(negedge sdclk);
        check(theme_play && theme_track==1,"bank3 theme starts correct WAV");
        press(4);idle;check(focus==2,"reenter focuses bank3");
        press(2);check(focus==0,"focus wraps to zero");
        press(4);idle;check(active_bank==3 && !active_view,"cancel restores entry image");
        press(4);ma=1;aud_busy=1;
        idle;
        // An audio switch during entry must finish its deferred return.
        wait(!view);idle;
        check(!active_view && active_bank==3,"audio mode cancels browse while WAV busy");
        ir_tone;check(tone && !play,"IR digit-1 test without playback");
        wait(!tone);
        press(4);check(play,"audio KEY4 playback");
        ir_tone;check(tone && play,"test preserves playback switch");
        press(2);check(track_events==1 && play,"audio KEY2 next track");
        ma=0;aud_busy=0;repeat(10)@(negedge sysclk);
        check(!play,"image mode stops audio playback");
        wait(!tone);   // 79-a1-02: 测试音窗口超时自关, 不再随模式清零
        idle;param_sel=1;press(3);
        check(contrast==6 && bright==6,"parameter channel preserved");
        valid_mask=15;press(4);idle;
        period_ms=4;
        force player.mode_level=1'b0;
        saved_req=req;repeat(5000)@(negedge sdclk);
        check(view && req==saved_req,"carousel paused in grid");
        press(4);
        wait(!active_view && alpha==256 && !locked);
        resumed=$time;
        wait(bank!=3);
        check($time-resumed>=400,"carousel restarts interval after return");
        check(last_period==4 && !view,"auto interval uses original clock path");
        release player.mode_level;
        $display("THUMB_UI errors=%0d commits=%0d track_events=%0d",errors,commits,track_events);
        if(errors)$fatal(1,"FAIL thumbnail UI");else $finish;
    end
    initial begin #5000000;$fatal(1,"FAIL UI timeout");end
endmodule
