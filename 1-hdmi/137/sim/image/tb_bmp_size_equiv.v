`timescale 1ns/1ps
module tb_bmp_size_equiv;
    reg [31:0] size;
    integer i;
    wire old_ok = size>=360054 && size<=3139641 && ((size-32'd54)%3)==0;
    bmp_read dut(.clk(1'b0),.rst(1'b0));
    wire new_ok = dut.entry_ok;
    initial begin
        force dut.tbl_row_q = {size,32'd2,64'd0};
        for(i=0;i<=3139642;i=i+1) begin
            size=i; #1;
            if(old_ok !== new_ok) $fatal(1,"FAIL size=%0d",size);
        end
        size=32'hffffffff; #1;
        if(old_ok !== new_ok) $fatal(1,"FAIL maximum size");
        for(i=0;i<100000;i=i+1) begin
            size=$random; #1;
            if(old_ok !== new_ok) $fatal(1,"FAIL random size=%h",size);
        end
        $display("BMP_SIZE_EQUIV PASS");
        $finish;
    end
endmodule
