`timescale 1ns/1ps
module tb_focus_assembly;
reg clk=0,pix=0;always #10 clk=~clk;always #12.5 pix=~pix;
reg rst=0,tr=0,ar=0,av=0;reg [2:0] action=0;reg menu=1,scene=0;
reg vs=1;integer raster=0;
always @(posedge pix)begin raster=raster+1;if(raster%20==0)vs<=0;else vs<=1;end
wire [2:0] mode,ra;wire rv,start;
focus_assembly_probe d(.clk(clk),.video_clk(pix),.rst_sys_n(rst),.rst_pix_n(rst),.tr(tr),.ar(ar),.ir_action_valid(av),.ir_action(action),
.brw_q2(menu),.active_thumbnail(menu),.dyn_active(scene),.dyn_audio(1'b0),.display_busy(1'b0),.vs_w(vs),.osd_show_s2(1'b1),.obs_wav_active_v(scene),.theme_play(scene),
.mode(mode),.valid(rv),.action(ra),.scene_start(start));
integer confirms=0,starts=0;
always @(posedge clk)if(rst)begin
 if(rv && ra==1)begin confirms=confirms+1;menu<=0;end
 if(start)begin starts=starts+1;scene<=1;end
end
task waitsys;input integer n;begin repeat(n)@(negedge clk);end endtask
task key;input [2:0] k;begin @(negedge clk);av=1;action=k;@(negedge clk);av=0;waitsys(12);end endtask
initial begin
 waitsys(3);rst=1;waitsys(5);tr=1;waitsys(1);tr=0;waitsys(12);
 if(mode!=1)$fatal(1,"six CDC open");
 key(5);if(d.focus_choice!=3 || rv)$fatal(1,"selector left capture");
 key(1);if(confirms!=1 || menu)$fatal(1,"confirm active menu exactly once");
 waitsys(500);if(mode!=2 || starts!=1 || !scene)$fatal(1,"automatic scene entry");
 tr=1;waitsys(1);tr=0;waitsys(12);key(2);if(mode!=2)$fatal(1,"selector cancel resumes");
 tr=1;waitsys(1);tr=0;waitsys(12);key(1);waitsys(500);if(mode!=2 || starts!=1)$fatal(1,"already running no toggle stop");
 ar=1;waitsys(1);ar=0;waitsys(12);if(mode!=0)$fatal(1,"hash cancels timer");
 rst=0;waitsys(4);if(mode!=0)$fatal(1,"reset");
 $display("FOCUS_ASSEMBLY CDC/MENU/SCENE ALL PASS");$finish;
end
initial begin #1000000;$fatal(1,"timeout");end
endmodule
