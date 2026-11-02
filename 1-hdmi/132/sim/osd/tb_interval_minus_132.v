`timescale 1ns/1ps
module tb_interval_minus_132;
reg clk=0,rst_n=0,active=1,direction=0;always #5 clk=~clk;
reg [4:0] frame=0;reg [82:0] av=0;
wire [8:0] addr;wire [15:0] word;reg [15:0] refword=0;reg [15:0] expected[0:2047];
wire [82:0] q,refq;wire [10:0] unused1,unused2;wire [8:0] refaddr;
reg inject=0;
wire [15:0] dut_word=(inject && addr>=416 && ((addr-416)%3)<2) ? 16'hffff:word;
boot_v17_palette #(.FLIP_ENABLE(1),.HELP_FONT(1)) rom(.clk(clk),.addr(7'd0),.decode(1'b1),.code(8'd0),.pcm(),.data(),.title_addr(addr),.title_word(word),.help_font_active(1'b0),.help_font_addr(12'd0),.help_font_word());
always @(posedge clk) refword<=expected[512+addr];
interval_overlay dut(.clk(clk),.rst_n(rst_n),.active(active),.digits(8'h25),.old_digits(8'h26),.direction(direction),.flip_frame(5'd24),.bubble_frame(frame),.font_addr(unused1),.font_glyph(16'd0),.title_addr(addr),.title_word(dut_word),.av_in(av),.av_out(q));
interval_overlay_before reference(.clk(clk),.rst_n(rst_n),.active(active),.digits(8'h25),.old_digits(8'h26),.direction(direction),.flip_frame(5'd24),.bubble_frame(frame),.font_addr(unused2),.font_glyph(16'd0),.title_addr(refaddr),.title_word(refword),.av_in(av),.av_out(refq));
integer x,y,f,di,checks=0,errors=0,fd;
task pixel;input integer xx,yy;begin
 @(negedge clk);av={24'h284638,1'b0,1'b0,1'b1,xx[10:0],yy[10:0],1'b1,16'h1234,16'habcd,1'b0};
 @(posedge clk);#1;
 if(q!==refq)begin if(errors<12)$display("PIXEL_FAIL dir=%0d frame=%0d x=%0d y=%0d title_addr=%0d got=%h want=%h",direction,frame,xx,yy,addr,q,refq);errors=errors+1;end
 checks=checks+1;
 if(di==0 && f==0 && xx>=250 && xx<530 && yy>=180 && yy<250)$fdisplay(fd,"%06h",q[82:59]);
end endtask
initial begin
 $readmemh("palette_expected.hex",expected);fd=$fopen("minus_actual.hex","w");
 #20;rst_n=1;repeat(4)pixel(0,0);
 for(di=0;di<2;di=di+1)begin direction=di;
  for(f=0;f<25;f=f+1)begin frame=f;
   for(y=180;y<250;y=y+1)for(x=250;x<530;x=x+1)pixel(x,y);
   repeat(4)pixel(0,0);
  end
 end
 // Deliberately contaminate the sign cell: its solid bar must be independent
 // of shared title data; the number and plus remain reference-ROM rendered.
 inject=1;di=2;direction=0;frame=0;
 for(y=209;y<241;y=y+1)for(x=260;x<284;x=x+1)pixel(x,y);
 inject=0;
 // Title/unit edges and active bypass, distinct AV payload retained.
 for(y=150;y<330;y=y+1)for(x=230;x<572;x=x+1)pixel(x,y);
 active=0;repeat(20)pixel(300,200);
 $fclose(fd);if(errors)$fatal(1,"interval streaming pixels mismatch errors=%0d checks=%0d",errors,checks);
 $display("INTERVAL_MINUS_132 PASS checks=%0d directions=2 bubble_frames=25 AV=full83",checks);$finish;
end
endmodule
