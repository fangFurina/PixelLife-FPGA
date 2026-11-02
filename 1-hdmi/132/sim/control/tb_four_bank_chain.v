`timescale 1ns/1ps
// Real FAT/BMP/scaler, real bridge and vendor FIFO; sector service and SDRAM
// storage are behavioural models. This does NOT model the encrypted controller.
module tb_four_bank_chain #(parameter FAULT_MODE=0);
    reg sdclk=0,memclk=0,pixclk=0,rst=1;
    always #10 sdclk=~sdclk;
    always #4 memclk=~memclk;
    always #12.5 pixclk=~pixclk;
    wire idle,scan,source_done,source_error,trunc,rawreq,rawpx;
    wire [31:0] rawdata,wrdata;
    wire [3:0] count,index,valid,failed;
    wire [15:0] width,height;
    wire start,abort,req,px,preloaded,loadbusy,wrack,wrfinish;
    wire [1:0] bank,readbank,active;
    wire [31:0] m0,m1,m2,m3,active_meta;
    wire [7:0] error_code;
    reg fault_used=0;
    wire inject_error=FAULT_MODE && !fault_used && bank==1 && loader.state==2 &&
                      loader.ack_released &&
                      loader.pixels>=20'd300;
    always @(posedge sdclk) if(rst)fault_used<=0;else if(inject_error)fault_used<=1;
    reg wrdone_t=0,wa1=0,wa2=0;
    always @(posedge memclk) if(rst)wrdone_t<=0;else if(wrfinish)wrdone_t<=~wrdone_t;
    always @(posedge sdclk) if(rst)begin wa1<=0;wa2<=0;end else begin wa1<=wrack;wa2<=wa1;end
    sd_card_bmp #(.FOUR_BANK(1)) source(
        .theme_play(1'b0),.theme_track(2'd0),.theme_track_load(1'b0),
        .theme_track_sel_valid(1'b0),.theme_track_sel(2'd0),   // 75-a2 tie(TB 无主题链)
        .clk(sdclk),.rst(rst),.next_req(1'b0),.reload_req(1'b0),
        .reader_idle(idle),.scan_busy(scan),.load_error(source_error),
        .write_req(rawreq),.write_req_ack(wa2),.write_en(rawpx),.write_data(rawdata),
        .SD_MISO(1'b0),.image_count(count),.image_index(index),
        .img_width(width),.img_height(height),.bmp_trunc(trunc),
        .aud_mode_audio(1'b0),.aud_play_toggle(1'b0),.aud_track_next(1'b0), .aud_track_prev(1'b0),.aud_fifo_afull(1'b0),
        .bank_load_start(start),.bank_load_index(bank),.bank_load_abort(abort),.bank_source_done(source_done));
    four_bank_load loader(
        .clk(sdclk),.rst(rst),.image_count(count),.source_idle(idle),.scan_busy(scan),.aud_busy(1'b0),
        .source_done(source_done),.source_error(source_error|trunc|inject_error),
        .source_width(width),.source_height(height),.source_write_req(rawreq),
        .source_pixel(rawpx),.source_data(rawdata),.bridge_ack(wa2),.bridge_done_toggle(wrdone_t),
        .source_start(start),.source_abort(abort),.load_bank(bank),.bridge_req(req),
        .bridge_pixel(px),.bridge_data(wrdata),.bank_valid(valid),.bank_failed(failed),
        .meta0(m0),.meta1(m1),.meta2(m2),.meta3(m3),.preload_done(preloaded),
        .busy(loadbusy),.error_code(error_code));
    wire wen,ren,rdreq,rdack,pop,hs,vs,de,img;
    wire [20:0] wa,ra;
    wire [31:0] wd,rd;
    wire [10:0] x,y,xout,yout;
    wire hsout,vsout,deout;
    wire [23:0] rgb;
    reg [10:0] rvalid=0;
    reg [31:0] rdpipe[0:10];
    wire [31:0] memdata=rdpipe[10];
    frame_read_write bridge(
        .rst(rst),.mem_clk(memclk),.Sdr_init_done(!rst),.Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),
        .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(rvalid[10]),.Sdr_rd_dout(memdata),
        .read_clk(pixclk),.read_req(rdreq),.read_req_ack(rdack),.read_finish(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),.read_addr_3(21'd1440000),
        .read_addr_index(readbank),.read_len(21'd480000),.read_en(pop),.read_data(rd),
        .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
        .write_clk(sdclk),.write_req(req),.write_req_ack(wrack),.write_finish(wrfinish),
        .write_addr_0(21'd0),.write_addr_1(21'd480000),.write_addr_2(21'd960000),.write_addr_3(21'd1440000),
        .write_addr_index(bank),.write_len(21'd480000),.write_en(px),.write_data(wrdata));
    video_timing_data timing(.video_clk(pixclk),.rst(rst),.read_req(rdreq),.read_req_ack(rdack),
        .hs(hs),.vs(vs),.de(de),.img_active(img),.hpos(x),.vpos(y));
    video_delay delay(.video_clk(pixclk),.rst(rst),.read_en(pop),.read_data(rd[31:8]),
        .hs(hs),.vs(vs),.de(de),.img_active(img),.hpos(x),.vpos(y),
        .hs_r(hsout),.vs_r(vsout),.de_r(deout),.hpos_r(xout),.vpos_r(yout),.vout_data(rgb));
    reg request=0;
    reg [1:0] target=0;
    reg [31:0] metadata=0;
    wire disp_ack,have,commit;
    wire [8:0] alpha;
    four_bank_display display_ctrl(.clk(pixclk),.rst(rst),.vs(vs),
        .prepare_tick(yout==300 && xout==0),.read_ack(rdack),
        .request_toggle(request),.request_bank(target),.request_meta(metadata),
        .ack_toggle(disp_ack),.read_bank(readbank),.active_bank(active),.active_meta(active_meta),
        .have_image(have),.alpha(alpha),.commit(commit),.debug_state());

    reg [7:0] card[0:19200000];
    reg card_busy=0,byte_valid=0;
    reg [7:0] card_byte=0;
    reg [31:0] sector;
    integer bi=0,gap=0;
    initial begin
        $readmemh("fat32_img_real.hex",card);
        force source.sd_init_done=!rst;
        force source.sd_sec_read_data_valid=byte_valid;
        force source.sd_sec_read_data=card_byte;
        force source.sd_sec_read_end=(bi==512);
    end
    always @(posedge sdclk) begin
        byte_valid<=0;
        if(rst)begin card_busy<=0;bi<=0;gap<=0;end
        else if(!card_busy)begin
            bi<=0;
            if(source.sd_sec_read)begin card_busy<=1;sector<=source.sd_sec_read_addr;gap<=0;end
        end else if(bi==512)begin card_busy<=0;bi<=0;end
        else if(gap==3)begin
            gap<=0;card_byte<=card[sector*512+bi];byte_valid<=1;bi<=bi+1;
        end else gap<=gap+1;
    end
    reg [31:0] memory[0:1919999];
    reg [31:0] expected[0:1919999];
    integer received[0:3],written[0:3];
    integer errors=0,k,b,off,loads=0,source_starts=0;
    always @(negedge sdclk) if(!rst) begin
        if(source.scan_busy_w && source.fss_tbl_addr !== source.tbl_addr_wav) begin
            errors=errors+1;
            $display("FAIL WAV table owner addr=%0d wav=%0d",source.fss_tbl_addr,source.tbl_addr_wav);
        end
        if(!source.scan_busy_w && source.u_bmp_read.dbg_state==5'd2 &&
           source.fss_tbl_addr !== source.tbl_addr_bmp) begin
            errors=errors+1;
            $display("FAIL BMP table owner addr=%0d bmp=%0d",source.fss_tbl_addr,source.tbl_addr_bmp);
        end
    end
    reg wrack_prev=0;
    task check;input c;input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<12)$display("FAIL %s t=%0t",label,$time);
            errors=errors+1;
        end end
    endtask
    always @(posedge sdclk) if(!rst)begin
        if(start)begin
            received[bank]=0;loads=loads+1;
            $display("LOAD bank=%0d t=%0t",bank,$time);
        end
        if(source.b_st_start_w && !source.fs_busy_w)source_starts=source_starts+1;
        if(px)begin
            expected[bank*480000+received[bank]]=wrdata;
            received[bank]=received[bank]+1;
        end
        if(abort && !(FAULT_MODE && bank==1 && error_code==8'h71))
            $fatal(1,"FAIL chain abort code=%h bank=%d",error_code,bank);
    end
    always @(posedge memclk)begin
        if(rst) rvalid<=0;
        else begin
            wrack_prev<=wrack;
            if(wrack && !wrack_prev)written[bank]=0;
            rvalid<={rvalid[9:0],ren};
            if(ren)begin
                check(ra<1920000,"read address bounds");rdpipe[0]<=memory[ra];
            end
            for(k=1;k<11;k=k+1)rdpipe[k]<=rdpipe[k-1];
            if(wen)begin
                check(wa<1920000,"write address bounds");
                b=wa/480000;off=wa%480000;
                check(off==written[b],"sequential write address");
                check(wd===expected[wa],"FIFO write data order");
                memory[wa]=wd;written[b]=written[b]+1;
            end
        end
    end
    integer displayed[0:3],pindex=0,frame_pixels=0;
    reg de_prev=0,vs_prev=0;
    always @(negedge pixclk) if(!rst)begin
        if(vs_prev && !vsout)begin pindex=0;frame_pixels=0;end
        vs_prev=vsout;
        if(deout && have)begin
            check(rgb===expected[active*480000+pindex][31:8],"display raster matches selected bank");
            pindex=pindex+1;frame_pixels=frame_pixels+1;
            if(pindex==480000)begin displayed[active]=displayed[active]+1;end
        end
        de_prev=deout;
    end
    task select_image;input [1:0] n;
        integer previous;
        begin
            previous=displayed[n];
            @(negedge sdclk);target=n;
            case(n)0:metadata=m0;1:metadata=m1;2:metadata=m2;3:metadata=m3;endcase
            request=~request;
            wait(disp_ack==request);
            wait(displayed[n]>previous);
            check(active==n && active_meta==metadata,"frame metadata");
            $display("DISPLAY bank=%0d frames=%0d t=%0t",n,displayed[n],$time);
        end
    endtask
    integer before_starts;
    initial begin
        for(k=0;k<4;k=k+1)begin received[k]=0;written[k]=0;displayed[k]=0;end
        #1000;@(negedge sdclk);rst=0;
        wait(valid[0]);select_image(0);
        wait(preloaded);
        check(valid==15 && failed==0 && count==4,"four images loaded once");
        for(k=0;k<4;k=k+1)begin
            check(received[k]==480000 && written[k]==480000,"full frame count");
        end
        before_starts=source_starts;
        select_image(3);select_image(1);select_image(2);select_image(0);
        check(loads==(FAULT_MODE ? 5 : 4) && source_starts==before_starts,"selection never reloads BMP");
        if(FAULT_MODE)check(fault_used && error_code==8'h71,"partial failure retried and retained in status");
        $display("FOUR_BANK_CHAIN errors=%0d loads=%0d fault=%0d",errors,loads,FAULT_MODE);
        if(errors)$fatal(1,"FAIL integrated chain");else $finish;
    end
    always #100000000 $display("PROGRESS t=%0t load=%0d bmp=%0d fs=%0d req=%b ack=%b pix=%0d/%0d done=%b/%b valid=%h sector=%0d bi=%0d writeFSM=%h readFSM=%h wused=%h rused=%h rd_busy=%b",
        $time,loader.state,source.u_bmp_read.state,source.u_streamer.state,rawreq,wa2,
        received[bank],written[bank],loader.decoded,loader.written,valid,sector,bi,
        bridge.frame_fifo_write_m0.state,bridge.frame_fifo_read_m0.state,
        bridge.rdusedw_r,bridge.wrusedw,bridge.App_rd_busy);
    initial begin #(64'd5000000000);$fatal(1,"FAIL chain timeout");end
endmodule
