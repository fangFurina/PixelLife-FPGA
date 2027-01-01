`timescale 1ns/1ps
module tb_thumbnail_focus;
    reg clk=0,rst=1,frame_start=0,view=1,de=1;
    always #12.5 clk=~clk;
    reg [1:0] gray=0;
    reg [10:0] x=0,y=0;
    wire border,ack;
    reg req=0;
    thumbnail_focus dut(.clk(clk),.rst(rst),.frame_start(frame_start),
        .focus_gray(gray),.focus_toggle(req),.focus_ack(ack),.view(view),.de(de),.x(x),.y(y),.border(border));
    integer errors=0,pixels=0,borders=0,k,i,j,cell_id,lx,ly;
    reg expected;
    task latch_focus;input integer index;
        begin
            @(negedge clk);gray=(index>>1)^index;req=~req;
            repeat(4)@(negedge clk);
            frame_start=1;@(negedge clk);frame_start=0;
            if(ack!==req)begin errors=errors+1;$display("FAIL focus ACK");end
        end
    endtask
    task check;input c;
        begin if(c!==1'b1)begin
            if(errors<8)$display("FAIL focus=%d x=%d y=%d border=%b exp=%b",k,x,y,border,expected);
            errors=errors+1;
        end end
    endtask
    initial begin
        #100;@(negedge clk);rst=0;
        for(k=0;k<4;k=k+1)begin
            latch_focus(k);
            for(j=0;j<600;j=j+1)for(i=0;i<800;i=i+1)begin
                x=i;y=j;
                if(j==100 && i==123)gray=(((k+1)%4)>>1)^((k+1)%4);
                #1;
                cell_id=(j/300)*2+i/400;lx=i%400;ly=j%300;
                expected=cell_id==k && (lx<2 || lx>=398 || ly<2 || ly>=298);
                check(border===expected);
                pixels=pixels+1;if(border)borders=borders+1;
            end
        end
        view=0;x=0;y=0;#1;check(!border);
        view=1;de=0;#1;check(!border);
        de=1;x=800;#1;check(!border);
        x=0;y=600;#1;check(!border);
        check(borders==11136);
        $display("THUMB_FOCUS errors=%0d pixels=%0d borders=%0d",errors,pixels,borders);
        if(errors)$fatal(1,"FAIL focus");else $finish;
    end
endmodule
