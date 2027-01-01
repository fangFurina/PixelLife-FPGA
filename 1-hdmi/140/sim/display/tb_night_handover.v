`timescale 1ns/1ps
// Actual production link + controller + timing + shared reader + caches.
// All visible pixels, including both handover frames, are checked.
module tb_night_handover;
    parameter integer BG_BANK=2;
    reg mc=0,pc=0,hc=0,rst=1;
    reg [31:0] pipe[0:10];
    always #4 mc=~mc;
    always #12.5 pc=~pc;
    always #10 hc=~hc;
    reg key4=0,keymenu=0,keymode=0,ready=1;
    wire request,lock,take,active,armed,uf,busy,mbusy,menu_resume;
    wire owner_m,owner_p,grant_p,grant,fullreq,fullack,rasreq,rasack,pop,fullpop;
    wire hs,vs,de,img,ode;
    wire [10:0] x,y,rx,ry,ex,ey,ox,oy;
    wire early;
    wire [23:0] rgb,nrgb,q0,q2;
    wire [31:0] fullrgb,q1;
    wire nreq,nack,nfinish,ndv,ren;
    wire [20:0] naddr,nlen,ra;
    wire we0,we1,we2;
    wire [10:0] wa0,wa1,wa2,r0,r1,r2;
    wire [23:0] wd0,wd2;
    wire [31:0] wd1;
    reg vsd=0;
    wire fs=vsd && !vs;
    always @(posedge pc)if(rst)vsd<=0;else vsd<=vs;
    night_scene_ctrl ctrl(.start_req(1'b0),.leave_req(1'b0),.load_failed(1'b0),.clk(hc),.rst(rst),.anim_req(key4),.mode_req(keymode),
        .menu_req(keymenu),.night_ready(ready),.night_selected(1'b1),.anim_busy(1'b0),
        .display_busy(1'b0),.in_menu(1'b0),.engine_busy(busy),
        .audio_only(1'b0),.dyn_audio(),   // 95-a1 tie
        .take_req(take),.dyn_request(request),.dyn_active(lock),.menu_resume(menu_resume));
    night_scene_link link(.mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),
        .scene_lock(lock),.render_active(active),.menu_view(1'b0),.grant_mem(grant),
        .raster_req(rasreq),.full_ack(fullack),.pixel_pop(pop),
        .owner_mem(owner_m),.owner_pix(owner_p),.grant_pix(grant_p),
        .full_req(fullreq),.raster_ack(rasack),.full_pop(fullpop));
    video_timing_data timing(.video_clk(pc),.rst(rst),.read_req(rasreq),
        .read_req_ack(rasack),.hs(hs),.vs(vs),.de(de),.img_active(img),.hpos(x),.vpos(y));
    video_delay delay(.video_clk(pc),.rst(rst),.read_en(pop),.read_hpos(rx),.read_vpos(ry),
        .read_data(active ? nrgb : fullrgb[31:8]),.hs(hs),.vs(vs),.de(de),
        .img_active(img),.hpos(x),.vpos(y),.hs_r(),.vs_r(),.de_r(ode),
        .hpos_r(ox),.vpos_r(oy),.vout_data(rgb),.early_en(early),.early_hpos(ex),.early_vpos(ey));
    scene_caches caches(.mem_clk(mc),.pix_clk(pc),.owner_m(owner_m),.owner_p(owner_p),
        .m_we(1'b0),.m_tile(2'd0),.m_addr(11'd0),.m_data(24'd0),.m_raddr(11'd0),
        .m_q0(),.m_q1(),.m_q2(),.n_we0(we0),.n_waddr0(wa0),.n_wdata0(wd0),
        .n_we1(we1),.n_waddr1(wa1),.n_wdata1(wd1),.n_we2(we2),.n_waddr2(wa2),.n_wdata2(wd2),
        .n_raddr0(r0),.n_raddr1(r1),.n_raddr2(r2),.n_q0(q0),.n_q1(q1),.n_q2(q2));
    // Accelerated 15Hz phase: one schedule tick per VS, to exercise all 17 TV frames.
    night_render #(.TICK_NUM(23'd1989504),.FRAME_NUM(23'd1989504)) render(
        .mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),.enable(request),
        .dyn_theme(2'd2),
        .grant_pix(grant_p),.bg_bank_in(BG_BANK[1:0]),.frame_start(fs),
        .early_de(early),.early_hpos(ex),.early_vpos(ey),
        .shared_req(nreq),.shared_addr(naddr),.shared_len(nlen),.shared_ack(nack),
        .shared_finish(nfinish),.rd_valid(ndv),.rd_data(pipe[10]),
        .cache_we0(we0),.cache_waddr0(wa0),.cache_wdata0(wd0),
        .cache_we1(we1),.cache_waddr1(wa1),.cache_wdata1(wd1),
        .cache_we2(we2),.cache_waddr2(wa2),.cache_wdata2(wd2),
        .mem_busy(mbusy),.active(active),.armed(armed),.underflow(uf),.busy(busy),
        .raddr0(r0),.raddr1(r1),.raddr2(r2),.q0(q0),.q1(q1),.q2(q2),.rgb(nrgb));
    reg [10:0] rv=0;
    integer cyc=0;
    wire refresh=(cyc%975)<15;
    wire controller_busy=(cyc%3107)<19;
    frame_read_write #(.THUMBNAIL(1)) bridge(.rst(rst),.mem_clk(mc),
        .Sdr_init_done(!rst),.Sdr_init_ref_vld(refresh),.Sdr_busy(controller_busy),
        .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(rv[10]),.Sdr_rd_dout(pipe[10]),
        .read_clk(pc),.read_req(fullreq),.read_req_ack(fullack),.read_finish(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),
        .read_addr_3(21'd0),.read_addr_index(BG_BANK[1:0]),.read_len(21'd480000),
        .read_en(fullpop),.read_data(fullrgb),.App_wr_en(),.App_wr_addr(),.App_wr_din(),.App_wr_dm(),
        .write_clk(hc),.write_req(1'b0),.write_req_ack(),.write_finish(),
        .write_addr_0(21'd0),.write_addr_1(21'd0),.write_addr_2(21'd0),.write_addr_3(21'd0),
        .write_addr_index(2'd0),.write_len(21'd480000),.write_en(1'b0),.write_data(32'd0),
        .thumb_mode(owner_m),.thumb_busy(busy),.thumb_req(owner_m ? nreq : 1'b0),
        .thumb_addr(naddr),.thumb_len(nlen),.thumb_grant(grant),.thumb_ack(nack),
        .thumb_finish(nfinish),.thumb_data_valid(ndv),.write_fifo_full());
    reg [31:0] mem[0:2097151];
    function [23:0] bg;
        input integer b,xx,yy;
        begin bg={yy[7:0]^b[7:0],xx[7:0],xx[7:0]^yy[7:0]^8'h5b};end
    endfunction
    function [7:0] byte_at;
        input integer offset;
        begin byte_at=mem[1440000+(offset/4)]>>(8*(offset%4));end
    endfunction
    integer errors=0,checked=0,static_frames=0,dyn_frames=0,phase=0,tv=0;
    integer tvmask=0,treemask=0,k,j,boot_frames=0;
    reg active_prev=0;
    reg [23:0] expected;
    reg [31:0] pal;
    integer index,tree,dump_file,dump_count=0;
    initial dump_file=$fopen("foliage_rtl.hex","w");
    task check;
        input c;input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<12)$display("FAIL %s x=%0d y=%0d t=%0t",label,ox,oy,$time);
            errors=errors+1;
        end end
    endtask
    initial begin
        for(k=0;k<1440000;k=k+1)mem[k]={bg(k/480000,k%800,(k%480000)/800),8'd0};
        $readmemh("night_sdram_88.hex",mem,1440000,1932031);
    end
    always @(posedge mc)begin
        cyc<=cyc+1;
        if(rst)rv<=0;
        else begin
            rv<={rv[9:0],ren};
            for(j=1;j<11;j=j+1)pipe[j]<=pipe[j-1];
            if(ren)begin
                pipe[0]<=mem[ra];
                check(ra<2097152,"SDRAM range");
            end
            if(mbusy)check(owner_m,"descriptor retains owner while draining");
            if(we0 || we1 || we2)check(owner_m,"cache writer owns memory");
        end
    end
    always @(posedge pc)if(!rst)begin
        if(fs)begin
            boot_frames=boot_frames+1;
            if(active)phase=phase+1;
        end
    end
    always @(negedge pc)if(!rst)begin
        if(active && !active_prev)phase=0;
        active_prev=active;
        tv=byte_at(1962752+(phase%306)*16+8);tree=byte_at(1962752+(phase%306)*16);
        if(active && early && ey>=335 && ey<438 && ex==0)tvmask=tvmask|(1<<tv);
        if(active && early && ey>=68 && ey<418 && ex==253)treemask=treemask|(1<<tree);
        if(active)check(owner_p,"active renderer owns pixel caches");
        if(active)check(!fullpop,"no fullscreen FIFO pop while dynamic");
        if(ode && boot_frames>=2)begin
            expected=bg(BG_BANK,ox,oy);
            if(active && ox<153 && oy>=335 && oy<438)begin
                index=byte_at(1791488+tv*10004+(((4*oy)/5)-268)*122+(4*ox)/5);
                if(index!=0)begin
                    pal=mem[1930432+index];expected={pal[7:0],pal[15:8],pal[23:16]};
                end
            end
            if(active && ox>=253 && ox<723 && oy>=68 && oy<418)begin
                index=byte_at(512+tree*105280+(((4*oy)/5)-54)*376+(4*ox)/5-202);
                if(index!=0)begin pal=mem[1887616+index];expected={pal[7:0],pal[15:8],pal[23:16]};end
            end
            if(rgb!==expected && errors<5)$display("PIX got=%h expected=%h active=%b phase=%0d tv=%0d",rgb,expected,active,phase,tv);
            check(rgb===expected,"all-pixel handover oracle");checked=checked+1;
            if(active && phase==8 && dump_count<480000)begin
                $fdisplay(dump_file,"%06x",rgb);dump_count=dump_count+1;
            end
            if(ox==799 && oy==599)begin
                if(active)dyn_frames=dyn_frames+1;else static_frames=static_frames+1;
                $display("FRAME static=%0d dynamic=%0d phase=%0d errors=%0d",static_frames,dyn_frames,phase,errors);
            end
        end
    end
    task press4;
        begin @(negedge hc);key4=1;@(negedge hc);key4=0;end
    endtask
    task midline;
        begin wait(de && y==337 && x==20);@(negedge hc);end
    endtask
    integer goal;
    initial begin
        repeat(10)@(negedge hc);rst=0;
        wait(static_frames==2);
        midline;press4;
        wait(dyn_frames==35); // 34 ticks cover all 17 tree frames and both rates.
        midline;press4;
        check(lock && !request,"exit holds scene lock");
        wait(!active);wait(!lock);goal=static_frames+2;wait(static_frames==goal);
        check(!uf,"no dynamic underflow");
        // Immediate second press before a pixel-domain frame starts.
        press4;press4;wait(!lock);repeat(40)@(negedge hc);
        check(!active && !busy,"quick entry cancel cannot ghost-start");
        // Cancel while the palette descriptor is already accepted.
        press4;wait(active && mbusy);press4;wait(!lock);
        check(!active && !busy,"prefill cancel drains");
        goal=static_frames+1;wait(static_frames==goal);
        press4;goal=dyn_frames+2;wait(dyn_frames==goal);
        midline;@(negedge hc);keymenu=1;@(negedge hc);keymenu=0;
        wait(!lock);goal=static_frames+1;wait(static_frames==goal);
        check(tvmask==131071,"all 17 television frames checked");
        check(treemask==131071,"all 17 foliage frames checked");
        check(!uf,"no underflow after re-entry");
        check(dump_count==480000,"complete captured RTL raster");$fclose(dump_file);
        $display("NIGHT_HANDOVER errors=%0d bank=%0d pixels=%0d static=%0d dynamic=%0d tvmask=%h treemask=%h",
            errors,BG_BANK,checked,static_frames,dyn_frames,tvmask,treemask);
        if(errors)$fatal(1,"handover failed");else $finish;
    end
    initial begin #950000000;$fatal(1,"TIMEOUT");end
endmodule
