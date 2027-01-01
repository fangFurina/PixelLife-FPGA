`timescale 1ns/1ps
module tb_scaled_menu_140;
    reg pix=0,mem=0;
    always #12.5 pix=~pix;
    always #4 mem=~mem;
    reg rst=1,frame=0,de=0;
    reg [1:0] focus=0;
    reg [10:0] x=0,y=0;
    wire request,write,underflow;
    wire [20:0] address;
    wire [1:0] tile;
    wire [10:0] wr,rd;
    wire [23:0] data,rgb,q0,q1,q2;
    reg ack=0,finish=0,valid=0,busy=0;
    reg [10:0] word_index=0;
    reg [20:0] base=0;
    wire [20:0] position=base+word_index;
    always @(posedge mem)begin
        ack<=0;finish<=0;valid<=0;
        if(rst)begin busy<=0;word_index<=0;base<=0;end
        else if(busy)begin
            valid<=1;
            if(word_index==1023)begin busy<=0;finish<=1;end
            else word_index<=word_index+1'b1;
        end else if(request)begin
            base<=address;word_index<=0;ack<=1;busy<=1;
        end
    end
    // Freeze the burst word with its valid beat, including its final word.
    reg [20:0] sample_word;
    always @(posedge mem)sample_word<=position;
    three_menu_video #(.SCALED_MENU(1)) video(
        .mem_clk(mem),.mem_rst(rst),.pix_clk(pix),.pix_rst(rst),
        .enable(1'b1),.focus(focus),.frame_start(frame),.de(de),.hpos(x),.vpos(y),
        .read_en(de),.read_hpos(x),.read_vpos(y),
        .bank_valid(4'b0111),.menu_bank0(2'd0),.menu_bank1(2'd1),.menu_bank2(2'd2),
        .grant_mem(1'b1),.shared_ack(ack),.shared_finish(finish),.rd_valid(valid),
        .rd_data({3'd0,sample_word,8'd0}),.shared_req(request),.shared_addr(address),
        .fetch_busy(),.grant_pix(),.primed(),.underflow(underflow),.rgb(rgb),
        .cache_we(write),.cache_tile(tile),.cache_addr(wr),.cache_data(data),.cache_raddr(rd),
        .cache_q0(q0),.cache_q1(q1),.cache_q2(q2));
    three_menu_cache bank0(.mem_clk(mem),.we(write && tile==0),.waddr(wr),.wdata(data),.pix_clk(pix),.raddr(rd),.rgb(q0));
    three_menu_cache bank1(.mem_clk(mem),.we(write && tile==1),.waddr(wr),.wdata(data),.pix_clk(pix),.raddr(rd),.rgb(q1));
    three_menu_cache bank2(.mem_clk(mem),.we(write && tile==2),.waddr(wr),.wdata(data),.pix_clk(pix),.raddr(rd),.rgb(q2));
    integer f,col,row,card,left,width,top,height,dx,dy,sx,sy,expected,checks;
    initial begin
        checks=0;
        repeat(8)@(negedge pix);
        rst=0;
        for(f=0;f<3;f=f+1)begin
            @(negedge pix);de=0;
            repeat(10)@(negedge pix);
            frame=1;@(negedge pix);frame=0;focus=f;
            repeat(12000)@(negedge pix);
            for(row=196;row<398;row=row+1)begin
                for(col=0;col<1056;col=col+1)begin
                    x=col;y=row;de=col<800;
                    @(posedge pix);#1;
                    if(underflow)$fatal(1,"Underflow focus=%0d row=%0d",f,row);
                    left=15;
                    for(card=0;card<3;card=card+1)begin
                        width=f==card ? 278:238;
                        top=f==card ? 196:215;
                        height=f==card ? 202:173;
                        dx=col-left-4;dy=row-top;
                        if(dx>=0 && dx<width-8 && dy>=0 && dy<height)begin
                            sx=f==card ? dx-dx/8+dx/64:dx+dx/32+dx/64;
                            if(sx>239)sx=239;
                            sy=f==card ? 3*dy-dy/32 : 3*dy+dy/2-dy/32;
                            expected=card*480000+sy*800+sx*10/3;
                            if(rgb!==expected[23:0])$fatal(1,"Pixel focus=%0d card=%0d (%0d,%0d) expected=%h got=%h",f,card,col,row,expected,rgb);
                            checks=checks+1;
                        end
                        left=left+width+8;
                    end
                    @(negedge pix);
                end
            end
        end
        $display("SCALED_MENU_140 PASS pixels=%0d",checks);
        $finish;
    end
endmodule
