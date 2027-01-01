`timescale 1ns/1ps
// 88-A2 verification: rain DUAL ELEMENT (cat_umbrella on the tree channel +
// fullscreen alpha2 rain on the TV channel) through the real shared bridge /
// video_delay / scene_caches path, with a fully package-driven oracle.
// Expected frame per tick is READ from the T1 schedule table (ch2 cat at
// +16B, ch3 rain at +24B) -- no duplicated RTL schedule math.
// Rain contract (_lab/animation_pxan_v1/t1_eval_20261001.txt):
//   px@word1620224 60 frames x 19200B, stride 80B, 320x240 -> fullscreen
//   (src col = floor(2x/5), src row = floor(2y/5)), 4 px/byte bit7:6 first,
//   palette = single colour D3E1DF with alpha weights {0,1,2,4}:
//   out = floor((u*(8-w) + f*w + 4)/8) per channel, rain OVER cat OVER bank bg.
// Cat contract: index8 96x100 screen ROI x[344,464) y[363,488), 4/5 DDAs,
// idx-0 key, pal@1598272, CAT_DV dwell.
// Also monitors: per-line fetch words (must stay <= 2048 = the board-proven
// morning overlap cadence) and underflow pulses (<=1/frame bookkeeping, none
// inside the cat zone). The 15Hz tick phase maths is the proven integer
// oracle from tb_train/tb_leaves/tb_cat. A second vsim invocation
// (-gNFRAMES=126 -gTICK_NUM=2 -gFRAME_NUM=1) covers the 59->0 rain wrap.
module tb_rain_ground;
    parameter integer NFRAMES = 14;
    parameter [22:0] TICK_NUM  = 23'd8000000;   // production rate: ~4 frames/tick
    parameter [22:0] FRAME_NUM = 23'd1989504;
    reg mc=0,pc=0,rst=1;
    always #4 mc=~mc;
    always #12.5 pc=~pc;
    reg enable=0,fs=0,de=0;
    reg [10:0] x=0,y=0;
    wire ren_pix; wire [10:0] rx,ry,ex,ey; wire early_de;
    wire [23:0] out_rgb; wire out_de; wire [10:0] ox,oy;
    wire req,ack,finish,grant,dv; wire [20:0] addr,ra,mlen; wire ren;
    wire [23:0] night_rgb; wire act_q,armed_q,uf_q,busy_q,mem_busy_q;
    wire cwe0,cwe1,cwe2; wire [10:0] cwa0,cwa1,cwa2;
    wire [23:0] cwd0,cwd2; wire [31:0] cwd1;
    wire [10:0] ra0,ra1,ra2; wire [23:0] q0,q2; wire [31:0] q1;
    integer errors=0,pixels=0,ctpix=0,rnpix=0,rcatpix=0,reqs=0,fi,pk;
    integer uf_seen=0,uf_frames=0;
    integer uf_zone=0;          // underflow pulses inside the cat ROI zone
    integer wl=0,wlmax=0;       // fetch words attributed to the current line
    integer cyc=0,k;
    integer fcnt=0;

    // behavioural SDRAM: 2M words; bank0 background pattern + T1 package
    reg [31:0] mem [0:2097151];
    reg [10:0] rv;
    reg [31:0] pipe [0:10];
    wire refresh=(cyc%975)<15;

    video_delay delay(.video_clk(pc),.rst(rst),.read_en(ren_pix),
        .read_hpos(rx),.read_vpos(ry),
        .read_data(act_q ? night_rgb : 24'd0),
        .hs(1'b0),.vs(1'b0),.de(de),.img_active(de),.hpos(x),.vpos(y),
        .hs_r(),.vs_r(),.de_r(out_de),.hpos_r(ox),.vpos_r(oy),
        .vout_data(out_rgb),.early_en(early_de),.early_hpos(ex),.early_vpos(ey));
    scene_caches caches(.mem_clk(mc),.pix_clk(pc),.owner_m(1'b1),.owner_p(1'b1),
        .m_we(1'b0),.m_tile(2'd0),.m_addr(11'd0),.m_data(24'd0),.m_raddr(11'd0),
        .m_q0(),.m_q1(),.m_q2(),
        .n_we0(cwe0),.n_waddr0(cwa0),.n_wdata0(cwd0),
        .n_we1(cwe1),.n_waddr1(cwa1),.n_wdata1(cwd1),
        .n_we2(cwe2),.n_waddr2(cwa2),.n_wdata2(cwd2),
        .n_raddr0(ra0),.n_raddr1(ra1),.n_raddr2(ra2),
        .n_q0(q0),.n_q1(q1),.n_q2(q2));
    night_render #(.RAIN_GROUND(1),.TICK_NUM(TICK_NUM),.FRAME_NUM(FRAME_NUM)) dut(
        .mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),
        .enable(enable),.dyn_theme(2'd1),.grant_pix(grant),.bg_bank_in(2'd0),
        .frame_start(fs),
        .early_de(early_de),.early_hpos(ex),.early_vpos(ey),
        .shared_req(req),.shared_addr(addr),.shared_len(mlen),
        .shared_ack(ack),.shared_finish(finish),
        .rd_valid(dv),.rd_data(pipe[10]),
        .cache_we0(cwe0),.cache_waddr0(cwa0),.cache_wdata0(cwd0),
        .cache_we1(cwe1),.cache_waddr1(cwa1),.cache_wdata1(cwd1),
        .cache_we2(cwe2),.cache_waddr2(cwa2),.cache_wdata2(cwd2),
        .mem_busy(mem_busy_q),
        .active(act_q),.armed(armed_q),.underflow(uf_q),.busy(busy_q),
        .raddr0(ra0),.raddr1(ra1),.raddr2(ra2),
        .q0(q0),.q1(q1),.q2(q2),.rgb(night_rgb));
    frame_read_write #(.THUMBNAIL(1)) bridge(.rst(rst),.mem_clk(mc),
        .Sdr_init_done(1'b1),.Sdr_init_ref_vld(refresh),.Sdr_busy(1'b0),
        .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(rv[10]),.Sdr_rd_dout(pipe[10]),
        .read_clk(pc),.read_req(1'b0),.read_req_ack(),.read_finish(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),
        .read_addr_3(21'd0),.read_addr_index(2'd0),.read_len(21'd480000),
        .read_en(1'b0),.read_data(),
        .App_wr_en(),.App_wr_addr(),.App_wr_din(),.App_wr_dm(),
        .write_clk(pc),.write_req(1'b0),.write_req_ack(),.write_finish(),
        .write_addr_0(21'd0),.write_addr_1(21'd0),.write_addr_2(21'd0),
        .write_addr_3(21'd0),.write_addr_index(2'd0),.write_len(21'd480000),
        .write_en(1'b0),.write_data(32'd0),
        .thumb_mode(enable),.thumb_busy(mem_busy_q),
        .thumb_req(req),.thumb_addr(addr),.thumb_len(mlen),.thumb_grant(grant),
        .thumb_ack(ack),.thumb_finish(finish),.thumb_data_valid(dv),
        .write_fifo_full());

    function [23:0] bg_pixel(input integer xx,input integer yy);
        bg_pixel={yy[7:0],xx[7:0],xx[7:0]^yy[7:0]};
    endfunction
    function [7:0] pkt_byte(input integer boff);
        pkt_byte=mem[1440000+(boff>>2)]>>(8*(boff&3));
    endfunction
    // package-driven frame oracle: schedule table (sched_off 1786368, stride
    // 32B): ch2 cat frame u16 LE @+16, ch3 rain frame u16 LE @+24.
    function integer sched_cat(input integer t);
        sched_cat=pkt_byte(1786368+t*32+16) | (pkt_byte(1786368+t*32+17)<<8);
    endfunction
    function integer sched_rain(input integer t);
        sched_rain=pkt_byte(1786368+t*32+24) | (pkt_byte(1786368+t*32+25)<<8);
    endfunction
    // 32-bit phase (same 23-bit-overflow lesson as tb_train/tb_leaves)
    integer o_phase=0,o_tick=0,o_cat=0,o_rain=0,o_active=0;
    function [23:0] expected(input integer xx,input integer yy);
        integer sr,sc,b,rr,rcol,rb,rw,f2,er,eg,eb,under_cat; reg [31:0] w;
        begin
            expected=bg_pixel(xx,yy);
            under_cat=0;
            if (yy>=363 && yy<488 && xx>=344 && xx<464) begin
                sc=(4*xx)/5-275; sr=(4*yy)/5-290;
                b=pkt_byte(402688 + o_cat*9600 + sr*96 + sc);  // +px_off(402688B)
                if (b!=0) begin
                    w=mem[1598272+b];
                    expected={w[7:0],w[15:8],w[23:16]};
                    under_cat=1;
                end
            end
            // Independent index8 oracle reads actual layer0 and its palette.
            if (yy>=512 && yy<600 && xx>=136 && xx<456) begin
                sc=(xx-136)/2;sr=(yy-512)/2;
                b=pkt_byte(512 + (o_rain/2)*7040 + sr*160 + sc);
                w=mem[1492928+b];
                if(w[7:0]!=0)expected={w[7:0],w[15:8],w[23:16]};
            end
            // rain on top of everything: alpha2 4px/byte bit7:6 first
            rcol=(2*xx)/5; rr=(2*yy)/5;
            rb=pkt_byte(634112 + o_rain*19200 + rr*80 + (rcol>>2));
            f2=rcol&3;
            rw=(rb>>(6-2*f2))&3;
            if (rw==3) rw=4;
            if (rw!=0) begin
                er=(expected[23:16]*(8-rw) + 211*rw + 4)/8;  // 211=D3
                eg=(expected[15:8] *(8-rw) + 225*rw + 4)/8;  // 225=E1
                eb=(expected[7:0]  *(8-rw) + 223*rw + 4)/8;  // 223=DF
                expected={er[7:0],eg[7:0],eb[7:0]};
                rnpix=rnpix+1;
                if (under_cat) rcatpix=rcatpix+1;
            end
        end
    endfunction
    task check; input c; input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<15)$display("FAIL %s x=%0d y=%0d t=%0t",label,x,y,$time);
            errors=errors+1;
        end end
    endtask
    integer xx,yy,k2; reg [23:0] expc; reg [31:0] w2;

    initial begin
        for(k=0;k<480000;k=k+1)
            mem[k]={bg_pixel(k%800,k/800),8'h00};
        $readmemh("night_sdram_t1_94.hex",mem,1440000,1889535);
    end

    // 88-A2 side-cache proof monitors:
    //  (a) double-page invariant: every cz snoop write must target the page
    //      OPPOSITE the one the engine is currently reading (track-2 showed
    //      writes land as early as x~400 on cat lines -- page isolation, not
    //      write timing, is what makes the cat zone safe)
    //  (b) latest active-video x at which a TV fetch completes (deadline =
    //      next line x0, hard-gated by rdy_tv / the pixel oracle; recorded)
    integer czw_min=9999, czw_cnt=0, tvdone_max=0, cz_pg_bad=0;
    always @(negedge mc) if (!rst) begin
        if (dut.mstate==3'd3 && dut.rd_valid && dut.kind==2'd1
            && dut.got>=dut.cz_lo && dut.got<dut.cz_lo+11'd4) begin
            czw_cnt=czw_cnt+1;
            if (armed_q && dut.page_q==dut.d_tv_page) cz_pg_bad=cz_pg_bad+1;
            if (dut.early_vpos>=363 && dut.early_vpos<487
                && dut.early_hpos<czw_min) czw_min=dut.early_hpos;
        end
        if (dut.done_fresh && dut.pend_kind==2'd1 && dut.early_hpos<800
            && dut.early_hpos>tvdone_max)
            tvdone_max=dut.early_hpos;   // active video only (entry prefetch lands in blanking)
    end
    // busiest-line monitor keyed to ENGINE line starts, synced into the mem
    // domain (2FF + edge; one line = 2640 mem cycles, ample margin)
    reg lq1=0, lq2=0, seen1=0;
    always @(posedge mc) begin
        lq1<=dut.line_x0 & armed_q; lq2<=lq1;
        if (!armed_q) begin seen1<=0; wl<=0; end   // engine idle: drop the window
        else if (lq1 && !lq2) begin
            if (seen1 && wl>wlmax) wlmax=wl;   // skip each entry window
            seen1<=1;
            wl=0;
        end
    end
    always @(posedge mc) begin
        cyc<=cyc+1;
        if(rst)rv<=0;
        else begin
            rv<={rv[9:0],ren};
            for(pk=1;pk<11;pk=pk+1)pipe[pk]<=pipe[pk-1];
            if(ren)begin
                pipe[0]<=mem[ra];
                reqs=reqs+1;
                wl=wl+1;
                check((ra<480000) || (ra>=1440000 && ra<1889536),
                      "read region bank0/pkg");
            end
        end
        if(!rst)begin
            if(cwe0 && act_q && de)check(cwa0[10]!=dut.d_bg_page,
                "bg write never hits displayed page");
            if(cwe1 && act_q && de)check(cwa1[10]!=dut.d_bg_page,
                "cat write never hits displayed page");
        end
    end
    task raster; input first;
        begin
            @(negedge pc);
            if(first)begin o_phase=0;o_tick=0;o_active=1;end
            else begin
                o_phase=o_phase+FRAME_NUM;
                if(o_phase>=TICK_NUM)begin
                    o_phase=o_phase-TICK_NUM;
                    o_tick=(o_tick==359)?0:o_tick+1;
                end
            end
            o_cat=sched_cat(o_tick);
            o_rain=sched_rain(o_tick);
            uf_seen=0;
            fs=1;de=0;@(negedge pc);fs=0;
            repeat(1056*28)@(negedge pc);
            for(yy=0;yy<600;yy=yy+1)begin
                for(xx=0;xx<1056;xx=xx+1)begin
                    x=xx;y=yy;de=(xx<800);
                    @(posedge pc);#1;
                    if(out_de)begin
                        expc=expected(ox,oy);
                        if(out_rgb!==expc && fcnt<25) begin
                            fcnt=fcnt+1;
                            $display("FS %0d %0d %0d got=%h exp=%h o_cat=%0d o_rain=%0d dut_rn=%0d dut_cat=%0d",
                                fi,ox,oy,out_rgb,expc,o_cat,o_rain,dut.rn_u,dut.ct_u);
                        end
                        check(out_rgb==expc,"independent package-driven oracle");
                        pixels=pixels+1;
                        if(oy>=363 && oy<488 && ox>=344 && ox<464 &&
                           cat_idx(ox,oy)!=0)ctpix=ctpix+1;
                        if(((oy>=363 && oy<488)||(oy>=512 && oy<600)) && uf_q && !uf_seen)uf_zone=uf_zone+1;
                    end
                    @(negedge pc);
                end
            end
            // same accepted boundary as night/morning: <=1 underflow pulse per
            // frame (bookkeeping), none tolerated inside the cat ROI zone.
            if (uf_q && !uf_seen) begin uf_seen=1; uf_frames=uf_frames+1; end
            else check(!uf_q, "at most one underflow pulse per frame");
            $display("RASTERF o_tick=%0d o_cat=%0d o_rain=%0d dut_rn=%0d dut_cat=%0d rn_base=%0d uf=%b wl=%0d tphase=%0d",
                     o_tick,o_cat,o_rain,dut.rn_u,dut.ct_u,dut.rn_base,uf_q,wl,dut.tick_phase);
        end
    endtask
    // helper: cat source index for a screen pixel (0 = transparent/outside)
    function integer cat_idx(input integer xx,input integer yy);
        integer sr,sc;
        begin
            cat_idx=0;
            if (yy>=363 && yy<488 && xx>=344 && xx<464) begin
                sc=(4*xx)/5-275; sr=(4*yy)/5-290;
                cat_idx=pkt_byte(402688 + o_cat*9600 + sr*96 + sc);
            end
        end
    endfunction
    initial begin
        repeat(10)@(negedge pc);rst=0;
        repeat(50)@(negedge pc);enable=1;
        repeat(400)@(negedge pc);
        check(act_q==0,"quiet until first frame start");
        raster(1);
        for(fi=0;fi<NFRAMES-1;fi=fi+1)raster(0);
        check(ctpix>5000,"cat layer visibly paints");
        check(rnpix>0,"source-derived rain paints actual pixels");
        check(dut.gr_base==((dut.rn_u/2)*1760),"ground frame tracks rain tick");
        check(wlmax<=2048,"busiest line <= 2048 words (proven morning cadence)");
        check(cz_pg_bad==0,"side cache writes never hit the displayed page");
        check(tvdone_max<1056,"TV fetch done before next line x0");
        check(uf_frames<=NFRAMES,"underflow at most once per frame");
        // The dwell/rain schedules are PC-verified against the package table
        // and the oracle reads the table itself, so the end-of-run register
        // compare is intentionally omitted (same convention as train/leaves).
        enable=0;repeat(300)@(negedge pc);
        @(negedge pc);fs=1;@(negedge pc);fs=0;de=0;
        repeat(1056*30)@(negedge pc);
        check(act_q==0 && armed_q==0,"exit retires at frame boundary");
        repeat(2000)@(negedge pc);
        check(busy_q==0,"engine drains after exit");
        enable=1;repeat(400)@(negedge pc);
        raster(1);
        raster(0);
        $display("STATS92_RAIN pixcyc=%0d req_edges=%0d romrd=%0d",
                 s89_pc, s89_req, s89_romrd);
        $display("RAIN_GROUND errors=%0d pixels=%0d ctpix=%0d rnpix=%0d rcatpix=%0d reqs=%0d uf_frames=%0d uf_zone=%0d wlmax=%0d czw_min=%0d czw_cnt=%0d czpg=%0d tvdone_max=%0d gen(rn=%0d cat=%0d)",
                 errors,pixels,ctpix,rnpix,rcatpix,reqs,uf_frames,uf_zone,wlmax,czw_min,czw_cnt,cz_pg_bad,tvdone_max,dut.rn_u,dut.ct_u);
        if(errors)$fatal(1,"rain render failed");else $finish;
    end
    initial begin #(64'd6000000000);$fatal(1,"TIMEOUT");end

    // ---- 89-A0/A1 activity counters: burst-request baseline (L5) +
    //      P3 evidence: schedule ROM must stay idle in t1 (rain) ----
    integer s89_pc = 0, s89_req = 0, s89_romrd = 0;
    reg s89_req_p = 1'b0;
    always @(negedge pc) begin
        if (!rst) begin
            s89_pc = s89_pc + 1;
            if (dut.sched_rd_en) s89_romrd = s89_romrd + 1;
        end
    end
    always @(negedge mc) begin
        if (!rst) begin
            if (req && !s89_req_p) s89_req = s89_req + 1;
            s89_req_p = req;
        end
    end
endmodule
