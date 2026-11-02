`timescale 1ns/1ps
module tb_test_card_130;
 reg active=0,de=1; reg [10:0] x=0,y=0;
 reg [23:0] normal_rgb=24'h123456;
 wire [23:0] rgb;
 test_card_130 dut(.active(active),.de(de),.x(x),.y(y),.normal_rgb(normal_rgb),.rgb(rgb));
 reg clk=0;always #5 clk=~clk;
 reg [58:0] timing_audio=59'h123456789abcdef;
 reg [82:0] tuple;
 always @(posedge clk)tuple<={rgb,timing_audio};
 integer i,j,fd,errors=0,grayvalue,phase,level;reg [23:0] expected;
 reg [23:0] topcolors[0:6];reg [23:0] stripcolors[0:6];integer col;
 initial begin
   topcolors[0]=24'hffffff;topcolors[1]=24'hffff00;topcolors[2]=24'h00ffff;
   topcolors[3]=24'h00ff00;topcolors[4]=24'hff00ff;topcolors[5]=24'hff0000;topcolors[6]=24'h0000ff;
   stripcolors[0]=24'h0000ff;stripcolors[1]=24'hff00ff;stripcolors[2]=24'hffff00;
   stripcolors[3]=24'hff0000;stripcolors[4]=24'h00ffff;stripcolors[5]=0;stripcolors[6]=24'hffffff;
   fd=$fopen("test_card.ppm","w");$fwrite(fd,"P3\n800 600\n255\n");
   for(j=0;j<600;j=j+1)begin
     for(i=0;i<800;i=i+1)begin
       x=i;y=j;active=0;normal_rgb={i[7:0],j[7:0],8'h5a};#1;
       if(rgb!==normal_rgb)errors=errors+1;
       active=1;#1;
       // Independent layout oracle: seven columns via rounded region index.
       col=(i*7+4)/800;if(col>6)col=6;
       if(j<400)expected=topcolors[col];
       else if(j<450)expected=stripcolors[col];
       else if(j<530 && i<480)begin
         grayvalue=255-(i/2+i/32);expected=grayvalue*24'h010101;
       end else if(j<530)begin
         phase=(i-480)/64;level=((i-480)%64)*4;
         case(phase)
          0:expected=24'hff0000+level*256;
          1:expected=(255-level)*65536+24'h00ff00;
          2:expected=24'h00ff00+level;
          3:expected=(255-level)*256+255;
          default:expected=level*65536+255;
         endcase
       end else if(i<480)expected=(i/30)*17*24'h010101;
       else expected=0;
       if(rgb!==expected)begin
         if(errors<5)$display("FAIL pixel %0d,%0d got %h expected %h",i,j,rgb,expected);
         errors=errors+1;
       end
       $fwrite(fd,"%0d %0d %0d\n",rgb[23:16],rgb[15:8],rgb[7:0]);
     end
   end
   $fclose(fd);
   // Both entry/exit and blanking must preserve every non-RGB tuple bit.
   for(i=0;i<32;i=i+1)begin
     @(negedge clk);active=i[0];de=i[1];timing_audio=~timing_audio;
     @(posedge clk);#1;
     if(tuple[58:0]!==timing_audio || tuple[82:59]!==rgb)errors=errors+1;
     if(active && !de && rgb!==0)errors=errors+1;
     if(!active && rgb!==normal_rgb)errors=errors+1;
   end
   if(errors)$display("TEST_CARD_130 FAILED errors=%0d",errors);
   else $display("TEST_CARD_130 ALL PASS pixels=480000 bypass=480000 tuple=32");
   $finish;
 end
endmodule
