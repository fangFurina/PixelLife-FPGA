`timescale 1ns/1ps
module tb_ir_theme_integration;
    reg sysclk=0,sdclk=0,pixclk=0,rst_n=0;
    always #10 sysclk=~sysclk;
    always #11 sdclk=~sdclk;
    always #12.5 pixclk=~pixclk;
    reg ma=0,k2=0,k3=0,k4=0,param_sel=0,aud_busy=0;
    reg [3:0] valid_mask=15;
    reg [15:0] period_ms=1000;
    wire image_toggle,image_ack,locked,req,view,ack,busy;
    wire [2:0] cmd;
    wire [1:0] focus,bank,read_bank,active_bank;
    wire ft,fa,cancel,theme_busy;
    reg ir=1,hold_focus=0;
    wire fv,rv,tick,av;
    wire w_pup,w_pdn,w_pobj;   // 92-a3/92-a4: keymap -> key_route (decl before use)
    wire [7:0] ic,ia;
    wire [2:0] act,ks,us;
    wire [3:0] audio_mask;
    reg missing_audio=0;
    assign audio_mask=missing_audio ? 4'b1011 : 4'hf;
    ir_nec_dec #(.CLK_PER_US(1)) decoder(.clk(sysclk),.rst_n(rst_n),.ir_in(ir),
        .ir_lvl(),.key_ev(),.key_cmd(ic),.repeat_ev(),.drop_cnt(),
        .frame_valid(fv),.repeat_valid(rv),.key_addr(ia),.frame_count(),.repeat_count(),.us_tick(tick));
    wire treq;
    wire creq;
    ir_keymap map(.clk(sysclk),.rst_n(rst_n),.us_tick(tick),.mode_audio(ma),
        .frame_valid(fv),.repeat_valid(rv),.key_addr(ia),.key_cmd(ic),
        .action_valid(av),.action(act),.map_status(ks),.tone_req(treq),.car_req(creq),
        .param_up_req(w_pup),.param_dn_req(w_pdn),.param_obj_req(w_pobj));
    reg carousel_manual = 1;   // 79-a1-08: mirror top reset = manual
    always @(posedge sysclk) if(rst_n && creq) carousel_manual <= ~carousel_manual;
    integer car_events = 0;
    always @(negedge sysclk) if(creq) car_events = car_events + 1;
    wire [31:0] meta,active_meta;
    wire read_view,active_view,have,commit;
    wire [8:0] alpha;
    wire [3:0] bright,contrast;
    wire play,tone,next_track,next_ev;
    wire prev_ev;   // 92-a3
    wire [15:0] last_period;
    wire confirm_stb, theme_play;
    wire [1:0] confirm_bank, theme_track;
    reg [5:0] phase=0;
    always @(posedge pixclk)if(!rst_n)phase<=0;else phase<=phase+1'b1;
    key_route #(.INTERACTIVE(1),.TONE_CYCLES(28'd2000)) keys(
        .clk(sysclk),.rst_n(rst_n),.mode_audio(ma),
        .k2_press(k2),.k3_press(k3),.k4_press(k4),.param_sel(param_sel),
        .browse_mode(view),.image_busy(locked),.image_ack(image_ack),
        .image_toggle(image_toggle),.image_command(cmd),
        .image_cancel(cancel),.ir_action_valid(av),.ir_action(act),.ir_ui_status(us),
        .ir_tone_req(treq),
        .ir_param_up(w_pup),.ir_param_dn(w_pdn),.ir_param_obj(w_pobj),   // 92-a3
        .ir_trk_next(1'b0),.ir_trk_prev(1'b0),   // 92-a4: 无换曲源
        .bright_lvl(bright),.contrast_lvl(contrast),
        .aud_play_toggle(play),.aud_track_next(next_track),.tone_en_3s(tone),
        .param_bump(),.tone_trig(),.aud_next_ev(next_ev),.aud_test_ev(),.aud_play_ev(),.aud_prev_ev(prev_ev));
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
    thumbnail_focus focus_ctrl(.clk(pixclk),.rst(!rst_n),.frame_start(phase==0 && !hold_focus),
        .focus_gray(focus),.focus_toggle(ft),.focus_ack(fa),
        .view(active_view),.de(1'b0),.x(11'd0),.y(11'd0),.border());
    theme_player theme_ctrl(
        .scene_on(1'b0),
        .clk(sdclk),.rst(!rst_n),.theme_img_found(4'hf),
        .theme_bank0(2'd2),.theme_bank1(2'd0),.theme_bank2(2'd3),.theme_bank3(2'd1),
        .bank_theme0(3'd1),.bank_theme1(3'd3),.bank_theme2(3'd0),.bank_theme3(3'd2),
        .theme_audio_valid(audio_mask),.theme_slot0(2'd1),.theme_slot1(2'd3),
        .theme_slot2(2'd0),.theme_slot3(2'd2),.bank_valid(valid_mask),
        .confirm_stb(confirm_stb),.confirm_bank(confirm_bank),
        .display_busy(busy),.display_bank(bank),.aud_busy(aud_busy),
        .aud_eot(1'b0),.wav_count(3'd4),
        .theme_play(theme_play),.theme_track(theme_track),
        .theme_track_load(),.theme_track_sel_valid(),.theme_track_sel(),
        .active_theme(),.active_theme_valid(),.theme_img_ok_mask(),.theme_aud_ok_mask(),
        .theme_commit(),.theme_err(),.transaction_busy(theme_busy));
    integer errors=0,commits=0,track_events=0,prev_events=0,bright0,track0,prev0;   // 92-a3
    reg saved_req;
    time resumed;
    task check;input c;input [255:0] label;
        begin if(c!==1'b1)begin $display("FAIL %s t=%0t",label,$time);errors=errors+1;end end
    endtask
    always @(negedge pixclk)if(commit)commits=commits+1;
    always @(negedge sysclk)if(next_ev)track_events=track_events+1;
    always @(negedge sysclk)if(prev_ev)prev_events=prev_events+1;   // 92-a3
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

    task level;input value;input integer microseconds;
        begin ir=value;repeat(microseconds)@(posedge sysclk);#1;end
    endtask
    task remote;input [7:0] command;
        reg [31:0] data;integer b;
        begin
            data={~command,command,8'hff,8'h00};
            level(0,9000);level(1,4500);
            for(b=0;b<32;b=b+1)begin level(0,560);level(1,data[b]?1690:560);end
            level(0,560);level(1,1000);
        end
    endtask
    task rep;
        begin level(1,86000);level(0,9000);level(1,2250);level(0,560);level(1,1000);end
    endtask
    integer nconfirm=0,b,expected_track,old_confirm;
    always @(negedge sdclk)if(confirm_stb)nconfirm=nconfirm+1;
    initial begin
        #1000;@(negedge sysclk);rst_n=1;idle;
        remote(8'h18);check(!view && us==3,"fullscreen directions ignored");
        // ---- 92-a3 batch-1: fullscreen LEFT/RIGHT = prev/next picture ----
        remote(8'h5A);idle;check(active_bank==2'd1,"fullscreen RIGHT next 0->1");
        remote(8'h08);idle;check(active_bank==2'd0,"fullscreen LEFT prev 1->0");
        level(1,230000);remote(8'h08);idle;check(active_bank==2'd3,"fullscreen LEFT wraps 0->3");
        level(1,230000);remote(8'h5A);idle;check(active_bank==2'd0,"fullscreen RIGHT wraps 3->0");
        valid_mask=4'b0001;level(1,230000);remote(8'h5A);idle;
        check(active_bank==2'd0 && image_toggle==image_ack,"single bank: RIGHT silent no-op");
        level(1,230000);remote(8'h08);idle;check(active_bank==2'd0,"single bank: LEFT silent no-op");
        valid_mask=15;
        // ---- 92-a3: fullscreen UP bumps brightness (menu page checked later) ----
        bright0=bright;remote(8'h18);repeat(10)@(negedge sysclk);
        check(bright==bright0+1,"fullscreen UP bumps brightness");
        remote(8'h16);idle;check(active_view,"IR menu entry");
        bright0=bright;remote(8'h18);repeat(10)@(negedge sysclk);
        check(bright==bright0,"menu-page UP param suppressed (92-a3)");
        idle;
        rep;rep;check(view,"held menu never toggles again");
        remote(8'h5A);idle;check(focus==1,"right to bank1");
        remote(8'h52);idle;check(focus==2,"down to bank3 two Gray bits");
        remote(8'h08);idle;check(focus==3,"left to bank2");
        remote(8'h18);idle;check(focus==0,"up to bank0");
        remote(8'h08);idle;check(focus==0 && us==6,"left boundary cancelled/ACK");
        remote(8'h18);idle;check(focus==0 && us==6,"top boundary cancelled/ACK");
        valid_mask=4'b1101;remote(8'h5A);idle;check(focus==0,"invalid target blocked");
        valid_mask=15;
        // Slow destination: source consumes each press even when refused.
        hold_focus=1;remote(8'h52);check(locked && focus==3,"focus waits video ACK");
        old_confirm=nconfirm;remote(8'h1C);check(nconfirm==old_confirm && us==2,"confirm refused while focus unseen");
        hold_focus=0;idle;rep;check(nconfirm==old_confirm,"refused held OK never replays");
        level(1,230000);remote(8'h1C);idle;
        check(active_bank==2 && theme_track==1 && theme_play,"shuffled bank2 theme0 WAV1");
        rep;check(nconfirm==old_confirm+1,"held OK confirms once");
        // Select every bank using true decoded NEC, verify permuted WAV slots.
        for(b=0;b<4;b=b+1)begin
            remote(8'h16);idle;
            remote(8'h18);idle;remote(8'h08);idle; // normalize top-left
            if(b>=2)begin remote(8'h52);idle;end
            if(b%2)begin remote(8'h5A);idle;end
            remote(8'h1C);idle;
            case(b)0:expected_track=3;1:expected_track=2;2:expected_track=1;3:expected_track=0;endcase
            check(active_bank==b && theme_track==expected_track && theme_play,"all four bank/theme/WAV bindings");
        end
        remote(8'h16);idle;remote(8'h18);idle;
        remote(8'h16);idle;check(active_bank==3 && theme_track==0,"cancel preserves original theme");
        level(1,230000);remote(8'h16);idle;aud_busy=1;remote(8'h1C);
        wait(!busy && !view);repeat(20)@(negedge sysclk);
        check(theme_busy && locked,"theme STOP locks UI after display completes");
        remote(8'h16);check(us==2 && !view,"theme transaction busy refuses menu");
        aud_busy=0;idle;rep;check(!view,"busy refusal never replays after theme completes");
        missing_audio=1;level(1,230000);remote(8'h16);idle;remote(8'h1C);idle;
        check(active_bank==3 && !theme_play && theme_ctrl.theme_err==1,"missing WAV stops previous audio");
        ma=1;remote(8'h16);check(!view,"audio mode ignores IR");
        track0=track_events;remote(8'h5A);repeat(10)@(negedge sysclk);
        check(track_events==track0,"audio RIGHT fires nothing (92-a4: mode deleted)");
        prev0=prev_events;remote(8'h08);repeat(10)@(negedge sysclk);
        check(prev_events==prev0,"audio LEFT fires nothing (92-a4)");
        ma=0;level(1,100);rep;check(!view,"mode change repeat no action");
        remote(8'h16);idle;
        // Physical key wins when a real frame produces its semantic pulse.
        fork
            remote(8'h52);
            begin wait(av);@(negedge sysclk);k4=1;@(negedge sysclk);k4=0;end
        join
        idle;check(!view && us==4,"physical menu wins simultaneous IR");
        // Request crossing when mode changes still retires rather than deadlocking.
        fork
            remote(8'h16);
            begin wait(keys.staged);@(negedge sysclk);ma=1;end
        join
        repeat(50)@(negedge sysclk);
        check(image_toggle==image_ack,"cancelled staged request not stuck");
        ma=0;level(1,230000);remote(8'h16);idle;check(view,"new request after mode recovery");
        remote(8'h1C);idle;
        fork
            remote(8'h16);
            begin wait(image_toggle!=image_ack);ma=1;end
        join
        repeat(100)@(negedge sysclk);
        check(image_toggle==image_ack && cancel && !view,"destination mode cancellation ACK");
        ma=0;level(1,230000);remote(8'h16);idle;
        // 79-a1-02: IR digit-1 (0x45) test tone works in ANY mode.
        remote(8'h45);idle;check(tone,"image digit-1 tone window");
        wait(!tone);
        ma=1;remote(8'h45);check(tone,"audio digit-1 tone window");
        wait(!tone);
        ma=0;level(1,230000);
        // 92-a4: '#' no longer flips the mode (audio mode deleted; # = anim
        // start/stop, unconsumed in this TB). Mode gating still proven via
        // direct ma drive.
        remote(8'h0D);repeat(10)@(negedge sysclk);
        check(ma==0 && !view,"hash is anim request now, no mode flip (92-a4)");
        ma=1;repeat(10)@(negedge sysclk);
        remote(8'h16);check(!view && ks==5,"menu refused in audio mode (direct ma, keymap K=5)");
        ma=0;level(1,230000);repeat(10)@(negedge sysclk);
        remote(8'h16);idle;check(view,"menu works again after ma back");
        remote(8'h1C);idle;
        // 79-a1-07: digit-3 toggles the carousel flag in ANY mode; the UI
        // handshake must not see it (no action_valid, no view change).
        remote(8'h47);repeat(10)@(negedge sysclk);
        check(car_events==1 && carousel_manual==0,"digit-3 carousel request (image mode, ->auto)");
        ma=1;level(1,230000);remote(8'h47);repeat(10)@(negedge sysclk);
        check(car_events==2 && carousel_manual==1,"digit-3 carousel request (audio mode, ->manual)");
        ma=0;level(1,230000);remote(8'h16);idle;
        check(view && us==1,"UI untouched by carousel toggles");
        // Reset with an unacknowledged focus request clears both handshake ends.
        hold_focus=1;remote(8'h52);rst_n=0;#200;hold_focus=0;rst_n=1;idle;
        check(!view && ft==fa && image_toggle==image_ack,"reset in flight recovers");
        $display("IR_THEME_INTEGRATION errors=%0d confirms=%0d",errors,nconfirm);
        if(errors)$fatal(1,"FAIL IR integration");else $finish;
    end
    initial begin #300000000;$fatal(1,"FAIL IR integration timeout");end
endmodule
