`timescale 1ns/1ps
module tb_thumbnail_shared;
    reg memclk=0,pixclk=0,sdclk=0,rst=1,mode=0;
    always #4 memclk=~memclk;
    always #12.5 pixclk=~pixclk;
    always #10 sdclk=~sdclk;
    reg [3:0] valid_mask=15;
    reg [1:0] bank=0;
    wire req,ack,pop,hs,vs,de,img,hsout,vsout,deout;
    wire [10:0] x,y,rx,ry,ox,oy;
    wire [31:0] full_data;
    wire [23:0] thumb_rgb,rgb;
    wire ren,wen,grant,grant_pix,thumb_ack,thumb_finish,thumb_valid;
    wire thumb_req,fetch_busy,primed,underflow;
    wire [20:0] ra,wa,thumb_addr;
    wire [31:0] wd;
    reg [10:0] rv=0;
    reg [31:0] pipe[0:10];
    reg vs_prev=0;
    wire frame_start=vs_prev && !vs;
    always @(posedge pixclk)vs_prev<=vs;
    reg wrreq=0,wrpixel=0;
    reg [31:0] wrdata=0;
    wire wrack,wrfinish;
    frame_read_write #(.THUMBNAIL(1)) bridge(
        .rst(rst),.mem_clk(memclk),.Sdr_init_done(!rst),.Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),
        .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(rv[10]),.Sdr_rd_dout(pipe[10]),
        .read_clk(pixclk),.read_req(req),.read_req_ack(ack),.read_finish(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),.read_addr_3(21'd1440000),
        .read_addr_index(bank),.read_len(21'd480000),.read_en(pop),.read_data(full_data),
        .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
        .write_clk(sdclk),.write_req(wrreq),.write_req_ack(wrack),.write_finish(wrfinish),
        .write_addr_0(21'd1920000),.write_addr_1(21'd1920000),
        .write_addr_2(21'd1920000),.write_addr_3(21'd1920000),
        .write_addr_index(2'd0),.write_len(21'd512),.write_en(wrpixel),.write_data(wrdata),
        .thumb_mode(mode),.thumb_busy(fetch_busy),.thumb_req(thumb_req),.thumb_addr(thumb_addr),
        .thumb_grant(grant),.thumb_ack(thumb_ack),.thumb_finish(thumb_finish),
        .thumb_data_valid(thumb_valid),.thumb_len(21'd1024));
    video_timing_data timing(.video_clk(pixclk),.rst(rst),
        .read_req(req),.read_req_ack(mode ? grant_pix : ack),
        .hs(hs),.vs(vs),.de(de),.img_active(img),.hpos(x),.vpos(y));
    video_delay delay(.video_clk(pixclk),.rst(rst),.read_en(pop),.read_hpos(rx),.read_vpos(ry),
        .read_data(mode ? thumb_rgb : full_data[31:8]),
        .hs(hs),.vs(vs),.de(de),.img_active(img),.hpos(x),.vpos(y),
        .hs_r(hsout),.vs_r(vsout),.de_r(deout),.hpos_r(ox),.vpos_r(oy),.vout_data(rgb));
    thumbnail_video thumb(.mem_clk(memclk),.mem_rst(rst),.pix_clk(pixclk),.pix_rst(rst),
        .enable(mode),.frame_start(frame_start),.de(de),.hpos(x),.vpos(y),
        .read_en(pop),.read_hpos(rx),.read_vpos(ry),.bank_valid(valid_mask),
        .grant_mem(grant),.shared_ack(thumb_ack),.shared_finish(thumb_finish),
        .rd_valid(thumb_valid),.rd_data(pipe[10]),.shared_req(thumb_req),.shared_addr(thumb_addr),
        .fetch_busy(fetch_busy),.grant_pix(grant_pix),.primed(primed),.underflow(underflow),.rgb(thumb_rgb));
    integer errors=0,k,b,sy,sx,wr_count=0,full_frames=0,thumb_frames=0,black_pixels=0;
    integer compare_mode=0;
    reg [3:0] oracle_mask=15;
    reg grant_prev=0,ren_prev=0;
    function [23:0] pixel;
        input integer bank_id,py,px;
        begin pixel={bank_id[1:0],py[9:0],px[9:0],2'b01};end
    endfunction
    task check;
        input condition;
        input [255:0] label;
        begin if(condition!==1'b1)begin
            if(errors<16)$display("FAIL %s x=%0d y=%0d rgb=%h t=%0t",label,ox,oy,rgb,$time);
            errors=errors+1;
        end end
    endtask
    always @(posedge memclk)begin
        if(rst)begin rv<=0;grant_prev<=0;ren_prev<=0;end
        else begin
            ren_prev<=ren;
            rv<={rv[9:0],ren};
            for(k=1;k<11;k=k+1)pipe[k]<=pipe[k-1];
            if(ren)begin
                check(ra<1920000,"SDRAM bounds");
                if(!ren_prev)check(ra[7:0]==0,"aligned hardware burst");
                pipe[0]<={pixel(ra/480000,(ra%480000)/800,ra%800),8'd0};
            end
            if(wen)begin
                check(wa==1920000+wr_count && wd==32'hde000000+wr_count,"real write bridge data");
                wr_count=wr_count+1;
            end
            check(!(wen && ren),"no concurrent read/write commands");
            if(grant!=grant_prev)check(rv==0 && !ren,"ownership drained");
            grant_prev<=grant;
            check(!grant || !bridge.read_buf.we,"thumbnail cannot enter full FIFO");
        end
    end
    always @(negedge pixclk)if(!rst)begin
        if(frame_start)oracle_mask=valid_mask;
        if(deout)begin
            if(compare_mode==1)begin
                check(rgb===pixel(bank,oy,ox),"fullscreen raster");
                if(ox==799 && oy==599)full_frames=full_frames+1;
            end else if(compare_mode==2)begin
                b=(oy>=300 ? 2:0)+(ox>=400 ? 1:0);
                sy=(oy%300)*2;sx=(ox%400)*2;
                if(oracle_mask[b])check(rgb===pixel(b,sy,sx),"thumbnail raster");
                else check(rgb===0,"invalid placeholder");
                if(ox==799 && oy==599)thumb_frames=thumb_frames+1;
            end else if(compare_mode==3)begin
                check(rgb===0,"underflow blanks remaining frame");
                black_pixels=black_pixels+1;
            end
        end
    end
    task send_write;
        integer n;
        begin
            @(negedge sdclk);wrreq=1;
            wait(wrack);repeat(4)@(negedge sdclk);wrreq=0;
            wait(!wrack);repeat(4)@(negedge sdclk);
            for(n=0;n<512;n=n+1)begin
                @(negedge sdclk);wrpixel=1;wrdata=32'hde000000+n;
            end
            @(negedge sdclk);wrpixel=0;
            wait(wrfinish);
        end
    endtask
    integer old_frames;
    initial begin
        #1000;@(negedge pixclk);rst=0;
        wait(ack);compare_mode=1;
        wait(full_frames==1);
        wait(de && y==300 && x==0);
        @(negedge pixclk);compare_mode=0;mode=1;
        wait(grant_pix);wait(primed);
        compare_mode=2;
        fork
            begin wait(de && y==100 && x==0);send_write;end
            begin
                wait(thumb_frames==1);
                wait(de && y==100 && x==0);
                @(negedge pixclk);valid_mask=5;
                wait(thumb_frames==2);
            end
        join
        check(wr_count==512 && !underflow,"background write plus two frames");
        // The mid-frame mask change must only affect the following frame.
        wait(thumb_frames==3);
        check(!underflow,"masked frame remains timely");
        wait(de && y==300 && x==0);
        @(negedge pixclk);compare_mode=0;mode=0;bank=3;
        wait(!grant_pix);wait(ack);compare_mode=1;
        wait(full_frames==2);
        @(negedge pixclk);compare_mode=0;mode=1;valid_mask=15;
        wait(grant_pix);wait(primed);compare_mode=2;
        wait(thumb_frames==4);
        // Synthetic memory-side contention, not a claim about real SDRAM refresh.
        wait(de && y==100 && x==0);
        compare_mode=0;
        force bridge.App_wr_busy=1'b1;
        #80000;release bridge.App_wr_busy;
        check(underflow,"deadline failure is observable");
        repeat(30)@(negedge pixclk);compare_mode=3;
        wait(deout && oy==599 && ox==799);
        @(negedge pixclk);compare_mode=0;
        wait(frame_start);wait(primed);compare_mode=2;
        wait(thumb_frames==5);
        check(black_pixels>0,"underflow checked visible black");
        // Interrupt an actual in-flight read, not only an idle boundary.
        compare_mode=0;
        wait(de && y==50 && x==0);
        wait(ren);
        @(negedge pixclk);compare_mode=0;rst=1;mode=0;
        repeat(20)@(negedge pixclk);rst=0;
        wait(ack);compare_mode=1;
        wait(full_frames==3);
        check(!underflow && !grant_pix,"reset clears thumbnail ownership and fault");
        $display("THUMB_SHARED errors=%0d full_frames=%0d thumb_frames=%0d writes=%0d black_pixels=%0d",
            errors,full_frames,thumb_frames,wr_count,black_pixels);
        if(errors)$fatal(1,"FAIL shared thumbnail");else $finish;
    end
    initial begin #250000000;$fatal(1,"FAIL shared timeout");end
endmodule
