`timescale 1ns/1ps
// 88-A1-02 integration TB: top-level BACKGROUND BANK THEME MAP.
// Board failure a1_01: top.v fed night_render .bg_bank_in with a 2-way mux
// ("morning ? bank0 : bank2"), so rain (theme 1) rendered the NIGHT static
// behind the rain cat. tb_cat_render hardwired bg_bank_in(2'd0) and could
// not see it. This TB closes that hole:
//   * three SDRAM banks hold DISTINCT background patterns;
//   * a scanner mock reports theme->bank with a NON-identity permutation
//     (any index mix-up becomes visible);
//   * the top wiring is replicated verbatim (3-way mux reusing the bank
//     select) and continuously asserted against the independent table;
//   * per theme (0=morning, 2=night, 1=rain) the engine runs and the
//     layer-free rows y[0,60) are pixel-checked against the CURRENT
//     theme's bank pattern -- morning/rain/night round trips included.
// Layer pixels are intentionally unchecked here (foreign-package data in the
// shared region for the non-resident themes); the layer oracles live in
// tb_leaves/tb_train/tb_cat/tb_night_render.
module tb_theme_bg_map;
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
    integer errors=0,checked=0,fi,pk;
    integer cyc=0,k;

    // ---- scanner mock: theme -> bank (NON-identity permutation) ----
    // bank_of[0]=1, bank_of[1]=2, bank_of[2]=0: catches any identity or
    // off-by-theme hardwiring in the wiring under test.
    function integer bank_of(input integer t);
        bank_of = (t==0) ? 1 : (t==1) ? 2 : 0;
    endfunction
    reg [1:0] theme_active;          // sd-domain theme (quasi-static)
    reg [1:0] theme_bank0, theme_bank1, theme_bank2;
    initial begin
        theme_active=0;
        theme_bank0=bank_of(0); theme_bank1=bank_of(1); theme_bank2=bank_of(2);
    end
    // ---- top.v wiring replica (must match src/top.v anim_bank_sel/bg_bank_in) ----
    wire [1:0] anim_bank_sel = theme_active==2'd0 ? theme_bank0 :
                               theme_active==2'd1 ? theme_bank1 : theme_bank2;
    wire [1:0] bg_bank_in    = anim_bank_sel;

    // behavioural SDRAM: 3 banks with distinct patterns + T1 package
    reg [31:0] mem [0:2097151];
    reg [10:0] rv;
    reg [31:0] pipe [0:10];
    wire refresh=(cyc%975)<15;
    function [23:0] bg_pat(input integer bank,input integer xx,input integer yy);
        // distinct per bank in every channel; deterministic per (x,y)
        bg_pat = {xx[7:0] ^ (8'h11*bank), yy[7:0] ^ (8'h22*bank),
                  (xx[7:0]^yy[7:0]) ^ (8'h33*bank)};
    endfunction
    // 88-A2: theme 1 now carries the fullscreen rain layer; rows y[0,60) are
    // still bank-bg but RAIN-BLENDED, so the oracle needs the package-driven
    // rain frame (schedule ch3 at +24B) and the shift-add blend. No cat term:
    // the checked rows sit above the cat ROI. Rain oracle identical to
    // tb_rain_render.
    function [7:0] pkt_byte(input integer boff);
        pkt_byte=mem[1440000+(boff>>2)]>>(8*(boff&3));
    endfunction
    function integer sched_rain(input integer t);
        sched_rain=pkt_byte(1873152+t*32+24) | (pkt_byte(1873152+t*32+25)<<8);
    endfunction
    integer o_phase=0, o_tick=0, o_rain=0;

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
        .enable(enable),.dyn_theme(theme_active),.grant_pix(grant),.bg_bank_in(bg_bank_in),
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

    task check; input c; input [255:0] label;
        begin if(c!==1'b1)begin
            if(errors<15)$display("FAIL %s theme=%0d bank=%0d t=%0t",label,theme_active,bg_bank_in,$time);
            errors=errors+1;
        end end
    endtask
    integer xx,yy;
    integer exp_bank;
    integer rr,rcol,rb,rw,er,eg,eb;
    reg [23:0] expc;

    initial begin
        for(k=0;k<480000;k=k+1)begin
            mem[k]        ={bg_pat(0,k%800,k/800),8'h00};   // bank0
            mem[480000+k] ={bg_pat(1,k%800,k/800),8'h00};   // bank1
            mem[960000+k] ={bg_pat(2,k%800,k/800),8'h00};   // bank2
        end
        $readmemh("night_sdram_t1_88.hex",mem,1440000,1911295);
    end
    always @(posedge mc) begin
        cyc<=cyc+1;
        if(rst)rv<=0;
        else begin
            rv<={rv[9:0],ren};
            for(pk=1;pk<11;pk=pk+1)pipe[pk]<=pipe[pk-1];
            if(ren)begin
                pipe[0]<=mem[ra];
                check((ra<1440000) || (ra>=1440000 && ra<2097152),
                      "read region banks0-2/animation");
            end
        end
        // continuous wiring-vs-table assertion (the a1_01 bug class)
        if(!rst) check(bg_bank_in==bank_of(theme_active), "bank mux matches theme table");
    end

    task raster; input first;
        begin
            @(negedge pc);
            if(first)begin o_phase=0; o_tick=0; end
            else begin
                o_phase=o_phase+FRAME_NUM;
                if(o_phase>=TICK_NUM)begin
                    o_phase=o_phase-TICK_NUM;
                    o_tick=(o_tick==359)?0:o_tick+1;
                end
            end
            o_rain=sched_rain(o_tick);
            fs=1;de=0;@(negedge pc);fs=0;
            repeat(1056*28)@(negedge pc);
            exp_bank=bank_of(theme_active);
            // sweep the FULL raster (the engine's d_bg_word walks with the
            // scan; stopping early desyncs it -- found via DBG probe), but
            // pixel-check only the layer-free rows y[0,60)
            for(yy=0;yy<600;yy=yy+1)begin
                for(xx=0;xx<1056;xx=xx+1)begin
                    x=xx;y=yy;de=(xx<800);
                    @(posedge pc);#1;
                    if(out_de && yy<60)begin
                        expc=bg_pat(exp_bank,ox,oy);
                        if(theme_active==2'd1)begin
                            // 88-A2: blend the rain layer over the bank bg
                            // (alpha2 4px/byte, single colour D3E1DF)
                            rr=(2*oy)/5; rcol=(2*ox)/5;
                            rb=pkt_byte(720896 + o_rain*19200 + rr*80 + (rcol>>2));
                            rw=(rb>>(6-2*(rcol&3)))&3;
                            if(rw==3)rw=4;
                            if(rw!=0)begin
                                er=(expc[23:16]*(8-rw) + 211*rw + 4)/8;
                                eg=(expc[15:8] *(8-rw) + 225*rw + 4)/8;
                                eb=(expc[7:0]  *(8-rw) + 223*rw + 4)/8;
                                expc={er[7:0],eg[7:0],eb[7:0]};
                            end
                        end
                        if(out_rgb!==expc)begin
                            if(errors<15)$display("BGX theme=%0d exp_bank=%0d x=%0d y=%0d got=%h exp=%h",
                                theme_active,exp_bank,ox,oy,out_rgb,expc);
                            if(errors==1)
                                $display("DBG page=%0d bgw=%0d raddr0=%0d q0=%h mem_at=%h bank1w=%h",
                                    dut.d_bg_page,dut.d_bg_word,ra0,q0,
                                    mem[480000*dut.bank_s2 + dut.d_bg_word + ox],
                                    mem[480000*1 + dut.d_bg_word + ox]);
                            errors=errors+1;
                        end
                        checked=checked+1;
                    end
                    @(negedge pc);
                end
            end
            $display("BGLINE theme=%0d bank=%0d checked so far=%0d uf=%b",
                     theme_active,exp_bank,checked,uf_q);
        end
    endtask
    task run_theme; input [1:0] t; input integer frames;
        begin
            theme_active=t;
            repeat(10)@(negedge pc);
            enable=1;repeat(400)@(negedge pc);
            raster(1);
            for(fi=1;fi<frames;fi=fi+1)raster(0);
            // exit and retire before the next theme (production round trip)
            enable=0;repeat(300)@(negedge pc);
            @(negedge pc);fs=1;@(negedge pc);fs=0;de=0;
            repeat(1056*30)@(negedge pc);
            check(act_q==0 && armed_q==0,"exit retires at frame boundary");
            repeat(2000)@(negedge pc);
            check(busy_q==0,"engine drains after exit");
        end
    endtask
    initial begin
        repeat(10)@(negedge pc);rst=0;
        // 晨/雨/夜往返 (covers morning->rain->night->morning->rain->night)
        run_theme(2'd0,2);
        run_theme(2'd1,2);
        run_theme(2'd2,2);
        run_theme(2'd0,1);
        run_theme(2'd1,1);
        run_theme(2'd2,1);
        check(checked>250000,"background pixels actually checked");
        $display("THEME_BG_MAP errors=%0d checked=%0d",errors,checked);
        if(errors)$fatal(1,"theme bg map failed");else $finish;
    end
    initial begin #800000000;$fatal(1,"TIMEOUT");end
endmodule
