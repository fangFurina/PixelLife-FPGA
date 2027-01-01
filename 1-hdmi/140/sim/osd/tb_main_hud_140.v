`timescale 1ns/1ps
module tb_main_hud_140;
    reg clk=0;
    always #5 clk=~clk;
    reg rst_n=0, hide=0, volume=1;
    reg [1:0] theme=2'd1;
    reg [4:0] brightness=5'd8;
    reg [15:0] dimensions_w=16'd800,dimensions_h=16'd600;
    reg [10:0] x=0,y=0;
    reg [23:0] background=24'h254742;
    wire [23:0] old_rgb,new_rgb;
    wire [10:0] old_x,old_y,new_x,new_y;
    wire old_de,new_de;
    wire [10:0] old_font_addr,new_font_addr;
    wire [15:0] old_font,new_font;
    wire [23:0] source_rgb=background;
    localparam [23:0] GOLD=24'hF1DBA9;
    localparam [33:0] ENV={1'b1,1'b0,16'h0217,16'h0543};

    shared_ui_font old_font_rom(.clk(clk),.help_on(1'b0),.hud_enable(1'b1),.pod_enable(1'b0),
        .hud_addr(old_font_addr),.pod_addr(11'd0),.help_addr(13'd0),.help_spill_word(16'd0),
        .interval_on(1'b0),.interval_addr(11'd0),.hud_glyph(old_font));
    shared_ui_font new_font_rom(.clk(clk),.help_on(1'b0),.hud_enable(1'b1),.pod_enable(1'b0),
        .hud_addr(new_font_addr),.pod_addr(11'd0),.help_addr(13'd0),.help_spill_word(16'd0),
        .interval_on(1'b0),.interval_addr(11'd0),.hud_glyph(new_font));

    unified_hud #(.SHARED_FONT(1),.HELP_META(1),.CORNER_TOGGLE(1),.BRIGHT_20(1)) old_ui(
        .clk_pixel(clk),.rst_n(rst_n),.en(1'b1),.hide_corners(hide),
        .shared_addr(old_font_addr),.shared_glyph(old_font),.help_meta_active(1'b0),.help_meta_id(8'd0),
        .volume_show(volume),.volume_muted(1'b0),.volume_level(2'd1),
        .theme(theme),.carousel_manual(1'b1),.brightness_auto(1'b1),.param_contrast(1'b0),
        .bright_lvl(brightness),.contrast_lvl(4'd5),.environment(ENV),
        .imgw(dimensions_w),.imgh(dimensions_h),.hs_in(1'b0),.vs_in(1'b0),.de_in(1'b1),
        .hpos_in(x),.vpos_in(y),.rgb_in(source_rgb),.rgb_out(old_rgb),
        .de_out(old_de),.hpos_out(old_x),.vpos_out(old_y));
    unified_hud #(.SHARED_FONT(1),.HELP_META(1),.CORNER_TOGGLE(1),.BRIGHT_20(1),.COMPACT(1),.COVERAGE(1)) new_ui(
        .clk_pixel(clk),.rst_n(rst_n),.en(1'b1),.hide_corners(hide),
        .shared_addr(new_font_addr),.shared_glyph(new_font),.help_meta_active(1'b0),.help_meta_id(8'd0),
        .volume_show(volume),.volume_muted(1'b0),.volume_level(2'd1),
        .theme(theme),.carousel_manual(1'b1),.brightness_auto(1'b1),.param_contrast(1'b0),
        .bright_lvl(brightness),.contrast_lvl(4'd5),.environment(ENV),
        .imgw(dimensions_w),.imgh(dimensions_h),.hs_in(1'b0),.vs_in(1'b0),.de_in(1'b1),
        .hpos_in(x),.vpos_in(y),.rgb_in(source_rgb),.rgb_out(new_rgb),
        .de_out(new_de),.hpos_out(new_x),.vpos_out(new_y));

    task sample;
        input [10:0] xx,yy;
        begin
            @(negedge clk); x=xx; y=yy;
            repeat(3) @(posedge clk); #1;
            if(new_x!==xx || new_y!==yy || !new_de || old_x!==xx || old_y!==yy || !old_de ||
                (^new_rgb===1'bx) || (^old_rgb===1'bx))
                $fatal(1,"invalid output tuple at %d,%d",xx,yy);
        end
    endtask

    task plate;
        input [10:0] xx,yy;
        input visible;
        begin
            sample(xx,yy);
            if((new_rgb!=background)!==visible)
                $fatal(1,"unexpected plate coverage at %d,%d",xx,yy);
        end
    endtask

    reg [23:0] rain_pixels[0:479999];
    integer row,col,old_file,new_file,gold_digits,title_changed,render;
    integer unchanged,step;
    reg [3:0] coverage_levels;
    reg [23:0] rim;
    initial begin
        repeat(3) @(negedge clk); rst_n=1;
        repeat(24) @(negedge clk);
        if(!new_ui.size_valid || new_ui.w_bcd!==16'h0800 || new_ui.h_bcd!==16'h0600)
            $fatal(1,"normal dimension conversion");
        dimensions_w=16'd1824;
        repeat(2) @(negedge clk);
        if(new_ui.size_valid) $fatal(1,"out-of-range source with same low bits");
        dimensions_w=16'd800;
        repeat(24) @(negedge clk);
        if(!new_ui.size_valid || new_ui.w_bcd!==16'h0800)
            $fatal(1,"dimension conversion did not restart");
        dimensions_w=16'd1023;
        repeat(24) @(negedge clk);
        if(!new_ui.size_valid || new_ui.w_bcd!==16'h1023)
            $fatal(1,"four-digit source width");
        dimensions_w=16'd800;
        plate(18,56,1); plate(17,56,0); plate(317,56,1); plate(318,56,0);
        plate(538,56,1); plate(537,56,0); plate(781,56,1); plate(782,56,0);
        plate(650,18,1); plate(650,17,0);
        plate(650,93,1); plate(650,94,0); plate(650,101,0); plate(650,102,1);
        plate(538,132,1); plate(537,132,0); plate(781,132,1); plate(782,132,0);
        plate(650,155,1); plate(650,156,0);
        hide=1; plate(40,52,0); plate(550,61,0); plate(550,133,1);
        volume=0; plate(550,133,0); plate(150,575,1);
        hide=0; volume=1;
        sample(4,570); rim=new_rgb;
        sample(4,577);
        if(rim[23:16]<=new_rgb[23:16] || rim[15:8]<=new_rgb[15:8] || rim[7:0]<=new_rgb[7:0])
            $fatal(1,"footer rim contrast");
        plate(4,599,1);
        plate(4,600,0);
        sample(131,585);if(new_rgb!==GOLD)$fatal(1,"title color marker");
        sample(303,585);if(new_rgb!==24'hB4DFA8)$fatal(1,"temperature color marker");
        sample(487,585);if(new_rgb!==24'hA7DBE7)$fatal(1,"humidity color marker");
        for(step=0;step<=20;step=step+1) begin
            brightness=step;
            sample(552+8*step,69);
            if(new_rgb!==24'hFBEFD2) $fatal(1,"compact slider step %0d",step);
        end
        brightness=5'd8;

        // Consecutive coordinates must emerge on the same pixel beats.
        for(step=0;step<8;step=step+1) begin
            @(negedge clk); x=400+step; y=300;
            @(posedge clk); #1;
            if(step>=2 && (new_x!==398+step || new_y!==11'd300 ||
                           new_x!==old_x || new_y!==old_y || !new_de))
                $fatal(1,"compact HUD pipeline delay");
        end

        render=$test$plusargs("RENDER");
        if(render) begin
            $readmemh("rain_background.hex",rain_pixels);
            old_file=$fopen("main_hud138.ppm","wb");
            new_file=$fopen("main_hud140.ppm","wb");
            if(!old_file || !new_file) $fatal(1,"cannot open render output");
            $fwrite(old_file,"P6\n800 600\n255\n");
            $fwrite(new_file,"P6\n800 600\n255\n");
        end
        gold_digits=0;
        title_changed=0;
        unchanged=0;
        coverage_levels=0;
        for(row=0;row<600;row=row+1)
            for(col=0;col<800;col=col+1) begin
                if(render) background=rain_pixels[row*800+col];
                sample(col,row);
                if((row>=195 || (col>=354 && col<521)) && row<570) begin
                    if(new_rgb!==old_rgb) $fatal(1,"unapproved area at %d,%d",col,row);
                    unchanged=unchanged+1;
                end
                if(new_ui.g_coverage.smooth_hud.draw2)
                    coverage_levels[new_ui.g_coverage.smooth_hud.coverage]=1'b1;
                if(row>=30 && row<46 && col>=220 && col<312 && new_rgb==GOLD) begin
                    if(col<273 || col>=285) $fatal(1,"gold pixel outside picture digit");
                    gold_digits=gold_digits+1;
                end
                if(row>=575 && row<597 && col>=145 && col<256 && new_rgb==GOLD)
                    title_changed=title_changed+1;
                if(render) begin
                    $fwrite(old_file,"%c%c%c",old_rgb[23:16],old_rgb[15:8],old_rgb[7:0]);
                    $fwrite(new_file,"%c%c%c",new_rgb[23:16],new_rgb[15:8],new_rgb[7:0]);
                end
            end
        if(gold_digits==0 || title_changed<50) $fatal(1,"digit highlight or title not exercised");
        if(coverage_levels!==4'b1111) $fatal(1,"not all four coverage values were exercised");
        if(render) begin
            $fclose(old_file);
            $fclose(new_file);
        end
        $display("MAIN_HUD140 PASS unchanged=%0d digit_gold=%0d title_gold=%0d four_levels=1",
            unchanged,gold_digits,title_changed);
        $finish;
    end
endmodule

