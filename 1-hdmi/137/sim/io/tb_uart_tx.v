`timescale 1ns/1ps
/*********************************************************************
 * tb_uart_tx.v -- D02 S1 第一关: uart_tx 位引擎单元 TB
 *   用例: 空闲电平 / 五组字节往返(独立闭式接收模型) / 忙时请求被忽略
 *   期望模型不复用 RTL 语义(半位对齐 + 逐位采样)。
 *********************************************************************/
module tb_uart_tx;
    localparam integer CLK_HZ = 50_000_000;
    localparam integer BAUD   = 115_200;
    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;   // 434
    localparam integer BIT_NS = CLKS_PER_BIT * 20;     // 8680 ns

    reg        clk   = 1'b0;
    reg        rst_n = 1'b0;
    reg        start = 1'b0;
    reg [7:0]  data  = 8'd0;
    wire       tick, tx, busy, done;

    integer    errors = 0;
    integer    k;
    reg [7:0]  rxb;
    reg [7:0]  got;

    always #10 clk = ~clk;   // 20ns = 50MHz

    baud_tick #(.CLK_FREQ_HZ(CLK_HZ), .BAUD_RATE(BAUD)) u_bt (
        .clk(clk), .rst_n(rst_n), .tick(tick));

    uart_tx u_tx (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .start(start), .data(data), .tx(tx), .busy(busy), .done(done));

    // ---- 独立接收模型 ----
    task rx_byte;
        begin
            @(negedge tx);
            #(BIT_NS/2);
            if (tx !== 1'b0) begin errors = errors + 1; $display("FAIL start bit"); end
            for (k = 0; k < 8; k = k + 1) begin
                #(BIT_NS);
                rxb[k] = tx;
            end
            #(BIT_NS);
            if (tx !== 1'b1) begin errors = errors + 1; $display("FAIL stop bit"); end
        end
    endtask

    task send_check;
        input [7:0] b;
        begin
            @(posedge clk);
            data  <= b;
            start <= 1'b1;
            @(posedge clk);
            start <= 1'b0;
            rx_byte;
            got = rxb;
            if (got !== b) begin
                errors = errors + 1;
                $display("FAIL byte sent=%02x recv=%02x", b, got);
            end else begin
                $display("OK   byte %02x", b);
            end
            wait (done === 1'b1);
            @(posedge clk);
        end
    endtask

    task busy_ignore_test;
        begin
            @(posedge clk);
            data  <= 8'hA5;
            start <= 1'b1;
            @(posedge clk);
            start <= 1'b0;
            wait (busy === 1'b1);
            @(posedge clk);
            start <= 1'b1;          // 忙时请求(应被忽略)
            @(posedge clk);
            start <= 1'b0;
            rx_byte;
            if (rxb !== 8'hA5) begin
                errors = errors + 1;
                $display("FAIL busy frame recv=%02x", rxb);
            end
            #(BIT_NS * 20);
            if (tx !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL second frame started (drop-new violated)");
            end else begin
                $display("OK   busy drop-new");
            end
        end
    endtask

    initial begin
        $display("=== tb_uart_tx start (CLKS_PER_BIT=%0d) ===", CLKS_PER_BIT);
        rst_n = 1'b0;
        #200;
        rst_n = 1'b1;
        #(BIT_NS * 2);

        if (tx !== 1'b1) begin errors = errors + 1; $display("FAIL idle tx != 1"); end
        else $display("OK   idle tx = 1");

        send_check(8'h00);
        send_check(8'h55);
        send_check(8'hAA);
        send_check(8'hFF);
        send_check(8'h41);
        busy_ignore_test;

        if (errors == 0) $display("TEST_PASS tb_uart_tx all_checks");
        else             $display("TEST_FAIL tb_uart_tx errors=%0d", errors);
        $finish;
    end
endmodule
