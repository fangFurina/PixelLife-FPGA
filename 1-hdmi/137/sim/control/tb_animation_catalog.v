`timescale 1ns/1ps
// Production storage assembly + theme controller, real FAT discovery and PCM.
// Only the physical SD transport and completed display transaction are modelled.
module tb_animation_catalog;
    parameter MEDIA_THEME_SWAP12=0;
    localparam OPEN_TID_AS_ZERO=0, COMPACT_TABLE=1;
    reg clk=0,rst=1;
    always #10 clk=~clk;
    wire [3:0] images,img_ok,aud_ok;
    wire [1:0] b0,b1,b2,b3,s0,s1,s2,s3;
    wire [2:0] bt0,bt1,bt2,bt3,wavs,track;
    wire scan_done,aud_busy,eot,play,load,sel_valid,pcm_wr,commit;
    wire [1:0] selected,sel,active,err;
    wire [31:0] pcm;
    reg confirm=0,display_busy=0;
    reg [1:0] bank=0;
    sd_card_bmp #(.FOUR_BANK(1),.BANK_COUNT(3),.COMPACT_TABLE(1),.MEDIA_THEME_SWAP12(MEDIA_THEME_SWAP12)) dut(
        .clk(clk),.rst(rst),.next_req(1'b0),.reload_req(1'b0),
        .reader_idle(),.scan_busy(),.load_error(),.dbg_skip_bmp(),.state_code(),
        .write_req(),.write_en(),.write_data(),.SD_nCS(),.SD_DCLK(),.SD_MOSI(),
        .image_index(),.img_width(),.img_height(),.dbg_state(),.bmp_error(),.bmp_trunc(),
        .load_req_toggle(),.load_done_toggle(),.busy(),.aud_state(),.aud_frames(),.aud_err(),
        .fss_mnt_ok(),.fss_mnt_err(),.fss_tbl_count(),.wav_scan_guard(),
        .bank_source_done(),.theme_img_dup(),.theme_dup(),
        .write_req_ack(1'b0),.SD_MISO(1'b0),.image_count(images),
        .aud_mode_audio(1'b0),.aud_play_toggle(1'b0),.aud_track_next(1'b0), .aud_track_prev(1'b0),
        .aud_fifo_afull(1'b0),.aud_buf_data(pcm),.aud_buf_wr(pcm_wr),
        .aud_busy(aud_busy),.aud_track(track),.wav_count(wavs),.wav_scan_done(scan_done),
        .bank_load_start(1'b0),.bank_load_index(2'd0),.bank_load_abort(1'b0),
        .theme_img_found(img_ok),.theme_bank0(b0),.theme_bank1(b1),
        .theme_bank2(b2),.theme_bank3(b3),
        .bank_theme0(bt0),.bank_theme1(bt1),.bank_theme2(bt2),.bank_theme3(bt3),
        .theme_audio_valid(aud_ok),.theme_slot0(s0),.theme_slot1(s1),
        .theme_slot2(s2),.theme_slot3(s3),
        .theme_play(play),.theme_track(selected),.theme_track_load(load),
        .theme_track_sel_valid(sel_valid),.theme_track_sel(sel),.aud_eot(eot));
    theme_player control(
        .clk(clk),.rst(rst),.theme_img_found(img_ok),
        .theme_bank0(b0),.theme_bank1(b1),.theme_bank2(b2),.theme_bank3(b3),
        .bank_theme0(bt0),.bank_theme1(bt1),.bank_theme2(bt2),.bank_theme3(bt3),
        .theme_audio_valid(aud_ok),.theme_slot0(s0),.theme_slot1(s1),
        .theme_slot2(s2),.theme_slot3(s3),.bank_valid(4'hf),.wav_count(wavs),
        .confirm_stb(confirm),.confirm_bank(bank),.display_busy(display_busy),
        .display_bank(bank),.aud_busy(aud_busy),.aud_eot(eot),
        .theme_play(play),.theme_track(selected),.theme_track_load(load),
        .theme_track_sel_valid(sel_valid),.theme_track_sel(sel),
        .active_theme(active),.theme_commit(commit),.theme_err(err),
        .active_theme_valid(),.theme_img_ok_mask(),.theme_aud_ok_mask(),
        // 85-a1 修: 83-a2 起 theme_player 新增口, 同 tb_theme_storage 引导配方
        .scene_on(1'b0),.transaction_busy());
    reg [7:0] card[0:131071];
    reg card_busy=0,byte_valid=0;
    reg [7:0] card_byte=0;
    reg [31:0] sector;
    integer bi=0,gap=0;
    initial begin
        $readmemh("animation_catalog_88.hex",card);
        force dut.sd_init_done=!rst;
        force dut.sd_sec_read_data_valid=byte_valid;
        force dut.sd_sec_read_data=card_byte;
        force dut.sd_sec_read_end=(bi==512);
        // Model the WAV consumer capturing zero for every open-input row.
        // Force local captures, not the connected port (which aliases the
        // shared FAT net after optimization and would also corrupt BMP IDs).
        if(OPEN_TID_AS_ZERO)begin
            force dut.u_wavscan.ent_theme0=3'd0;
            force dut.u_wavscan.ent_theme1=3'd0;
            force dut.u_wavscan.ent_theme2=3'd0;
            force dut.u_wavscan.ent_theme3=3'd0;
        end
    end
    always @(posedge clk) begin
        byte_valid<=0;
        if(rst)begin card_busy<=0;bi<=0;gap<=0;end
        else if(!card_busy)begin
            bi<=0;
            if(dut.sd_sec_read)begin
                card_busy<=1;sector<=dut.sd_sec_read_addr;gap<=0;
            end
        end else if(bi==512)begin card_busy<=0;bi<=0;end
        else if(gap==3)begin
            gap<=0;card_byte<=card[sector*512+bi];byte_valid<=1;bi<=bi+1;
        end else gap<=gap+1;
    end
    integer samples=0,expected_theme=0;
    reg checking=0;
    always @(negedge clk) if(checking && pcm_wr)begin
        if(pcm !== (32'h31002100 + expected_theme*32'h01000100 + samples))
            $fatal(1,"FAIL PCM theme=%0d sample=%0d got=%h",expected_theme,samples,pcm);
        samples=samples+1;
    end
    task select_theme;
        input [1:0] target_bank,target_theme,target_slot;
        begin
            @(negedge clk);
            bank=target_bank;confirm=1;display_busy=1;
            @(negedge clk);confirm=0;
            repeat(32)@(negedge clk);
            expected_theme=MEDIA_THEME_SWAP12 && target_theme==1 ? 2 :
                           MEDIA_THEME_SWAP12 && target_theme==2 ? 1 : target_theme;
            samples=0;checking=1;
            display_busy=0;
            wait(commit);@(negedge clk);
            if(active!==target_theme || selected!==target_slot || err!==0)
                $fatal(1,"FAIL theme commit bank=%d active=%d slot=%d err=%d",
                       target_bank,active,selected,err);
            wait(samples>=64);
            if(track!=={1'b0,target_slot})$fatal(1,"FAIL wrong playback slot");
            checking=0;
            $display("THEME_PCM_PASS bank=%0d theme=T%0d slot=%0d samples=%0d",
                     target_bank,target_theme,target_slot,samples);
        end
    endtask
    initial begin
        repeat(10)@(negedge clk);rst=0;
        wait(scan_done);@(negedge clk);
        $display("CATALOG images=%d wavs=%d img=%h aud=%h slots=%d,%d,%d,%d",
                 images,wavs,img_ok,aud_ok,s0,s1,s2,s3);
        if(OPEN_TID_AS_ZERO)begin
            if(img_ok!==4'hf || aud_ok!==4'h1 || s0!==0 || dut.t_base0!==122)
                $fatal(1,"FAIL open-input fault did not reproduce");
            $display("OPEN_TID_REPRODUCED only T0 bound to slot0=T3_MUSIC0");
            $finish;
        end
        if(images!==3 || wavs!==3 || img_ok!==4'h7 || aud_ok!==4'h7)
            $fatal(1,"FAIL incomplete theme catalog");
        if(MEDIA_THEME_SWAP12)begin
            if({bt0,bt1,bt2,bt3}!=={3'd1,3'd0,3'd2,3'd4} ||
               {s0,s1,s2,s3}!=={2'd2,2'd1,2'd0,2'd0})
                $fatal(1,"FAIL existing-card theme normalization");
            select_theme(1,0,2);
            select_theme(0,1,1);
            select_theme(2,2,0);
            select_theme(2,2,0);
            select_theme(2,2,0);
            $display("CARD_PROFILE_PASS file_T1=night scene_T2 bank=2 wav_slot=0");
        end else begin
            if({bt0,bt1,bt2,bt3}!=={3'd2,3'd0,3'd1,3'd4} ||
               {s0,s1,s2,s3}!=={2'd2,2'd0,2'd1,2'd0})
                $fatal(1,"FAIL shuffled theme mapping");
            select_theme(1,0,2);
            select_theme(2,1,0);
            select_theme(0,2,1);
            select_theme(0,2,1);
            select_theme(0,2,1);
        end
        wait(eot);repeat(10)@(negedge clk);
        if(play!==0)$fatal(1,"FAIL theme did not stop at EOT");
        $display("ANIMATION_CATALOG_PASS images=3 wavs=3 bins_ignored=3");$finish;
    end
    initial begin #100000000; $fatal(1,"TIMEOUT theme storage");end
endmodule
