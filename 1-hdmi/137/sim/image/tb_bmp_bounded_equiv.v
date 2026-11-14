`timescale 1ns/1ps
module tb_bmp_bounded_equiv;
reg clk=0;always #10 clk=~clk;reg rst=1,start=0,valid=0,parse_only=1;
reg [31:0] size=0;reg [7:0] data=0;
wire ha,hb,pva,pvb,da,db,ta,tb,aa,ab;
wire [15:0] wa,wb,ya,yb;wire [23:0] ca,cb;wire[7:0] ea,eb;
bmp24_decoder dut(clk,rst,start,size,parse_only,valid,data,ha,wa,ya,pva,ca,da,ta,ea,aa);
bmp24_decoder_parent ref0(clk,rst,start,size,parse_only,valid,data,hb,wb,yb,pvb,cb,db,tb,eb,ab);
integer errors=0,headers=0,pixels=0,i,j,n,bad_at=-1,bad_at2=-1;reg[7:0] header[0:53];reg[31:0] width,height,fs;
reg override_size=0;
always @(posedge clk)begin #1;
 if(!rst)begin
  if({ha,wa,ya,pva,ca,da,ta,ea,aa}!=={hb,wb,yb,pvb,cb,db,tb,eb,ab})begin
   if(errors<5)$display("FAIL BMP_EQ w=%0d h=%h ea=%h eb=%h",width,height,ea,eb);errors=errors+1;
  end
  if(pva)pixels=pixels+1;
 end
end
task word;input integer offset;input[31:0] v;begin
 header[offset]=v[7:0];header[offset+1]=v[15:8];header[offset+2]=v[23:16];header[offset+3]=v[31:24];end endtask
task send;input[7:0] v;begin
 @(negedge clk);valid=1;data=v;@(negedge clk);valid=0;end endtask
task run_case;input[31:0] w,h;input full,wrong_size;begin
 width=w;height=h;fs=54+3*w*((~h)+1);if(wrong_size)fs=fs+1;
 if(override_size)fs=57;
 for(j=0;j<54;j=j+1)header[j]=0;
 header[0]=8'h42;header[1]=8'h4d;word(2,fs);word(10,54);word(14,40);word(18,w);word(22,h);
 header[26]=1;header[28]=24;
 if(bad_at>=0)header[bad_at]=header[bad_at]^8'd1;
 if(bad_at2>=0)header[bad_at2]=header[bad_at2]^8'd1;
 @(negedge clk);start=1;size=fs;parse_only=!full;@(negedge clk);start=0;
 for(j=0;j<54;j=j+1)send(header[j]);
 headers=headers+1;
 if(full)for(j=54;j<fs+6;j=j+1)send(j[7:0]);
 repeat(3)@(negedge clk);
end endtask
initial begin
 repeat(5)@(negedge clk);rst=0;
 run_case(1,-1,1,0);run_case(3,-2,1,0);run_case(1023,-1023,1,0);
 run_case(640,-480,0,0);run_case(800,-600,0,0);run_case(960,-720,0,0);
 run_case(1024,-1,0,0);run_case(1,-1024,0,0);run_case(0,-1,0,0);run_case(1,0,0,0);
 run_case(65537,-1,0,0);run_case(32'h80000001,-1,0,0);run_case(1,32'h80000000,0,0);
 run_case(640,480,0,0);run_case(640,-480,0,1);
 for(i=1;i<=1023;i=i+7)run_case(i,-(1024-i),0,0);
 for(i=0;i<54;i=i+1)begin bad_at=i;run_case(640,-480,0,0);end
 bad_at=0;bad_at2=10;run_case(640,-480,0,0);
 bad_at=10;bad_at2=26;run_case(640,-480,0,0);
 bad_at=26;bad_at2=28;run_case(640,-480,0,0);
 bad_at=28;bad_at2=30;run_case(640,-480,0,0);
 bad_at=30;bad_at2=20;run_case(640,-480,0,0);
 // Adversarial sizes match the truncated low-bit geometry. Every high
 // dimension bit must still independently reject these headers.
 bad_at=-1;bad_at2=-1;override_size=1;
 for(i=10;i<32;i=i+1)run_case(32'd1|(32'd1<<i),-1,0,0);
 for(i=10;i<32;i=i+1)run_case(1,32'hffffffff&~(32'd1<<i),0,0);
 run_case(1,32'hfffffc00,0,0);
 $display("BMP_BOUNDED_EQ errors=%0d headers=%0d pixels=%0d",errors,headers,pixels);
 if(errors)$fatal(1,"BMP bounded arithmetic equivalence failed");else $finish;
end
initial begin #200000000;$fatal(1,"TIMEOUT BMP bounded equivalence");end
endmodule
