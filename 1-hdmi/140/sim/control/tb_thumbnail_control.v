`timescale 1ns/1ps
module tb_thumbnail_control;
    reg clk=0,pixclk=0,rst=1;
    always #10 clk=~clk;
    always #12.5 pixclk=~pixclk;
    reg [5:0] phase=0;
    always @(posedge pixclk)if(rst)phase<=0;else phase<=phase+1'b1;
    wire vs=phase<4;
    wire prepare_tick=phase==32;
    reg select_valid=0,select_view=0;
    reg [1:0] select_bank=0;
    reg [3:0] valid_mask=1;
    reg preload_done=0,thumb_ready=0;
    wire request,request_view,ack,read_thumb,active_thumb,have,commit,busy;
    wire [1:0] requested,read_bank,active_bank;
    wire [31:0] meta,active_meta;
    wire [8:0] alpha;
    wire [2:0] state;
    four_bank_player #(.THUMBNAIL(1),.MS_DIV_LAST(16'd4)) player(
        .clk(clk),.rst(rst),.sw_mode(1'b1),.key_next(1'b0),.aud_busy(1'b0),
        .preload_done(preload_done),.period_ms(16'd3),.bank_valid(valid_mask),
        .meta0(32'h03200258),.meta1(32'h028001e0),.meta2(32'h03c002d0),.meta3(32'h03200258),
        .select_valid(select_valid),.select_bank(select_bank),.select_view(select_view),
        .ack_toggle(ack),.request_toggle(request),.request_bank(requested),
        .request_meta(meta),.request_view(request_view),.auto_mode(),.busy(busy),.last_period_ms());
    four_bank_display #(.THUMBNAIL(1)) display_ctrl(
        .clk(pixclk),.rst(rst),.vs(vs),.prepare_tick(prepare_tick),
        .read_ack(!read_thumb && phase>=6 && phase<12),
        .request_toggle(request),.request_bank(requested),.request_meta(meta),
        .request_view(request_view),.thumbnail_ready(thumb_ready),.ack_toggle(ack),
        .read_bank(read_bank),.active_bank(active_bank),.active_meta(active_meta),
        .read_thumbnail(read_thumb),.active_thumbnail(active_thumb),
        .have_image(have),.alpha(alpha),.commit(commit),.debug_state(state));
    integer errors=0,commits=0,thumbnail_commits=0;
    task check;
        input c;
        input [255:0] label;
        begin if(c!==1'b1)begin $display("FAIL %s t=%0t",label,$time);errors=errors+1;end end
    endtask
    always @(negedge pixclk)if(commit)begin
        check(alpha==0,"commit only while black");
        if(active_thumb)begin check(thumb_ready,"thumbnail must be primed");thumbnail_commits=thumbnail_commits+1;end
        commits=commits+1;
    end
    task select;
        input [1:0] bank;
        input view;
        begin
            @(negedge clk);select_bank=bank;select_view=view;select_valid=1;
            @(negedge clk);select_valid=0;
        end
    endtask
    initial begin
        #1000;@(negedge clk);rst=0;
        wait(have && alpha==256);wait(!busy);
        check(!active_thumb && active_bank==0,"initial fullscreen");
        preload_done=1;valid_mask=15;
        select(0,1);
        wait(read_thumb);
        repeat(150)@(negedge pixclk);
        check(busy && alpha==0 && !active_thumb,"entry waits for prefill");
        thumb_ready=1;
        wait(active_thumb && alpha==256);wait(!busy);
        check(active_bank==0 && thumbnail_commits==1,"same-bank view request not discarded");
        select(0,0);
        wait(!read_thumb);thumb_ready=0;
        wait(!active_thumb && alpha==256);wait(!busy);
        check(active_bank==0,"return to same image");
        select(0,1);wait(read_thumb);thumb_ready=1;
        wait(active_thumb && alpha==256);wait(!busy);
        select(3,0);wait(!read_thumb);thumb_ready=0;
        wait(!active_thumb && active_bank==3 && alpha==256);wait(!busy);
        check(active_meta==32'h03200258,"selected-bank metadata");
        valid_mask=7;
        select(3,1);repeat(100)@(negedge clk);
        check(!busy && !request_view,"invalid-bank view request rejected");
        check(commits==5 && thumbnail_commits==2,"exact view commit count");
        $display("THUMB_CONTROL errors=%0d commits=%0d",errors,commits);
        if(errors)$fatal(1,"FAIL thumbnail control");else $finish;
    end
    initial begin #1000000;$fatal(1,"FAIL thumbnail control timeout");end
endmodule
