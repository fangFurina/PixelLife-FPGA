`timescale 1ns/1ps
module tb_osd_trim;
reg clk=0;always #5 clk=~clk;reg rst=0;reg [10:0] x=0,y=0;reg [23:0] rgb=0;reg de=0;reg menu=0;
wire [23:0] ref_rgb,new_rgb;wire [10:0] rx,ry,nx,ny;wire rd,nd,rh,nh,rv,nv;integer mm,xx,yy,checks=0,changes=0;
osd_info #(.MENU(1),.DIAGNOSTIC_FIELDS(1),.AUTO_COLOR(0),.LINE2(1)) reference(.clk_pixel(clk),.rst_n(rst),.en(1'b1),.menu_view(menu),.menu_focus(2'd0),.brightness_auto(1'b0),.en_brightness_badge(1'b0),.en_badge(1'b1),.carousel_manual(1'b1),.bright_lvl(4'd5),.contrast_lvl(4'd5),.img_width(16'd800),.img_height(16'd600),.mode_audio(1'b0),.img_idx(4'd2),.trk_idx(3'd0),.img_state(4'd7),.aud_state_i(3'd0),.aud_err_i(8'hA5),.hs_in(1'b0),.vs_in(1'b0),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),.rgb_out(ref_rgb),.hpos_out(rx),.vpos_out(ry),.de_out(rd),.hs_out(rh),.vs_out(rv));
osd_info #(.MENU(1),.DIAGNOSTIC_FIELDS(0),.AUTO_COLOR(0),.LINE2(1)) candidate(.clk_pixel(clk),.rst_n(rst),.en(1'b1),.menu_view(menu),.menu_focus(2'd0),.brightness_auto(1'b0),.en_brightness_badge(1'b0),.en_badge(1'b1),.carousel_manual(1'b1),.bright_lvl(4'd5),.contrast_lvl(4'd5),.img_width(16'd800),.img_height(16'd600),.mode_audio(1'b0),.img_idx(4'd2),.trk_idx(3'd0),.img_state(4'd7),.aud_state_i(3'd0),.aud_err_i(8'hA5),.hs_in(1'b0),.vs_in(1'b0),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),.rgb_out(new_rgb),.hpos_out(nx),.vpos_out(ny),.de_out(nd),.hs_out(nh),.vs_out(nv));
always @(negedge clk)if(rst && rd)begin
 checks=checks+1;
 if({rx,ry,rd,rh,rv}!={nx,ny,nd,nh,nv})$fatal(1,"sync latency changed");
 if(ry>=40 && ry<64 && rx>=80 && rx<224)begin if(ref_rgb!=new_rgb)changes=changes+1;end
 else if(ref_rgb!=new_rgb)$fatal(1,"non-diagnostic pixel changed x%0d y%0d",rx,ry);
end
initial begin repeat(4)@(negedge clk);rst=1;
for(mm=0;mm<2;mm=mm+1)begin menu=mm;for(yy=0;yy<600;yy=yy+1)for(xx=0;xx<800;xx=xx+1)begin @(posedge clk);#1;x=xx;y=yy;de=1;rgb={xx[7:0],yy[7:0],8'h60};end
end
@(posedge clk);#1;de=0;repeat(4)@(negedge clk);
if(checks!=960000 || changes==0)$fatal(1,"coverage missing %0d/%0d",checks,changes);
$display("OSD_TRIM PASS pixels=%0d diagnostic_changes=%0d other_pixels_identical=1",checks,changes);$finish;end
endmodule
