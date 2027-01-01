`timescale 1ns/1ps
// 88-a1 DIAGNOSTIC: cycle-exact alignment probe for the overlap band.
// Method (user-directed 2026-10-01): freeze one stably-reproducing build,
// snapshot every cycle at the NEGEDGE (all regs post-edge + comb settled,
// no print ambiguity), tag each pipeline stage with the pixel it serves,
// and use an incrementing-index pattern so displayed colors directly reveal
// the sampled column:
//   background  = {0x20,0x20,x[7:0]}          blue = screen x
//   leaf palette= {0,leafcol,0}   leaf byte = native col (green = leaf col)
//   train palette={trcol,0,0}     train byte= native col (red  = train col)
// Stage tags: early_hpos pipelined alongside the data path; per-stage
// EXPECTED columns recomputed from the tag and checked -> the first stage
// whose actual column deviates is the misaligned delay, fixed one at a time.
module tb_leaves_diag;
    parameter integer NFRAMES = 2;
    parameter [22:0] TICK_NUM  = 23'd8000000;
    parameter [22:0] FRAME_NUM = 23'd1989504;
    // trace window (screen line + x range); band entry=270, exit=310, first
    // change cols are all visible inside [260,320)
    parameter integer TRACE_Y = 558;
    parameter integer TRACE_X0 = 262;
    parameter integer TRACE_X1 = 322;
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
    integer errors=0,pixels=0,fi,pk,cyc=0,k;
    integer trace_done=0;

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
        bg_pixel={8'h20,8'h20,xx[7:0]};   // blue channel = screen x
    endfunction
    // diag memory: identity palettes + column-index bytes (local index!)
    integer di, dj;
    initial begin
        for(di=0;di<480000;di=di+1)
            mem[di]={bg_pixel(di%800,di/800),8'h00};
        for(di=0;di<512656;di=di+1) mem[1440000+di]=32'h0;   // clear package region
        // train px: byte(r,c)=c ; pal[i]={i,0,0}
        for(di=0;di<54*84*216/216*216;di=di+1) begin          // 54*18144 bytes packed
            dj=di%216;
            if(dj%4==0) mem[1440128 + (di/216)*54 + dj/4][7:0]=dj[7:0];
            if(dj%4==1) mem[1440128 + (di/216)*54 + dj/4][15:8]=dj[7:0];
            if(dj%4==2) mem[1440128 + (di/216)*54 + dj/4][23:16]=dj[7:0];
            if(dj%4==3) mem[1440128 + (di/216)*54 + dj/4][31:24]=dj[7:0];
        end
        for(di=0;di<256;di=di+1) mem[1685120+di]={8'h00,8'h00,8'h00,di[7:0]};
        // leaves px: byte(r,c)=c ; pal[i]={0,i,0}
        for(di=0;di<28*152*248;di=di+1) begin
            dj=di%248;
            if(dj%4==0) mem[1685376 + (di/248)*62 + dj/4][7:0]=dj[7:0];
            if(dj%4==1) mem[1685376 + (di/248)*62 + dj/4][15:8]=dj[7:0];
            if(dj%4==2) mem[1685376 + (di/248)*62 + dj/4][23:16]=dj[7:0];
            if(dj%4==3) mem[1685376 + (di/248)*62 + dj/4][31:24]=dj[7:0];
        end
        for(di=0;di<256;di=di+1) mem[1949248+di]={8'h00,8'h00,di[7:0],8'h00};
    end
    // behavioural bridge memory mock (drives rv/pipe)
    always @(posedge mc) begin
        cyc<=cyc+1;
        if(rst)rv<=0;
        else begin
            rv<={rv[9:0],ren};
            for(pk=1;pk<11;pk=pk+1)pipe[pk]<=pipe[pk-1];
            if(ren)pipe[0]<=mem[ra];
        end
    end
    // trivial oracle: leaf ROI -> green=leafcol, train -> red=trcol, else bg
    function [23:0] expected(input integer xx,input integer yy);
        begin
            expected=bg_pixel(xx,yy);
            if (yy>=460 && yy<600 && xx>=270 && xx<630)
                expected={(3*(xx-270))/5,8'h00,8'h00};
            if (yy>=410 && yy<600 && xx<310)
                expected={8'h00,(4*xx)/5,8'h00};
        end
    endfunction
    integer o_u=0,o_hold=2,o_active=0;
    reg [22:0] o_phase=0;
    task check; input c; input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<10)$display("FAIL %s ox=%0d oy=%0d t=%0t",label,ox,oy,$time);
            errors=errors+1;
        end end
    endtask
    integer xx,yy; reg [23:0] expc;
    // ---- stage tags: early_hpos pipelined with the data path ----
    reg [10:0] tag1, tag2, tag3;      // +1/+2/+3 cycles after the live cycle
    reg [10:0] otag [0:26];           // mux-tag pipelined to the output
    always @(posedge pc) begin
        tag1<=ex; tag2<=tag1; tag3<=tag2;
        otag[0]<=tag2;                // mux cycle composes pixel tag2
        for(k=26;k>0;k=k-1) otag[k]<=otag[k-1];
    end
    // ---- negedge snapshot trace (all comb settled) ----
    integer t_x;
    always @(negedge pc) if(!rst && !trace_done && y==TRACE_Y && x>=TRACE_X0 && x<=TRACE_X1 && o_active) begin
        t_x = x;   // drive coordinate at this snapshot
        $display("TR t=%0t drv=(%0d,%0d) live=(%0d,%0d) nx=%0d trnx=%0d lane=%0d r1=%0d q1=%h idx=%0d bnd=%0d sc=%0d bs0=%b isel=%0d psel=%b r2=%0d q2=%h roi1=%b rgb=%h tags=%0d/%0d/%0d otag=%0d | OUT(%0d,%0d)=%h de=%b",
            $time, t_x, y, ex, ey, dut.nx, dut.tr_nx, dut.lane_s0,
            dut.raddr1, q1, dut.idx_byte, dut.band_byte, dut.band_sc_s0, dut.band_s0,
            dut.idx_sel, dut.page_sel, dut.raddr2, q2, dut.roi_s1, dut.rgb,
            tag1, tag2, tag3, otag[21], ox, oy, out_rgb, out_de);
    end
    task raster; input first;
        begin
            @(negedge pc);
            if(first)begin o_u=0;o_hold=2;o_phase=0;o_active=1;end
            else begin
                o_phase=o_phase+FRAME_NUM;
                if(o_phase>=TICK_NUM)begin
                    o_phase=o_phase-TICK_NUM;
                    if(o_hold>1)o_hold=o_hold-1;
                    else begin
                        o_u=(o_u==53)?0:o_u+1;
                        o_hold=(o_u==0)?2:((o_u==53)?109:((o_u%5==0)?2:1));
                    end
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
                        check(out_rgb==expc,"diag oracle");
                        pixels=pixels+1;
                    end
                    @(negedge pc);
                end
            end
        end
    endtask
    initial begin
        repeat(10)@(negedge pc);rst=0;
        repeat(50)@(negedge pc);enable=1;
        repeat(400)@(negedge pc);
        raster(1);
        for(fi=0;fi<NFRAMES-1;fi=fi+1)raster(0);
        trace_done=1;
        $display("DIAG errors=%0d pixels=%0d",errors,pixels);
        if(errors)$fatal(1,"diag mismatches present");else $finish;
    end
    initial begin #400000000;$fatal(1,"TIMEOUT");end
endmodule
