`timescale 1ns/1ps
module tb_help_redesign_131;
reg clk=0,rst=0,help=0;always #5 clk=~clk;
reg [82:0] av=0;wire [82:0] q;wire [12:0] fa;wire [15:0] glyph,spill,hud,pod;wire [7:0] text_id;wire [22:0] text_meta;wire [7:0] label_code;wire [15:0] volume_row;
reg [10:0] addr=0;reg interval=0;reg sweep=0;integer background_id=0;wire [15:0] title,pcm;wire [23:0] art;
reg decode=1;reg [6:0] paladdr=0;reg [7:0] code=0;reg [8:0] titleaddr=0;
shared_ui_font #(.INTERVAL(1)) font(.clk(clk),.help_on(help),.hud_enable(!help),.pod_enable(!help),.hud_addr(addr),.pod_addr(addr),.help_addr(fa),.help_spill_word(spill),.interval_on(interval),.interval_addr(addr),.hud_glyph(hud),.pod_glyph(pod),.help_glyph(glyph));
boot_v17_palette #(.FLIP_ENABLE(1),.HELP_FONT(1)) palette(.clk(clk),.addr(paladdr),.decode(decode),.code(code),.pcm(pcm),.data(art),.title_addr(titleaddr),.title_word(title),.help_font_active(help&&fa[12]),.help_font_addr(fa[11:0]),.help_font_word(spill));
hud_label_rom #(.HELP_META(1)) labelcache(.clk(clk),.addr(addr[8:0]),.code(label_code),.volume_addr(addr[9:0]),.volume_enable(1'b1),.volume_glyph(volume_row),.help_on(help),.help_id(text_id),.help_meta(text_meta));
wire local_font_read;
wire [9:0] local_font_addr;
wire [15:0] local_font_row;
rain_poetry_font #(.COLOR_FONT(1)) shared_help_font(.clk(clk),.addr(11'd0),.glyph(),
 .color_read(local_font_read),.color_addr(local_font_addr),.color_row(local_font_row));
remote_help_overlay #(.FONT_SHARED(1),.PREDECODE(1),.META_SHARED(1),.SHARED_LOCAL_FONT(1)) overlay(
 .local_font_read(local_font_read),.local_font_addr(local_font_addr),.local_font_row(local_font_row),.clk(clk),.rst_n(rst),.active(help),.av_in(av),.av_out(q),.help_font_addr(fa),.help_font_glyph(glyph),.help_text_id(text_id),.help_text_meta(text_meta));
reg [23:0] gold[0:479999];reg [15:0] gh[0:2047],gp[0:2047],gi[0:2047],gb[0:2047],gl[0:2047];
reg [82:0] e0,e1,e2,e3;integer cycles=0,checks=0,errors=0,x,y,i,f,ofd,pixels=0;
task drive;input integer xx,yy;input de,on;input [23:0] color,want;reg [82:0] target;begin
 @(negedge clk);av={color,xx[0],yy[0],de,xx[10:0],yy[10:0],xx[1],xx[15:0],yy[15:0],yy[1]};help=on;addr=(xx*17+yy*31)%2048;interval=yy[0];code=xx[7:0]^yy[7:0];
 if(sweep)begin addr={background_id[6:0],yy[3:0]};interval=0;end
 target={want,av[58:0]};@(posedge clk);e3=e2;e2=e1;e1=e0;e0=target;#1;
 if(help && decode && pcm!==gb[256+code])$fatal(1,"help cache interfered with concurrent PCM decode");
 if(cycles>=3)begin
  if(q!==e3)begin if(errors<12)$display("PIXEL_FAIL cycle=%0d input=%0d,%0d addr=%0d got=%h want=%h",cycles,xx,yy,fa,q,e3);errors=errors+1;end
  if(cycles<480003)begin $fdisplay(ofd,"%06h",q[82:59]);pixels=pixels+1;end
  checks=checks+1;
 end
 cycles=cycles+1;
end endtask
initial begin
 $readmemh("help_expected.hex",gold);$readmemh("hud_font_before.hex",gh);$readmemh("pod_font_before.hex",gp);$readmemh("interval_font_before.hex",gi);$readmemh("palette_before.hex",gb);$readmemh("hud_label_before.hex",gl);
 ofd=$fopen("help_actual.hex","w");#1;rst=0;#20;rst=1;
 for(y=0;y<600;y=y+1)for(x=0;x<800;x=x+1)drive(x,y,1,1,24'h9a7265,gold[y*800+x]);
 for(i=0;i<4096;i=i+1)drive((i*719)%2048,(i*997)%2048,i[0],0,i*777,i*777);
 for(i=0;i<2048;i=i+1)drive(i,2047-i,0,1,i*333,i*333);
 for(i=0;i<2048;i=i+1)drive(800+i%1248,600+i%1448,1,1,i*731,i*731);
 // Both occurrences of the reported character, with every background glyph ID.
 // The background POD address remains live even when its overlay is hidden.
 sweep=1;
 for(background_id=0;background_id<128;background_id=background_id+1)begin
  for(y=39;y<67;y=y+1)for(x=330;x<358;x=x+1)drive(x,y,1,1,24'h9a7265,gold[y*800+x]);
  for(y=82;y<98;y=y+1)for(x=430;x<446;x=x+1)drive(x,y,1,1,24'h9a7265,gold[y*800+x]);
 end
 sweep=0;
 repeat(4)drive(0,0,0,1,0,0);
 repeat(4)drive(0,0,0,0,0,0);
 $fclose(ofd);if(errors)$fatal(1,"help pixels/AV mismatch errors=%0d",errors);
 help=0;
 for(i=0;i<2048;i=i+1)begin @(negedge clk);addr=i;interval=0;@(posedge clk);#1;
  if(hud!==gh[i] || pod!==gp[i])$fatal(1,"existing font changed addr=%0d hud=%h/%h pod=%h/%h",i,hud,gh[i],pod,gp[i]);
 end
 for(i=0;i<2048;i=i+1)begin @(negedge clk);addr=i;interval=1;@(posedge clk);#1;
  if(pod!==gi[i])$fatal(1,"interval font changed addr=%0d got=%h want=%h",i,pod,gi[i]);
 end
 for(i=0;i<1024;i=i+1)begin @(negedge clk);addr=i;@(posedge clk);#1;
  if(label_code!==gl[i%512][7:0] || volume_row!==gl[1024+i])$fatal(1,"HUD label/volume cache changed at %0d",i);
 end
 for(i=0;i<128;i=i+1)begin @(negedge clk);decode=0;paladdr=i;@(posedge clk);#1;
  if(art!=={gb[1024+i][7:0],gb[i]})$fatal(1,"boot palette changed %0d",i);
 end
 for(i=0;i<512;i=i+1)begin @(negedge clk);decode=1;titleaddr=i;code=i;@(posedge clk);#1;
  if(title!==gb[512+i] || pcm!==gb[256+(i%256)])$fatal(1,"title/PCM changed at%0d",i);
 end
 $display("HELP_REDESIGN_131 ALL PASS pixels=480000 AV_checks=%0d existing_glyph_rows=6144 palette=128 title_PCM=512",checks);$finish;
end
initial begin #20000000;$fatal(1,"TIMEOUT");end
endmodule
