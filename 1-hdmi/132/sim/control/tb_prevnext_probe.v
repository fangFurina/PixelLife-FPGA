`timescale 1ns/1ps
// tb_prevnext_probe.v -- 92-a3 directed probe: four_bank_player fullscreen
// LEFT/RIGHT = prev/next picture (cmd 5/6), 2x2 (THREE_MENU=0) like the
// integration TB. Drives image_command directly with the key_route handshake
// shape: image_toggle flip + command, wait ack retire.
module tb_prevnext_probe;
    reg clk=0, rst=0;
    always #10 clk=~clk;              // 50 MHz (sd domain stand-in)
    reg image_toggle_r=0;
    reg [2:0] image_command=0;
    wire image_ack, image_locked, focus_toggle, focus_ack;
    wire theme_busy = 1'b0;   // driven by theme_player in product; idle here
    wire ack_toggle_w, request_toggle, request_view, auto_mode, busy;
    reg  ack_toggle = 0;              // minimal display ACK model (10-clk swap)
    reg [3:0] dcnt = 0;
    always @(posedge clk) begin
        if (request_toggle !== ack_toggle) begin
            if (dcnt == 4'd9) begin ack_toggle <= request_toggle; dcnt <= 4'd0; end
            else dcnt <= dcnt + 4'd1;
        end
    end
    wire [1:0] request_bank, focus_gray, read_bank_dummy;
    wire [31:0] request_meta, last_period_ms;
    wire confirm_stb; wire [1:0] confirm_bank;
    wire ui_nav_tg, ui_ok_tg;
    integer errors=0, i;
    task check; input c; input [255:0] label;
        begin if(c!==1'b1)begin $display("FAIL %0s t=%0t req_bank=%0d",label,$time,request_bank);errors=errors+1;end end
    endtask
    task send_cmd; input [2:0] c;
        begin
            @(negedge clk); image_command=c; image_toggle_r=~image_toggle_r;
            // wait for the u_ctrl retire (image_ack follows image_toggle)
            i=0; while (image_ack!=image_toggle_r && i<1000) begin @(posedge clk); i=i+1; end
            repeat(20) @(posedge clk);
        end
    endtask
    four_bank_player #(.THUMBNAIL(1),.INTERACTIVE(1),.MS_DIV_LAST(16'd4)) dut(
        .clk(clk),.rst(rst),.sw_mode(1'b1),.key_next(1'b0),
        .aud_busy(1'b0),.preload_done(1'b1),.period_ms(16'd1000),.bank_valid(4'b1111),
        .meta0(32'h03200258),.meta1(32'h028001e0),.meta2(32'h03c002d0),.meta3(32'h03200258),
        .select_valid(1'b0),.select_bank(2'd0),.select_view(1'b0),
        .image_toggle(image_toggle_r),.image_command(image_command),.mode_audio(1'b0),
        .image_ack(image_ack),.image_locked(image_locked),.focus_gray(focus_gray),
        .image_cancel(),.theme_busy(theme_busy),
        .focus_toggle(focus_toggle),.focus_ack(focus_toggle),   // loopback ack
        .ack_toggle(ack_toggle),.request_toggle(request_toggle),.request_bank(request_bank),
        .request_meta(request_meta),.request_view(request_view),
        .confirm_stb(confirm_stb),.confirm_bank(confirm_bank),
        .ui_nav_tg(ui_nav_tg),.ui_ok_tg(ui_ok_tg),
        .auto_mode(auto_mode),.busy(busy),.last_period_ms(last_period_ms));
    initial begin
        repeat(4)@(posedge clk); rst=1;
        repeat(4)@(posedge clk); rst=0;
        repeat(20)@(posedge clk);
        // auto first choice -> bank0 fullscreen
        check(request_bank==2'd0 && !request_view,"startup bank0 fullscreen");
        send_cmd(3'd6); check(request_bank==2'd1,"RIGHT next 0->1");
        send_cmd(3'd5); check(request_bank==2'd0,"LEFT prev 1->0");
        send_cmd(3'd5); check(request_bank==2'd3,"LEFT wraps 0->3");
        send_cmd(3'd6); check(request_bank==2'd0,"RIGHT wraps 3->0");
        if(errors==0)$display("TB_PREVNEXT_PROBE ALL PASS");
        else $fatal(1,"TB_PREVNEXT_PROBE FAILED errors=%0d",errors);
        $finish;
    end
endmodule
