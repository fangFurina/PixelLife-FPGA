module video_delay
#(
	parameter DATA_WIDTH = 24                       // Video data one clock data width
)
(
	input                       video_clk,          // Video pixel clock
	input                       rst,
	output                      read_en,            // Read data enable
    output [10:0]               read_hpos,
    output [10:0]               read_vpos,
	input[DATA_WIDTH - 1:0]     read_data,          // Read data
	input                      hs,                 // horizontal synchronization
	input                      vs,                 // vertical synchronization
	input                      de,                 // video valid
	input                      img_active,          // 640x480 image window
	input[10:0]                hpos,                // horizontal pos (HDMI data island)
	input[10:0]                vpos,                // vertical pos

	output                      hs_r,                 // horizontal synchronization
	output                      vs_r,                 // vertical synchronization
	output                      de_r,                 // video valid
	output[10:0]               hpos_r,              // hpos delayed 20 cycles (aligned with hs_r)
	output[10:0]               vpos_r,              // vpos delayed 20 cycles
	output[DATA_WIDTH - 1:0]    vout_data,           // video data
	// 82-a1: one-cycle-early coordinate/enable for the 2-cycle index->palette
	// read chain. The coordinate RAM is now read at pointer-17; a registered
	// copy preserves the historical tap-18 stream bit-exactly.
	output                      early_en,
	output[10:0]               early_hpos,
	output[10:0]               early_vpos

);
reg [20:0] hs_d;
reg [20:0] vs_d;
reg [20:0] de_d;
reg [20:0] img_d;
// Store the coordinate delay in RAM, preserving taps 18 and 20 exactly.
// The first 19 clocks after reset are masked, so old RAM contents stay hidden.
(* ram_style = "bram" *) reg [21:0] positions[0:31];
reg [4:0] pointer,filled;
wire [4:0] read_pointer = pointer - 5'd17;
reg [21:0] position_q,position_19,position_20;
wire [21:0] position_e = filled>=5'd18 ? position_q : 22'd0;
reg [21:0] position_18_r;
wire [21:0] position_18 = filled==5'd19 ? position_18_r : 22'd0;
reg[DATA_WIDTH - 1:0]  vout_data_r;

assign early_en   = de_d[17] & img_d[17];
assign early_hpos = position_e[21:11];
assign early_vpos = position_e[10:0];
assign read_en = de_d[18] & img_d[18];   // pop only inside the 640x480 image window
assign read_hpos = position_18[21:11];
assign read_vpos = position_18[10:0];
assign hs_r = hs_d[20];
assign vs_r = vs_d[20];
assign de_r = de_d[20];
assign hpos_r = position_20[21:11];
assign vpos_r = position_20[10:0];
assign vout_data = vout_data_r;
always @(posedge video_clk)
    if(!rst)positions[pointer]<={hpos,vpos};
always @(posedge video_clk)
    position_q<=positions[read_pointer];
always@(posedge video_clk or posedge rst)
begin
	if(rst == 1'b1)
		vout_data_r <= {DATA_WIDTH{1'b0}};
	else if(de_d[19] & img_d[19])
		vout_data_r <= read_data;
	else
		vout_data_r <= {DATA_WIDTH{1'b0}};
end
always @(posedge video_clk or posedge rst)begin
	if(rst)begin
    	hs_d <= 21'b0;
        vs_d <= 21'b0;
        de_d <= 21'b0;
        img_d <= 21'b0;
        pointer<=0;filled<=0;position_19<=0;position_20<=0;
        position_18_r<=0;
    end
	else begin

    	hs_d <= {hs_d[19:0],hs};
        vs_d <= {vs_d[19:0],vs};
        de_d <= {de_d[19:0],de};
        img_d <= {img_d[19:0],img_active};
        pointer<=pointer+1'b1;
        if(filled!=5'd19)filled<=filled+1'b1;
        position_18_r<=position_e;position_19<=position_18;position_20<=position_19;
    end
end
endmodule
