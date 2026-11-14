`timescale 1ns/1ps
module tb_three_bank_control;
    reg clk=0,rst=1;
    always #10 clk=~clk;
    reg idle=1,done=0,wr=0,px=0,wa=0,dt=0;
    wire start,abort,req,pixel,loaded,loadbusy;
    wire [1:0] lb;
    wire [3:0] valid,failed;
    integer errors=0,i,j,starts=0,vm,cur,step,candidate;
    reg [2:0] expected_next;
    four_bank_load #(.BANK_COUNT(3),.FRAME_WORDS(20'd8),.MS_DIV_LAST(16'd9)) loader(
        .clk(clk),.rst(rst),.image_count(4'd4),.source_idle(idle),.scan_busy(1'b0),.aud_busy(1'b0),
        .source_done(done),.source_error(1'b0),.source_width(16'd800),.source_height(16'd600),
        .source_write_req(wr),.source_pixel(px),.source_data(32'd0),.bridge_ack(wa),.bridge_done_toggle(dt),
        .source_start(start),.source_abort(abort),.load_bank(lb),.bridge_req(req),.bridge_pixel(pixel),
        .bridge_data(),.bank_valid(valid),.bank_failed(failed),.meta0(),.meta1(),.meta2(),.meta3(),
        .preload_done(loaded),.busy(loadbusy),.error_code());
    reg it=0;reg [2:0] command=0;reg da=0,fa=0;
    wire image_ack,locked,cancel,ft,rt,view,pbusy,confirm;
    wire [1:0] fg,bank,cb;
    wire [31:0] meta;
    reg [3:0] pmask=7;
    four_bank_player #(.THUMBNAIL(1),.INTERACTIVE(1),.THREE_MENU(1),.STATIC_CONFIRM(1)) player(
        .clk(clk),.rst(rst),.sw_mode(1'b1),.key_next(1'b0),.aud_busy(1'b0),
        .preload_done(loaded),.period_ms(16'd1000),.bank_valid(pmask),
        .meta0(32'd0),.meta1(32'd1),.meta2(32'd2),.meta3(32'd3),
        .select_valid(1'b0),.select_bank(2'd0),.select_view(1'b0),
        .menu_bank0(2'd1),.menu_bank1(2'd2),.menu_bank2(2'd0),
        .image_toggle(it),.image_command(command),.mode_audio(1'b0),.image_ack(image_ack),
        .image_locked(locked),.image_cancel(cancel),.theme_busy(1'b0),.focus_ack(fa),
        .focus_toggle(ft),.focus_gray(fg),.confirm_stb(confirm),.confirm_bank(cb),
        .ack_toggle(da),.request_toggle(rt),.request_bank(bank),.request_meta(meta),
        .request_view(view),.auto_mode(),.busy(pbusy),.last_period_ms());
    task check;input condition;input [255:0] label;
        begin if(condition!==1'b1)begin $display("FAIL %s",label);errors=errors+1;end end
    endtask
    always @(posedge clk)if(!rst)begin
        if(start)begin starts=starts+1;check(lb<3,"preload never fourth bank");end
        check(!confirm,"static menu never triggers WAV transaction");
        check(bank<3,"display never fourth bank");
    end
    always @(negedge clk)if(!rst)begin da=rt;fa=ft;end
    task settle;begin repeat(20)@(negedge clk);wait(!locked);end endtask
    task send;input [2:0] c;begin
        settle();command=c;it=~it;
        repeat(20)@(negedge clk);wait(image_ack==it);settle();
    end endtask
    wire [1:0] focus={fg[1],fg[1]^fg[0]};
    initial begin
        repeat(5)@(negedge clk);rst=0;
        for(i=0;i<3;i=i+1)begin
            wait(start);check(lb==i,"three preload order");
            @(negedge clk);idle=0;wr=1;
            repeat(5)@(negedge clk);wa=1;
            repeat(5)@(negedge clk);wr=0;
            repeat(5)@(negedge clk);wa=0;
            repeat(5)@(negedge clk);
            for(j=0;j<8;j=j+1)begin px=1;@(negedge clk);px=0;@(negedge clk);end
            done=1;idle=1;@(negedge clk);done=0;dt=~dt;
            wait(valid[i]);
        end
        wait(loaded);settle();
        check(starts==3 && valid==7 && failed==0,"exact three banks despite fourth directory image");
        check(bank==0 && !view,"startup full-screen first available bank");
        for(vm=0;vm<8;vm=vm+1)for(cur=0;cur<3;cur=cur+1)begin
            expected_next={1'b0,cur[1:0]};
            for(step=1;step<=3;step=step+1)begin
                candidate=(cur+step)%3;
                if(!expected_next[2] && (vm & (1<<candidate)))expected_next={1'b1,candidate[1:0]};
            end
            check(player.next_valid(cur[1:0],vm[3:0])==expected_next,"all three-bank next/missing masks");
        end
        send(0);check(bank==1 && !view,"full-screen next bank1");
        send(0);check(bank==2 && !view,"full-screen next bank2");
        send(0);check(bank==0 && !view,"full-screen wrap after three images");
        send(2);check(view && focus==2,"entry maps shuffled bank to theme title");
        send(6);check(focus==0,"right wraps third to first");
        send(6);check(focus==1,"right advances first to second");
        send(5);check(focus==0,"left returns second to first");
        send(5);check(focus==2,"left wraps first to third");
        send(3);check(focus==2 && cancel,"up has no spatial move");
        send(4);check(focus==2 && cancel,"down has no spatial move");
        send(6);send(1);check(!view && bank==1,"confirm maps first theme to bank1");
        send(2);send(6);send(1);check(!view && bank==2,"confirm maps second theme to bank2");
        send(2);send(6);send(2);check(!view && bank==2,"back restores original full-screen image");
        send(2);pmask=3;send(5);check(focus==0,"valid left theme remains selectable");
        send(6);check(focus==0 && cancel,"invalid bank theme cannot acquire focus");
        $display("THREE_BANK_CONTROL errors=%0d starts=%0d",errors,starts);
        if(errors)$fatal(1,"control failed");$finish;
    end
    initial begin #2000000;$fatal(1,"TIMEOUT");end
endmodule
