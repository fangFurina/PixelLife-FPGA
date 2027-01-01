`timescale 1ns/1ps
// 82-a1 D2/D3/D4 verification: night TV-layer render engine against the real
// shared bridge (frame_read_write THUMBNAIL=1), the real video_delay (early17
// path) and the real T2_ANIM.BIN package vector. Independent oracle: expected
// pixels are recomputed from the vector with integer math (no RTL reuse).
module tb_night_render;
    parameter integer NFRAMES = 7;
    parameter [22:0] TICK_NUM  = 23'd8000000;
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
    integer errors=0,pixels=0,tvpix=0,reqs=0,fi,pk;
    integer cyc=0,k;

    // behavioural SDRAM: 2M words; bank2 background pattern + real package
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
        .enable(enable),.dyn_theme(2'd2),.grant_pix(grant),.bg_bank_in(2'd2),.frame_start(fs),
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
    // oracle frame state (independent copy of the 15Hz arithmetic)
    integer o_tv=0,o_tree=0,o_ticks=0,o_active=0;
    reg [23:0] o_phase=0;
    function [23:0] expected(input integer xx,input integer yy);
        integer ny,nx,b; reg [31:0] w;
        begin
            expected=bg_pixel(xx,yy);
            ny=(4*yy)/5; nx=(4*xx)/5;
            if (yy>=335 && yy<438 && xx<153) begin
                b=pkt_byte(1791488+o_tv*10004+(ny-268)*122+nx);
                if (b!=0) begin
                    w=mem[1930432+b];
                    expected={w[7:0],w[15:8],w[23:16]};
                end
            end
            if(ny>=54 && ny<334 && nx>=202 && nx<578)begin
                b=pkt_byte(512+o_tree*105280+(ny-54)*376+nx-202);
                if(b!=0)begin w=mem[1887616+b];expected={w[7:0],w[15:8],w[23:16]};end
            end
        end
    endfunction
    task check; input c; input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<15)$display("FAIL %s x=%0d y=%0d t=%0t",label,x,y,$time);
            errors=errors+1;
        end end
    endtask
    integer xx,yy;
    reg [23:0] expc;
    // memory content + read-side model + write-ownership monitor
    initial begin
        for(k=0;k<480000;k=k+1)
            mem[960000+k]={bg_pixel(k%800,k/800),8'h00};
        $readmemh("night_sdram_88.hex",mem,1440000,1932031);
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
                check(ra>=960000 && ra<1440000 || ra>=1440000 && ra<1932032,
                      "read region bank2/TV/palette");
                if(ra>=1440000 && ra<1930752) ; // all 17 TV frames plus aligned tail
                else if(ra>=1930432 && ra<1930688) ; // palette
                else check(ra>=960000 && ra<1440000,"bg reads inside bank2");
            end
        end
        if(!rst)begin
            // During active video a refetch must target the opposite page;
            // vertical blank hosts the next frame's row-0 prefill by design.
            if(cwe0 && act_q && de)check(cwa0[10]!=dut.d_bg_page,
                "bg write never hits displayed page");
            if(cwe1 && act_q && de)check(cwa1[10]!=dut.d_bg_page,
                "tv write never hits displayed page");
        end
    end
    task raster; input first;
        begin
            @(negedge pc);
            if(first)begin o_tv=0;o_tree=0;o_ticks=0;o_phase=0;o_active=1;end
            else begin
                o_phase=o_phase+FRAME_NUM;
                if(o_phase>=TICK_NUM)begin
                    o_phase=o_phase-TICK_NUM;
                    o_tv=(o_tv+2)%17;o_ticks=o_ticks+1;o_tree=o_ticks%34;if(o_tree>=17)o_tree=33-o_tree;
                end
            end
            fs=1;de=0;@(negedge pc);fs=0;
            repeat(1056*28)@(negedge pc);
            for(yy=0;yy<600;yy=yy+1)begin
                for(xx=0;xx<1056;xx=xx+1)begin
                    x=xx;y=yy;de=(xx<800);
                    @(posedge pc);#1;
                    if(out_de)begin
                        expc=expected(ox,oy);
                        if(out_rgb!==expc && errors<=3)
                            $display("MISM ox=%0d oy=%0d got=%h exp=%h line_bad=%b",
                                     ox,oy,out_rgb,expc,dut.line_bad);
                        check(out_rgb==expc,"independent pixel oracle");
                        pixels=pixels+1;
                        if(oy>=335 && oy<438 && ox<153 &&
                           expected(ox,oy)!=bg_pixel(ox,oy))tvpix=tvpix+1;
                    end
                    @(negedge pc);
                end
            end
            check(uf_q==0,"no underflow");
            $display("RASTER done t=%0t pixels_total=%0d act=%b", $time, pixels, act_q);
        end
    endtask
    initial begin
        repeat(10)@(negedge pc);rst=0;
        repeat(50)@(negedge pc);enable=1;
        repeat(400)@(negedge pc);
        check(act_q==0,"quiet until first frame start");
        raster(1);
        for(fi=0;fi<NFRAMES-1;fi=fi+1)raster(0);
        check(tvpix>5000,"TV layer visibly paints");
        // exit mid-frame: ownership must retire at the following frame start
        enable=0;repeat(300)@(negedge pc);
        @(negedge pc);fs=1;@(negedge pc);fs=0;de=0;
        repeat(1056*30)@(negedge pc);
        check(act_q==0 && armed_q==0,"exit retires at frame boundary");
        repeat(2000)@(negedge pc);
        check(busy_q==0,"engine drains after exit");
        // re-entry restarts from phase 0
        enable=1;repeat(400)@(negedge pc);
        raster(1);
        raster(0);
        $display("STATS92_NIGHT pixcyc=%0d romrd=%0d st_chg=%0d req_edges=%0d",
                 s89_pc, s89_romrd, s89_stchg, s89_req);
        $display("NIGHT_RENDER errors=%0d pixels=%0d tvpix=%0d reqs=%0d",
                 errors,pixels,tvpix,reqs);
        if(errors)$fatal(1,"night render failed");else $finish;
    end
    initial begin #400000000;$fatal(1,"TIMEOUT");end

    // ---- 89-A0/A1 activity counters: schedule ROM activity (P3) ----
    integer s89_pc = 0, s89_req = 0, s89_romrd = 0, s89_stchg = 0;
    reg [1:0] s89_st_p = 2'bx;
    reg s89_req_p = 1'b0;
    always @(negedge pc) begin
        if (!rst) begin
            s89_pc = s89_pc + 1;
            if (dut.sched_rd_en) s89_romrd = s89_romrd + 1;
            if (dut.sched_st !== s89_st_p) begin
                s89_stchg = s89_stchg + 1; s89_st_p = dut.sched_st;
            end
        end
    end
    always @(negedge mc) begin
        if (!rst) begin
            if (req && !s89_req_p) s89_req = s89_req + 1;
            s89_req_p = req;
        end
    end
endmodule
