`timescale 1ns/1ps
module tb_video_delay_equivalence;
    reg clk=0,rst=1;
    always #12.5 clk=~clk;
    reg [31:0] random_word=32'hcdef1234;
    wire [71:0] reference_value,ram_value;
    video_delay reference(
        .video_clk(clk),.rst(rst),.read_en(reference_value[71]),
        .read_hpos(reference_value[70:60]),.read_vpos(reference_value[59:49]),
        .read_data(random_word[23:0]),.hs(random_word[0]),.vs(random_word[1]),
        .de(random_word[2]),.img_active(random_word[3]),
        .hpos(random_word[14:4]),.vpos(random_word[25:15]),
        .hs_r(reference_value[48]),.vs_r(reference_value[47]),.de_r(reference_value[46]),
        .hpos_r(reference_value[45:35]),.vpos_r(reference_value[34:24]),
        .vout_data(reference_value[23:0]));
    video_delay_bram proposed(
        .video_clk(clk),.rst(rst),.read_en(ram_value[71]),
        .read_hpos(ram_value[70:60]),.read_vpos(ram_value[59:49]),
        .read_data(random_word[23:0]),.hs(random_word[0]),.vs(random_word[1]),
        .de(random_word[2]),.img_active(random_word[3]),
        .hpos(random_word[14:4]),.vpos(random_word[25:15]),
        .hs_r(ram_value[48]),.vs_r(ram_value[47]),.de_r(ram_value[46]),
        .hpos_r(ram_value[45:35]),.vpos_r(ram_value[34:24]),
        .vout_data(ram_value[23:0]));
    integer errors=0,cycles=0,i,resets=0;
    task compare;
        begin
            if(reference_value!==ram_value)begin
                if(errors<8)$display("FAIL ref=%h ram=%h rst=%b t=%0t",reference_value,ram_value,rst,$time);
                errors=errors+1;
            end
        end
    endtask
    always @(negedge clk)
        random_word={random_word[30:0],random_word[31]^random_word[21]^random_word[1]^random_word[0]};
    always @(posedge clk)begin #1;compare;cycles=cycles+1;end
    initial begin
        repeat(3)@(negedge clk);rst=0;
        for(i=0;i<200000;i=i+1)begin
            @(negedge clk);
            if(i%997==0 || i%4093==0)begin
                #3;rst=1;#1;compare;#33;rst=0;resets=resets+1;
            end
        end
        @(negedge clk);
        $display("POSITION_DELAY_EQ errors=%0d cycles=%0d resets=%0d",errors,cycles,resets);
        if(errors)$fatal(1,"FAIL position equivalence");else $finish;
    end
endmodule
