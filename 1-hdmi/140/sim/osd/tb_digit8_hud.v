`timescale 1ns/1ps
module tb_digit8_hud;
    reg clk=0;
    always #5 clk=~clk;
    reg rst_n=0, valid=0, repeat_valid=0, modal=0;
    reg [7:0] cmd=0;
    wire corner_req, volume_req;
    wire [2:0] status;
    ir_keymap #(.INTERVAL(1),.HELP(1),.VOLUME(1),.CORNER_TOGGLE(1)) keys(
        .clk(clk),.rst_n(rst_n),.us_tick(1'b0),.mode_audio(1'b0),
        .frame_valid(valid),.repeat_valid(repeat_valid),.key_addr(8'd0),.key_cmd(cmd),
        .interval_active(modal),.interval_allow(1'b1),.help_active(1'b0),
        .corner_req(corner_req),.volume_req(volume_req),.map_status(status));

    reg hide=0, show_volume=0;
    reg [10:0] x=0,y=0;
    localparam [23:0] BACKGROUND=24'h345678;
    wire [23:0] out;
    wire [10:0] out_x,out_y;
    wire out_de;
    unified_hud #(.SHARED_FONT(1),.HELP_META(1),.CORNER_TOGGLE(1)) hud(
        .clk_pixel(clk),.rst_n(rst_n),.en(1'b1),.hide_corners(hide),
        .shared_glyph(16'hffff),.help_meta_active(1'b0),.help_meta_id(8'd0),
        .volume_show(show_volume),.volume_muted(1'b0),.volume_level(2'd1),
        .theme(2'd1),.carousel_manual(1'b1),.brightness_auto(1'b1),.param_contrast(1'b0),
        .bright_lvl(4'd8),.contrast_lvl(4'd5),.environment(34'd0),
        .imgw(16'd960),.imgh(16'd720),.hs_in(1'b0),.vs_in(1'b0),.de_in(1'b1),
        .hpos_in(x),.vpos_in(y),.rgb_in(BACKGROUND),.rgb_out(out),
        .de_out(out_de),.hpos_out(out_x),.vpos_out(out_y));

    task press;
        input [7:0] key;
        input corner, volume;
        begin
            @(negedge clk); cmd=key; valid=1;
            @(posedge clk); #1;
            if (corner_req!==corner || volume_req!==volume)
                $fatal(1,"bad key dispatch key=%h status=%d",key,status);
            @(negedge clk); valid=0;
        end
    endtask

    task pixel;
        input [10:0] px,py;
        input visible;
        begin
            @(negedge clk); x=px; y=py;
            repeat(3) @(posedge clk); #1;
            if (out_x!==px || out_y!==py || out_de!==1'b1 || (^out===1'bx) ||
                ((out!=BACKGROUND)!==visible))
                $fatal(1,"bad HUD pixel (%d,%d) hide=%b volume=%b color=%h",px,py,hide,show_volume,out);
        end
    endtask

    initial begin
        repeat(2) @(negedge clk); rst_n=1;
        pixel(40,53,1); pixel(550,59,1); pixel(150,575,1);
        press(8'h15,1,0);
        press(8'h15,0,0);
        @(negedge clk); repeat_valid=1;
        @(posedge clk); #1; if(corner_req!==0) $fatal(1,"NEC repeat toggled HUD");
        @(negedge clk); repeat_valid=0; hide=1;
        pixel(40,53,0); pixel(550,59,0); pixel(150,575,1);
        pixel(550,160,0);
        press(8'h07,0,1);
        show_volume=1;
        pixel(550,160,1); pixel(40,53,0); pixel(550,59,0); pixel(150,575,1);
        show_volume=0; pixel(550,160,0);
        modal=1; press(8'h15,0,0);
        modal=0; press(8'h07,0,1); press(8'h15,1,0);
        hide=0; pixel(40,53,1); pixel(550,59,1);
        $display("DIGIT8_HUD PASS");
        $finish;
    end
endmodule
