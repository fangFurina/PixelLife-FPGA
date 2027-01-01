`timescale 1ns/1ps
module tb_three_menu_osd;
    reg clk=0,rst_n=0,view=1,de=0,fs=0;
    always #12.5 clk=~clk;
    reg [10:0] x=0,y=0;
    reg [23:0] rgb=24'h101318;
    wire [10:0] ox,oy;wire [23:0] out_rgb;wire od,hs,vs;
    wire [1:0] fi;wire border,fa;
    reg [23:0] raster[0:479999];
    integer errors=0,xx,yy,n=0,file,title=0,names=0,hints=0,edges=0;
    osd_info #(.MENU(1)) osd(.clk_pixel(clk),.rst_n(rst_n),.en(1'b0),.en_badge(1'b0),
        .menu_view(view),.menu_focus(fi),.carousel_manual(1'b1),.bright_lvl(4'd5),.contrast_lvl(4'd5),
        .img_width(16'd800),.img_height(16'd600),.mode_audio(1'b0),.img_idx(4'd0),.trk_idx(3'd0),
        .img_state(4'd0),.aud_state_i(3'd0),.aud_err_i(8'd0),.hs_in(1'b0),.vs_in(1'b0),
        .de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),.hs_out(hs),.vs_out(vs),.de_out(od),
        .hpos_out(ox),.vpos_out(oy),.rgb_out(out_rgb));
    thumbnail_focus #(.THREE_MENU(1)) focus(.clk(clk),.rst(!rst_n),.frame_start(fs),
        .focus_gray(2'd0),.focus_toggle(1'b1),.focus_ack(fa),.focus_index(fi),
        .view(view),.de(od),.x(ox),.y(oy),.border(border));
    task consume;
        reg [23:0] final_rgb;
        begin
            if(od && ox<800 && oy<600)begin
                final_rgb=border ? 24'hF3D892 : out_rgb;
                $fwrite(file,"%06x\n",final_rgb);n=n+1;
                if(border)edges=edges+1;
                if(oy>=94 && oy<126 && out_rgb!=24'h101318)title=title+1;
                if(oy>=412 && oy<436 && out_rgb!=24'h101318)names=names+1;
                if(oy>=515 && oy<531 && out_rgb!=24'h101318)hints=hints+1;
                if(oy>=210 && oy<390 && ox>=24 && ox<264 && out_rgb!=raster[oy*800+ox])errors=errors+1;
            end
        end
    endtask
    initial begin
        $readmemh("menu_input.hex",raster);
        file=$fopen("menu_rtl.hex","w");
        repeat(4)@(negedge clk);rst_n=1;fs=1;
        repeat(5)@(negedge clk);fs=0;
        for(yy=0;yy<600;yy=yy+1)begin
            for(xx=0;xx<800;xx=xx+1)begin
                x=xx;y=yy;de=1;rgb=raster[yy*800+xx];
                @(posedge clk);#1;consume();@(negedge clk);
            end
        end
        de=0;repeat(2)begin @(posedge clk);#1;consume();@(negedge clk);end
        $fclose(file);
        if(n!=480000 || title==0 || names==0 || hints==0 || edges!=2580)errors=errors+1;
        $display("MENU_OSD errors=%0d pixels=%0d title=%0d names=%0d hints=%0d edges=%0d",errors,n,title,names,hints,edges);
        if(errors)$fatal(1,"menu OSD failed");$finish;
    end
endmodule
