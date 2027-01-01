`timescale 1ns/1ps
module tb_audio_test_override;
    reg pixclk=0,wrclk=0,rst_n=0,mode=1,play=1,tone=0;
    always #12.5 pixclk=~pixclk;
    always #10 wrclk=~wrclk;
    reg ui_tg=0;   // 91: 菜单音效事件 toggle 激励
    reg [31:0] data=32'h12345678;
    reg we=0;
    wire full0,full1,stb0,stb1,started0,started1,active0,active1;
    wire signed [15:0] l0,r0,l1,r1;
    wire [15:0] underrun0,underrun1;
    hdmi_audio_bridge #(.BLIP_EN(1),.FADE_EN(1),.TONE_PRIORITY(0)) reference(
        .clk_pixel(pixclk),.rst_pix_n(rst_n),.wr_clk(wrclk),.rst_n(rst_n),
        .mode_audio(mode),.play_toggle(play),.tone_en_3s(tone),.ui_sel_tg(ui_tg),.ui_ok_tg(1'b0),
        .wav_wr_data(data),.wav_wr_en(we),.wav_afull(full0),
        .enc_strobe(stb0),.enc_l(l0),.enc_r(r0),.aud_boost(),
        .tap_stb(),.tap_l(),.tap_r(),.tap_idle(),.mode_audio_v(),
        .obs_wav_active(active0),.obs_started(started0),.obs_underrun(underrun0));
    hdmi_audio_bridge #(.BLIP_EN(1),.FADE_EN(1),.TONE_PRIORITY(1)) dut(
        .clk_pixel(pixclk),.rst_pix_n(rst_n),.wr_clk(wrclk),.rst_n(rst_n),
        .mode_audio(mode),.play_toggle(play),.tone_en_3s(tone),.ui_sel_tg(ui_tg),.ui_ok_tg(1'b0),
        .wav_wr_data(data),.wav_wr_en(we),.wav_afull(full1),
        .enc_strobe(stb1),.enc_l(l1),.enc_r(r1),.aud_boost(),
        .tap_stb(),.tap_l(),.tap_r(),.tap_idle(),.mode_audio_v(),
        .obs_wav_active(active1),.obs_started(started1),.obs_underrun(underrun1));
    integer errors=0,test_samples=0,normal_samples=0;
    reg compare_normal=1,check_tone=0;
    task check;input c;input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<10)$display("FAIL %s t=%0t",label,$time);
            errors=errors+1;
        end end
    endtask
    always @(negedge wrclk)begin
        we=rst_n && !full0 && !full1;
        if(we)data=data+32'h00010001;
    end
    always @(negedge pixclk)if(rst_n)begin
        check(dut.fifo_re===reference.fifo_re,"WAV consumption unchanged");
        check(full0===full1 && underrun0===underrun1,"FIFO/underrun state unchanged");
        if(compare_normal)check(stb0===stb1,"sample cadence unchanged");
        if(stb1)begin
            if(check_tone && dut.tone_en)begin
                check(l1===dut.tone_l && r1===dut.tone_r,"test overrides WAV/blip data");
                test_samples=test_samples+1;
            end else if(compare_normal && !dut.tone_en)begin
                check(l1===l0 && r1===r0,"normal PCM unchanged");
                normal_samples=normal_samples+1;
            end
        end
    end
    task samples;input integer n;
        integer i;
        begin for(i=0;i<n;i=i+1)begin @(posedge stb1);@(negedge stb1);end end
    endtask
    initial begin
        #1000;@(negedge wrclk);rst_n=1;
        wait(started0 && started1);
        samples(400);
        check_tone=1;
        @(negedge wrclk);tone=1;
        samples(300);
        check(active0 && active1 && play,"WAV remains running during test");
        @(negedge wrclk);tone=0;
        samples(50);
        play=0;
        repeat(20)@(negedge pixclk);
        tone=1;compare_normal=0;
        samples(40);
        // 91: 测试音优先期发 UI 事件 -> TONE_PRIORITY mux 让 enc 仍=测试音;
        // 随后把 160ms UI 窗排空再关测试音(避免窗未毕残留节拍影响停播判定)
        ui_tg=~ui_tg;samples(60);
        check(l1===dut.tone_l && r1===dut.tone_r,"test tone overrides UI synth");
        samples(7800);
        tone=0;repeat(4000)@(negedge pixclk);   // 91_a3: 节拍常开, 等两个节拍周期后样本应归零
        begin : a3cnt
          integer qq;
          qq=0;
          repeat(8000) begin @(negedge pixclk); if (stb1===1'b1) qq=qq+1; end
          check(qq>=4,"silent stream keeps cadence");   // 8000 拍 ~= 4.8 个 48k 周期
        end
        check(l1 === 16'sd0 && r1 === 16'sd0,"output silent after stop");
        check(!active1,"test can stop while WAV stopped");
        check(test_samples>=370 && normal_samples>=440,"both output paths exercised");
        $display("AUDIO_TEST_OVERRIDE errors=%0d test_samples=%0d normal_samples=%0d",
            errors,test_samples,normal_samples);
        if(errors)$fatal(1,"FAIL audio test override");else $finish;
    end
    initial begin #500000000;$fatal(1,"FAIL audio test timeout");end
endmodule
