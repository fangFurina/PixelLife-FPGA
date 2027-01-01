`timescale 1ns/1ps
module tb_brightness20;
    reg clk=0;
    always #5 clk=~clk;
    reg rst_n=0, sample=0, ambient_valid=1;
    reg up=0, down=0, toggle_auto=0, select_contrast=0;
    reg [4:0] sensor_level=0;
    wire [4:0] brightness;
    wire [3:0] contrast;
    wire auto_active;
    key_route #(.AMBIENT(1),.INTERACTIVE(1),.BRIGHT_20(1)) dut(
        .clk(clk),.rst_n(rst_n),.mode_audio(1'b0),
        .k2_press(1'b0),.k3_press(1'b0),.k4_press(1'b0),.param_sel(select_contrast),
        .browse_mode(1'b0),.image_busy(1'b0),.image_ack(1'b0),.image_cancel(1'b0),
        .ir_action_valid(1'b0),.ir_action(3'd0),.ir_tone_req(1'b0),
        .ir_param_up(up),.ir_param_dn(down),.ir_param_obj(1'b0),
        .ir_trk_next(1'b0),.ir_trk_prev(1'b0),
        .ambient_valid(ambient_valid),.ambient_sample(sample),.ambient_target(sensor_level),
        .ir_auto_brightness(toggle_auto),.brightness_auto(auto_active),
        .bright_lvl(brightness),.contrast_lvl(contrast));

    reg [10:0] hud_x=0, hud_y=0;
    wire [23:0] hud_rgb;
    unified_hud #(.SHARED_FONT(1),.BRIGHT_20(1)) hud(
        .clk_pixel(clk),.rst_n(rst_n),.en(1'b1),.hide_corners(1'b0),
        .shared_glyph(16'hffff),.help_meta_active(1'b0),.help_meta_id(8'd0),
        .volume_show(1'b0),.volume_muted(1'b0),.volume_level(2'd0),
        .theme(2'd1),.carousel_manual(1'b1),.brightness_auto(auto_active),
        .param_contrast(select_contrast),.bright_lvl(brightness),.contrast_lvl(contrast),
        .environment(34'd0),.imgw(16'd800),.imgh(16'd600),
        .hs_in(1'b0),.vs_in(1'b0),.de_in(1'b1),
        .hpos_in(hud_x),.vpos_in(hud_y),.rgb_in(24'h345678),.rgb_out(hud_rgb));
    task hud_step;
        input integer value;
        reg [7:0] tens, ones;
        begin
            tens=value>=10 ? 8'h80+value/10 : 8'd0;
            ones=8'h80+value%10;
            @(negedge clk); hud_x=736;hud_y=82;#1;
            if(hud.ch!==tens) $fatal(1,"HUD tens for %d",value);
            hud_x=752;#1;
            if(hud.ch!==ones) $fatal(1,"HUD units for %d",value);
            @(negedge clk);hud_x=540+9*value;hud_y=83;
            repeat(3)@(posedge clk);#1;
            if(hud_rgb!==24'hFBEFD2) $fatal(1,"HUD slider for %d",value);
        end
    endtask

    task ambient;
        input [4:0] level;
        begin
            @(negedge clk); sensor_level=level;sample=1;
            @(negedge clk); sample=0;
        end
    endtask
    task manual;
        input increase;
        begin
            @(negedge clk); up=increase;down=!increase;
            @(negedge clk); up=0;down=0;
        end
    endtask
    task settle;
        input [4:0] level;
        input [4:0] target;
        reg [4:0] old_value, expected;
        integer i;
        begin
            for(i=0;i<22;i=i+1) begin
                old_value=brightness;
                expected=old_value<target ? old_value+1'b1 :
                         old_value>target ? old_value-1'b1 : old_value;
                ambient(level);
                if(brightness!==expected)
                    $fatal(1,"auto level=%d target=%d expected=%d got=%d",level,target,expected,brightness);
            end
        end
    endtask
    reg [4:0] als_level=8;
    reg [15:0] reading=0;
    wire [4:0] als_next;
    als_fine_target thresholds(.raw(reading),.filtered(reading),
        .initialized(1'b1),.current(als_level),.next_level(als_next));
    task hold_at;
        input [15:0] value;
        input [4:0] expected;
        integer j;
        begin
            reading=value;
            for(j=0;j<24;j=j+1) begin
                #1;als_level=als_next;
            end
            #1;
            if(als_level!==expected || als_next!==expected)
                $fatal(1,"stable ALS count=%d expected=%d got=%d",value,expected,als_level);
        end
    endtask
    integer i;
    initial begin
        repeat(3) @(negedge clk); rst_n=1;
        repeat(4) @(negedge clk);
        if(brightness!==8 || contrast!==5 || !auto_active) $fatal(1,"reset defaults");
        for(i=0;i<=20;i=i+1) settle(i,i);
        settle(10,10);settle(9,9);
        ambient_valid=0;ambient(9);
        if(brightness!==9 || auto_active) $fatal(1,"invalid sensor sample changed level");
        ambient_valid=1;
        for(i=8;i>=0;i=i-1) begin manual(0);if(brightness!==i) $fatal(1,"manual down %d",i);end
        manual(0);if(brightness!==0 || auto_active) $fatal(1,"lower clamp or manual ownership");
        for(i=1;i<=20;i=i+1) begin manual(1);if(brightness!==i) $fatal(1,"manual up %d",i);hud_step(i);end
        manual(1);ambient(1);
        if(brightness!==20 || auto_active) $fatal(1,"upper clamp or ambient overwrote manual");
        select_contrast=1;manual(1);
        if(brightness!==20 || contrast!==6) $fatal(1,"contrast isolation");
        @(negedge clk);toggle_auto=1;
        @(negedge clk);toggle_auto=0;
        settle(15,15);
        hold_at(0,0);hold_at(5,1);hold_at(12,2);hold_at(20,3);
        hold_at(30,4);hold_at(40,5);hold_at(55,6);hold_at(65,7);
        hold_at(100,8);hold_at(150,9);hold_at(240,10);hold_at(285,11);
        hold_at(310,12);hold_at(340,13);hold_at(370,14);hold_at(400,15);
        hold_at(460,16);hold_at(510,17);hold_at(570,18);hold_at(620,19);
        hold_at(700,20);hold_at(650,20);hold_at(634,19);
        hold_at(249,10);hold_at(269,10);hold_at(270,11);
        hold_at(250,11);hold_at(249,10);
        $display("BRIGHTNESS20_PASS stable_ALS_levels=21");
        $finish;
    end
endmodule
