`timescale 1ns/1ps
module tb_osd_bounded_digits;
    reg clk=0;always #12.5 clk=~clk;
    reg [15:0] width=0,height=0;
    integer i,errors=0;
    osd_info dut(.clk_pixel(clk),.rst_n(1'b1),.en(1'b0),.en_badge(1'b0),
        .menu_view(1'b0),.menu_focus(2'd0),.carousel_manual(1'b1),
        .bright_lvl(4'd5),.contrast_lvl(4'd5),.img_width(width),.img_height(height),
        .mode_audio(1'b0),.img_idx(4'd0),.trk_idx(3'd0),.img_state(4'd0),
        .aud_state_i(3'd0),.aud_err_i(8'd0),.hs_in(1'b0),.vs_in(1'b0),.de_in(1'b0),
        .hpos_in(11'd0),.vpos_in(11'd0),.rgb_in(24'd0),.hs_out(),.vs_out(),.de_out(),
        .hpos_out(),.vpos_out(),.rgb_out());
    initial begin
        for(i=0;i<=1023;i=i+1)begin
            width=i;height=1023-i;#1;
            if(dut.w_hun !== i/100 || dut.w_ten !== (i/10)%10 || dut.w_un !== i%10 ||
               dut.h_hun !== (1023-i)/100 || dut.h_ten !== ((1023-i)/10)%10 || dut.h_un !== (1023-i)%10)
                errors=errors+1;
        end
        $display("OSD_BOUNDED_DIGITS errors=%0d sizes=1024",errors);
        if(errors)$fatal(1,"digits failed");$finish;
    end
endmodule
