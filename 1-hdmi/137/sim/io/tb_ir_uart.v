`timescale 1ns/1ps
module tb_ir_uart;
    reg clk=0,rst_n=0,done=0;
    always #10 clk=~clk;
    wire start;wire [7:0] data;
    reg [7:0] addr=8'h12,command=8'h34,frames=8'h56,repeats=8'h78,drops=8'h9a;
    uart_status_reporter #(.IR_STATUS(1),.REPORT_CLKS(1000),.BOOT_CLKS(20),
        .BIT_ID(32'h30A0_0001),.BANK_STATUS(1),.THUMBNAIL_BUILD(1)) dut(
        .clk(clk),.rst_n(rst_n),.sd_clk(clk),.tx_busy(1'b0),.tx_done(done),
        .tx_start(start),.tx_data(data),.ev_req(1'b0),.ev_code(8'd0),.ev_cnt(12'd0),.ev_src(1'b0),.ev_ack(),
        .sd_state_code(4'd1),.sd_image_index(4'd0),.sd_image_count(4'd4),
        .sd_busy(1'b0),.sd_auto_mode(1'b0),.sd_wav_count(3'd4),.sd_dbg_state(5'd0),.sd_dbg_skip(4'd0),
        .sd_mnt_ok(1'b1),.sd_mnt_err(8'd0),.sd_tbl_count(5'd8),.sd_scan_guard(1'b0),
        .bright_lvl(4'd5),.contrast_lvl(4'd5),.disp_region(1'b0),.legacy_mode(1'b0),
        .period_ms(16'd3000),.aud_obs(2'd0),.aud_underrun(16'd0),
        .sd_bank_valid(4'hf),.sd_bank_failed(4'd0),.sd_bank_error(8'd0),
        .sd_theme_active(2'd0),.sd_theme_active_valid(1'b1),.sd_theme_tv_mask(4'hf),
        .ir_address(addr),.ir_command(command),.ir_frames(frames),.ir_repeats(repeats),.ir_drops(drops),
        .ir_map_status(3'd3),.ir_ui_status(3'd6));
    // Compare complete line including CR/LF; avoid guessing string width.
    reg [7:0] buffer[0:127];
    integer count=0,errors=0,i,lines=0;
    reg [8*37-1:0] line_expected={"IR A=12 C=34 F=56 R=78 D=9A K=3 U=6",8'h0D,8'h0A};
    always @(posedge clk)done<=start;
    always @(negedge clk)if(start)begin
        buffer[count]=data;count=count+1;
        if(dut.full_diag.kind==3 && count==1)begin
            addr=8'hff;command=8'hff;frames=0;repeats=0;drops=0;
        end
        if(data==10)begin
            if(buffer[0]=="I" && buffer[1]=="R")begin
                if(count!=37)errors=errors+1;
                for(i=0;i<37;i=i+1)if(buffer[i]!==line_expected[8*(37-i)-1 -:8])begin
                    $display("FAIL IR UART byte %d got=%h",i,buffer[i]);errors=errors+1;
                end
                $display("IR_UART errors=%0d length=%0d",errors,count);
                if(errors)$fatal(1,"FAIL IR UART");else $finish;
            end
            lines=lines+1;count=0;
        end
    end
    initial begin #100;rst_n=1;#200000;$fatal(1,"FAIL IR UART timeout");end
endmodule
