`timescale 1ns/1ps
module tb_four_bank_bridge;
    reg sdclk=0,memclk=0,pixclk=0,rst=1;
    always #10 sdclk=~sdclk;
    always #4 memclk=~memclk;
    always #12.5 pixclk=~pixclk;
    reg req=0,px=0;
    reg [1:0] bank=0;
    reg [31:0] data=0;
    wire ack,finish,wen,ren;
    wire [20:0] wa,ra;
    wire [31:0] wd;
    frame_read_write dut(
        .rst(rst),.mem_clk(memclk),.Sdr_init_done(!rst),.Sdr_init_ref_vld(1'b0),.Sdr_busy(1'b0),
        .App_rd_en(ren),.App_rd_addr(ra),.Sdr_rd_en(1'b0),.Sdr_rd_dout(32'd0),
        .read_clk(pixclk),.read_req(1'b0),.read_req_ack(),.read_finish(),
        .read_addr_0(21'd0),.read_addr_1(21'd480000),.read_addr_2(21'd960000),.read_addr_3(21'd1440000),
        .read_addr_index(2'd0),.read_len(21'd512),.read_en(1'b0),.read_data(),
        .App_wr_en(wen),.App_wr_addr(wa),.App_wr_din(wd),.App_wr_dm(),
        .write_clk(sdclk),.write_req(req),.write_req_ack(ack),.write_finish(finish),
        .write_addr_0(21'd0),.write_addr_1(21'd480000),.write_addr_2(21'd960000),.write_addr_3(21'd1440000),
        .write_addr_index(bank),.write_len(21'd512),.write_en(px),.write_data(data));
    integer written=0,errors=0,i,pass;
    reg [31:0] expected=0;
    always @(posedge memclk)if(wen)begin
        if(wa!==bank*480000+written || wd!==expected+written)begin
            if(errors<8)$display("FAIL addr=%d word=%h expected_addr=%d expected_word=%h",wa,wd,bank*480000+written,expected+written);
            errors=errors+1;
        end
        written=written+1;
    end
    task start;input [1:0] b;input [31:0] tag;
        begin
            @(negedge sdclk);bank=b;expected=tag;written=0;req=1;
            wait(ack);repeat(10)@(negedge sdclk);req=0;
            wait(!ack);repeat(10)@(negedge sdclk);
        end
    endtask
    task send;input integer n;
        begin for(i=0;i<n;i=i+1)begin
            @(negedge sdclk);px=1;data=expected+i;
            @(negedge sdclk);px=0;repeat(2)@(negedge sdclk);
        end end
    endtask
    initial begin
        #1000;@(negedge sdclk);rst=0;
        for(pass=0;pass<4;pass=pass+1)begin
            start(pass,32'h12340000+pass*1024);send(512);wait(finish);
            if(written!=512)errors=errors+1;
            repeat(20)@(negedge sdclk);
        end
        // Abandon a partial frame, then issue a new request without global reset.
        start(2,32'habcd0000);send(300);
        repeat(400)@(negedge sdclk);
        start(2,32'h56780000);send(512);wait(finish);
        if(written!=512)errors=errors+1;
        $display("FOUR_BANK_BRIDGE errors=%0d",errors);
        if(errors)$fatal(1,"FAIL bridge");else $finish;
    end
    initial begin #1000000;
        $display("DEBUG write_state=%h read_state=%h rdused=%h ptr=%h/%h req=%b ack=%b",
            dut.frame_fifo_write_m0.state,dut.frame_fifo_read_m0.state,
            dut.rdusedw_r,dut.write_buf.wr_addr,dut.write_buf.rd_addr,req,ack);
        $display("DEBUG used_port=%h into=%b readbusy=%b len=%h cnt=%h size=%d",
            dut.frame_fifo_write_m0.rdusedw,dut.frame_fifo_write_m0.into_burst,
            dut.App_rd_busy,dut.frame_fifo_write_m0.write_len_latch,
            dut.frame_fifo_write_m0.write_cnt,dut.frame_fifo_write_m0.BURST_SIZE);
        $fatal(1,"FAIL bridge timeout");
    end
endmodule
