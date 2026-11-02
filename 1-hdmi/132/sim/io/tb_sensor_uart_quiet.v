`timescale 1ns/1ps
module tb_sensor_uart_quiet;
 reg clk=0,rst_n=0,done=0;always #10 clk=~clk;
 reg [7:0] faults=0;reg [15:0] noise=0;wire start;wire [7:0] data;
 uart_status_reporter #(.MINIMAL_DIAGNOSTICS(1),.AMBIENT_STATUS(0),.ALS_TELEMETRY(0),.TH_TELEMETRY(0),.BOOT_CLKS(7),.BIT_ID(32'h30A0_0001)) dut(
 .clk(clk),.rst_n(rst_n),.tx_busy(1'b0),.tx_done(done),.tx_start(start),.tx_data(data),.ev_code(faults),
 .th_sample(1'b1),.th_valid(1'b1),.th_negative(1'b0),.th_temp_bcd(noise),.th_hum_bcd(~noise),.th_raw_t(noise),.th_raw_h(~noise),.th_error(4'd0),
 .ambient_sample(1'b1),.ambient_status_auto(1'b1),.ambient_status_valid(1'b1),.ambient_status_level(4'd9),.ambient_raw(noise),.ambient_filtered(~noise),.ambient_target(4'd9));
 always @(negedge clk)noise=noise+1'b1;
 reg [8*29-1:0] boot={"30_a0_01 boot, bit=30A00001",8'h0D,8'h0A};
 reg [8*8-1:0] errorline={"ERR=01",8'h0D,8'h0A};integer i;
 task receive;input integer n;input integer is_boot;
 begin for(i=0;i<n;i=i+1)begin
  wait(start);#1;
  if(data!==(is_boot?boot[(28-i)*8+:8]:errorline[(7-i)*8+:8]))$fatal(1,"unexpected byte index=%0d data=%h",i,data);
  @(negedge clk);repeat(3)@(negedge clk);done=1;@(negedge clk);done=0;
 end end endtask
 task silent;integer n;begin for(n=0;n<1000;n=n+1)begin @(posedge clk);#1;if(start)$fatal(1,"sensor telemetry leaked while disabled");end end endtask
 initial begin repeat(4)@(negedge clk);rst_n=1;receive(29,1);silent;
  @(negedge clk);faults=1;receive(8,0);silent;
  $display("SENSOR_UART_QUIET_PASS sensor_samples_continuous banner_identity_and_sticky_error_preserved");$finish;
 end
 initial begin #1000000;$fatal(1,"quiet UART timeout");end
endmodule
