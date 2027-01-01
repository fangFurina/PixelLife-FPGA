`timescale 1ns/1ps
// Release check: production order subtitle -> info -> green-channel focus.
// Disabled output is compared with an independent four-cycle pixel delay.
// Restored output is compared with an always-enabled reference chain.
module tb_osd_thumbnail_chain;
    reg clk=0,rst_n=0,view=0,frame_start=0,de=0,hs=0,vs=0;
    reg [1:0] gray=0;
    reg focus_req=0;
    reg [10:0] x=0,y=0;
    reg [23:0] rgb=0;
    always #12.5 clk=~clk;
    wire od,oh,ov,rd,rh,rv,border;
    wire [10:0] ox,oy,rx,ry;
    wire [23:0] orgb,rrgb;
    osd_release_chain dut(clk,rst_n,~view,de,hs,vs,x,y,rgb,od,oh,ov,ox,oy,orgb);
    osd_release_chain ref_on(clk,rst_n,1'b1,de,hs,vs,x,y,rgb,rd,rh,rv,rx,ry,rrgb);
    thumbnail_focus focus(.clk(clk),.rst(~rst_n),.frame_start(frame_start),
        .focus_gray(gray),.focus_toggle(focus_req),.focus_ack(),.view(view),.de(od),.x(ox),.y(oy),.border(border));
    wire [23:0] final_rgb={orgb[23:16],border ? 8'hff : orgb[15:8],orgb[7:0]};
    reg [23:0] pix[0:3];
    reg [10:0] xp[0:3],yp[0:3];
    reg [2:0] syncs[0:3];
    integer n,cycles=0,errors=0,hidden_pixels=0,restored_pixels=0;
    integer top_changed=0,band_changed=0,border_pixels=0;
    integer k,i,j,selected=0,settle=0,cell_id,lx,ly;
    reg last_view=0,expected_border;
    reg [23:0] expected_rgb;
    always @(posedge clk) begin
        pix[0]<=rgb;xp[0]<=x;yp[0]<=y;syncs[0]<={de,hs,vs};
        for(n=1;n<4;n=n+1)begin
            pix[n]<=pix[n-1];xp[n]<=xp[n-1];yp[n]<=yp[n-1];syncs[n]<=syncs[n-1];
        end
        if(!rst_n)begin cycles=0;settle=0;last_view=view;end
        else begin
            cycles=cycles+1;
            if(last_view!=view)settle=0;else if(settle<8)settle=settle+1;
            last_view=view;
            #1;
            if(cycles>8)begin
                if({od,oh,ov,ox,oy} !== {syncs[3],xp[3],yp[3]})begin
                    errors=errors+1;
                    if(errors<8)$display("FAIL chain sync alignment");
                end
                if(settle>=8)begin
                    if(view)begin
                        cell_id=(yp[3]/300)*2+xp[3]/400;
                        lx=xp[3]%400;ly=yp[3]%300;
                        expected_border=syncs[3][2] && xp[3]<800 && yp[3]<600 &&
                            cell_id==selected && (lx<2 || lx>=398 || ly<2 || ly>=298);
                        expected_rgb=pix[3];
                        if(expected_border)expected_rgb[15:8]=8'hff;
                        if(orgb!==pix[3] || border!==expected_border || final_rgb!==expected_rgb)begin
                            errors=errors+1;
                            if(errors<8)$display("FAIL hidden x=%0d y=%0d got=%h exp=%h",ox,oy,final_rgb,expected_rgb);
                        end
                        if(od)hidden_pixels=hidden_pixels+1;
                        if(expected_border)border_pixels=border_pixels+1;
                    end else begin
                        if(orgb!==rrgb || border!==1'b0)begin
                            errors=errors+1;
                            if(errors<8)$display("FAIL restored x=%0d y=%0d",ox,oy);
                        end
                        if(od)begin
                            restored_pixels=restored_pixels+1;
                            if(oy<64 && orgb!=pix[3])top_changed=top_changed+1;
                            if(oy>=552 && oy<584 && orgb!=pix[3])band_changed=band_changed+1;
                        end
                    end
                end
            end
        end
    end
    task blank;
        begin
            @(negedge clk);de=0;x=800;y=600;vs=1;
            repeat(6)@(negedge clk);
            vs=0;
            repeat(10)@(negedge clk);
        end
    endtask
    task raster;
        begin
            for(j=0;j<600;j=j+1)begin
                for(i=0;i<800;i=i+1)begin
                    @(negedge clk);de=1;x=i;y=j;
                    rgb={i[7:0],j[7:0],i[7:0]^j[7:0]};
                end
                @(negedge clk);de=0;hs=1;x=800;
                repeat(5)@(negedge clk);
                hs=0;
            end
            blank;
        end
    endtask
    initial begin
        repeat(5)@(negedge clk);rst_n=1;
        for(k=0;k<4;k=k+1)begin
            blank;view=1;selected=k;gray=(k>>1)^k;focus_req=~focus_req;
            repeat(5)@(negedge clk);frame_start=1;
            @(negedge clk);frame_start=0;
            repeat(10)@(negedge clk);
            raster;
            view=0;repeat(10)@(negedge clk);
            raster;
            $display("OSD_CHAIN round=%0d hidden=%0d restored=%0d errors=%0d",k,hidden_pixels,restored_pixels,errors);
        end
        if(hidden_pixels!=1920000 || restored_pixels!=1920000 || border_pixels!=11136 ||
           top_changed==0 || band_changed==0)begin
            errors=errors+1;$display("FAIL insufficient coverage");
        end
        $display("OSD_THUMB_CHAIN errors=%0d hidden=%0d restored=%0d borders=%0d top=%0d band=%0d",
            errors,hidden_pixels,restored_pixels,border_pixels,top_changed,band_changed);
        if(errors)$fatal(1,"FAIL OSD chain");else $finish;
    end
    initial begin #200000000; $fatal(1,"FAIL timeout");end
endmodule

module osd_release_chain(
    input clk,rst_n,en,de,hs,vs,input [10:0] x,y,input [23:0] rgb,
    output od,oh,ov,output [10:0] ox,oy,output [23:0] orgb
);
    wire sd,sh,sv;
    wire [10:0] sx,sy;
    wire [23:0] srgb;
    osd_subtitle sub(.clk_pixel(clk),.rst_n(rst_n),.en(en),
        .de_in(de),.hs_in(hs),.vs_in(vs),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),
        .de_out(sd),.hs_out(sh),.vs_out(sv),.hpos_out(sx),.vpos_out(sy),.rgb_out(srgb));
    osd_info #(.AUTO_COLOR(1),.LINE2(1)) info(.clk_pixel(clk),.rst_n(rst_n),.en(en),
        .en_badge(en),.carousel_manual(1'b1),.menu_view(1'b0),.menu_focus(2'd0),
        .bright_lvl(4'd5),.contrast_lvl(4'd5),.img_width(16'd800),.img_height(16'd600),
        .mode_audio(1'b0),.img_idx(4'd3),.trk_idx(3'd2),.img_state(4'd7),
        .aud_state_i(3'd3),.aud_err_i(8'h00),
        .de_in(sd),.hs_in(sh),.vs_in(sv),.hpos_in(sx),.vpos_in(sy),.rgb_in(srgb),
        .de_out(od),.hs_out(oh),.vs_out(ov),.hpos_out(ox),.vpos_out(oy),.rgb_out(orgb));
endmodule
