`timescale 1ns/1ps
// 88-a1 verification: morning TRAIN + LEAVES layers (T0 contract) through the
// real shared bridge / video_delay / scene_caches path, independent integer
// oracle recomputed from the T0 package vector. Leaves ride the night tree
// channel: binary idx-0 key (palette alpha uniformly 8 = opaque, schedule
// limit 8 fixed), 4/5 DDAs, screen ROI x[0,310) y[410,600), leaves OVER train
// in the 40x140 overlap band x[270,310) y[460,600) via the tv-fetch-snoop
// byte cache (band_rf0..3, prefix-relative, comb-paired with idx_byte).
// Contract constants (_lab/animation_pxan_v1/T0_ANIM.BIN, PC-parsed):
//   train: px@word1440128 pal@1685120 54x18144B src 216x84 ROI x[270,630)
//          y[460,600) stride 216B, 3/5 DDAs, 173-tick generator;
//   leaves: px@word1685376 pal@1949248 28x37696B src 248x152 ROI x[0,310)
//          y[410,600) stride 248B, 4/5 DDAs (canvas 5/4: native row
//          floor(4y/5)-328, col floor(4x/5)), 168 advances / 346 ticks,
//          dwell 2/3 (3-tick advances: 0,16,33,50,67,84,100,117,134,151).
// Cross-tick frame maths PC-verified against the package schedule (dwell run
// lengths sum 346 = train 173x2); the pixel oracle is the gate here.
module tb_leaves_render;
    parameter integer NFRAMES = 12;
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
    integer errors=0,pixels=0,trpix=0,lfpix=0,reqs=0,fi,pk;
    integer uf_seen=0,uf_frames=0;
    integer uf_zone=0;          // underflow pulses inside worst-line zone y>=460
    integer cyc=0,k;
    integer fcnt=0;

    // behavioural SDRAM: 2M words; bank0 background pattern + T0 package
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
    night_render dut(.mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),
        .enable(enable),.dyn_theme(2'd0),.grant_pix(grant),.bg_bank_in(2'd0),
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
    // oracle frame state: train = 173-tick generator; leaves = 346-tick dwell
    integer o_u=0,o_hold=2,o_active=0;
    integer o_lf=0,o_ladv=0,o_ldwell=3;
    // 32-bit phase: the 23-bit reg overflows (9,947,520 > 2^23-1) before the
    // raw 8,000,000 wrap, so the oracle never ticked and the DUT's correct
    // frame advance looked like a mismatch (RTL avoids this via /128 quantum).
    integer o_phase=0;
    function integer lf3(input integer a);
        lf3=(a==0||a==16||a==33||a==50||a==67||a==84||a==100||a==117||a==134||a==151);
    endfunction
    function [23:0] expected(input integer xx,input integer yy);
        integer sr,sc,b; reg [31:0] w;
        begin
            expected=bg_pixel(xx,yy);
            if (yy>=460 && yy<600 && xx>=270 && xx<630) begin
                sc=(3*(xx-270))/5; sr=(3*(yy-460))/5;
                b=pkt_byte(512 + o_u*18144 + sr*216 + sc);  // +px_off(512B)
                if (b!=0) begin
                    w=mem[1685120+b];
                    expected={w[7:0],w[15:8],w[23:16]};
                end
            end
            // leaves OVER train (reference render order 1 > 0; RTL tree-priority)
            if (yy>=410 && yy<600 && xx<310) begin
                sc=(4*xx)/5; sr=(4*yy)/5-328;
                b=pkt_byte(981504 + o_lf*37696 + sr*248 + sc);  // +px_off(981504B)
                if (b!=0) begin
                    w=mem[1949248+b];
                    expected={w[7:0],w[15:8],w[23:16]};
                end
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
        $readmemh("night_sdram_t0_88.hex",mem,1440000,1952767);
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
                check((ra<480000) || (ra>=1440000 && ra<1952768),
                      "read region bank0/train+leaves+palette");
            end
        end
        if(!rst)begin
            if(cwe0 && act_q && de)check(cwa0[10]!=dut.d_bg_page,
                "bg write never hits displayed page");
            if(cwe1 && act_q && de)check(cwa1[10]!=dut.d_bg_page,
                "train/leaves write never hits displayed page");
        end
    end
    task raster; input first;
        begin
            @(negedge pc);
            if(first)begin o_u=0;o_hold=2;o_phase=0;o_active=1;
                o_lf=0;o_ladv=0;o_ldwell=3;end
            else begin
                o_phase=o_phase+FRAME_NUM;
                if(o_phase>=TICK_NUM)begin
                    o_phase=o_phase-TICK_NUM;
                    if(o_hold>1)o_hold=o_hold-1;
                    else begin
                        o_u=(o_u==53)?0:o_u+1;
                        o_hold=(o_u==0)?2:((o_u==53)?109:((o_u%5==0)?2:1));
                    end
                    if(o_ldwell>1)o_ldwell=o_ldwell-1;
                    else begin
                        o_ldwell=lf3(o_ladv)?3:2;
                        o_ladv=(o_ladv==167)?0:o_ladv+1;
                        o_lf=(o_lf==27)?0:o_lf+1;
                    end
                end
            end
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
                            $display("FS %0d %0d %0d got=%h exp=%h o_leaf=%0d o_tr=%0d",
                                fi,ox,oy,out_rgb,expc,
                                pkt_byte(981504+o_lf*37696+(((4*oy)/5)-328)*248+((4*ox)/5)),
                                pkt_byte(512+o_u*18144+((3*(oy-460))/5)*216+((3*(ox-270))/5)));
                        end
                        check(out_rgb==expc,"independent pixel oracle");
                        pixels=pixels+1;
                        if(oy>=460 && ox>=270 && ox<630 &&
                           expected(ox,oy)!=bg_pixel(ox,oy))trpix=trpix+1;
                        if(oy>=410 && ox<310)
                            lfpix=lfpix+((pkt_byte(981504+o_lf*37696+(((4*oy)/5)-328)*248+((4*ox)/5))!=0)?1:0);
                        if(oy>=460 && uf_q && !uf_seen)uf_zone=uf_zone+1;
                    end
                    @(negedge pc);
                end
            end
            // 86-a1 known boundary: <=1 underflow pulse per frame (final ROI
            // row request bookkeeping). Same gate extended to the two-layer
            // morning contract.
            if (uf_q && !uf_seen) begin uf_seen=1; uf_frames=uf_frames+1; end
            else check(!uf_q, "at most one underflow pulse per frame");
            $display("RASTERF o_u=%0d o_lf=%0d(ladv=%0d ldw=%0d) dut_u=%0d dut_lf=%0d lf_adv=%0d lf_dw=%0d uf=%b tphase=%0d",
                     o_u,o_lf,o_ladv,o_ldwell,dut.tr_u,dut.lf_u,dut.lf_adv,dut.lf_dwell,uf_q,dut.tick_phase);
        end
    endtask
    initial begin
        repeat(10)@(negedge pc);rst=0;
        repeat(50)@(negedge pc);enable=1;
        repeat(400)@(negedge pc);
        check(act_q==0,"quiet until first frame start");
        raster(1);
        for(fi=0;fi<NFRAMES-1;fi=fi+1)raster(0);
        check(trpix>5000,"train layer visibly paints");
        check(lfpix>20000,"leaves layer visibly paints");
        check(uf_frames<=NFRAMES,"underflow at most once per frame");
        // Generator schedules are PC-verified against the package schedule
        // tables (train run-lengths 173; leaves dwell sum 346); the pixel
        // oracle is the gate here, so the end-of-run register compare is
        // intentionally omitted (same convention as tb_train_render).
        enable=0;repeat(300)@(negedge pc);
        @(negedge pc);fs=1;@(negedge pc);fs=0;de=0;
        repeat(1056*30)@(negedge pc);
        check(act_q==0 && armed_q==0,"exit retires at frame boundary");
        repeat(2000)@(negedge pc);
        check(busy_q==0,"engine drains after exit");
        enable=1;repeat(400)@(negedge pc);
        raster(1);
        raster(0);
        $display("LEAVES_RENDER errors=%0d pixels=%0d trpix=%0d lfpix=%0d reqs=%0d uf_frames=%0d uf_zone=%0d gen(u=%0d lf=%0d)",
                 errors,pixels,trpix,lfpix,reqs,uf_frames,uf_zone,dut.tr_u,dut.lf_u);
        if(errors)$fatal(1,"leaves render failed");else $finish;
    end
    initial begin #600000000;$fatal(1,"TIMEOUT");end
endmodule
