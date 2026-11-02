`timescale 1ns/1ps
module tb_uart_anim_status;
  parameter SCENE=0;
  reg clk=0,sdclk=0,rst=0;
  always #10 clk=~clk;
  always #11 sdclk=~sdclk;
  wire start,ack;
  wire [7:0] data;
  reg busy=0,done=0;
  uart_status_reporter #(.REPORT_CLKS(1000),.BOOT_CLKS(10),
    .BIT_ID(32'h30A0_0001),.THUMBNAIL_BUILD(1),.BANK_STATUS(1),.ANIM_STATUS(1),.SCENE_STATUS(SCENE)) dut(
    .clk(clk),.rst_n(rst),.sd_clk(sdclk),.tx_busy(busy),.tx_done(done),.tx_start(start),.tx_data(data),
    .sd_state_code(4'd1),.sd_image_index(4'd2),.sd_image_count(4'd3),.sd_busy(1'b0),.sd_auto_mode(1'b0),
    .sd_wav_count(3'd3),.sd_dbg_state(5'd7),.sd_dbg_skip(4'd0),.sd_mnt_ok(1'b1),.sd_mnt_err(8'd0),
    .sd_tbl_count(5'd7),.sd_scan_guard(1'b0),.bright_lvl(4'd5),.contrast_lvl(4'd5),.disp_region(1'b0),
    .legacy_mode(1'b0),.period_ms(16'd3000),.aud_obs(2'd0),.aud_underrun(16'd0),
    .ev_req(1'b0),.ev_code(8'd0),.ev_cnt(12'd0),.ev_src(1'b0),.ev_ack(ack),
    .sd_bank_valid(4'h7),.sd_bank_failed(4'h0),.sd_bank_error(8'd0),
    .sd_theme_active(2'd2),.sd_theme_active_valid(1'b1),.sd_theme_tv_mask(4'h7),
    .ir_address(8'd0),.ir_command(8'h44),.ir_frames(8'd1),.ir_repeats(8'd0),.ir_drops(8'd0),
    .ir_map_status(3'd1),.ir_ui_status(3'd0),
    .sd_anim_state(4'd7),.sd_anim_error(8'd0),.sd_anim_words(20'h78200),.sd_scene_status(2'b01));
  reg [7:0] line[0:159];
  integer n=0,lines=0,banners=0,j;
  reg [8*29-1:0] boot_expected={"30_a0_01 boot, bit=30A00001",8'h0d,8'h0a};
  reg [159:0] tail;
  always @(posedge clk)begin
    done<=0;
    if(busy)begin busy<=0;done<=1;end
    else if(start)begin
      busy<=1;line[n]=data;n=n+1;
      if(data==10)begin
        if(line[0]==boot_expected[28*8+:8] && line[1]==boot_expected[27*8+:8])begin
          if(n!=29)$fatal(1,"FAIL boot banner length");
          for(j=0;j<29;j=j+1)
            if(line[j]!==boot_expected[(28-j)*8+:8])$fatal(1,"FAIL boot banner byte=%0d",j);
          banners=banners+1;
        end else if(line[0]=="N")begin
          if(n!=(SCENE ? 153 : 146))$fatal(1,"FAIL UART index wrapped length=%0d",n);
          tail={line[126],line[127],line[128],line[129],line[130],line[131],line[132],line[133],
                 line[134],line[135],line[136],line[137],line[138],line[139],line[140],line[141],
                 line[142],line[143],line[144],line[145]};
          if(!SCENE && tail!=={" AN=7 E=00 W=78200",8'h0d,8'h0a})$fatal(1,"FAIL UART snapshot tail=%h",tail);
          if(SCENE && {line[126],line[127],line[128],line[129],line[130],line[131],line[132],line[133],
                      line[134],line[135],line[136],line[137],line[138],line[139],line[140],line[141],line[142],line[143],
                      line[144],line[145],line[146],line[147],line[148],line[149],line[150],line[151],line[152]}
                   !=={" AN=7 E=00 W=78200 SC=1/0",8'h0d,8'h0a})$fatal(1,"FAIL UART scene snapshot");
          lines=lines+1;
        end
        n=0;
      end
      if(lines==2)begin
        if(banners!=1)$fatal(1,"FAIL duplicate banner");
        $display("UART_ANIM_STATUS_PASS lines=2 length=%0d snapshot=7/00/78200 scene=%0d",SCENE ? 153 : 146,SCENE);$finish;
      end
    end
  end
  initial begin repeat(4)@(negedge clk);rst=1;end
  initial begin #1000000;$fatal(1,"TIMEOUT anim UART");end
endmodule
