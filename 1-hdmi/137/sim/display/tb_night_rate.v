`timescale 1ns/1ps
module tb_night_rate;
    reg mc=0,pc=0,rst=1,fs=0;
    always #4 mc=~mc;
    always #12.5 pc=~pc;
    wire req,armed,active;
    wire [20:0] addr,len;
    reg ack=0,dv=0,finish=0;
    integer count=0,remain=0,i,expected_frame,errors=0;
    reg [63:0] units=0;
    night_render dut(.mem_clk(mc),.mem_rst(rst),.pix_clk(pc),.pix_rst(rst),
        .dyn_theme(2'd2),
    .enable(1'b1),.grant_pix(1'b1),.bg_bank_in(2'd0),.frame_start(fs),
        .early_de(1'b0),.early_hpos(11'd0),.early_vpos(11'd0),
        .shared_req(req),.shared_addr(addr),.shared_len(len),.shared_ack(ack),
        .shared_finish(finish),.rd_valid(dv),.rd_data(32'd0),
        .active(active),.armed(armed),.q0(24'd0),.q1(32'd0),.q2(24'd0));
    always @(posedge mc)begin
        dv<=0;finish<=0;
        if(rst)begin ack<=0;remain<=0;end
        else if(req && !ack)begin ack<=1;remain<=len;end
        else if(ack)begin if(!req)ack<=0;end
        else if(remain>0)begin
            dv<=1;remain<=remain-1;
            if(remain==1)finish<=1;
        end
    end
    task frame;begin @(negedge pc);fs=1;@(negedge pc);fs=0;repeat(3)@(negedge pc);end endtask
    initial begin
        repeat(10)@(negedge pc);rst=0;repeat(10)@(negedge pc);frame;
        wait(armed);repeat(3)@(negedge pc);
        for(i=1;i<=10000;i=i+1)begin
            units=units+64'd1989504;frame;
            expected_frame=((units/64'd8000000)*2)%17;
            expected_frame=(units/64'd8000000)%34;
            if(expected_frame>=17)expected_frame=33-expected_frame;
            if(dut.tree_frame!==expected_frame[4:0] || dut.tree_base!==expected_frame*26320)begin
                if(errors<4)$display("FAIL TREE RATE frame=%0d got=%0d expected=%0d",i,dut.tree_frame,expected_frame);
                errors=errors+1;
            end
            expected_frame=((units/64'd8000000)*2)%17;
            if(dut.tv_frame!==expected_frame[4:0] || dut.frame_base!==expected_frame*10004)begin
                if(errors<4)$display("FAIL RATE frame=%0d got=%0d expected=%0d",i,dut.tv_frame,expected_frame);
                errors=errors+1;
            end
        end
        $display("NIGHT_RATE errors=%0d video_frames=10000 ticks=%0d",errors,units/64'd8000000);
        if(errors)$fatal(1,"rate failed");else $finish;
    end
    initial begin #3000000;$fatal(1,"TIMEOUT rate");end
endmodule
