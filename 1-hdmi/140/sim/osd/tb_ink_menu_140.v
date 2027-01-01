`timescale 1ns/1ps
module tb_ink_menu_140;
  reg clk=0; always #5 clk=~clk;
  reg rst_n=0,menu=0,de=0;
  reg [7:0] age=0;
  reg [1:0] focus=1;
  integer focus_arg;
  reg [10:0] x=0,y=0;
  reg [23:0] rgb=24'hD3103A;
  wire [10:0] ox,oy;
  wire [23:0] q;
  wire od;
  osd_info #(.MENU(1),.MENU_COVERAGE(1),.INK_MENU(1)) dut(
    .clk_pixel(clk),.rst_n(rst_n),.en(1'b0),.en_badge(1'b0),.en_brightness_badge(1'b0),
    .menu_view(menu),.menu_focus(focus),.menu_age(age),.brightness_auto(1'b0),.carousel_manual(1'b1),
    .bright_lvl(4'd5),.contrast_lvl(4'd5),.img_width(16'd800),.img_height(16'd600),.mode_audio(1'b0),
    .img_idx(4'd0),.trk_idx(3'd0),.img_state(4'd0),.aud_state_i(3'd0),.aud_err_i(8'd0),
    .hs_in(1'b0),.vs_in(1'b0),.de_in(de),.hpos_in(x),.vpos_in(y),.rgb_in(rgb),
    .hpos_out(ox),.vpos_out(oy),.rgb_out(q),.de_out(od),.hs_out(),.vs_out());
  reg key_valid=0;
  reg [7:0] key_cmd=0;
  wire key_color_open,key_color_event,key_action,key_help;
  ir_keymap #(.COLOR_PANEL(0),.HELP(1)) keys(
    .clk(clk),.rst_n(rst_n),.us_tick(1'b0),.mode_audio(1'b0),.help_active(1'b0),
    .interval_active(1'b0),.interval_allow(1'b0),.frame_valid(key_valid),.repeat_valid(1'b0),
    .key_addr(8'd0),.key_cmd(key_cmd),.color_active(1'b0),.color_open_req(key_color_open),
    .color_event_valid(key_color_event),.action_valid(key_action),.osd_req(key_help));
  task pixel;
    input [10:0] px,py;
    input [23:0] expected;
    begin
      @(negedge clk);x=px;y=py;de=1;
      repeat(3)@(posedge clk);#1;
      if(q!==expected || !od || ox!=px || oy!=py)$fatal(1,"pixel x=%d y=%d age=%d got=%h expected=%h",px,py,age,q,expected);
    end
  endtask
  reg [23:0] backdrop[0:479999];
  integer ix,iy,fd,frame_age,pixels,first_age,last_age;
  integer intensity,weight,canvas,expected_mix,bias,stride;
  task render;
    input [7:0] capture_age;
    begin
      @(negedge clk);age=capture_age;de=0;pixels=0;
      repeat(3)@(negedge clk);
      for(iy=0;iy<600;iy=iy+1) begin
        for(ix=0;ix<800;ix=ix+1) begin
          x=ix;y=iy;de=1;rgb=backdrop[iy*800+ix];
          @(posedge clk);#1;
          if(od) begin
            if(ox!=pixels%800 || oy!=pixels/800) $fatal(1,"Raster misaligned");
            if((^q)===1'bx) $fatal(1,"Unknown RGB during capture");
            $fwrite(fd,"%c%c%c",q[23:16],q[15:8],q[7:0]);pixels=pixels+1;
          end
          @(negedge clk);
        end
      end
      de=0;repeat(2) begin
      @(posedge clk);#1;
      if(od) begin
        if(ox!=pixels%800 || oy!=pixels/800) $fatal(1,"Raster tail misaligned");
        $fwrite(fd,"%c%c%c",q[23:16],q[15:8],q[7:0]);pixels=pixels+1;
      end
      @(negedge clk);
      end
      if(pixels!=480000) $fatal(1,"Wrong pixel count");
      $display("FRAME age=%0d pixels=%0d",capture_age,pixels);
    end
  endtask
  initial begin
    // Independent full-range arithmetic oracle for the packed multiplier path.
    for(canvas=15;canvas<=24;canvas=canvas+9)
      for(intensity=0;intensity<256;intensity=intensity+1)
        for(weight=0;weight<=32;weight=weight+1) begin

          case(weight/2)
            1: bias=2;
            2: bias=5;
            3: bias=8;
            4: bias=12;
            5: bias=14;
            6: bias=12;
            7: bias=8;
            8: bias=4;
            10: bias=-3;
            11: bias=-4;
            12: bias=-3;
            13: bias=-2;
            14: bias=-1;
            default: bias=0;
          endcase
          if(canvas==15) bias=(bias*3)>>>2;
          expected_mix=(intensity*weight+canvas*(32-weight)+16)/32+bias;
          if(dut.ink_blend(intensity[7:0],canvas[7:0],weight[5:0],dut.ink_offset(canvas==15,weight[4:0]))!==expected_mix[7:0])
            $fatal(1,"Blend mismatch");
        end
    repeat(3)@(negedge clk);rst_n=1;
    @(negedge clk);key_cmd=8'h09;key_valid=1;
    @(posedge clk);#1;
    if(key_color_open!==0 || key_color_event!==0 || key_action!==0 || key_help!==0)
      $fatal(1,"Digit 9 must be disabled in production");
    @(negedge clk);key_valid=0;
    pixel(400,288,24'hD3103A);
    @(negedge clk);menu=1;age=0;
    pixel(40,100,24'h0F1818);
    @(negedge clk);age=20;
    pixel(240,190,24'h152121);
    @(negedge clk);age=151;
    pixel(300,300,24'hD3103A);pixel(19,215,24'hD3103A);pixel(779,387,24'hD3103A);
    pixel(400,433,24'h212D2C);
    pixel(261,192,24'hF3D892);
    pixel(122,68,24'hB74536);
    pixel(150,157,24'h101B1B);
    pixel(242,522,24'hF7C366);
    pixel(267,518,24'hF0F6FB);
    @(negedge clk);menu=0;
    pixel(400,230,24'hD3103A);
    if($test$plusargs("RENDER"))begin
      if($value$plusargs("FOCUS=%d",focus_arg)) focus=focus_arg[1:0];
      $readmemh("menu_input.hex",backdrop);
      fd=$fopen("rtl_frames.rgb","wb");
      if(!fd) $fatal(1,"Cannot open capture file");
      @(negedge clk);menu=1;
      if(!$value$plusargs("FIRST=%d",first_age)) first_age=0;
      if(!$value$plusargs("LAST=%d",last_age)) last_age=151;
      if(first_age<0 || last_age>151 || first_age>last_age) $fatal(1,"Invalid capture range");
      if(!$value$plusargs("STEP=%d",stride)) stride=1;
      if(stride<1) $fatal(1,"Invalid frame step");
      for(frame_age=first_age;frame_age<=last_age;frame_age=frame_age+stride) render(frame_age[7:0]);
      $fclose(fd);
    end
    $display("INK_MENU_140 PASS");$finish;
  end
endmodule
