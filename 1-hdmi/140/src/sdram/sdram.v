`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: anlgoic
// Author: 	xg 
// description:  top module
//////////////////////////////////////////////////////////////////////////////////

`define DEBUG

`include "./src/sdram/enc_file/global_def.v"

module sdram(
    `ifdef SIMULATION
	output					SDRAM_CLK,
	output					SDR_CKE,
	output					SDR_RAS,
	output					SDR_CAS,
	output					SDR_WE,
	output	[`BA_WIDTH-1:0]	SDR_BA,
	output	[`ROW_WIDTH-1:0]SDR_ADDR,
	output	[`DM_WIDTH-1:0]	SDR_DM,
	inout	[`DATA_WIDTH-1:0]	SDR_DQ,	
	`endif
    input   					Clk,
    input						Clk_sft,
    input						Rst,
    
    output 						Sdr_init_done,
    output						Sdr_init_ref_vld,
    output						Sdr_busy,
    
    input						App_wr_en,
	input [`ADDR_WIDTH-1:0]		App_wr_addr,  	
	input [`DM_WIDTH-1:0]		App_wr_dm,
	input [`DATA_WIDTH-1:0]		App_wr_din,	//synthesis keep
    
    input 						App_rd_en,
	input [`ADDR_WIDTH-1:0]		App_rd_addr,
	output 						Sdr_rd_en,
	output [`DATA_WIDTH-1:0]	Sdr_rd_dout	//synthesis keep
    
    
    
);
`ifndef SIMULATION
wire  			SDRAM_CLK;
wire 			SDR_RAS;
wire  			SDR_CAS;
wire  			SDR_WE;
wire  [`BA_WIDTH-1:0]	SDR_BA; 
wire  [`ROW_WIDTH-1:0]	SDR_ADDR;
wire  [`DATA_WIDTH-1:0]	SDR_DQ ;
wire  [`DM_WIDTH-1:0]	SDR_DM; 
`endif

// Refresh is scheduled at the application boundary. Stop NEW frame bursts,
// drain the current (at most 256-word) burst, then pulse the vendor refresh
// interface once. Do not interrupt accepted read/write words mid-burst.
wire controller_busy;
reg [10:0] refresh_tick;
reg [4:0] quiet_count;
reg [1:0] refresh_state;
reg app_refresh;
localparam [1:0] REF_IDLE=0, REF_DRAIN=1, REF_WAIT=2, REF_ACTIVE=3;
// 1953 * 8ns = 15.624us. 2048 rows take about 32ms, leaving retention
// headroom for burst drain and controller command latency.
always @(posedge Clk) begin
    if (Rst || !Sdr_init_done) begin
        refresh_tick <= 0;
        quiet_count <= 0;
        refresh_state <= REF_IDLE;
        app_refresh <= 0;
    end else begin
        app_refresh <= 0;
        if (refresh_tick == 11'd1952) refresh_tick <= 0;
        else refresh_tick <= refresh_tick + 1'b1;
        if (App_rd_en || App_wr_en) quiet_count <= 0;
        else if (quiet_count != 5'd31) quiet_count <= quiet_count + 1'b1;
        case (refresh_state)
            REF_IDLE: if (refresh_tick == 11'd1952) refresh_state <= REF_DRAIN;
            REF_DRAIN: if (quiet_count >= 5'd16 && !App_rd_en && !App_wr_en &&
                          !controller_busy && !Sdr_init_ref_vld) begin
                app_refresh <= 1;
                refresh_state <= REF_WAIT;
            end
            REF_WAIT: if (Sdr_init_ref_vld) refresh_state <= REF_ACTIVE;
            REF_ACTIVE: if (!Sdr_init_ref_vld) refresh_state <= REF_IDLE;
            default: refresh_state <= REF_IDLE;
        endcase
    end
end
assign Sdr_busy = controller_busy || (refresh_state != REF_IDLE);

sdr_as_ram  #( .self_refresh_open(1'b0))
	u2_ram( 
		.Sdr_clk(Clk),
		.Sdr_clk_sft(Clk_sft),
		.Rst(Rst),
			  			  
		.Sdr_init_done(Sdr_init_done),
		.Sdr_init_ref_vld(Sdr_init_ref_vld),
		.Sdr_busy(controller_busy),
		
		.App_ref_req(app_refresh),
		
        .App_wr_en(App_wr_en), 
        .App_wr_addr(App_wr_addr),  	
		.App_wr_dm(App_wr_dm),
		.App_wr_din(App_wr_din),

		.App_rd_en(App_rd_en),
		.App_rd_addr(App_rd_addr),
		.Sdr_rd_en	(Sdr_rd_en),
		.Sdr_rd_dout(Sdr_rd_dout),
	
		.SDRAM_CLK(SDRAM_CLK),
		.SDR_RAS(SDR_RAS),
		.SDR_CAS(SDR_CAS),
		.SDR_WE(SDR_WE),
		.SDR_BA(SDR_BA),
		.SDR_ADDR(SDR_ADDR),
		.SDR_DM(SDR_DM),
		.SDR_DQ(SDR_DQ)	
	);


assign SDR_CKE=1'b1;

//`ifndef SIMULATION
	EG_PHY_SDRAM_2M_32 sdram(
		.clk(SDRAM_CLK),
		.ras_n(SDR_RAS),
		.cas_n(SDR_CAS),
		.we_n(SDR_WE),
		.addr(SDR_ADDR[10:0]),
		.ba(SDR_BA),
		.dq(SDR_DQ),
		.cs_n(1'b0),
		.dm0(SDR_DM[0]),
		.dm1(SDR_DM[1]),
		.dm2(SDR_DM[2]),
		.dm3(SDR_DM[3]),
		.cke(1'b1)
		);
//`endif

endmodule 
