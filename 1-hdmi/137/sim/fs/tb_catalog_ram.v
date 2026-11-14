`timescale 1ns/1ps
module tb_catalog_ram;
  reg clk=0,rst=1,sealed=0,insert=0;
  always #10 clk=~clk;
  reg [3:0] wi=0;
  reg [127:0] data=0;
  reg [4:0] count=0,addr=0;
  wire [127:0] row;wire valid;
  fat32_catalog_ram dut(.clk(clk),.rst(rst),.sealed(sealed),.insert(insert),
    .insert_index(wi),.insert_row(data),.count(count),.addr(addr),.row(row),.valid(valid));
  integer i,j,epoch=0,checks=0;
  function [127:0] expected;
    input integer n,e;
    begin expected={32'hfedc0000+n+e*256,32'h76540000+n*17,
                     32'habc00000+n*31,32'h54305f49+n*256};end
  endfunction
  task fill;
    input integer total;
    begin
      sealed=0;count=0;
      for(i=0;i<total;i=i+1)begin
        @(negedge clk);wi=i;data=expected(i,epoch);insert=1;
        @(negedge clk);insert=0;count=i+1;
        repeat(31)@(negedge clk);
      end
      sealed=1;
    end
  endtask
  task check_row;
    input integer n;
    begin
      @(negedge clk);addr=n;
      #1;if(n>=count && valid)$fatal(1,"FAIL invalid catalog address");
      if(n<count)begin
        wait(valid);@(negedge clk);
        if(row!==expected(n,epoch))$fatal(1,"FAIL row=%0d got=%h",n,row);
        checks=checks+1;
      end else repeat(12)@(negedge clk);
    end
  endtask
  initial begin
    repeat(4)@(negedge clk);rst=0;
    fill(16);
    for(j=0;j<16;j=j+1)check_row(j);
    for(j=15;j>=0;j=j-1)check_row(j);
    check_row(16);check_row(31);
    // Change address while a four-word response is still being assembled.
    @(negedge clk);addr=2;
    repeat(3)@(negedge clk);addr=13;
    check_row(13);
    @(negedge clk);rst=1;sealed=0;
    repeat(3)@(negedge clk);rst=0;epoch=1;
    fill(3);
    check_row(2);check_row(1);check_row(0);check_row(3);check_row(15);
    if(checks!=36)$fatal(1,"FAIL missing checks");
    $display("CATALOG_RAM_PASS checks=36 stale=0 bounds=0");$finish;
  end
  initial begin #1000000;$fatal(1,"TIMEOUT catalog RAM");end
endmodule
