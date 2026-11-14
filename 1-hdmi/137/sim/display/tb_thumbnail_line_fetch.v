`timescale 1ns/1ps
module tb_thumbnail_line_fetch;
    reg memclk=0,pixclk=0,rst=1,ready=0;
    always #4 memclk=~memclk;
    always #12.5 pixclk=~pixclk;
    reg request=0,page=0;
    reg [9:0] line_y=0;
    reg [3:0] valid_mask=15;
    reg write_busy=0;
    wire ren,rb,done,busy,bad,we;
    wire [20:0] ra;
    wire [10:0] ca;
    wire [23:0] cd,rgb;
    reg [10:0] raddr=0;
    reg [10:0] rv=0;
    reg [31:0] pipe[0:10];
    thumbnail_line_fetch dut(
        .mem_clk(memclk),.mem_rst(rst),.controller_ready(ready),
        .refresh_active(1'b0),.controller_busy(1'b0),.write_busy(write_busy),
        .app_rd_en(ren),.app_rd_addr(ra),.rd_busy(rb),
        .rd_valid(rv[10]),.rd_data(pipe[10]),
        .request_toggle(request),.request_y(line_y),.request_page(page),
        .request_valid(valid_mask),.done_toggle(done),.busy(busy),.bad_request(bad),
        .cache_we(we),.cache_addr(ca),.cache_data(cd));
    thumbnail_line_cache cache(.mem_clk(memclk),.we(we),.waddr(ca),.wdata(cd),
        .pix_clk(pixclk),.raddr(raddr),.rgb(rgb));
    integer errors=0,lines=0,issued=0,stored=0,k,x,y,b,sy,sx,half,expected_addr;
    integer bank_reads[0:3];
    integer total_reads=0;
    integer raster_pixels=0;
    integer stress=0,block_count=0;
    reg active=0;
    reg raster_display=0,display_page=0;
    time begin_line,max_line=0,elapsed;
    // Independent address-coded image oracle: all bank/row/column bits matter.
    function [23:0] pixel;
        input integer bank_id,input_y,input_x;
        begin pixel={bank_id[1:0],input_y[9:0],input_x[9:0],2'b01};end
    endfunction
    task check;
        input condition;
        input [255:0] label;
        begin if(condition!==1'b1)begin
            if(errors<12)$display("FAIL %s y=%0d addr=%0d time=%0t",label,line_y,ra,$time);
            errors=errors+1;
        end end
    endtask
    always @(posedge memclk) begin
        if(rst)rv<=0;
        else begin
            rv<={rv[9:0],ren};
            for(k=1;k<11;k=k+1)pipe[k]<=pipe[k-1];
            if(ren)begin
                b=ra/480000;
                sy=(ra%480000)/800;
                sx=ra%800;
                check(active && b<4,"valid memory request");
                check(valid_mask[b],"no invalid-bank reads");
                check(ra<1920000,"bank bounds");
                half=b%2;
                expected_addr=b*480000+(((line_y%300)*1600)/256)*256+bank_reads[b];
                check(ra==expected_addr,"contiguous source slice");
                if(bank_reads[b]%256==0)check(ra%256==0,"256-word aligned burst");
                bank_reads[b]=bank_reads[b]+1;
                issued=issued+1;total_reads=total_reads+1;
                pipe[0]<={pixel(b,sy,sx),8'd0};
            end
            if(we)begin
                check(active && stored<800,"exact cache write count");
                check(ca==(page*1024+stored),"cache sequential address");
                check(!raster_display || ca[10]!=display_page,"no write to displayed page");
                stored=stored+1;
            end
        end
    end
    // Bounded background write transactions only begin between read bursts.
    always @(negedge memclk) begin
        if(rst || !stress)begin write_busy=0;block_count=0;end
        else if(block_count>0)begin block_count=block_count-1;write_busy=1;end
        else begin
            write_busy=0;
            if(!rb && busy && ($time%136==0))begin block_count=20;write_busy=1;end
        end
    end
    task fetch;
        input integer target_y;
        input [3:0] mask;
        integer n,expected_reads,bank_id;
        begin
            wait(!busy);
            @(negedge pixclk);
            line_y=target_y;page=target_y%2;valid_mask=mask;
            issued=0;stored=0;
            for(n=0;n<4;n=n+1)bank_reads[n]=0;
            active=1;begin_line=$time;request=~request;
            wait(done==request);
            elapsed=$time-begin_line;
            if(elapsed>max_line)max_line=elapsed;
            if(target_y<600)begin
                check(stored==800,"800 stored pixels");
                expected_reads=0;
                for(n=0;n<2;n=n+1)begin
                    bank_id=(target_y/300)*2+n;
                    if(mask[bank_id])expected_reads=expected_reads+1024;
                end
                check(issued==expected_reads,"1024 words per valid half");
                check(elapsed<26400,"line deadline 26.4us");
                for(n=0;n<800;n=n+1)begin
                    @(negedge pixclk);raddr=page*1024+n;
                    @(posedge pixclk);#1;
                    bank_id=(target_y/300)*2+n/400;
                    if(mask[bank_id])
                        check(rgb===pixel(bank_id,(target_y%300)*2,(n%400)*2),"cached pixel oracle");
                    else check(rgb===24'd0,"invalid-bank placeholder");
                end
                lines=lines+1;
            end else begin
                check(stored==0 && issued==0 && bad,"bad row rejected");
            end
            active=0;
        end
    endtask
    task stream_request;
        input integer target_y;
        input [3:0] mask;
        integer n;
        begin
            line_y=target_y;page=target_y%2;valid_mask=mask;
            issued=0;stored=0;
            for(n=0;n<4;n=n+1)bank_reads[n]=0;
            active=1;begin_line=$time;request=~request;
        end
    endtask
    // 1056 pixels per line at 40MHz: read one page while filling the other.
    // This is a testbench scheduler, not the final production mode controller.
    task stream_frame;
        input [3:0] mask;
        integer row,col,bank_id;
        begin
            wait(!busy);
            @(negedge pixclk);stream_request(0,mask);
            wait(done==request);
            check(stored==800,"raster prefill");
            for(row=0;row<600;row=row+1)begin
                for(col=0;col<800;col=col+1)begin
                    @(negedge pixclk);
                    if(col==0)begin
                        check(done==request && stored==800 && !busy,"next row ready by deadline");
                        display_page=row%2;raster_display=1;
                        if(row<599)stream_request(row+1,mask);
                        else active=0;
                    end
                    raddr=(row%2)*1024+col;
                    @(posedge pixclk);#1;
                    bank_id=(row/300)*2+col/400;
                    if(mask[bank_id])
                        check(rgb===pixel(bank_id,(row%300)*2,(col%400)*2),"stream raster pixel oracle");
                    else check(rgb===24'd0,"stream raster placeholder");
                    raster_pixels=raster_pixels+1;
                end
                @(negedge pixclk);raster_display=0;
                repeat(256)@(posedge pixclk);
            end
            active=0;
        end
    endtask
    initial begin
        #1000;@(negedge memclk);rst=0;ready=1;
        for(y=0;y<600;y=y+1)fetch(y,4'hf);
        stress=1;
        fetch(0,4'hf);fetch(299,4'hf);fetch(300,4'hf);fetch(599,4'hf);
        stress=0;
        for(x=0;x<16;x=x+1)begin fetch(0,x);fetch(599,x);end
        stream_frame(4'hf);
        stress=1;
        stream_frame(4'h5);
        stress=0;
        fetch(600,4'hf);
        $display("THUMB_LINE errors=%0d lines=%0d reads=%0d max_line_ns=%0d raster_pixels=%0d",
            errors,lines,total_reads,max_line,raster_pixels);
        if(errors)$fatal(1,"FAIL thumbnail line");else $finish;
    end
    initial begin #100000000;$fatal(1,"FAIL thumbnail timeout");end
endmodule
