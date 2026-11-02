`timescale 1ns/1ps
module tb_three_menu;
    reg mc=0,pc=0,rst=1;
    always #4 mc=~mc;
    always #12.5 pc=~pc;
    reg enable=0,fs=0,de=0;
    reg [10:0] x=0,y=0;
    reg [3:0] mask=7;
    wire req,ack,finish,grant,dv,busy,primed,underflow;
    wire [20:0] addr,ra;
    wire ren;
    wire [23:0] rgb;
    wire ren_pix,out_de;wire [10:0] rx,ry,ox,oy;wire [23:0] out_rgb;
    video_delay delay(.video_clk(pc),.rst(rst),.read_en(ren_pix),.read_hpos(rx),.read_vpos(ry),
        .read_data(rgb),.hs(1'b0),.vs(1'b0),.de(de),.img_active(de),.hpos(x),.vpos(y),
        .hs_r(),.vs_r(),.de_r(out_de),.hpos_r(ox),.vpos_r(oy),.vout_data(out_rgb));
    reg [10:0] rv=0;
    reg [31:0] data_pipe[0:10];
    integer cyc=0,k,errors=0,pixels=0,writes=0,frames=0;
    wire refresh=(cyc%975)<15;
    wire cwe; wire [1:0] ctile; wire [10:0] caddr,craddr; wire [23:0] cdata;
    wire [23:0] q0,q1,q2; wire [31:0] q1w;
    three_menu_cache #(.WIDTH(24)) tb_c0(.mem_clk(mc),.we(cwe && ctile==0),
        .waddr(caddr),.wdata(cdata),.pix_clk(pc),.raddr(craddr),.rgb(q0));
    three_menu_cache #(.WIDTH(32)) tb_c1(.mem_clk(mc),.we(cwe && ctile==1),
        .waddr(caddr),.wdata({8'd0,cdata}),.pix_clk(pc),.raddr(craddr),.rgb(q1w));
    three_menu_cache #(.WIDTH(24)) tb_c2(.mem_clk(mc),.we(cwe && ctile==2),
        .waddr(caddr),.wdata(cdata),.pix_clk(pc),.raddr(craddr),.rgb(q2));
    assign q1=q1w[23:0];
    three_menu_video dut(.mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),
        .enable(enable),.frame_start(fs),.de(de),.hpos(x),.vpos(y),
        .read_en(ren_pix),.read_hpos(rx),.read_vpos(ry),.bank_valid(mask),
        // Deliberately shuffled FAT directory order: theme0->bank1, theme1->bank2.
        .menu_bank0(2'd1),.menu_bank1(2'd2),.menu_bank2(2'd0),
        .grant_mem(grant),.shared_ack(ack),.shared_finish(finish),
        .rd_valid(dv),.rd_data(data_pipe[10]),.shared_req(req),.shared_addr(addr),
        .fetch_busy(busy),.grant_pix(),.primed(primed),.underflow(underflow),.rgb(rgb),
        .cache_we(cwe),.cache_tile(ctile),.cache_addr(caddr),
        .cache_data(cdata),.cache_raddr(craddr),
        .cache_q0(q0),.cache_q1(q1),.cache_q2(q2));
    frame_read_write #(.THUMBNAIL(1)) bridge(.rst(rst),.mem_clk(mc),
        .Sdr_init_done(1'b1),.Sdr_init_ref_vld(refresh),.Sdr_busy(1'b0),
        .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(rv[10]),.Sdr_rd_dout(data_pipe[10]),
        .read_clk(pc),.read_req(1'b0),.read_req_ack(),.read_finish(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),.read_addr_3(21'd0),
        .read_addr_index(2'd0),.read_len(21'd480000),.read_en(1'b0),.read_data(),
        .App_wr_en(),.App_wr_addr(),.App_wr_din(),.App_wr_dm(),
        .write_clk(pc),.write_req(1'b0),.write_req_ack(),.write_finish(),
        .write_addr_0(21'd0),.write_addr_1(21'd0),.write_addr_2(21'd0),.write_addr_3(21'd0),
        .write_addr_index(2'd0),.write_len(21'd480000),.write_en(1'b0),.write_data(32'd0),
        .thumb_mode(enable),.thumb_busy(busy),.thumb_req(req),.thumb_addr(addr),
        .thumb_grant(grant),.thumb_ack(ack),.thumb_finish(finish),.thumb_data_valid(dv),
        .thumb_len(21'd1024));
    function [23:0] pixel;
        input integer bank,row,col;
        begin pixel={bank[1:0],row[9:0],col[9:0],2'b01};end
    endfunction
    task check;
        input condition;input [255:0] label;
        begin if(condition!==1'b1)begin
            if(errors<15)$display("FAIL %s x=%0d y=%0d t=%0t",label,x,y,$time);
            errors=errors+1;
        end end
    endtask
    integer bank,col,row,tile,source_bank;
    reg [23:0] expected;
    always @(posedge mc)begin
        cyc<=cyc+1;
        if(rst)rv<=0;
        else begin
            rv<={rv[9:0],ren};
            for(k=1;k<11;k=k+1)data_pipe[k]<=data_pipe[k-1];
            if(ren)begin
                check(ra<1440000,"SDRAM animation region untouched");
                bank=ra/480000;row=(ra%480000)/800;col=ra%800;
                check(mask[bank],"no reads of invalid bank");
                data_pipe[0]<={pixel(bank,row,col),8'd0};
            end
            if(dut.cache_we)begin
                source_bank=dut.cache_tile==0 ? 1 : dut.cache_tile==1 ? 2 : 0;
                expected=mask[source_bank] ? pixel(source_bank,dut.request_row*600/180,
                    dut.cache_addr[7:0]*800/240) : 24'd0;
                check(dut.cache_data==expected,"exact independent thumbnail oracle");
                check(dut.cache_addr[7:0]<240,"cache tile bounds");
                check(!(de && y>=210 && y<390 && dut.cache_addr[10:8]==((y-210)%8)),
                    "never overwrite displayed page");
                writes=writes+1;
            end
        end
    end
    integer xx,yy,f,lx,ti,bb;
    task raster;
        begin
            @(negedge pc);fs=1;de=0;
            @(negedge pc);fs=0;
            repeat(1056*28)@(negedge pc);
            for(yy=0;yy<600;yy=yy+1)begin
                for(xx=0;xx<1056;xx=xx+1)begin
                    x=xx;y=yy;de=(xx<800);
                    @(posedge pc);#1;
                    if(out_de && ox<800)begin
                        expected=24'h101318;
                        if(oy>=210 && oy<390)begin
                            ti=ox>=536 ? 2 : ox>=280 ? 1 : 0;
                            lx=ox-(ti==0 ? 24 : ti==1 ? 280 : 536);
                            bb=ti==0 ? 1 : ti==1 ? 2 : 0;
                            if(lx>=0 && lx<240)expected=mask[bb] ?
                                pixel(bb,(oy-210)*600/180,lx*800/240) : 24'd0;
                        end
                        check(out_rgb==expected,"real video_delay pixel alignment");
                        pixels=pixels+1;
                    end
                    @(negedge pc);
                end
            end
            check(!underflow && primed,"real 40MHz raster deadline");
            frames=frames+1;
        end
    endtask
    initial begin
        repeat(10)@(negedge pc);rst=0;enable=1;
        repeat(50)@(negedge pc);
        raster();
        mask=5;repeat(10)@(negedge pc);raster();
        enable=0;repeat(2000)@(negedge pc);enable=1;mask=7;
        repeat(50)@(negedge pc);raster();
        $display("THREE_MENU errors=%0d frames=%0d pixels=%0d writes=%0d",errors,frames,pixels,writes);
        if(errors)$fatal(1,"three menu failed");
        $finish;
    end
    initial begin #100000000;$fatal(1,"TIMEOUT");end
endmodule

