`timescale 1ns/1ps
module tb_animation_header;
  reg clk=0,rst=1,start=0,valid=0,done=0;
  always #10 clk=~clk;
  reg [7:0] data=0;
  reg [31:0] size=0;
  reg [1:0] theme=0;
  wire accept,desc;
  wire [7:0] error,kind;
  wire [2:0] di;
  wire [15:0] w,h,vw,vh,fc,pc,x,y,ticks;
  wire [31:0] po,pl,stride,fb,palo,pall,total,so,sl,crc;
  animation_header_guard dut(.clk(clk),.rst(rst),.file_start(start),.byte_valid(valid),
    .file_done(done),.byte_data(data),.file_size(size),.expected_theme(theme),
    .header_accept(accept),.descriptor_strobe(desc),.error(error),.descriptor_index(di),
    .pixel_kind(kind),.src_width(w),.src_height(h),.view_width(vw),.view_height(vh),
    .frame_count(fc),.palette_count(pc),.pixel_offset(po),.pixel_bytes(pl),.row_stride(stride),
    .frame_bytes(fb),.palette_offset(palo),.palette_bytes(pall),.default_x(x),.default_y(y),
    .ticks(ticks),.total_bytes(total),.schedule_offset(so),.schedule_bytes(sl),.payload_crc(crc));
  reg [7:0] fixture[0:10239];
  reg [127:0] meta[0:20];
  integer c,n,base,daddr,desc_seen,accept_seen,good=0,bad=0;
  function [15:0] le16;input integer a;begin le16={fixture[a+1],fixture[a]};end endfunction
  function [31:0] le32;input integer a;begin le32={fixture[a+3],fixture[a+2],fixture[a+1],fixture[a]};end endfunction
  always @(negedge clk)begin
    if(desc)begin
      daddr=base+128+64*di;
      if(di!==desc_seen || kind!==fixture[daddr] || w!==le16(daddr+4) || h!==le16(daddr+6) ||
         vw!==le16(daddr+8) || vh!==le16(daddr+10) || po!==le32(daddr+12) || pl!==le32(daddr+16) ||
         stride!==le32(daddr+20) || fb!==le32(daddr+24) || fc!==le16(daddr+28) || pc!==le16(daddr+30) ||
         palo!==le32(daddr+32) || pall!==le32(daddr+36) || x!==le16(daddr+40) || y!==le16(daddr+42))
        $fatal(1,"FAIL descriptor byte order or missing layer case=%0d layer=%0d",c,di);
      desc_seen=desc_seen+1;
    end
    if(accept)accept_seen=accept_seen+1;
  end
  initial begin
    $readmemh("animation_headers.hex",fixture);
    $readmemh("animation_headers_meta.hex",meta);
    repeat(3)@(negedge clk);rst=0;
    for(c=0;c<meta[0];c=c+1)begin
      @(negedge clk);base=c*512;desc_seen=0;accept_seen=0;
      size=meta[c+1][95:64];theme=meta[c+1][57:56];start=1;
      @(negedge clk);start=0;
      for(n=0;n<meta[c+1][41:32];n=n+1)begin
        // Independent transport gaps, including back-to-back header bytes.
        if(n%11==0)begin valid=0;repeat(2)@(negedge clk);end
        data=fixture[base+n];valid=1;@(negedge clk);
      end
      valid=0;done=1;@(negedge clk);done=0;repeat(3)@(negedge clk);
      if(error!==meta[c+1][55:48])$fatal(1,"FAIL case=%0d error=%h expected=%h",c,error,meta[c+1][55:48]);
      if(meta[c+1][55:48]==0)begin
        if(accept_seen!=1 || desc_seen!=meta[c+1][7:0] || total!==le32(base+28) ||
           so!==le32(base+32) || sl!==le32(base+36) || crc!==le32(base+44) || ticks!==le16(base+18))
          $fatal(1,"FAIL accepted header case=%0d",c);
        good=good+1;
      end else begin
        if(accept_seen!=0)$fatal(1,"FAIL corrupt header accepted case=%0d",c);
        bad=bad+1;
      end
    end
    if(good!=4 || bad!=16)$fatal(1,"FAIL missing header cases");
    $display("ANIMATION_HEADER_PASS valid=4 rejected=16 descriptor_order=0 bounds=0");$finish;
  end
  initial begin #2000000;$fatal(1,"TIMEOUT animation header");end
endmodule
