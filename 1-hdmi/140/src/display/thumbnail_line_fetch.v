`timescale 1ns/1ps
// The caller owns two 1024-word line pages. Hold the request descriptor
// until done_toggle matches request_toggle; never write the displayed page.
module thumbnail_line_fetch #(
    parameter SHARED_READER = 0
) (
    input wire mem_clk, input wire mem_rst,
    input wire controller_ready, input wire refresh_active,
    input wire controller_busy, input wire write_busy,
    output wire app_rd_en, output wire [20:0] app_rd_addr,
    output wire rd_busy,
    input wire rd_valid, input wire [31:0] rd_data,
    input wire request_toggle,
    input wire [9:0] request_y,
    input wire request_page,
    input wire [3:0] request_valid,
    output reg done_toggle,
    output wire busy,
    output reg bad_request,
    output wire cache_we,
    output wire [10:0] cache_addr,
    output wire [23:0] cache_data,
    input wire shared_ack, input wire shared_finish,
    output wire shared_req, output wire [20:0] shared_addr
);
    localparam [3:0] IDLE=0, SETTLE=1, SETUP=2, START=3,
                     RECEIVE=4, BLANK=5, NEXT_HALF=6, DONE=7, OFFSET=8;
    reg [3:0] state;
    reg req_s1, req_s2, accepted;
    reg [9:0] y_s1, y_s2;
    reg page_s1, page_s2, page;
    reg [3:0] valid_s1, valid_s2, valid_mask;
    reg [1:0] bank;
    reg [20:0] base_addr;
    reg right_half;
    reg [10:0] received;
    reg [9:0] write_column;
    reg [7:0] prefix;
    reg req;
    reg finished;
    wire ack, finish, unused_clear;
    // For bottom rows: 960000 + (y-300)*1600 == y*1600 + 480000.
    // Register the product before the bank offset; both offsets share one adder.
    wire [20:0] row_offset = {11'd0,y_s2} * 21'd1600;
    // Prefix is 0/64/128/192 words. Unsigned underflow before the prefix
    // produces values >=1856, so only the requested 800-word ROI is accepted.
    wire [10:0] sample_index = received - {3'd0,prefix};
    assign busy = state != IDLE;
    assign cache_we = (state == RECEIVE && rd_valid &&
                       sample_index < 11'd800 && !sample_index[0]) || state == BLANK;
    assign cache_addr = {page,write_column};
    assign cache_data = state == BLANK ? 24'd0 : rd_data[31:8];
    assign shared_req = req;
    assign shared_addr = base_addr;

    // Existing controller preserves burst size, write arbitration and tail gap.
    // No FIFO is used on this memory-clock capture path: every return is consumed.
    generate if (!SHARED_READER) begin: local_reader
    frame_fifo_read #(.BURST_SIZE(256)) u_reader (
        .rst(mem_rst),.mem_clk(mem_clk),.Sdr_init_done(controller_ready),
        .Sdr_init_ref_vld(refresh_active),.Sdr_busy(controller_busy),
        .Sdr_rd_en(rd_valid),.App_wr_busy(write_busy),.O_rd_busy(rd_busy),
        .App_rd_en(app_rd_en),.App_rd_addr(app_rd_addr),
        .read_req(req),.read_req_ack(ack),.read_finish(finish),
        .read_addr_0(base_addr),.read_addr_1(base_addr),
        .read_addr_2(base_addr),.read_addr_3(base_addr),
        .read_addr_index(2'd0),.read_len(21'd1024),
        .fifo_aclr(unused_clear),.wrusedw(10'd0)
    );
    end else begin: shared_reader
        assign ack = shared_ack;
        assign finish = shared_finish;
        assign unused_clear = 1'b0;
        assign app_rd_en = 1'b0;
        assign app_rd_addr = 21'd0;
        assign rd_busy = 1'b0;
    end endgenerate
    always @(posedge mem_clk or posedge mem_rst) begin
        if (mem_rst) begin
            req_s1<=0;req_s2<=0;y_s1<=0;y_s2<=0;
            page_s1<=0;page_s2<=0;valid_s1<=0;valid_s2<=0;
        end else begin
            req_s1<=request_toggle;req_s2<=req_s1;
            y_s1<=request_y;y_s2<=y_s1;
            page_s1<=request_page;page_s2<=page_s1;
            valid_s1<=request_valid;valid_s2<=valid_s1;
        end
    end
    always @(posedge mem_clk or posedge mem_rst) begin
        if (mem_rst) begin
            state<=IDLE;accepted<=0;done_toggle<=0;bad_request<=0;
            page<=0;valid_mask<=0;bank<=0;base_addr<=0;right_half<=0;
            received<=0;write_column<=0;prefix<=0;req<=0;finished<=0;
        end else begin
            if(cache_we)write_column<=write_column+1'b1;
            case (state)
                IDLE: if (req_s2 != accepted) begin
                    accepted<=req_s2;state<=SETTLE;
                end
                SETTLE: begin
                    page<=page_s2;valid_mask<=valid_s2;right_half<=0;
                    bank<=y_s2>=10'd300 ? 2'd2 : 2'd0;
                    base_addr<={row_offset[20:8],8'd0};
                    prefix<=row_offset[7:0];write_column<=0;
                    if (y_s2>=10'd600) begin bad_request<=1;state<=DONE;end
                    else state<=OFFSET;
                end
                OFFSET: begin
                    if(bank[1])base_addr<=base_addr+21'd480000;
                    state<=SETUP;
                end
                SETUP: begin
                    received<=0;finished<=0;
                    if (valid_mask[bank]) begin req<=1;state<=START;end
                    else state<=BLANK;
                end
                START: if (ack) begin req<=0;state<=RECEIVE;end
                RECEIVE: begin
                    if (finish) finished<=1;
                    if (rd_valid) received<=received+1'b1;
                    if (received==11'd1024 && (finished || finish)) state<=NEXT_HALF;
                end
                BLANK: begin
                    if (write_column==(right_half ? 10'd799 : 10'd399)) state<=NEXT_HALF;
                end
                NEXT_HALF: begin
                    if (right_half) state<=DONE;
                    else begin
                        right_half<=1;bank<=bank+1'b1;
                        base_addr<=base_addr+21'd480000;state<=SETUP;
                    end
                end
                DONE: begin done_toggle<=accepted;state<=IDLE;end
                default: begin req<=0;state<=IDLE;end
            endcase
        end
    end
endmodule

// Pixel-domain line ownership. Prefill line zero in vertical blank, then
// request line y+1 while line y is displayed. A missed deadline blanks the
// rest of that frame; an outstanding transaction is drained, never cancelled.
module thumbnail_video (
    input wire mem_clk, input wire mem_rst,
    input wire pix_clk, input wire pix_rst,
    input wire enable, input wire frame_start,
    input wire de, input wire [10:0] hpos, input wire [10:0] vpos,
    input wire read_en, input wire [10:0] read_hpos, input wire [10:0] read_vpos,
    input wire [3:0] bank_valid,
    input wire grant_mem,
    input wire shared_ack, input wire shared_finish,
    input wire rd_valid, input wire [31:0] rd_data,
    output wire shared_req, output wire [20:0] shared_addr,
    output wire fetch_busy, output wire grant_pix,
    output reg primed, output reg underflow,
    output wire [23:0] rgb
);
    reg grant_s1,grant_s2,done_s1,done_s2,done_seen;
    reg [3:0] valid_s1,valid_s2,frame_valid;
    reg request_toggle,request_page;
    reg [9:0] request_y;
    reg ready0,ready1,armed,frame_failed,line_good,pixel_good;
    reg [9:0] tag0,tag1;
    wire done_toggle;
    wire pending = request_toggle != done_s2;
    wire row_ready = vpos[0] ? (ready1 && tag1==vpos[9:0]) :
                                         (ready0 && tag0==vpos[9:0]);
    wire cache_we;
    wire [10:0] cache_addr;
    wire [23:0] cache_data,cache_rgb;
    assign grant_pix = grant_s2;
    assign rgb = pixel_good ? cache_rgb : 24'd0;
    thumbnail_line_fetch #(.SHARED_READER(1)) fetch(
        .mem_clk(mem_clk),.mem_rst(mem_rst),.controller_ready(1'b0),
        .refresh_active(1'b0),.controller_busy(1'b0),.write_busy(1'b0),
        .app_rd_en(),.app_rd_addr(),.rd_busy(),
        .rd_valid(rd_valid),.rd_data(rd_data),
        .request_toggle(request_toggle),.request_y(request_y),
        .request_page(request_page),.request_valid(frame_valid),
        .done_toggle(done_toggle),.busy(fetch_busy),.bad_request(),
        .cache_we(cache_we),.cache_addr(cache_addr),.cache_data(cache_data),
        .shared_ack(shared_ack),.shared_finish(shared_finish),
        .shared_req(shared_req),.shared_addr(shared_addr));
    thumbnail_line_cache cache(.mem_clk(mem_clk),.we(cache_we),
        .waddr(cache_addr),.wdata(cache_data),.pix_clk(pix_clk),
        .raddr({read_vpos[0],read_hpos[9:0]}),.rgb(cache_rgb));
    always @(posedge pix_clk or posedge pix_rst) begin
        if(pix_rst)begin
            grant_s1<=0;grant_s2<=0;done_s1<=0;done_s2<=0;done_seen<=0;
            valid_s1<=0;valid_s2<=0;frame_valid<=0;
            request_toggle<=0;request_page<=0;request_y<=0;
            ready0<=0;ready1<=0;tag0<=0;tag1<=0;
            armed<=0;frame_failed<=0;line_good<=0;pixel_good<=0;
            primed<=0;underflow<=0;
        end else begin
            grant_s1<=grant_mem;grant_s2<=grant_s1;
            done_s1<=done_toggle;done_s2<=done_s1;done_seen<=done_s2;
            valid_s1<=bank_valid;valid_s2<=valid_s1;
            pixel_good<=read_en && enable && armed && !frame_failed && line_good;
            if(done_s2!=done_seen && armed && !frame_failed)begin
                if(request_page)begin ready1<=1;tag1<=request_y;end
                else begin ready0<=1;tag0<=request_y;end
                if(request_y==0)primed<=1;
            end
            if(!enable)begin
                armed<=0;ready0<=0;ready1<=0;line_good<=0;primed<=0;
            end else if(frame_start)begin
                ready0<=0;ready1<=0;primed<=0;line_good<=0;
                armed<=grant_s2 && !pending;
                frame_failed<=0;
                if(grant_s2 && !pending)begin
                    frame_valid<=valid_s2;
                    request_y<=0;request_page<=0;
                    request_toggle<=~request_toggle;
                end
            end else if(de && hpos==0 && armed && !frame_failed)begin
                line_good<=row_ready;
                if(!row_ready || pending)begin
                    frame_failed<=1;underflow<=1;line_good<=0;
                end else if(vpos<11'd599)begin
                    request_y<=vpos[9:0]+1'b1;
                    request_page<=!vpos[0];
                    request_toggle<=~request_toggle;
                    if(vpos[0])ready0<=0;else ready1<=0;
                end
            end
        end
    end
endmodule

// One cycle synchronous read latency. RAM contents are gated by line ownership,
// never reset, to preserve block-RAM inference.
module thumbnail_line_cache (
    input wire mem_clk,
    input wire we, input wire [10:0] waddr, input wire [23:0] wdata,
    input wire pix_clk,
    input wire [10:0] raddr, output reg [23:0] rgb
);
    (* ram_style = "bram" *) reg [23:0] ram [0:2047];
    always @(posedge mem_clk)
        if (we) ram[waddr] <= wdata;
    always @(posedge pix_clk)
        rgb <= ram[raddr];
endmodule

// 78: focus_gray is a HELD PAYLOAD, not independently synchronized Gray bits.
// Directional jumps can change both bits. Request/ACK guarantees atomicity.
// ACK only after vertical-blank commit, even when the grid is currently hidden.
module thumbnail_focus #(parameter THREE_MENU=0,parameter CARD_FOCUS=0) (
    input wire clk, input wire rst, input wire frame_start,
    input wire [1:0] focus_gray,
    input wire focus_toggle,output reg focus_ack,
    input wire view, input wire de,
    input wire [10:0] x, input wire [10:0] y,
    output wire border,
    output wire [1:0] focus_index
);
    reg [1:0] gray_s1,gray_s2,focus_frame;
    reg req_s1,req_s2,req_s3;
    // Exact active-area boundary values avoid long magnitude comparators.
    // x = 0/399/400/799, y = 0/299/300/599 (last two rows in each half).
    wire x_half = x[10:4] >= 7'd25;
    wire y_half = y[9:1] >= 9'd150;
    wire edge_x = (x[10:1] == 10'd0) ||
                  (x[10:1] == 10'd199) || (x[10:1] == 10'd200) ||
                  (x[10:1] == 10'd399);
    wire edge_y = (y[9:1] == 9'd0) ||
                  (y[9:1] == 9'd149) || (y[9:1] == 9'd150) ||
                  (y[9:1] == 9'd299);
    assign focus_index=focus_frame;
    wire [10:0] frame_x = focus_frame==0 ? 11'd20 :
                         focus_frame==1 ? 11'd276 : 11'd532;
    wire menu_box = x>=frame_x && x<frame_x+11'd248 && y>=11'd206 && y<(CARD_FOCUS ? 11'd444:11'd394);
    wire menu_edge = x<frame_x+(CARD_FOCUS ? 11'd2:11'd3) || x>=frame_x+(CARD_FOCUS ? 11'd246:11'd245) || y<(CARD_FOCUS ? 11'd208:11'd209) || y>=(CARD_FOCUS ? 11'd442:11'd391);
    assign border = view && de && (THREE_MENU ?
        (focus_frame<3 && menu_box && menu_edge) :
        (x<11'd800 && y<11'd600 && {y_half,x_half}==focus_frame && (edge_x || edge_y)));
    always @(posedge clk or posedge rst)begin
        if(rst)begin
            gray_s1<=0;gray_s2<=0;focus_frame<=0;
            req_s1<=0;req_s2<=0;req_s3<=0;focus_ack<=0;
        end
        else begin
            gray_s1<=focus_gray;gray_s2<=gray_s1;
            req_s1<=focus_toggle;req_s2<=req_s1;req_s3<=req_s2;
            if(frame_start && req_s3!=focus_ack)begin
                focus_frame<={gray_s2[1],gray_s2[1]^gray_s2[0]};
                focus_ack<=req_s3;
            end
        end
    end
endmodule
// 80-a1: exact 800x600 -> 240x180 nearest-neighbour thumbnails.
// Eight row pages absorb the three-bank read cost. Prefill starts in vertical
// blank; only rows 210..389 consume pages. The shared SDRAM bridge is unchanged.
module three_menu_video #(parameter SCALED_MENU=0) (
    input wire mem_clk,mem_rst,pix_clk,pix_rst,
    input wire enable,frame_start,de,
    input wire [1:0] focus,
    input wire [10:0] hpos,vpos,
    input wire read_en,input wire [10:0] read_hpos,read_vpos,
    input wire [3:0] bank_valid,
    input wire [1:0] menu_bank0,menu_bank1,menu_bank2,
    input wire grant_mem,shared_ack,shared_finish,rd_valid,
    input wire [31:0] rd_data,
    output wire shared_req,output wire [20:0] shared_addr,
    output wire fetch_busy,grant_pix,
    output reg primed,underflow,output wire [23:0] rgb,
    // 82-a1: the three physical caches moved into scene_caches so the night
    // engine shares the same blocks. Same signal names as the former internal
    // wires (cache_we/cache_tile/cache_addr/cache_data keep testbench refs).
    output wire cache_we,output wire [1:0] cache_tile,output wire [10:0] cache_addr,
    output wire [23:0] cache_data,output wire [10:0] cache_raddr,
    input wire [23:0] cache_q0,cache_q1,cache_q2
);
    reg grant_s1,grant_s2,done_s1,done_s2,done_seen;
    reg [3:0] valid_s1,valid_s2,frame_valid;
    reg [1:0] b0s1,b0s2,b1s1,b1s2,b2s1,b2s2,fb0,fb1,fb2;
    reg request_toggle,armed,failed,line_good;
    reg [7:0] next_row,request_row;
    reg [7:0] ready_pages;
    wire done_toggle;
    wire pending=request_toggle!=done_s2;
    localparam [7:0] ROWS=SCALED_MENU ? 8'd202:8'd180;
    localparam [10:0] FIRST_ROW=SCALED_MENU ? 11'd196:11'd210;
    wire in_line=vpos>=FIRST_ROW && vpos<FIRST_ROW+ROWS;
    wire [7:0] display_row=vpos-FIRST_ROW;
    wire [7:0] lookup_row=read_vpos-FIRST_ROW;
    wire [1:0] old_tile=read_hpos>=536 ? 2'd2 : read_hpos>=280 ? 2'd1 : 2'd0;
    wire [10:0] old_x=read_hpos-(old_tile==0 ? 11'd24:old_tile==1 ? 11'd280:11'd536);
    wire [1:0] new_tile;
    wire [9:0] local_x;
    wire is_focus,show_image;
    generate if(SCALED_MENU) begin : scaled
        menu_card_layout layout(.x(read_hpos),.y(read_vpos),.focus(focus),.tile(new_tile),
            .local_x(local_x),.selected(is_focus),.image(show_image),.plate(),.rim());
    end else begin : fixed_layout
        assign {new_tile,local_x,is_focus,show_image}=14'd0;
    end endgenerate
    wire [1:0] tile=SCALED_MENU ? new_tile:old_tile;
    wire [7:0] image_x=local_x[7:0]-8'd4;
    wire [7:0] scaled_x=image_x+(image_x>>5)+(image_x>>6);
    // The focused card spans 270 source-mapped columns, so keep its ninth bit.
    wire [8:0] wide_x=local_x[8:0]-9'd4;
    wire [8:0] wide_scaled=wide_x-(wide_x>>3)+(wide_x>>6);
    wire [7:0] sample_x=SCALED_MENU ? (is_focus ? (wide_x==9'd269 ? 8'd239:wide_scaled[7:0]):scaled_x):old_x[7:0];
    wire in_image=SCALED_MENU ? show_image:(read_vpos>=210 && read_vpos<390 && old_x<240);
    wire [23:0] rgb0,rgb1,rgb2;
    assign cache_raddr={lookup_row[2:0],sample_x};
    assign rgb0=cache_q0;assign rgb1=cache_q1;assign rgb2=cache_q2;
    reg pixel_good; reg [1:0] tile_p1;
    assign grant_pix=grant_s2;
    assign rgb=pixel_good ? (tile_p1==0 ? rgb0 : tile_p1==1 ? rgb1 : rgb2) : 24'h101318;
    three_menu_fetch #(.SCALED_MENU(SCALED_MENU)) fetch(.clk(mem_clk),.rst(mem_rst),
        .request_toggle(request_toggle),.request_row(request_row),.focus(focus),
        .valid_mask(frame_valid),.bank0(fb0),.bank1(fb1),.bank2(fb2),
        .done_toggle(done_toggle),.busy(fetch_busy),
        .shared_req(shared_req),.shared_addr(shared_addr),
        .shared_ack(shared_ack),.shared_finish(shared_finish),
        .rd_valid(rd_valid),.rd_data(rd_data),
        .cache_we(cache_we),.cache_tile(cache_tile),.cache_addr(cache_addr),.cache_data(cache_data));
    always @(posedge pix_clk or posedge pix_rst) begin
        if(pix_rst) begin
            grant_s1<=0;grant_s2<=0;done_s1<=0;done_s2<=0;done_seen<=0;
            valid_s1<=0;valid_s2<=0;frame_valid<=0;
            b0s1<=0;b0s2<=0;b1s1<=0;b1s2<=0;b2s1<=0;b2s2<=0;fb0<=0;fb1<=0;fb2<=0;
            request_toggle<=0;request_row<=0;next_row<=0;ready_pages<=0;
            armed<=0;failed<=0;line_good<=0;pixel_good<=0;tile_p1<=0;primed<=0;underflow<=0;
        end else begin
            grant_s1<=grant_mem;grant_s2<=grant_s1;
            done_s1<=done_toggle;done_s2<=done_s1;done_seen<=done_s2;
            valid_s1<=bank_valid;valid_s2<=valid_s1;
            b0s1<=menu_bank0;b0s2<=b0s1;b1s1<=menu_bank1;b1s2<=b1s1;b2s1<=menu_bank2;b2s2<=b2s1;
            tile_p1<=tile;
            pixel_good<=enable && armed && !failed && line_good && read_en && in_image;
            if(!enable) begin armed<=0;primed<=0;line_good<=0;ready_pages<=0;end
            else if(frame_start) begin
                ready_pages<=0;line_good<=0;primed<=0;failed<=0;
                armed<=grant_s2 && !pending;
                next_row<=0;
                frame_valid<=valid_s2;fb0<=b0s2;fb1<=b1s2;fb2<=b2s2;
            end else if(armed && !failed) begin
                if(done_s2!=done_seen) begin
                    ready_pages[request_row[2:0]]<=1;
                    if(request_row==0)primed<=1;
                end
                if(!pending && next_row<ROWS && !ready_pages[next_row[2:0]] &&
                   !(done_s2!=done_seen && request_row[2:0]==next_row[2:0])) begin
                    request_row<=next_row;next_row<=next_row+1'b1;
                    request_toggle<=~request_toggle;
                end
                if(de && hpos==0) begin
                    line_good<=in_line && ready_pages[display_row[2:0]];
                    if(in_line && !ready_pages[display_row[2:0]]) begin
                        failed<=1;underflow<=1;line_good<=0;
                    end
                end
                // Free a page only AFTER its last displayed pixel has passed.
                if(de && hpos==799 && in_line)ready_pages[display_row[2:0]]<=0;
            end
        end
    end
endmodule

// 82-a1: WIDTH parameter (default 24 keeps every historical instantiation).
// The night engine shares these physical blocks and needs the raw 32-bit
// SDRAM word in c1, so production instantiates c1 with WIDTH=32.
module three_menu_cache #(
    parameter WIDTH = 24
) (
    input wire mem_clk,we,input wire [10:0] waddr,input wire [WIDTH-1:0] wdata,
    input wire pix_clk,input wire [10:0] raddr,output reg [WIDTH-1:0] rgb
);
    (* ram_style="bram" *) reg [WIDTH-1:0] ram[0:2047];
    always @(posedge mem_clk) if(we)ram[waddr]<=wdata;
    always @(posedge pix_clk) rgb<=ram[raddr];
endmodule

module three_menu_fetch #(parameter SCALED_MENU=0) (
    input wire clk,rst,request_toggle,input wire [7:0] request_row,
    input wire [1:0] focus,
    input wire [3:0] valid_mask,input wire [1:0] bank0,bank1,bank2,
    output reg done_toggle,output wire busy,output reg shared_req,
    output reg [20:0] shared_addr,input wire shared_ack,shared_finish,rd_valid,
    input wire [31:0] rd_data,
    output wire cache_we,output wire [1:0] cache_tile,
    output wire [10:0] cache_addr,output wire [23:0] cache_data
);
    localparam IDLE=0,SETTLE=1,OFFSET=2,START=3,RECEIVE=4,BLANK=5,NEXT=6,DONE=7;
    reg [3:0] state;
    reg r1,r2,accepted;
    reg [7:0] y1,y2;
    reg [3:0] v1,v2,vm; reg [2:0] page;
    reg [1:0] a1,a2,b1,b2,c1,c2,ba,bb,bc,tile;
    reg [10:0] received,absolute_sample;
    reg [7:0] column,prefix;
    reg [1:0] phase;
    reg finished;
    // Caller issues rows 0..179 in order, restarting at 0 each frame.
    // Address stride is exactly 3,3,4 source rows; no multiplier/divider path.
    reg [20:0] row_offset_q; reg [1:0] row_phase;
    reg [1:0] focus_sync,focus_mem,row_focus;
    wire [7:0] side_row=y2-8'd19;
    wire tile_large=tile==row_focus;
    wire side_blank=y2<19 || y2>=192;
    reg [13:0] large_offset,small_offset;
    wire large_step_two=y2[4:0]==5'd31;
    wire small_step_four=side_row[0] && side_row[4:0]!=5'd31;
    // SDRAM rows are multiples of 32 words. Advance offsets in those units:
    // a two, three or four source-line step is respectively 50, 75 or 100.
    wire [20:0] effective_offset=SCALED_MENU ?
        {2'd0,tile_large ? large_offset:small_offset,5'd0}:row_offset_q;
    wire [1:0] bank=tile==0 ? ba : tile==1 ? bb : bc;
    wire [10:0] sample_index=received-{3'd0,prefix};
    wire [10:0] next_sample=absolute_sample-{3'd0,prefix}; // debug representation only
    assign busy=state!=IDLE;
    // row_offset is a multiple of 32, hence prefix<=224. For column<240,
    // sample offset<=796, so absolute_sample<=1020 and bit10 is unreachable.
    // Keep the received high-bit guard; omit only the proven-zero target bit.
    wire write_sample=(state==RECEIVE && rd_valid && column<240 && !received[10] &&
                     received[9:0]==absolute_sample[9:0]) || state==BLANK;
    // Retire the whole write tuple together. NEXT/DONE keep completion after
    // the final registered write, including an entirely blank last tile.
    reg write_q;reg [1:0] tile_q;reg [10:0] addr_q;reg [23:0] data_q;
    assign cache_we=write_q;assign cache_tile=tile_q;
    assign cache_addr=addr_q;assign cache_data=data_q;
    always @(posedge clk or posedge rst)begin
        if(rst)begin write_q<=0;tile_q<=0;addr_q<=0;data_q<=0;end
        else begin
            write_q<=write_sample;
            tile_q<=tile;addr_q<={page,column};
            data_q<=state==BLANK ? 24'd0 : rd_data[31:8];
        end
    end
    always @(posedge clk or posedge rst)begin
        if(rst)begin focus_sync<=0;focus_mem<=0;r1<=0;r2<=0;y1<=0;y2<=0;v1<=0;v2<=0;a1<=0;a2<=0;b1<=0;b2<=0;c1<=0;c2<=0;end
        else begin focus_sync<=focus;focus_mem<=focus_sync;r1<=request_toggle;r2<=r1;y1<=request_row;y2<=y1;v1<=valid_mask;v2<=v1;
            a1<=bank0;a2<=a1;b1<=bank1;b2<=b1;c1<=bank2;c2<=c1;end
    end
    always @(posedge clk or posedge rst)begin
        if(rst)begin
            state<=IDLE;accepted<=0;done_toggle<=0;shared_req<=0;shared_addr<=0;
            vm<=0;page<=0;ba<=0;bb<=0;bc<=0;tile<=0;received<=0;column<=0;prefix<=0;
            phase<=0;absolute_sample<=0;finished<=0;row_offset_q<=0;row_phase<=0;row_focus<=0;large_offset<=0;small_offset<=0;
        end else begin
            if(write_sample)begin
                column<=column+1'b1;
                absolute_sample<=absolute_sample+(phase==2 ? 11'd4 : 11'd3);
                phase<=phase==2 ? 2'd0 : phase+1'b1;
            end
            case(state)
                IDLE:if(r2!=accepted)begin accepted<=r2;state<=SETTLE;end
                SETTLE:begin
                    vm<=v2;page<=y2[2:0];ba<=a2;bb<=b2;bc<=c2;tile<=0;
                    if(y2==0)begin row_offset_q<=0;row_phase<=0;row_focus<=focus_mem;large_offset<=0;small_offset<=0;end
                    state<=OFFSET;
                end
                OFFSET:begin
                    prefix<=effective_offset[7:0];
                    shared_addr<=({effective_offset[20:8],8'd0})+
                        (bank==0 ? 21'd0 : bank==1 ? 21'd480000 : 21'd960000);
                    received<=0;column<=0;phase<=0;absolute_sample<={3'd0,effective_offset[7:0]};finished<=0;
                    if(SCALED_MENU && !tile_large && side_blank) state<=NEXT;
                    else if(bank<3 && vm[bank])begin shared_req<=1;state<=START;end else state<=BLANK;
                end
                START:if(shared_ack)begin shared_req<=0;state<=RECEIVE;end
                RECEIVE:begin
                    if(rd_valid)received<=received+1'b1;
                    if(shared_finish)finished<=1;
                    if(received==1024 && (finished || shared_finish))state<=NEXT;
                end
                BLANK:if(column==239)state<=NEXT;
                NEXT:if(tile==2)state<=DONE;else begin tile<=tile+1'b1;state<=OFFSET;end
                DONE:begin done_toggle<=accepted;state<=IDLE;
                    if(SCALED_MENU)begin
                        large_offset<=large_offset+(large_step_two ? 14'd50:14'd75);
                        if(!side_blank) small_offset<=small_offset+(small_step_four ? 14'd100:14'd75);
                    end
                    row_offset_q<=row_offset_q+(row_phase==2 ? 21'd3200 : 21'd2400);
                    row_phase<=row_phase==2 ? 2'd0 : row_phase+1'b1;
                end
                default:begin state<=IDLE;shared_req<=0;end
            endcase
        end
    end
endmodule





// ===== 82-a1: shared physical caches (menu <-> night dynamic scene) =====
// One set of blocks serves both external-bridge owners; c1 is 32 bits wide so
// the night engine can store the raw SDRAM word (4 packed TV index bytes).
// Menu writes {8'd0,rgb24} and reads the low 24 bits: menu pixels unchanged.
module scene_caches (
    input wire mem_clk,pix_clk,
    input wire owner_m,    // mem-side write owner: 0=menu fetch, 1=night engine
    input wire owner_p,    // pix-side read owner
    input wire m_we, input wire [1:0] m_tile, input wire [10:0] m_addr,
    input wire [23:0] m_data, input wire [10:0] m_raddr,
    output wire [23:0] m_q0,m_q1,m_q2,
    input wire n_we0, input wire [10:0] n_waddr0, input wire [23:0] n_wdata0,
    input wire n_we1, input wire [10:0] n_waddr1, input wire [31:0] n_wdata1,
    input wire n_we2, input wire [10:0] n_waddr2, input wire [23:0] n_wdata2,
    input wire [10:0] n_raddr0,n_raddr1,n_raddr2,
    output wire [23:0] n_q0,n_q2, output wire [31:0] n_q1
);
    wire we0 = owner_m ? n_we0 : (m_we && m_tile==2'd0);
    wire we1 = owner_m ? n_we1 : (m_we && m_tile==2'd1);
    wire we2 = owner_m ? n_we2 : (m_we && m_tile==2'd2);
    wire [10:0] wa0 = owner_m ? n_waddr0 : m_addr;
    wire [10:0] wa1 = owner_m ? n_waddr1 : m_addr;
    wire [10:0] wa2 = owner_m ? n_waddr2 : m_addr;
    wire [23:0] wd0 = owner_m ? n_wdata0 : m_data;
    wire [31:0] wd1 = owner_m ? n_wdata1 : {8'd0,m_data};
    wire [23:0] wd2 = owner_m ? n_wdata2 : m_data;
    wire [10:0] ra0 = owner_p ? n_raddr0 : m_raddr;
    wire [10:0] ra1 = owner_p ? n_raddr1 : m_raddr;
    wire [10:0] ra2 = owner_p ? n_raddr2 : m_raddr;
    wire [23:0] q0w; wire [31:0] q1w; wire [23:0] q2w;
    three_menu_cache #(.WIDTH(24)) c0(.mem_clk(mem_clk),.we(we0),.waddr(wa0),
        .wdata(wd0),.pix_clk(pix_clk),.raddr(ra0),.rgb(q0w));
    three_menu_cache #(.WIDTH(32)) c1(.mem_clk(mem_clk),.we(we1),.waddr(wa1),
        .wdata(wd1),.pix_clk(pix_clk),.raddr(ra1),.rgb(q1w));
    three_menu_cache #(.WIDTH(24)) c2(.mem_clk(mem_clk),.we(we2),.waddr(wa2),
        .wdata(wd2),.pix_clk(pix_clk),.raddr(ra2),.rgb(q2w));
    assign m_q0=q0w; assign m_q1=q1w[23:0]; assign m_q2=q2w;
    assign n_q0=q0w; assign n_q1=q1w; assign n_q2=q2w;
endmodule

// ===== 82-a1: night dynamic render engine (TV + baked smooth foliage) =====
// 88-A1: third contract -- T1 rain cat_umbrella on the tree channel (index8
//   96x100 at canvas (275,290) -> screen 120x125 at (344,363), 4/5 DDAs,
//   idx-0 key, px@1562368 pal@1619968, 24 frames x 9600B, 360-tick dwell
//   schedule CAT_DV). TV channel idle for T1 (empty ROI windows).
// Data contract = frozen T2_ANIM.BIN layout written by the 81_a2 loader:
//   TV index absolute word 1887872 (= 1440000 + 1791488/4; note 128 mod 256,
//   so the word-in-block of a line start is byte[9:2]+128), frame step 2501
//   words, row step 122 bytes, 82 native rows, 17 frames; palette absolute
//   word 1930432 (256 entries, little-endian R,G,B,alpha per 32-bit word).
//   Display ROI: y 335..437 maps to native rows 268..349 by floor(4y/5),
//   x 0..152 maps to native x 0..121 by floor(4x/5); both are incremental
//   DDAs (no multiplier). Index 0 is transparent: background shows through.
// Pixel chain (video_clk): early17 coord -> c0/c1 sync read (t18)
//   -> byte lane select + c2 palette read + bg delay (t19) -> mux; the
//   existing video_delay registers it at t20. Prefetch (ext_mem_clk) rides
//   the shared menu bridge: bg 1024-word block per line + TV 512-word block
//   inside the ROI + 256-word palette once at entry (all 256-word multiples).
module night_render #(
    parameter [22:0] TICK_NUM  = 23'd8000000,  // 15Hz tick in 1/3-cycle units
    parameter RAIN_GROUND = 0,
    parameter RAIN_FOLIAGE = 0,
    parameter [22:0] FRAME_NUM = 23'd1989504   // one 800x600 frame, same units
) (
    input  wire        mem_clk, mem_rst,
    output wire        shared_req,
    output wire [20:0] shared_addr,
    output wire [20:0] shared_len,
    input  wire        shared_ack, shared_finish,
    input  wire        rd_valid,
    input  wire [31:0] rd_data,
    output wire        cache_we0, output wire [10:0] cache_waddr0,
    output wire [23:0] cache_wdata0,
    output wire        cache_we1, output wire [10:0] cache_waddr1,
    output wire [31:0] cache_wdata1,
    output wire        cache_we2, output wire [10:0] cache_waddr2,
    output wire [23:0] cache_wdata2,
    output wire        mem_busy,
    input  wire        pix_clk, pix_rst,
    input  wire        enable,
    input  wire [1:0]  dyn_theme,   // 86-a1: 0=morning train, 2=night; 88-A1: 1=rain cat
    input  wire        grant_pix,
    input  wire [1:0]  bg_bank_in,
    input  wire        frame_start,
    input  wire        early_de,
    input  wire [10:0] early_hpos, early_vpos,
    output reg         active,
    output reg         armed,
    output reg         underflow,
    output wire        busy,
    output wire [10:0] raddr0, raddr1, raddr2,
    input  wire [23:0] q0,
    input  wire [31:0] q1,
    input  wire [23:0] q2,
    output wire [23:0] rgb
);
    localparam [2:0] K_BG=3'd0, K_TV=3'd1, K_PAL=3'd2, K_TREE=3'd3, K_TOP=3'd4;
    localparam [20:0] PAL_ADDR = 21'd1930432;
    localparam [20:0] TREE_BASE=21'd1440128, TREE_PAL=21'd1887616;
    localparam [20:0] TV_BASE  = 21'd1887872;
    // ---- 86-a1: dual-contract constant set (known T0 morning + frozen T2 night) ----
    // T0 train layer: px@1440128, pal@1685120, 54 frames x 18144B, src 216x84,
    // screen ROI x[270,630) y[460,600) (5/4 canvas * 4/3 layer => 3/5 DDA),
    // row stride 216B; tree channel is night-only.
    wire t0 = dyn_theme==2'd0;
    wire t1 = dyn_theme==2'd1;   // 88-A1: rain cat_umbrella on the tree channel
    wire t2 = dyn_theme==2'd2;   // 89-A1 P3: night-only consumer of schedule words
    // 88-a1: morning LEAVES ride the night tree channel (same 512-word block
    // fetch, 4/5 DDAs, idx-0 key, +128 block phase: leaves px 1685376 and tree
    // 1440128 are both =128 mod 256). Only constants mux by theme; T2 night
    // keeps bit-identical values. Package: leaves 28 frames x 37696B (frame
    // step 9424 words), row stride 248B=62 words, pal@1949248, screen ROI
    // 310x190 at (0,410) (640-canvas 5/4: y410=native328 floor(4y/5)).
    // 88-A1: T1 cat_umbrella rides the same channel -- index8 96x100 at
    // canvas (275,290) -> screen ROI 120x125 at (344,363), row stride 96B=24
    // words, pal@1619968, 24 frames x 9600B (step 2400 words). Its px base
    // 1562368 is 0 mod 256, so the tree block phase becomes tree_px_w[7:0]
    // (=128 for T0/T2, bit-identical; =0 for T1).
    localparam [20:0] RAIN_CAT_PX = RAIN_FOLIAGE ? 21'd1675776 : RAIN_GROUND ? 21'd1540672 : 21'd1562368;
    localparam [20:0] RAIN_CAT_PAL= RAIN_FOLIAGE ? 21'd1733376 : RAIN_GROUND ? 21'd1598272 : 21'd1619968;
    localparam [20:0] RAIN_PX = RAIN_FOLIAGE ? 21'd1733632 : RAIN_GROUND ? 21'd1598528 : 21'd1620224;
    localparam [20:0] GROUND_PX = 21'd1440128;
    localparam [20:0] TOP_PX=21'd1493184, TOP_PAL=21'd1675264, RIGHT_PAL=21'd1675520;
    wire compact_t1 = RAIN_FOLIAGE && t1;
    wire tick_carry,y_adv;
    reg [8:0] nx;
    reg d_bg_page;
    wire top_line = compact_t1 && early_vpos<11'd410;
    wire right_line = compact_t1 && early_vpos>=11'd205 && early_vpos<11'd410;
    wire right_roi = right_line && early_hpos>=11'd680 && early_hpos<11'd800;
    wire top_roi = compact_t1 && early_vpos<11'd288 && early_hpos>=11'd336 && early_hpos<11'd800 && !right_roi;
    reg [3:0] leaf_u;
    reg [1:0] leaf_dwell,leaf_seg;
    reg [17:0] leaf_base,d_leaf_word;
    wire [17:0] leaf_step=leaf_u==4'd11 ? 18'd0 : leaf_base+18'd15170;
    wire [17:0] leaf_nbase=tick_carry && leaf_dwell==2'd1 ? leaf_step : leaf_base;
    wire [7:0] leaf_row_step=leaf_seg==2'd0 ? 8'd58 : leaf_seg==2'd1 ? 8'd82 : 8'd24;
    // At x799 the page/phase is the outgoing row; at x803 it already tags
    // y+1. This shares ONE row adder for both advance and y+2 capture.
    wire leaf_edge=(early_hpos[2] && early_vpos==11'd204)||(!early_hpos[2] && early_vpos==11'd203);
    wire leaf_adv=leaf_seg==2'd1 || (leaf_seg==2'd0 && (d_bg_page || leaf_edge)) || (leaf_seg==2'd2 && y_adv);
    wire [17:0] leaf_line_adv=d_leaf_word+{10'd0,leaf_row_step};
    reg top_pend,cap_top_valid;
    reg [20:0] cap_top_addr;
    reg rdy_top0,rdy_top1,top_line_bad;
    reg top_s0,right_s0,fg_bad_s0,fg_bad_s1;
    reg [1:0] fg_pal_s0;
    wire [5:0] top_col_word=early_hpos[8:3]-6'd42;
    wire [8:0] right_col=nx-9'd269;
    // Vendor SDRAM uses BL4; align fetch and restore its low-word prefix here.
    wire [7:0] leaf_prefix={6'd0,d_leaf_word[1:0]};
    wire [7:0] top_cache_word={2'd0,top_col_word}+leaf_prefix;
    wire [7:0] right_cache_word={3'd0,right_col[6:2]}+(early_vpos<11'd288 ? 8'd58 : 8'd0)+leaf_prefix;
    wire top2_next=compact_t1 && (early_vpos<11'd408 || early_vpos>=11'd598);
    wire [17:0] topb2=early_vpos==11'd598 ? leaf_nbase : leaf_adv ? leaf_line_adv : d_leaf_word;
    wire [20:0] topb2_abs=TOP_PX+{3'd0,topb2};

    wire gr_line = RAIN_GROUND && t1 && early_vpos>=11'd512 && early_vpos<11'd600;
    wire gr_roi = gr_line && early_hpos>=11'd136 && early_hpos<11'd456;
    reg [15:0] gr_base;
    reg gr_s0;
    wire [20:0] tree_px_w  = t0 ? 21'd1685376 : t1 ? RAIN_CAT_PX : TREE_BASE;
    wire [20:0] tree_pal_w = t0 ? 21'd1949248 : t1 ? RAIN_CAT_PAL : TREE_PAL;
    wire [18:0] tree_row_w = t0 ? 19'd62     : t1 ? 19'd24      : 19'd94;
    wire [10:0] t_roi_y0 = t0 ? 11'd410 : t1 ? 11'd363 : 11'd68;
    wire [10:0] t_roi_y1 = t0 ? 11'd600 : t1 ? 11'd488 : 11'd418;
    wire [10:0] t_n1_y0  = t0 ? 11'd409 : t1 ? 11'd362 : 11'd67;
    wire [10:0] t_n1_y1  = t0 ? 11'd599 : t1 ? 11'd487 : 11'd417;
    wire [10:0] t_n2_y0  = t0 ? 11'd408 : t1 ? 11'd361 : 11'd66;
    wire [10:0] t_n2_y1  = t0 ? 11'd598 : t1 ? 11'd486 : 11'd416;
    // Leaves frame schedule: 168 advances per 346-tick loop (frame=adv mod 28),
    // dwell 2/3 ticks; LF3_V marks the ten 3-tick advances (PC-extracted from
    // the package schedule, sum 158*2+10*3=346: train 173x2 and leaves lock).
    localparam [167:0] LF3_V = 168'h00000000000000000080004000200010001000080004000200010001;
    reg  [4:0]  lf_u;       // leaves frame 0..27
    reg  [7:0]  lf_adv;     // advance counter 0..167 (frame = lf_adv mod 28)
    reg  [2:0]  lf_dwell;   // ticks remaining on the current leaves frame
    reg  [18:0] lf_base;    // leaves frame base, word offset (frame*9424)
    // 88-A1: cat dwell schedule, PC-extracted from the T1 package schedule
    // (cat_dwell_20261001.py): 192 advances over the 360-tick loop, dwell 2
    // except every 8th advance (indices 7,15,...,191) dwell 1; sum 168*2+24*1
    // = 360. CAT_DV bit k = dwell of the advance that enters frame k%24.
    localparam [191:0] CAT_DV = 192'h808080808080808080808080808080808080808080808080;
    reg  [4:0]  ct_u;       // cat frame 0..23
    reg  [7:0]  ct_adv;     // advance counter 0..191 (frame = ct_adv mod 24)
    reg  [2:0]  ct_dwell;   // ticks remaining on the current cat frame
    reg  [15:0] ct_base;    // cat frame base, word offset (frame*2400)
    wire [7:0]  ct_nadv  = (ct_adv==8'd191) ? 8'd0 : ct_adv+8'd1;   // next advance (k+1)
    // 88-A2: fullscreen rain on the TV channel. Package layer3: alpha2 320x240
    // -> canvas 640x480 -> screen 800x600 (net 5/2). Source byte col =
    // floor(x/10) (4 px/byte), field = floor(2x/5)&3; source row = floor(2y/5).
    // 60 frames x 19200B advance EVERY tick (dwell 1); single colour D3E1DF,
    // alpha weights {0,1,2,4} = pure shift-add blend, no palette fetch.
    reg  [3:0]  rn_ph;      // x mod-10 phase (field pattern 0,0,0,1,1,2,2,2,3,3)
    reg  [6:0]  rn_bx;      // rain byte column 0..79
    reg  [2:0]  rn_yacc;    // 2/5 row DDA: advance when >=3 (step +2, wrap -3)
    reg  [5:0]  rn_u;       // rain frame 0..59
    reg  [20:0] rn_base;    // rain frame base, bytes (59x19200 max, 21 bits)
    wire        rn_yadv = rn_yacc>=3'd3;
    wire [20:0] rn_step  = (rn_u==6'd59) ? 21'd0 : rn_base+21'd19200;
    wire [20:0] tv_base_w = t0 ? 21'd1440128 : t1 ? RAIN_PX : TV_BASE;
    // 88-A1: T1 has no TV layer; its page-0 palette prefetch targets the cat
    // palette instead of the night PAL_ADDR so the one-time fetch stays inside
    // the loaded T1 package (page 0 is never read for T1 pixels).
    wire [20:0] tv_pal_w  = t0 ? 21'd1685120 : t1 ?
                          (RAIN_FOLIAGE ? 21'd1492928 : RAIN_GROUND ? 21'd1492928 : RAIN_CAT_PAL) : PAL_ADDR;
    // 88-A1: T1 had no TV-channel layer (empty ROI windows); 88-A2 turns the
    // TV channel into the fullscreen rain layer: y windows cover every line,
    // x window covers the whole row. The generic tvl_next/tvb2 reset terms
    // (roin_y0/roi2_y0) are bypassed by t1-specific expressions that reset at
    // the last active line (599/598) with the anticipated next-frame base.
    wire [10:0] roi_y0  = t0 ? 11'd460 : t1 ? 11'd0   : 11'd335,
                roi_y1  = t0 ? 11'd600 : t1 ? 11'd600 : 11'd438;
    wire [10:0] roin_y0 = t0 ? 11'd459 : t1 ? 11'd600 : 11'd334,
                roin_y1 = t0 ? 11'd599 : t1 ? 11'd600 : 11'd437;
    wire [10:0] roi2_y0 = t0 ? 11'd458 : t1 ? 11'd0   : 11'd333,
                roi2_y1 = t0 ? 11'd598 : t1 ? 11'd600 : 11'd436;
    wire [10:0] roi_x0  = t0 ? 11'd270 : 11'd0,   roi_x1  = t0 ? 11'd630 : t1 ? 11'd800 : 11'd153;
    wire [17:0] tv_row  = t0 ? 18'd216 : t1 ? 18'd80 : 18'd122;
    // Train DDAs are mod-5 accumulators (3/5), NOT the advance-structure used
    // by the night 4/5 DDAs (that form only expresses n/(n+1) rates). T2 paths
    // stay bit-identical; morning uses its own column/row accumulators.
    reg  [7:0]  tr_nx;     // train source column 0..215
    reg  [2:0]  tr_xacc;   // column accumulator (mod 5, step 3)
    reg  [2:0]  tr_yacc;   // row accumulator (mod 5, step 3), advances at line end
    wire        tr_xadv = tr_xacc >= 3'd2;
    wire        tr_yadv = tr_yacc >= 3'd2;
    // T0 frame generator (zero-ROM): loop=173 ticks, frame0 dwells 2,
    // frames 1..52 dwell 1 (multiples of 5 dwell 2), frame 53 dwells 109.
    reg [5:0]  tr_u;
    reg [6:0]  tr_hold;
    reg [19:0] tr_base;
    wire [5:0] tr_nu    = (tr_u==6'd53) ? 6'd0 : tr_u+6'd1;
    wire [6:0] tr_dnu   = (tr_nu==6'd0) ? 7'd2 :
                          (tr_nu==6'd53) ? 7'd109 :
                          (tr_nu[2:0]==3'd0) ? 7'd2 : 7'd1;

    // ---------------- mem-side transport ----------------
    // request issue regs (payload held until the transaction completes)
    reg rtoggle;
    reg [2:0] rkind;
    reg rsmall;
    reg [1:0] rpalbank;
    reg rpage;
    reg [20:0] raddr;
    reg [7:0] rprefix;
    // length is a pure function of the kind; no 11-bit payload needed
    wire [10:0] rlen = rkind==K_BG ? 11'd1024 : rkind==K_PAL || rsmall ? 11'd256 : 11'd512;
    localparam [2:0] M_IDLE=3'd0, M_CAP=3'd1, M_REQ=3'd2, M_RECV=3'd3, M_DONE=3'd4;
    reg [2:0] mstate;
    reg req_s1, req_s2, acc_q;
    reg mreq;
    reg [2:0] kind;
    reg small_q;
    reg [1:0] palbank_q;
    reg page_q;
    reg [20:0] base_q;
    reg [10:0] len_q;
    reg [7:0] prefix_q;
    reg [10:0] got;
    reg finished;
    reg done_toggle;
    assign shared_req = mreq;
    assign shared_addr = base_q;
    assign shared_len = {10'd0, len_q};
    assign mem_busy = mstate != M_IDLE;
    // c0 stores block-relative words: index i = block word i. A row starting
    // prefix words into its 1024-word block is read back at prefix+x.
    assign cache_we0 = (mstate==M_RECV && kind==K_BG && rd_valid);
    assign cache_waddr0 = {page_q, got[9:0]};
    assign cache_wdata0 = rd_data[31:8];
    assign cache_we1 = (mstate==M_RECV && (kind==K_TV || kind==K_TREE || kind==K_TOP) && rd_valid);
    wire [1:0] write_slot=kind==K_TOP ? 2'd1 : kind==K_TREE ? 2'd2 : 2'd0;
    assign cache_waddr1 = small_q ? {page_q,write_slot,got[7:0]} : {page_q,kind==K_TREE,got[8:0]};
    assign cache_wdata1 = rd_data;
    assign cache_we2 = (mstate==M_RECV && kind==K_PAL && rd_valid);
    assign cache_waddr2 = {1'b0,palbank_q,got[7:0]};
    assign cache_wdata2 = {rd_data[7:0], rd_data[15:8], rd_data[23:16]};
    always @(posedge mem_clk or posedge mem_rst) begin
        if (mem_rst) begin
            req_s1<=0;req_s2<=0;acc_q<=0;
            mstate<=M_IDLE;mreq<=0;kind<=0;page_q<=0;base_q<=0;len_q<=0;
            prefix_q<=0;got<=0;finished<=0;done_toggle<=0;small_q<=0;palbank_q<=0;
        end else begin
            req_s1<=rtoggle; req_s2<=req_s1;
            // count every returned word; the row-tail guard only gates writes
            if (mstate==M_RECV && rd_valid) got<=got+1'b1;
            case (mstate)
                M_IDLE: if (req_s2 != acc_q) begin acc_q<=req_s2; mstate<=M_CAP; end
                M_CAP: begin
                    // Bundled-data CDC: source descriptor is held from toggle
                    // issuance through done. Two toggle synchronizers plus
                    // M_IDLE/M_CAP give >=3 mem cycles before this capture;
                    // existing pix->mem max-delay is 10ns (<24ns capture gap).
                    kind<=rkind; page_q<=rpage; base_q<=raddr; len_q<=rlen;small_q<=rsmall;palbank_q<=rpalbank;
                    prefix_q<=rprefix; got<=0; finished<=0; mstate<=M_REQ;
                end
                M_REQ: if (!mreq) mreq<=1;
                       else if (shared_ack) begin mreq<=0; mstate<=M_RECV; end
                M_RECV: begin
                    if (shared_finish) finished<=1;
                    if (got==len_q && (finished || shared_finish)) mstate<=M_DONE;
                end
                M_DONE: begin done_toggle<=acc_q; mstate<=M_IDLE; end
                default: begin mreq<=0; mstate<=M_IDLE; end
            endcase
        end
    end

    // ---------------- 88-a1: overlap band train-byte side cache ----------------
    // Screen band x[270,310) y[460,600) holds BOTH leaves (tree channel) and
    // train pixels, but c1 has one pix-side read port and the leaf path
    // consumes it for every x<310 cycle. The train row's first 7 words are
    // resident in c1 lower at the same time; snoop the tv fetch write stream
    // (mem domain) into 4 byte-lane distributed RAMs (one write per bank per
    // cycle), indexed relative to the row's word-in-block prefix carried in
    // the request descriptor (rows slide 54 words mod 256, so the absolute
    // block offset varies per line). Reads happen >=1 line after the writes
    // (the same rdy_tv readiness that gates the line already covers the CDC).
    (* ram_style = "distributed" *) reg [7:0] band_rf0 [0:7];
    (* ram_style = "distributed" *) reg [7:0] band_rf1 [0:7];
    (* ram_style = "distributed" *) reg [7:0] band_rf2 [0:7];
    (* ram_style = "distributed" *) reg [7:0] band_rf3 [0:7];
    wire [10:0] bwr_lo = {3'd0,prefix_q};
    wire [2:0]  bwr_idx = got[10:0]-bwr_lo;
    // plain sync-write block (no reset term: TD HDL-8007 rejects an async
    // sensitivity edge without a matching if(rst); LUTRAM needs no reset and
    // the content is gated by the rdy_tv handshake anyway).
    always @(posedge mem_clk) begin
        if (mstate==M_RECV && rd_valid && kind==K_TV &&
           got>=bwr_lo && got<bwr_lo+11'd7) begin
            band_rf0[bwr_idx] <= rd_data[7:0];
            band_rf1[bwr_idx] <= rd_data[15:8];
            band_rf2[bwr_idx] <= rd_data[23:16];
            band_rf3[bwr_idx] <= rd_data[31:24];
        end
    end

    // ---------------- 88-A2: cat-zone rain side cache ----------------
    // Inside the cat ROI (x[344,464)) the single c1 pix-side read port serves
    // the tree (cat) path, so the rain bytes for those columns are snooped
    // from the TV fetch write stream instead -- same pattern as the t0 band.
    // Rain row is 80B = 20 words; the cat zone needs source bytes 34..46
    // (screen x = 10*byte), i.e. ROW WORDS 8..11 (bytes 32..47). The snoop
    // captures 4 words at prefix+8 (word units, NOT byte units).
    // DOUBLE-PAGED like c1: the next line's TV fetch streams (and snoops)
    // as early as x~400 of the current line, while the cat zone reads run to
    // x463 -- a single-page RAM is clobbered mid-line (the t0 band survives
    // only because its window x[270,310) finishes before the snoop). Page
    // law identical to c1: fetch for line k writes page page_q == d_tv_page
    // of line k; writes during line k target line k+1's page (the opposite).
    // 88-A2 track-2 measured verdict: single page + an x>=500 TV issue gate
    // is FUNCTIONALLY correct (proof monitors czw_min=512 / tvdone_max=684)
    // but COSTS +26 gate LUT -- the issue comparator outweighs the page bit.
    // Double page stays.
    wire [10:0] cz_lo = {3'd0,prefix_q} + (RAIN_FOLIAGE ? 11'd0 : 11'd8);
    wire [10:0] cz_off = got[10:0]-cz_lo;
    wire [5:0] cz_idx = RAIN_FOLIAGE ? {page_q,cz_off[4:0]} : {3'd0,page_q,cz_off[1:0]};
    wire cz_write=mstate==M_RECV && rd_valid && kind==K_TV &&
           got>=cz_lo && got<cz_lo+(RAIN_FOLIAGE ? 11'd20 : 11'd4);
    wire [7:0] cz_byte;


    // ---------------- pix-side control ----------------
    reg en_s1, en_s2;
    reg [1:0] bank_s1, bank_s2;
    reg [1:0] th_s1, th_s2;   // 88-A2: theme 2FF for the output-stage t1 mux
    reg mb_s1, mb_s2;
    reg done_s1, done_s2, done_seen;
    wire [20:0] bank_base = bank_s2==2'd1 ? 21'd480000 :
                            bank_s2==2'd2 ? 21'd960000 : 21'd0;
    reg [2:0] pend_kind;
    reg pend_page;
    wire pending = rtoggle != done_s2;
    wire done_fresh = done_s2 != done_seen;
    // TV follow-up descriptor captured at line start (payload is live-advanced)
    reg tree_pend;
    reg tv_pend;
    reg tv_pend_page;
    // entry sequencer
    localparam [3:0] P_OFF=4'd0,P_WAIT_FS=4'd1,P_PAL=4'd2,P_BG0=4'd3,P_BG1=4'd4,P_RUN=4'd5,P_EXIT=4'd6,P_RN1=4'd7,P_TOPPAL=4'd8,P_RIGHTPAL=4'd9,P_TOP0=4'd10;
    reg [3:0] pstate;
    reg exit_pend;
    // display-line regs (current line y)
    reg [18:0] d_bg_word;
    reg [2:0] d_yacc;
    reg [30:0] schedule_words;
    reg [5:0] schedule_tick;
    // 89-A1 P3: schedule ROM read-on-demand. schedule_words is consumed only
    // in t2 (tree_fb's tree branch; tvl_next/tvb2's frame_base branch -- t0
    // uses the lf/tr constants, t1 uses the ct/rn bases), so reads stop
    // entirely outside the night theme. ROM content is compile-constant, so
    // sched_ok && sched_tick_q==schedule_tick guarantees the latched pair is
    // correct for the current tick: first entry, tick advance, 33->0 wrap and
    // fast theme re-entry all reduce to that same check -- no explicit entry
    // invalidation needed. A tick change landing inside the 2-cycle refill is
    // self-healing: the pair is tagged with the captured tick, mismatch is
    // re-detected and refilled next cycle. The combinational ROM delivers the
    // word the same cycle the address presents, so both words are latched one
    // cycle EARLIER than the old free-running alternator completed -- never
    // later; consumers therefore never see a staler word than before.
    reg sched_ok;            // latched pair valid for sched_tick_q
    reg [5:0] sched_tick_q;  // tick the latched pair belongs to
    reg [5:0] sched_tick_c;  // tick captured at refill start
    reg sched_st;            // 0=capture frame word, 1=capture tree word
    wire sched_need = t2 && (!sched_ok || schedule_tick!=sched_tick_q);
    wire sched_slot_v = sched_st;          // 0=frame half, 1=tree half
    // Combinational ROM: data is valid the same cycle the address presents.
    // slot0 captures in the need cycle itself using the live tick; slot1 uses
    // the latched copy so both words come from one tick even if it advances
    // mid-refill (mismatch then re-detected -> self-healing second refill).
    wire [5:0] sched_addr_tick = sched_st ? sched_tick_c : schedule_tick;
    wire sched_rd_en = (!sched_st && sched_need) || sched_st;   // address-active cycles (stats)
    wire [15:0] schedule_data;
    always @(posedge pix_clk or posedge pix_rst)
        if(pix_rst)begin
            schedule_words<=0; sched_ok<=0; sched_tick_q<=0; sched_tick_c<=0; sched_st<=0;
        end
        else if(!sched_st)begin
            if(sched_need)begin
                sched_tick_c<=schedule_tick;
                schedule_words[15:0]<=schedule_data;
                sched_st<=1'b1;
            end
        end else begin
            schedule_words[30:16]<=schedule_data[14:0];
            sched_tick_q<=sched_tick_c; sched_ok<=1'b1;
            sched_st<=1'b0;
        end
    reg [18:0] d_tree_word;
    wire [18:0] tree_base={schedule_words[30:16],4'd0};
    wire [18:0] tree_fb = t0 ? lf_base : t1 ? {3'd0,ct_base} : tree_base;   // 88-a1: frame base source mux; 88-A1: cat
    wire [4:0] tree_frame=schedule_tick<8'd17 ? schedule_tick[4:0] : 8'd33-schedule_tick;
    reg rdy_tree0,rdy_tree1,tree_line_bad;
    reg [20:0] cap_tree_addr; reg cap_tree_valid;
    reg tree_s0,tree_s1;
    // 88-A2: 20->21 bits -- rain frame base + row offset peaks at
    // 59*19200+239*80 = 1,151,920 bytes > 2^20 (t0/t2 values unchanged).
    reg [20:0] d_tv_byte;
    reg d_tv_page;
    wire [7:0] d_line_word = compact_t1 ? {2'd0,(d_tv_byte[7:2]+tv_base_w[5:0])} : d_tv_byte[9:2]+tv_base_w[7:0];  // both contracts: base 128 mod 256 words
    wire [1:0] d_lane = d_tv_byte[1:0];
    // next-line request descriptors, captured once at the x799 advance
    reg cap_page;
    reg cap_tv_valid;
    reg [20:0] cap_bg_addr, cap_tv_addr;
    reg [7:0] cap_tv_prefix;   // 88-a1: train row word-in-block for the band side cache
    reg [7:0] cap_prefix;
    // frame timing (exact rational 15Hz over whole frames)
    // Both production constants share a factor of 128. Count that quantum
    // exactly (62500 / 15543) instead of retaining seven always-zero bits.
    // Other legal parameter values retain unit precision.
    function integer phase_width;
        input integer value;
        begin
            phase_width=0;value=value-1;
            while(value>0)begin phase_width=phase_width+1;value=value>>1;end
            if(phase_width<1)phase_width=1;
        end
    endfunction
    localparam integer PHASE_QUANTUM = (TICK_NUM%128==0 && FRAME_NUM%128==0) ? 128 : 1;
    localparam integer PHASE_WIDTH = phase_width(TICK_NUM/PHASE_QUANTUM);
    localparam [PHASE_WIDTH:0] PHASE_STEP=FRAME_NUM/PHASE_QUANTUM;
    localparam [PHASE_WIDTH:0] PHASE_LIMIT=TICK_NUM/PHASE_QUANTUM;
    reg [PHASE_WIDTH-1:0] tick_phase;
    // Invariant 0<=phase<limit. Select a constant step before one adder,
    // rather than adding, comparing and subtracting through two carry chains.
    localparam [PHASE_WIDTH:0] PHASE_BOUND=PHASE_LIMIT-PHASE_STEP;
    localparam [PHASE_WIDTH-1:0] ADVANCE_STEP=FRAME_NUM/PHASE_QUANTUM;
    localparam [PHASE_WIDTH-1:0] WRAP_STEP=(FRAME_NUM/PHASE_QUANTUM)-(TICK_NUM/PHASE_QUANTUM);
    assign tick_carry={1'b0,tick_phase}>=PHASE_BOUND;
    wire [PHASE_WIDTH-1:0] phase_step=tick_carry ? WRAP_STEP : ADVANCE_STEP;
    wire [PHASE_WIDTH-1:0] next_phase=tick_phase+phase_step;
    // 88-A2: rain base after the upcoming frame_start tick (tick_phase is
    // stable between frame_starts, so the end-of-line-599 resets below can
    // anticipate the tick update that lands later at the VS edge).
    wire [20:0] rn_nbase = tick_carry ? rn_step : rn_base;
    reg [4:0] tv_frame;
    reg [4:0] tv_next;
    wire [19:0] frame_base = t0 ? tr_base : {3'd0,schedule_words[15:0],2'd0};
    night_schedule_rom schedule_rom(
        .addr({sched_slot_v,2'd0,sched_addr_tick}),.data(schedule_data));
    // readiness
    reg rdy_bg0, rdy_bg1, rdy_tv0, rdy_tv1;
    reg line_bad, tv_line_bad;
    // pixel pipeline
    reg [2:0] xacc;
    reg roi_s0;
    reg [1:0] lane_s0;
    reg roi_s1;
    reg [23:0] bg_s1;
    // rain staging: rn_*_s0 sample the live DDA at the pixel cycle,
    // consumed one stage later alongside idx_byte; rn_a_s1 then meets
    // q2/bg_s1/roi_s1 at the blend stage. cat_op_s1 = cat pixel opaque
    // (idx!=0 inside tree ROI).
    reg [3:0] rn_ph_s0;
    reg [4:0] rn_sc_idx_s0;   // cat-zone row word index 0..3 (= rn_bx[3:2]-2)
    reg [1:0] rn_sc_lane_s0;
    reg       rn_cat_s0;
    reg       cat_op_s1;
    reg [2:0] rn_a_s1;
    wire [9:0] px_sum = {2'd0, d_bg_word[7:0]} + early_hpos[9:0];
    wire tree_roi = gr_roi || (early_vpos>=t_roi_y0 && early_vpos<t_roi_y1 &&
        (t0 ? early_hpos<11'd310 :
         t1 ? (early_hpos>=11'd344 && early_hpos<11'd464) :
              (early_hpos>=11'd253 && early_hpos<11'd723)));
    // 88-a1: morning splits per layer -- leaves (inside tree_roi) use the
    // free-running 4/5 nx from the blanking reset (ROI starts at x0), train
    // keeps tr_nx. Night tree keeps nx exactly as before.
    wire [8:0] layer_x = (t0 && !tree_roi) ? {1'b0, tr_nx} : nx;
    wire [1:0] layer_lane=tree_roi ? 2'd0 : d_lane;
    wire [5:0] small_tree_prefix=d_tree_word[5:0]+(gr_roi ? GROUND_PX[5:0] : tree_px_w[5:0]);
    wire [7:0] layer_word=tree_roi ? (compact_t1 ? {2'd0,small_tree_prefix} : d_tree_word[7:0]+(gr_roi ? GROUND_PX[7:0] : tree_px_w[7:0])) : d_line_word;
    // 88-A1: the +128 block phase generalizes to the muxed tree px base low
    // byte (=128 for T0 leaves / T2 tree, bit-identical; =0 for T1 cat).
    // Ground starts at x=136=17*8. Inside gr_roi the six-bit source column is
    // exactly screen_x[8:3]-17; its two-bit lane is screen_x[2:1] because the
    // left edge is 8-pixel aligned. Keep only useful bits on this hot path.
    wire [5:0] gr_col = early_hpos[8:3]-6'd17;
    wire [8:0] w_off = gr_roi ? {3'd0,gr_col} :
                      ({8'd0, layer_lane} + {1'b0,layer_x}) >> 2;
    // 88-A2: outside the cat ROI the TV channel reads rain alpha2 -- the
    // "byte column" is floor(x/10) (rn_bx), so the c1 word = row word +
    // rn_bx>>2 and the q1 byte lane = rn_bx[1:0]; the generic layer_word/
    // w_off form (index8 semantics) applies to t0/t2 and to the t1 cat path.
    wire       t1_rain = t1 && !tree_roi;
    wire [8:0] c1_sum = t1_rain ? ({4'd0,d_line_word} + {4'd0,rn_bx[6:2]})
                                : ({1'b0, layer_word} + w_off);
    wire [7:0] idx_byte = lane_s0==2'd0 ? q1[7:0] :
                          lane_s0==2'd1 ? q1[15:8] :
                          lane_s0==2'd2 ? q1[23:16] : q1[31:24];
    // 88-A2 rain byte for this pixel: main path = idx_byte (c1 TV half,
    // byte lane = rn_bx[1:0] staged in lane_s0); cat-zone pixels read the
    // snooped side cache instead (c1 port serves the cat that cycle), page
    // = the line's own TV page (writes during this line target the other).
    wire [7:0] rn_byte = rn_cat_s0 ? cz_byte : idx_byte;
    // field = floor(2x/5)&3 from the staged mod-10 phase (0,0,0,1,1,2,2,2,3,3)
    // NB: 8 does not fit a 3-bit literal (truncates to 0 -- the 2^N wrap
    // trap); compare against 4'd8.
    wire [1:0] rn_field = rn_ph_s0<3'd3 ? 2'd0 : rn_ph_s0<3'd5 ? 2'd1 :
                          rn_ph_s0<4'd8 ? 2'd2 : 2'd3;
    wire [1:0] rn_a2 = rn_field==2'd0 ? rn_byte[7:6] : rn_field==2'd1 ? rn_byte[5:4]
                     : rn_field==2'd2 ? rn_byte[3:2] : rn_byte[1:0];
    assign raddr0 = {d_bg_page, px_sum};
    wire [1:0] read_slot=right_roi || top_roi ? 2'd1 : tree_roi ? 2'd2 : 2'd0;
    wire [7:0] small_c1_word=right_roi ? right_cache_word : top_roi ? top_cache_word : c1_sum[7:0];
    assign raddr1=compact_t1 ? {d_tv_page,read_slot,small_c1_word} : {d_tv_page,tree_roi,c1_sum};
    wire roi_line = early_vpos>=roi_y0 && early_vpos<roi_y1;
    // 88-a1 overlap band: leaves over train in x[270,310) y[460,600). The
    // band byte (train, from the side cache) competes with the leaf index
    // in the SAME cycle the palette address is formed: leaf wins if nonzero.
    // 88-a1 alignment (empirically calibrated on the band left edge, where
    // adjacent train/leaf bytes differ): the mux consumes palette reads two
    // stages behind the live DDA state, so the band column register runs
    // TWO stages behind tr_nx and the zone flag two stages behind band_zone
    // (window pre-shifted left by 2 so the registered flag covers exactly
    // x[270,310) at the palette-address cycle).
    wire band_zone = t0 && roi_line && early_hpos>=roi_x0 && early_hpos<11'd310;
    reg  band_tr_s1;
    reg  band_s0;
    reg  [4:0] band_sc_s0;
    wire [7:0] band_byte = band_sc_s0[1:0]==2'd0 ? band_rf0[band_sc_s0[4:2]] :
                           band_sc_s0[1:0]==2'd1 ? band_rf1[band_sc_s0[4:2]] :
                           band_sc_s0[1:0]==2'd2 ? band_rf2[band_sc_s0[4:2]] :
                                                   band_rf3[band_sc_s0[4:2]];
    wire [7:0] idx_sel = (band_s0 && idx_byte==8'd0 && band_byte!=8'd0) ? band_byte : idx_byte;
    wire       page_sel = gr_s0 || (band_s0 && idx_byte==8'd0 && band_byte!=8'd0) ? 1'b0 : tree_s0;
    assign raddr2 = compact_t1 ? {1'b0,fg_pal_s0,idx_byte} : {2'd0,page_sel,idx_sel};
    // t0/t2 output (bit-identical to the pre-A2 expression)
    wire [23:0] base_rgb = line_bad ? 24'd0 :
                 (roi_s1 && !((tree_s1 && !band_tr_s1) ? tree_line_bad : tv_line_bad)) ? q2 : bg_s1;
    // 88-A2 t1 output: bank bg -> cat (binary key) -> rain (shift-add blend).
    // PXAN layer order cat(2) then rain(3): rain blends over BOTH cat and bg.
    // Degrade semantics mirror the proven ones: bg late = black line, cat row
    // late = drop cat (under falls back to bg), rain fetch late = drop rain.
    wire t1_bad_cat = RAIN_FOLIAGE ? fg_bad_s1 : tree_s1 && tree_line_bad;
    wire [23:0] t1_under = (cat_op_s1 && !t1_bad_cat) ? q2 : bg_s1;
    // rain colour constant D3E1DF; per channel out = u + (((f-u)*w+4)>>>3),
    // w = {0,1,2,4}[field] -- equal to floor((u*(8-w)+f*w+4)/8) for all signs.
    wire signed [8:0] dR = $signed({1'b0,8'hD3}) - $signed({1'b0,t1_under[23:16]});
    wire signed [8:0] dG = $signed({1'b0,8'hE1}) - $signed({1'b0,t1_under[15:8]});
    wire signed [8:0] dB = $signed({1'b0,8'hDF}) - $signed({1'b0,t1_under[7:0]});
    // w=1,2,4: round((d*w)/8) == (d+2^(n-1))>>>n,
    // n=3,2,1. Alpha0 is bypassed by t1_out, so its arithmetic is unobserved.
    wire signed [8:0] rounding=rn_a_s1==3'd1 ? 9'sd4 : rn_a_s1==3'd2 ? 9'sd2 : 9'sd1;
    wire [7:0] foregroundR=rn_a_s1==3'd1 ? 8'd215 : rn_a_s1==3'd2 ? 8'd213 : 8'd212;
    wire signed [8:0] roundedR=$signed({1'b0,foregroundR})-$signed({1'b0,t1_under[23:16]});
    wire signed [8:0] qsR=rn_a_s1==3'd1 ? (roundedR>>>3) : rn_a_s1==3'd2 ? (roundedR>>>2) : (roundedR>>>1);
    wire [7:0] foregroundG=rn_a_s1==3'd1 ? 8'd229 : rn_a_s1==3'd2 ? 8'd227 : 8'd226;
    wire signed [8:0] roundedG=$signed({1'b0,foregroundG})-$signed({1'b0,t1_under[15:8]});
    wire signed [8:0] qsG=rn_a_s1==3'd1 ? (roundedG>>>3) : rn_a_s1==3'd2 ? (roundedG>>>2) : (roundedG>>>1);
    wire [7:0] foregroundB=rn_a_s1==3'd1 ? 8'd227 : rn_a_s1==3'd2 ? 8'd225 : 8'd224;
    wire signed [8:0] roundedB=$signed({1'b0,foregroundB})-$signed({1'b0,t1_under[7:0]});
    wire signed [8:0] qsB=rn_a_s1==3'd1 ? (roundedB>>>3) : rn_a_s1==3'd2 ? (roundedB>>>2) : (roundedB>>>1);
    wire [7:0] rR = t1_under[23:16] + qsR[7:0];
    wire [7:0] rG = t1_under[15:8]  + qsG[7:0];
    wire [7:0] rB = t1_under[7:0]   + qsB[7:0];
    wire [23:0] t1_out = (roi_s1 && !tv_line_bad && rn_a_s1!=3'd0)
                       ? {rR,rG,rB} : t1_under;
    assign rgb = (th_s2==2'd1) ? (line_bad ? 24'd0 : t1_out) : base_rgb;
    wire roi_next = early_vpos>=roin_y0 && early_vpos<roin_y1;
    assign y_adv = |d_yacc;
    wire tv_yadv = t0 ? tr_yadv : y_adv;   // TV-layer row advance (T2 reuses bg 4/5)
    wire [18:0] bg_next = (d_bg_word>=19'd479200) ? 19'd0 : d_bg_word+19'd800;
    // 88-A2 t1: rain covers every line, so the row advance is unconditional
    // and the frame reset happens at the LAST active line (599) -- before the
    // VS tick updates rn_base -- hence the anticipated base rn_nbase.
    // rn_line_adv is the shared 21-bit row incrementer: tvl_next and tvb2
    // differ only in their reset line (599 for y+1, 598 for y+2), so one
    // adder+mux serves both (88-A2 track-1 resource experiment).
    wire [20:0] rn_line_adv = rn_yadv ? d_tv_byte+21'd80 : d_tv_byte;
    wire [20:0] tvl_next = t1 ? ((early_vpos==11'd599) ? rn_nbase : rn_line_adv)
                    : ((early_vpos==roin_y0) ? {1'b0,frame_base} :
                       (roi_next && tv_yadv) ? d_tv_byte+{3'd0,tv_row} : d_tv_byte);
    // Capture the follow-up just after active video. Display registers have
    // already advanced at x799, so their existing adders now describe y+2
    // (rn_yacc likewise reads its already-updated state here).
    wire roi2_next = early_vpos>=roi2_y0 && early_vpos<roi2_y1;
    wire [20:0] tvb2 = t1 ? ((early_vpos==11'd598) ? rn_nbase : rn_line_adv)
                    : ((early_vpos==roi2_y0) ? {1'b0,frame_base} :
                       (roi2_next && tv_yadv) ? d_tv_byte+{3'd0,tv_row} : d_tv_byte);
    wire [20:0] tvb2_abs = tv_base_w + {2'd0, tvb2[20:2]};
    wire tree_line=gr_line || (early_vpos>=t_roi_y0 && early_vpos<t_roi_y1);
    wire gr_next=RAIN_GROUND && t1 && early_vpos>=11'd511 && early_vpos<11'd599;
    wire tree_next=gr_next || (early_vpos>=t_n1_y0 && early_vpos<t_n1_y1);
    wire gr_next2=RAIN_GROUND && t1 && early_vpos>=11'd510 && early_vpos<11'd598;
    wire tree2_next=gr_next2 || (early_vpos>=t_n2_y0 && early_vpos<t_n2_y1);
    wire [18:0] treel_next=gr_next ? (early_vpos==11'd511 ? {3'd0,gr_base} :
        early_vpos[0] ? d_tree_word+19'd40 : d_tree_word) : early_vpos==t_n1_y0 ? tree_fb :
        (tree_next && y_adv) ? d_tree_word+tree_row_w : d_tree_word;
    wire [18:0] treeb2=gr_next2 ? (early_vpos==11'd510 ? {3'd0,gr_base} :
        !early_vpos[0] ? d_tree_word+19'd40 : d_tree_word) : early_vpos==t_n2_y0 ? tree_fb :
        (tree2_next && y_adv) ? d_tree_word+tree_row_w : d_tree_word;
    wire [20:0] treeb2_abs=(gr_next2 ? GROUND_PX : tree_px_w)+{2'd0,treeb2};
    wire line_x0  = early_de && early_hpos==11'd0;
    wire line_x799= early_de && early_hpos==11'd799;
    generate if(RAIN_FOLIAGE)begin:g_cz_bram
      (* ram_style="bram" *) reg [31:0] mem[0:63];
      reg [31:0] word_q;
      // Read on the same edge that stages rn_sc_*; match the legacy page
      // visible AFTER that edge, including its x799 advance and entry reset.
      wire next_page=(pstate==P_RUN && line_x799) ? (early_vpos[0]^1'b1) :
              (pstate==P_BG1 && !pending && !done_fresh) ? 1'b0 : d_tv_page;
      always @(posedge mem_clk)if(cz_write)mem[cz_idx]<=rd_data;
      always @(posedge pix_clk)word_q<=mem[{next_page,rn_bx[6:2]}];
      assign cz_byte=rn_sc_lane_s0==0 ? word_q[7:0] :
               rn_sc_lane_s0==1 ? word_q[15:8] :
               rn_sc_lane_s0==2 ? word_q[23:16] : word_q[31:24];
    end else begin:g_cz_legacy
      (* ram_style="distributed" *) reg [7:0] m0[0:7],m1[0:7],m2[0:7],m3[0:7];
      always @(posedge mem_clk)if(cz_write)begin
       m0[cz_idx]<=rd_data[7:0];m1[cz_idx]<=rd_data[15:8];
       m2[cz_idx]<=rd_data[23:16];m3[cz_idx]<=rd_data[31:24];end
      wire [2:0] ra={d_tv_page,rn_sc_idx_s0[1:0]};
      assign cz_byte=rn_sc_lane_s0==0 ? m0[ra] :rn_sc_lane_s0==1 ? m1[ra] :
                     rn_sc_lane_s0==2 ? m2[ra] :m3[ra];
    end endgenerate
    assign busy = pstate!=P_OFF || en_s2 || active || armed || pending || tv_pend || tree_pend || top_pend || mb_s2;

    always @(posedge pix_clk or posedge pix_rst) begin
        if (pix_rst) begin
            en_s1<=0;en_s2<=0;bank_s1<=0;bank_s2<=0;mb_s1<=0;mb_s2<=0;
            done_s1<=0;done_s2<=0;done_seen<=0;
            tr_nx<=8'd0;tr_xacc<=3'd0;tr_yacc<=3'd0;
        rtoggle<=0;rkind<=0;rpage<=0;raddr<=0;rprefix<=0;
        tr_u<=6'd0;tr_hold<=7'd2;tr_base<=20'd0;
        lf_u<=5'd0;lf_adv<=8'd0;lf_base<=19'd0;lf_dwell<=3'd3;
            ct_u<=5'd0;ct_adv<=8'd0;ct_base<=16'd0;ct_dwell<=3'd2;
            rn_ph<=0;rn_bx<=0;rn_yacc<=0;rn_u<=0;rn_base<=0;
            th_s1<=0;th_s2<=0;
            rn_ph_s0<=0;rn_sc_idx_s0<=0;rn_sc_lane_s0<=0;rn_cat_s0<=0;
            cat_op_s1<=0;rn_a_s1<=0;gr_base<=0;gr_s0<=0;
            tree_pend<=0;cap_tree_addr<=0;cap_tree_valid<=0;
            d_tree_word<=0;schedule_tick<=0;
            rdy_tree0<=0;rdy_tree1<=0;tree_line_bad<=0;tree_s0<=0;tree_s1<=0;
            cap_page<=0;cap_tv_valid<=0;cap_bg_addr<=0;cap_tv_addr<=0;cap_prefix<=0;
            cap_tv_prefix<=0;
            pend_kind<=0;pend_page<=0;tv_pend<=0;tv_pend_page<=0;
            pstate<=P_OFF;exit_pend<=0;active<=0;armed<=0;underflow<=0;
            d_bg_word<=0;d_yacc<=0;d_tv_byte<=0;d_bg_page<=0;d_tv_page<=0;
            tick_phase<=0;tv_frame<=0;tv_next<=0;
            rdy_bg0<=0;rdy_bg1<=0;rdy_tv0<=0;rdy_tv1<=0;
            line_bad<=0;tv_line_bad<=0;
            xacc<=0;nx<=0;roi_s0<=0;lane_s0<=0;roi_s1<=0;bg_s1<=0;
            band_tr_s1<=0;band_s0<=0;band_sc_s0<=0;
            leaf_u<=0;leaf_dwell<=3;leaf_base<=0;d_leaf_word<=0;leaf_seg<=0;
            top_pend<=0;cap_top_valid<=0;cap_top_addr<=0;
            rdy_top0<=0;rdy_top1<=0;top_line_bad<=0;
            top_s0<=0;right_s0<=0;fg_bad_s0<=0;fg_bad_s1<=0;fg_pal_s0<=0;rsmall<=0;rpalbank<=0;
        end else begin
            en_s1<=enable; en_s2<=en_s1;
            if(!pending)rsmall<=compact_t1;
            top_s0<=top_roi;right_s0<=right_roi;
            fg_pal_s0<=right_roi ? 2'd3 : top_roi ? 2'd2 : gr_roi ? 2'd0 : 2'd1;
            fg_bad_s0<=((right_roi || top_roi) && top_line_bad)||(tree_roi && tree_line_bad);
            fg_bad_s1<=fg_bad_s0;
            bank_s1<=bg_bank_in; bank_s2<=bank_s1;
            th_s1<=dyn_theme; th_s2<=th_s1;
            mb_s1<=mem_busy; mb_s2<=mb_s1;
            done_s1<=done_toggle; done_s2<=done_s1;
            roi_s0 <= armed && early_de &&
                ((roi_line && early_hpos>=roi_x0 && early_hpos<roi_x1) || tree_roi);
            tree_s0<=tree_roi; tree_s1<=tree_s0;
            lane_s0 <= right_roi ? right_col[1:0] : top_roi || gr_roi ? early_hpos[2:1] : t1_rain ? rn_bx[1:0] : (layer_lane+layer_x[1:0]);
            band_s0 <= band_zone; band_sc_s0 <= {1'b0,tr_nx};
            band_tr_s1 <= band_s0 && idx_byte==8'd0 && band_byte!=8'd0;
            // 88-A2: for t1 every active pixel is rain-covered (alpha may be
            // 0); the rain staging rides the same two-stage pipeline as
            // roi_s1/lane_s0 so rn_a_s1 lands with q2/bg_s1 at the blend.
            roi_s1 <= roi_s0 && (t1 || idx_byte!=8'd0 || (band_s0 && band_byte!=8'd0));
            rn_ph_s0 <= rn_ph;
            rn_sc_idx_s0 <= RAIN_FOLIAGE ? rn_bx[6:2] : rn_bx[6:2]-5'd8;   // row word (byte>>2) minus 8
            rn_sc_lane_s0 <= rn_bx[1:0];
            rn_cat_s0 <= t1 && (tree_roi || top_roi || right_roi);
            gr_s0<=armed && early_de && gr_roi;
            cat_op_s1 <= (tree_s0 || top_s0 || right_s0) && idx_byte!=8'd0;
            rn_a_s1 <= gr_s0 && !RAIN_FOLIAGE ? 3'd0 : (rn_a2==2'd3) ? 3'd4 : {1'b0,rn_a2};
            bg_s1<=q0;
            // 88-A2 rain x-DDA: standalone block -- parking it inside the
            // mid-line restart chain below would stall it one cycle at x343
            // (the 88-a1 nx-stall lesson) and shift every cat-zone column.
            if (early_hpos==11'd1055) begin rn_ph<=4'd0; rn_bx<=7'd0; end
            else if (early_de) begin
                rn_ph <= (rn_ph==4'd9) ? 4'd0 : rn_ph+4'd1;
                if (rn_ph==4'd9) rn_bx <= rn_bx+7'd1;
            end
            // x DDA: floor(4x/5) incrementally. Reset on the last blank
            // cycle so nx(0)=0 is already valid when pixel 0 arrives.
            if (early_hpos==11'd1055) begin nx<=0; xacc<=0;
                tr_nx<=8'd0; tr_xacc<=3'd0; end
            // Night: restart at the disjoint tree ROI. floor(4*253/5)-202=0,
            // with phase 2; this avoids a full-width subtract on every pixel.
            // 88-A1: now strictly T2 (was !t0; T1 must not fire it).
            else if(dyn_theme==2'd2 && early_hpos==11'd252)begin nx<=0;xacc<=2;end
            // 88-A1: T1 cat restarts at its ROI entry x344 (canvas 275); the
            // entry phase is (4*344) mod 5 = 1. Same intentional mid-line
            // restart shape as night x252 (the skipped advance IS the reset).
            else if(t1 && early_hpos==11'd343)begin nx<=0;xacc<=3'd1;end
            else begin
                if (early_de) begin
                    if (|xacc) begin xacc<=xacc-3'd1; nx<=nx+1'b1; end
                    else xacc<=3'd4;
                end
                // train 3/5 column accumulator; its reset rides INSIDE this
                // branch so the nx DDA above still advances on the reset
                // cycle (88-a1 fix: an else-chain branch at x269 stalled nx
                // one cycle and shifted every leaf column >=270 right by one).
                if (early_de && t0 && early_hpos>=roi_x0 && early_hpos<roi_x1) begin
                    if (tr_xadv) begin tr_xacc<=tr_xacc-3'd2; tr_nx<=tr_nx+8'd1; end
                    else tr_xacc<=tr_xacc+3'd3;
                end
                else if (early_de && t0 && early_hpos==roi_x0-11'd1) begin
                    tr_nx<=8'd0; tr_xacc<=3'd0; end
            end
            // transaction completion -> readiness
            if (done_fresh) begin
                done_seen<=done_s2;
                case (pend_kind)
                    K_BG: if (pend_page) rdy_bg1<=1; else rdy_bg0<=1;
                    K_TV: if (pend_page) rdy_tv1<=1; else rdy_tv0<=1;
                    K_TREE: if(pend_page)rdy_tree1<=1;else rdy_tree0<=1;
                    K_TOP: if(pend_page)rdy_top1<=1;else rdy_top0<=1;
                    default: ;
                endcase
            end
            case (pstate)
                P_OFF: if (en_s2) pstate<=P_WAIT_FS;
                P_WAIT_FS: if (frame_start && grant_pix) begin
                    active<=1;
                    tick_phase<=0; tv_frame<=0; exit_pend<=0;
                    schedule_tick<=0;
                    tr_u<=6'd0; tr_hold<=7'd2; tr_base<=20'd0;
                    tr_yacc<=3'd0;
                    lf_u<=5'd0; lf_adv<=8'd0; lf_base<=19'd0; lf_dwell<=3'd3;
                    ct_u<=5'd0; ct_adv<=8'd0; ct_base<=16'd0; ct_dwell<=3'd2;
                    rn_u<=6'd0; rn_base<=21'd0; rn_yacc<=3'd0;gr_base<=0;
                    leaf_u<=0;leaf_dwell<=3;leaf_base<=0;d_leaf_word<=0;leaf_seg<=0;
                    rkind<=K_PAL; rpage<=0; rpalbank<=0; raddr<=tv_pal_w;
                    rprefix<=0; pend_kind<=K_PAL; pend_page<=0;
                    rtoggle<=~rtoggle;
                    pstate<=P_PAL;
                end
                P_PAL: if (!pending && !done_fresh) begin
                    if (t1) begin
                        // 88-A2: prefetch rain row 0 into TV page 0 -- with a
                        // fullscreen layer, lines 0/1 have no natural fetcher
                        // (the steady capture-at-y for y+2 starts at line 0).
                        rkind<=K_TV; rpage<=1'b0; raddr<=tv_base_w; rprefix<=8'd0;
                        pend_kind<=K_TV; pend_page<=1'b0;
                        rtoggle<=~rtoggle; pstate<=P_RN1;
                    end else begin
                        // 88-a1: both themes load page-1 palette (night tree pal /
                        // morning leaves pal); night path value-identical.
                        rkind<=K_PAL;rpage<=1;rpalbank<=1;raddr<=tree_pal_w;pend_kind<=K_PAL;pend_page<=1;
                        rtoggle<=~rtoggle;pstate<=P_BG0;
                    end
                end
                P_RN1: if (!pending && !done_fresh) begin
                    rkind<=K_PAL;rpage<=1;rpalbank<=1;raddr<=tree_pal_w;pend_kind<=K_PAL;pend_page<=1;
                    rtoggle<=~rtoggle;pstate<=RAIN_FOLIAGE ? P_TOPPAL : P_BG0;
                end
                P_TOPPAL: if(!pending && !done_fresh)begin
                    rkind<=K_PAL;rpage<=0;rpalbank<=2;raddr<=TOP_PAL;pend_kind<=K_PAL;pend_page<=0;
                    rtoggle<=~rtoggle;pstate<=P_RIGHTPAL;
                end
                P_RIGHTPAL: if(!pending && !done_fresh)begin
                    rkind<=K_PAL;rpage<=0;rpalbank<=3;raddr<=RIGHT_PAL;pend_kind<=K_PAL;pend_page<=0;
                    rtoggle<=~rtoggle;pstate<=P_TOP0;
                end
                P_TOP0: if(!pending && !done_fresh)begin
                    rkind<=K_TOP;rpage<=0;raddr<=TOP_PX;pend_kind<=K_TOP;pend_page<=0;
                    rtoggle<=~rtoggle;pstate<=P_BG0;
                end
                P_BG0: if (!pending && !done_fresh) begin
                    rkind<=K_BG; rpage<=0; raddr<=bank_base;
                    rprefix<=0; pend_kind<=K_BG; pend_page<=0;
                    rtoggle<=~rtoggle;
                    pstate<=P_BG1;
                end
                P_BG1: if (!pending && !done_fresh) begin
                    // line 0 is prefetched; the steady rule "at line k x0
                    // request line k+1" starts with r_y=1 at line 0's x0, so
                    // a refetch always targets the page opposite the one on
                    // screen (never overwrites a displayed page).
                    armed<=1;
                    d_bg_word<=0; d_yacc<=0; d_tv_byte<=0;
                    d_bg_page<=0; d_tv_page<=0;
                    // next-line (1) descriptor: row words 800..1599
                    cap_page<=1'b1; cap_bg_addr<=bank_base+21'd768;
                    cap_prefix<=8'd32; cap_tv_valid<=1'b0;cap_tree_valid<=0;
                    // 88-A2: line 1's rain fetch rides the normal x0 queue;
                    // its descriptor is primed here (row 0, TV page 1).
                    if (t1) begin
                        cap_tv_valid<=1'b1; cap_tv_addr<=tv_base_w;
                        cap_tv_prefix<=8'd0;
                        cap_top_valid<=RAIN_FOLIAGE;cap_top_addr<=TOP_PX;
                    end
                    pstate<=P_RUN;
                end
                P_RUN: begin
                    if (!en_s2) exit_pend<=1;
                    if (frame_start) begin
                        if (exit_pend || !en_s2) begin
                            tv_pend<=0;tree_pend<=0;top_pend<=0; pstate<=P_EXIT;
                        end
                        else if (tick_carry) begin
                            tick_phase<=next_phase;
                            if (t0) begin
                                // morning train generator (173-tick loop)
                                if (tr_hold>7'd1) tr_hold<=tr_hold-7'd1;
                                else begin
                                    tr_u<=tr_nu; tr_hold<=tr_dnu;
                                    tr_base<=(tr_u==6'd53) ? 20'd0 : tr_base+20'd18144;
                                end
                                // 88-a1: leaves 346-tick dwell schedule
                                if (lf_dwell>3'd1) lf_dwell<=lf_dwell-3'd1;
                                else begin
                                    lf_dwell <= LF3_V[lf_adv] ? 3'd3 : 3'd2;
                                    lf_adv   <= (lf_adv==8'd167) ? 8'd0 : lf_adv+8'd1;
                                    if (lf_u==5'd27) begin lf_u<=5'd0; lf_base<=19'd0; end
                                    else begin lf_u<=lf_u+5'd1; lf_base<=lf_base+19'd9424; end
                                end
                            end else if (t1) begin
                                // 88-A1: cat 360-tick dwell schedule. At entry
                                // the engine sits just past advance k (frame
                                // k%24), so the next dwell is CAT_DV[k+1].
                                if (ct_dwell>3'd1) ct_dwell<=ct_dwell-3'd1;
                                else begin
                                    ct_dwell <= CAT_DV[ct_nadv] ? 3'd1 : 3'd2;
                                    ct_adv   <= ct_nadv;
                                    if (ct_u==5'd23) begin ct_u<=5'd0; ct_base<=16'd0; end
                                    else begin ct_u<=ct_u+5'd1; ct_base<=ct_base+16'd2400; end
                                end
                                if(RAIN_FOLIAGE)begin
                                    if(leaf_dwell>2'd1)leaf_dwell<=leaf_dwell-2'd1;
                                    else begin leaf_dwell<=3;leaf_u<=leaf_u==4'd11 ? 4'd0 : leaf_u+4'd1;leaf_base<=leaf_step;end
                                end
                                // 88-A2: rain advances every tick (dwell 1)
                                rn_u    <= (rn_u==6'd59) ? 6'd0 : rn_u+6'd1;
                                rn_base <= rn_step;
                                if(rn_u[0])gr_base<=(rn_u==6'd59) ? 16'd0 : gr_base+16'd1760;
                            end else begin
                                schedule_tick<=schedule_tick==6'd33 ? 6'd0 : schedule_tick+1'b1;
                                tv_next = tv_frame>=5'd15 ? tv_frame-5'd15 : tv_frame+5'd2;
                                tv_frame<=tv_next;
                            end
                        end else tick_phase<=next_phase;
                    end
                end
                P_EXIT: if (!pending && !tv_pend && !tree_pend && !mb_s2) begin
                    active<=0; armed<=0;
                    rdy_bg0<=0; rdy_bg1<=0; rdy_tv0<=0; rdy_tv1<=0;rdy_tree0<=0;rdy_tree1<=0;
                    pstate<=P_OFF;
                end
                default: pstate<=P_OFF;
            endcase
            // line end (x799): advance display regs to the next line and
            // capture that line's request descriptor in the same cycle
            if (pstate==P_RUN && line_x799) begin
                d_yacc <= y_adv ? d_yacc-3'd1 : 3'd4;
                if (t0 && early_vpos>=roi_y0 && early_vpos<roi_y1) begin
                    if (tr_yadv) tr_yacc<=tr_yacc-3'd2;
                    else tr_yacc<=tr_yacc+3'd3;
                end
                d_bg_word <= bg_next;
                d_bg_page <= early_vpos[0] ^ 1'b1;
                d_tv_page <= early_vpos[0] ^ 1'b1;
                d_tv_byte <= tvl_next;d_tree_word<=treel_next;
                if(compact_t1)begin
                    if(early_vpos==11'd599)begin d_leaf_word<=leaf_nbase;leaf_seg<=0;end
                    else begin
                        if(top_line && leaf_adv)d_leaf_word<=leaf_line_adv;
                        if(early_vpos==11'd204)leaf_seg<=1;
                        if(early_vpos==11'd287)leaf_seg<=2;
                    end
                end
                // 88-A2: rain 2/5 row DDA (mirror of d_yacc); line 0 of the
                // next frame starts from phase 0 (600 lines = exact 240 rows).
                if (t1 && early_vpos==11'd599) rn_yacc<=3'd0;
                else rn_yacc <= rn_yadv ? rn_yacc-3'd3 : rn_yacc+3'd2;
            end
            // Real color_bar increments vpos within horizontal blanking (x839),
            // so capture at x803 while the outgoing row tag is still stable.
            if(pstate==P_RUN && early_hpos==11'd803 && early_vpos<11'd600)begin
                cap_page <= early_vpos[0];
                cap_bg_addr <= bank_base + {bg_next[18:8],8'd0};
                cap_prefix <= bg_next[7:0];
                // Queue payloads use these capture registers directly. Hold
                // them if a missed deadline still has a follow-up to issue.
                if(!tree_pend && !tv_pend && !top_pend)begin
                cap_tree_valid<=tree2_next;cap_tree_addr<=compact_t1 ? {treeb2_abs[20:6],6'd0} : {treeb2_abs[20:8],8'd0};
                cap_top_valid<=top2_next;cap_top_addr<={topb2_abs[20:2],2'd0};
                cap_tv_valid <= roi2_next;
                cap_tv_addr <= compact_t1 ? {tvb2_abs[20:6],6'd0} : {tvb2_abs[20:8],8'd0};
                cap_tv_prefix <= compact_t1 ? {2'd0,tvb2_abs[5:0]} : tvb2_abs[7:0];
                end else underflow<=1;
            end
            // line start (x0): readiness checks + next-line requests
            if (pstate==P_RUN && line_x0) begin
                line_bad<=0; tv_line_bad<=0;tree_line_bad<=0;top_line_bad<=0;
                if(top_line)begin
                    if(!(d_tv_page ? rdy_top1 : rdy_top0))begin top_line_bad<=1;underflow<=1;end
                    if(d_tv_page)rdy_top1<=0;else rdy_top0<=0;
                end

                if (!(d_bg_page ? rdy_bg1 : rdy_bg0)) begin
                    line_bad<=1; underflow<=1;
                end
                if (roi_line && !(d_tv_page ? rdy_tv1 : rdy_tv0)) begin
                    tv_line_bad<=1; underflow<=1;
                end
                if(tree_line)begin
                    if(!(d_bg_page ? rdy_tree1 : rdy_tree0))begin tree_line_bad<=1;underflow<=1;end
                    if(d_bg_page)rdy_tree1<=0;else rdy_tree0<=0;
                end
                if (d_bg_page) rdy_bg1<=0; else rdy_bg0<=0;
                if (roi_line) begin
                    if (d_tv_page) rdy_tv1<=0; else rdy_tv0<=0;
                end
                if (!pending && !tv_pend && !tree_pend && !top_pend) begin
                    rkind<=K_BG; rpage<=cap_page;
                    raddr<=cap_bg_addr; rprefix<=cap_prefix;
                    pend_kind<=K_BG; pend_page<=cap_page;
                    if (cap_page) rdy_bg1<=0; else rdy_bg0<=0;
                    if(cap_tree_valid)begin tree_pend<=1;tv_pend_page<=cap_page;end
                    if(cap_top_valid)begin top_pend<=1;tv_pend_page<=cap_page;end
                    if (cap_tv_valid) begin
                        tv_pend<=1; tv_pend_page<=cap_page;
                    end
                    rtoggle<=~rtoggle;
                end else underflow<=1;   // line lost to an outstanding request
            end
            if(pstate==P_RUN && top_pend && !tv_pend && !pending && !done_fresh && !line_x0)begin
                top_pend<=0;rkind<=K_TOP;rpage<=tv_pend_page;raddr<=cap_top_addr;rprefix<=0;
                pend_kind<=K_TOP;pend_page<=tv_pend_page;rtoggle<=~rtoggle;
                if(tv_pend_page)rdy_top1<=0;else rdy_top0<=0;
            end

            // TV block follows its bg block (captured descriptor)
            if(pstate==P_RUN && tree_pend && !top_pend && !tv_pend && !pending && !done_fresh && !line_x0)begin
                tree_pend<=0;rkind<=K_TREE;rpage<=tv_pend_page;raddr<=cap_tree_addr;
                pend_kind<=K_TREE;pend_page<=tv_pend_page;rtoggle<=~rtoggle;
                if(tv_pend_page)rdy_tree1<=0;else rdy_tree0<=0;
            end
            if (pstate==P_RUN && tv_pend && !pending && !done_fresh && !line_x0) begin
                tv_pend<=0;
                rkind<=K_TV; rpage<=tv_pend_page; raddr<=cap_tv_addr;
                rprefix<=cap_tv_prefix;   // 88-a1: band side cache word offset
                pend_kind<=K_TV; pend_page<=tv_pend_page;
                if (tv_pend_page) rdy_tv1<=0; else rdy_tv0<=0;
                rtoggle<=~rtoggle;
            end
            // Preparation is cancellable too. Retire any accepted descriptor;
            // an unissued TV follow-up carries no bridge ownership to drain.
            if (pstate!=P_OFF && pstate!=P_RUN && pstate!=P_EXIT && !en_s2) begin
                tv_pend<=0;tree_pend<=0;top_pend<=0; pstate<=P_EXIT;
            end
        end
    end
endmodule

// Production handover wiring, also instantiated by tb_night_handover.
// Keep cache/descriptor ownership until the host has observed renderer drain.
// A new fullscreen request on render exit is necessary: the raster's request
// at that VS edge was already acknowledged by the external owner.
module night_scene_link #(parameter CONTINUOUS=0) (
    input wire mem_clk,mem_rst,pix_clk,pix_rst,
    input wire scene_lock,render_active,menu_view,grant_mem,
    input wire raster_req,full_ack,pixel_pop,
    output wire owner_mem,owner_pix,grant_pix,
    output wire full_req,raster_ack,full_pop,
    input wire transition_visible
);
    reg lock_m1,lock_m2,lock_p1,lock_p2,grant_p1,grant_p2;
    reg active_d,restore_req;
    assign owner_mem=lock_m2;
    assign owner_pix=lock_p2;
    assign grant_pix=grant_p2;
    assign full_req=raster_req || restore_req;
    assign raster_ack=(lock_p2 || menu_view) ? grant_p2 : full_ack;
    assign full_pop=pixel_pop && !render_active && !(CONTINUOUS && transition_visible);
    always @(posedge mem_clk or posedge mem_rst)
        if(mem_rst)begin lock_m1<=0;lock_m2<=0;end
        else begin lock_m1<=scene_lock;lock_m2<=lock_m1;end
    always @(posedge pix_clk or posedge pix_rst)
        if(pix_rst)begin
            lock_p1<=0;lock_p2<=0;grant_p1<=0;grant_p2<=0;
            active_d<=0;restore_req<=0;
        end else begin
            lock_p1<=scene_lock;lock_p2<=lock_p1;
            grant_p1<=grant_mem;grant_p2<=grant_p1;
            active_d<=render_active;
            if(active_d && !render_active)restore_req<=1;
            else if(full_ack && !lock_p2)restore_req<=0;
        end
endmodule

// Two 16-bit schedule tables share a 512x16 synchronous BRAM9K ROM.
// Alternate slots every pixel clock; both offsets settle during VS blanking.
// Units: TV words, tree words/16. PXAN schedule repeats every 34 ticks.
// 89-A1 P3: combinational read in the proven gamma_rom form (case directly
// off the port -> BRAM; wrapping the case in an enable register broke TD's
// ROM extraction and dropped it to ~100 LUT). The caller now captures with
// an explicit enable, so outside a refill nothing clocks and the address
// nets are static.
module night_schedule_rom(input wire [8:0] addr,output reg [15:0] data);
    always @* case(addr)
        9'd0:data<=16'h0000;
        9'd1:data<=16'h138a;
        9'd2:data<=16'h2714;
        9'd3:data<=16'h3a9e;
        9'd4:data<=16'h4e28;
        9'd5:data<=16'h61b2;
        9'd6:data<=16'h753c;
        9'd7:data<=16'h88c6;
        9'd8:data<=16'h9c50;
        9'd9:data<=16'h09c5;
        9'd10:data<=16'h1d4f;
        9'd11:data<=16'h30d9;
        9'd12:data<=16'h4463;
        9'd13:data<=16'h57ed;
        9'd14:data<=16'h6b77;
        9'd15:data<=16'h7f01;
        9'd16:data<=16'h928b;
        9'd17:data<=16'h0000;
        9'd18:data<=16'h138a;
        9'd19:data<=16'h2714;
        9'd20:data<=16'h3a9e;
        9'd21:data<=16'h4e28;
        9'd22:data<=16'h61b2;
        9'd23:data<=16'h753c;
        9'd24:data<=16'h88c6;
        9'd25:data<=16'h9c50;
        9'd26:data<=16'h09c5;
        9'd27:data<=16'h1d4f;
        9'd28:data<=16'h30d9;
        9'd29:data<=16'h4463;
        9'd30:data<=16'h57ed;
        9'd31:data<=16'h6b77;
        9'd32:data<=16'h7f01;
        9'd33:data<=16'h928b;
        9'd34:data<=16'h0000;
        9'd35:data<=16'h0000;
        9'd36:data<=16'h0000;
        9'd37:data<=16'h0000;
        9'd38:data<=16'h0000;
        9'd39:data<=16'h0000;
        9'd40:data<=16'h0000;
        9'd41:data<=16'h0000;
        9'd42:data<=16'h0000;
        9'd43:data<=16'h0000;
        9'd44:data<=16'h0000;
        9'd45:data<=16'h0000;
        9'd46:data<=16'h0000;
        9'd47:data<=16'h0000;
        9'd48:data<=16'h0000;
        9'd49:data<=16'h0000;
        9'd50:data<=16'h0000;
        9'd51:data<=16'h0000;
        9'd52:data<=16'h0000;
        9'd53:data<=16'h0000;
        9'd54:data<=16'h0000;
        9'd55:data<=16'h0000;
        9'd56:data<=16'h0000;
        9'd57:data<=16'h0000;
        9'd58:data<=16'h0000;
        9'd59:data<=16'h0000;
        9'd60:data<=16'h0000;
        9'd61:data<=16'h0000;
        9'd62:data<=16'h0000;
        9'd63:data<=16'h0000;
        9'd64:data<=16'h0000;
        9'd65:data<=16'h0000;
        9'd66:data<=16'h0000;
        9'd67:data<=16'h0000;
        9'd68:data<=16'h0000;
        9'd69:data<=16'h0000;
        9'd70:data<=16'h0000;
        9'd71:data<=16'h0000;
        9'd72:data<=16'h0000;
        9'd73:data<=16'h0000;
        9'd74:data<=16'h0000;
        9'd75:data<=16'h0000;
        9'd76:data<=16'h0000;
        9'd77:data<=16'h0000;
        9'd78:data<=16'h0000;
        9'd79:data<=16'h0000;
        9'd80:data<=16'h0000;
        9'd81:data<=16'h0000;
        9'd82:data<=16'h0000;
        9'd83:data<=16'h0000;
        9'd84:data<=16'h0000;
        9'd85:data<=16'h0000;
        9'd86:data<=16'h0000;
        9'd87:data<=16'h0000;
        9'd88:data<=16'h0000;
        9'd89:data<=16'h0000;
        9'd90:data<=16'h0000;
        9'd91:data<=16'h0000;
        9'd92:data<=16'h0000;
        9'd93:data<=16'h0000;
        9'd94:data<=16'h0000;
        9'd95:data<=16'h0000;
        9'd96:data<=16'h0000;
        9'd97:data<=16'h0000;
        9'd98:data<=16'h0000;
        9'd99:data<=16'h0000;
        9'd100:data<=16'h0000;
        9'd101:data<=16'h0000;
        9'd102:data<=16'h0000;
        9'd103:data<=16'h0000;
        9'd104:data<=16'h0000;
        9'd105:data<=16'h0000;
        9'd106:data<=16'h0000;
        9'd107:data<=16'h0000;
        9'd108:data<=16'h0000;
        9'd109:data<=16'h0000;
        9'd110:data<=16'h0000;
        9'd111:data<=16'h0000;
        9'd112:data<=16'h0000;
        9'd113:data<=16'h0000;
        9'd114:data<=16'h0000;
        9'd115:data<=16'h0000;
        9'd116:data<=16'h0000;
        9'd117:data<=16'h0000;
        9'd118:data<=16'h0000;
        9'd119:data<=16'h0000;
        9'd120:data<=16'h0000;
        9'd121:data<=16'h0000;
        9'd122:data<=16'h0000;
        9'd123:data<=16'h0000;
        9'd124:data<=16'h0000;
        9'd125:data<=16'h0000;
        9'd126:data<=16'h0000;
        9'd127:data<=16'h0000;
        9'd128:data<=16'h0000;
        9'd129:data<=16'h0000;
        9'd130:data<=16'h0000;
        9'd131:data<=16'h0000;
        9'd132:data<=16'h0000;
        9'd133:data<=16'h0000;
        9'd134:data<=16'h0000;
        9'd135:data<=16'h0000;
        9'd136:data<=16'h0000;
        9'd137:data<=16'h0000;
        9'd138:data<=16'h0000;
        9'd139:data<=16'h0000;
        9'd140:data<=16'h0000;
        9'd141:data<=16'h0000;
        9'd142:data<=16'h0000;
        9'd143:data<=16'h0000;
        9'd144:data<=16'h0000;
        9'd145:data<=16'h0000;
        9'd146:data<=16'h0000;
        9'd147:data<=16'h0000;
        9'd148:data<=16'h0000;
        9'd149:data<=16'h0000;
        9'd150:data<=16'h0000;
        9'd151:data<=16'h0000;
        9'd152:data<=16'h0000;
        9'd153:data<=16'h0000;
        9'd154:data<=16'h0000;
        9'd155:data<=16'h0000;
        9'd156:data<=16'h0000;
        9'd157:data<=16'h0000;
        9'd158:data<=16'h0000;
        9'd159:data<=16'h0000;
        9'd160:data<=16'h0000;
        9'd161:data<=16'h0000;
        9'd162:data<=16'h0000;
        9'd163:data<=16'h0000;
        9'd164:data<=16'h0000;
        9'd165:data<=16'h0000;
        9'd166:data<=16'h0000;
        9'd167:data<=16'h0000;
        9'd168:data<=16'h0000;
        9'd169:data<=16'h0000;
        9'd170:data<=16'h0000;
        9'd171:data<=16'h0000;
        9'd172:data<=16'h0000;
        9'd173:data<=16'h0000;
        9'd174:data<=16'h0000;
        9'd175:data<=16'h0000;
        9'd176:data<=16'h0000;
        9'd177:data<=16'h0000;
        9'd178:data<=16'h0000;
        9'd179:data<=16'h0000;
        9'd180:data<=16'h0000;
        9'd181:data<=16'h0000;
        9'd182:data<=16'h0000;
        9'd183:data<=16'h0000;
        9'd184:data<=16'h0000;
        9'd185:data<=16'h0000;
        9'd186:data<=16'h0000;
        9'd187:data<=16'h0000;
        9'd188:data<=16'h0000;
        9'd189:data<=16'h0000;
        9'd190:data<=16'h0000;
        9'd191:data<=16'h0000;
        9'd192:data<=16'h0000;
        9'd193:data<=16'h0000;
        9'd194:data<=16'h0000;
        9'd195:data<=16'h0000;
        9'd196:data<=16'h0000;
        9'd197:data<=16'h0000;
        9'd198:data<=16'h0000;
        9'd199:data<=16'h0000;
        9'd200:data<=16'h0000;
        9'd201:data<=16'h0000;
        9'd202:data<=16'h0000;
        9'd203:data<=16'h0000;
        9'd204:data<=16'h0000;
        9'd205:data<=16'h0000;
        9'd206:data<=16'h0000;
        9'd207:data<=16'h0000;
        9'd208:data<=16'h0000;
        9'd209:data<=16'h0000;
        9'd210:data<=16'h0000;
        9'd211:data<=16'h0000;
        9'd212:data<=16'h0000;
        9'd213:data<=16'h0000;
        9'd214:data<=16'h0000;
        9'd215:data<=16'h0000;
        9'd216:data<=16'h0000;
        9'd217:data<=16'h0000;
        9'd218:data<=16'h0000;
        9'd219:data<=16'h0000;
        9'd220:data<=16'h0000;
        9'd221:data<=16'h0000;
        9'd222:data<=16'h0000;
        9'd223:data<=16'h0000;
        9'd224:data<=16'h0000;
        9'd225:data<=16'h0000;
        9'd226:data<=16'h0000;
        9'd227:data<=16'h0000;
        9'd228:data<=16'h0000;
        9'd229:data<=16'h0000;
        9'd230:data<=16'h0000;
        9'd231:data<=16'h0000;
        9'd232:data<=16'h0000;
        9'd233:data<=16'h0000;
        9'd234:data<=16'h0000;
        9'd235:data<=16'h0000;
        9'd236:data<=16'h0000;
        9'd237:data<=16'h0000;
        9'd238:data<=16'h0000;
        9'd239:data<=16'h0000;
        9'd240:data<=16'h0000;
        9'd241:data<=16'h0000;
        9'd242:data<=16'h0000;
        9'd243:data<=16'h0000;
        9'd244:data<=16'h0000;
        9'd245:data<=16'h0000;
        9'd246:data<=16'h0000;
        9'd247:data<=16'h0000;
        9'd248:data<=16'h0000;
        9'd249:data<=16'h0000;
        9'd250:data<=16'h0000;
        9'd251:data<=16'h0000;
        9'd252:data<=16'h0000;
        9'd253:data<=16'h0000;
        9'd254:data<=16'h0000;
        9'd255:data<=16'h0000;
        9'd256:data<=16'h0000;
        9'd257:data<=16'h066d;
        9'd258:data<=16'h0cda;
        9'd259:data<=16'h1347;
        9'd260:data<=16'h19b4;
        9'd261:data<=16'h2021;
        9'd262:data<=16'h268e;
        9'd263:data<=16'h2cfb;
        9'd264:data<=16'h3368;
        9'd265:data<=16'h39d5;
        9'd266:data<=16'h4042;
        9'd267:data<=16'h46af;
        9'd268:data<=16'h4d1c;
        9'd269:data<=16'h5389;
        9'd270:data<=16'h59f6;
        9'd271:data<=16'h6063;
        9'd272:data<=16'h66d0;
        9'd273:data<=16'h66d0;
        9'd274:data<=16'h6063;
        9'd275:data<=16'h59f6;
        9'd276:data<=16'h5389;
        9'd277:data<=16'h4d1c;
        9'd278:data<=16'h46af;
        9'd279:data<=16'h4042;
        9'd280:data<=16'h39d5;
        9'd281:data<=16'h3368;
        9'd282:data<=16'h2cfb;
        9'd283:data<=16'h268e;
        9'd284:data<=16'h2021;
        9'd285:data<=16'h19b4;
        9'd286:data<=16'h1347;
        9'd287:data<=16'h0cda;
        9'd288:data<=16'h066d;
        9'd289:data<=16'h0000;
        9'd290:data<=16'h0000;
        9'd291:data<=16'h0000;
        9'd292:data<=16'h0000;
        9'd293:data<=16'h0000;
        9'd294:data<=16'h0000;
        9'd295:data<=16'h0000;
        9'd296:data<=16'h0000;
        9'd297:data<=16'h0000;
        9'd298:data<=16'h0000;
        9'd299:data<=16'h0000;
        9'd300:data<=16'h0000;
        9'd301:data<=16'h0000;
        9'd302:data<=16'h0000;
        9'd303:data<=16'h0000;
        9'd304:data<=16'h0000;
        9'd305:data<=16'h0000;
        9'd306:data<=16'h0000;
        9'd307:data<=16'h0000;
        9'd308:data<=16'h0000;
        9'd309:data<=16'h0000;
        9'd310:data<=16'h0000;
        9'd311:data<=16'h0000;
        9'd312:data<=16'h0000;
        9'd313:data<=16'h0000;
        9'd314:data<=16'h0000;
        9'd315:data<=16'h0000;
        9'd316:data<=16'h0000;
        9'd317:data<=16'h0000;
        9'd318:data<=16'h0000;
        9'd319:data<=16'h0000;
        9'd320:data<=16'h0000;
        9'd321:data<=16'h0000;
        9'd322:data<=16'h0000;
        9'd323:data<=16'h0000;
        9'd324:data<=16'h0000;
        9'd325:data<=16'h0000;
        9'd326:data<=16'h0000;
        9'd327:data<=16'h0000;
        9'd328:data<=16'h0000;
        9'd329:data<=16'h0000;
        9'd330:data<=16'h0000;
        9'd331:data<=16'h0000;
        9'd332:data<=16'h0000;
        9'd333:data<=16'h0000;
        9'd334:data<=16'h0000;
        9'd335:data<=16'h0000;
        9'd336:data<=16'h0000;
        9'd337:data<=16'h0000;
        9'd338:data<=16'h0000;
        9'd339:data<=16'h0000;
        9'd340:data<=16'h0000;
        9'd341:data<=16'h0000;
        9'd342:data<=16'h0000;
        9'd343:data<=16'h0000;
        9'd344:data<=16'h0000;
        9'd345:data<=16'h0000;
        9'd346:data<=16'h0000;
        9'd347:data<=16'h0000;
        9'd348:data<=16'h0000;
        9'd349:data<=16'h0000;
        9'd350:data<=16'h0000;
        9'd351:data<=16'h0000;
        9'd352:data<=16'h0000;
        9'd353:data<=16'h0000;
        9'd354:data<=16'h0000;
        9'd355:data<=16'h0000;
        9'd356:data<=16'h0000;
        9'd357:data<=16'h0000;
        9'd358:data<=16'h0000;
        9'd359:data<=16'h0000;
        9'd360:data<=16'h0000;
        9'd361:data<=16'h0000;
        9'd362:data<=16'h0000;
        9'd363:data<=16'h0000;
        9'd364:data<=16'h0000;
        9'd365:data<=16'h0000;
        9'd366:data<=16'h0000;
        9'd367:data<=16'h0000;
        9'd368:data<=16'h0000;
        9'd369:data<=16'h0000;
        9'd370:data<=16'h0000;
        9'd371:data<=16'h0000;
        9'd372:data<=16'h0000;
        9'd373:data<=16'h0000;
        9'd374:data<=16'h0000;
        9'd375:data<=16'h0000;
        9'd376:data<=16'h0000;
        9'd377:data<=16'h0000;
        9'd378:data<=16'h0000;
        9'd379:data<=16'h0000;
        9'd380:data<=16'h0000;
        9'd381:data<=16'h0000;
        9'd382:data<=16'h0000;
        9'd383:data<=16'h0000;
        9'd384:data<=16'h0000;
        9'd385:data<=16'h0000;
        9'd386:data<=16'h0000;
        9'd387:data<=16'h0000;
        9'd388:data<=16'h0000;
        9'd389:data<=16'h0000;
        9'd390:data<=16'h0000;
        9'd391:data<=16'h0000;
        9'd392:data<=16'h0000;
        9'd393:data<=16'h0000;
        9'd394:data<=16'h0000;
        9'd395:data<=16'h0000;
        9'd396:data<=16'h0000;
        9'd397:data<=16'h0000;
        9'd398:data<=16'h0000;
        9'd399:data<=16'h0000;
        9'd400:data<=16'h0000;
        9'd401:data<=16'h0000;
        9'd402:data<=16'h0000;
        9'd403:data<=16'h0000;
        9'd404:data<=16'h0000;
        9'd405:data<=16'h0000;
        9'd406:data<=16'h0000;
        9'd407:data<=16'h0000;
        9'd408:data<=16'h0000;
        9'd409:data<=16'h0000;
        9'd410:data<=16'h0000;
        9'd411:data<=16'h0000;
        9'd412:data<=16'h0000;
        9'd413:data<=16'h0000;
        9'd414:data<=16'h0000;
        9'd415:data<=16'h0000;
        9'd416:data<=16'h0000;
        9'd417:data<=16'h0000;
        9'd418:data<=16'h0000;
        9'd419:data<=16'h0000;
        9'd420:data<=16'h0000;
        9'd421:data<=16'h0000;
        9'd422:data<=16'h0000;
        9'd423:data<=16'h0000;
        9'd424:data<=16'h0000;
        9'd425:data<=16'h0000;
        9'd426:data<=16'h0000;
        9'd427:data<=16'h0000;
        9'd428:data<=16'h0000;
        9'd429:data<=16'h0000;
        9'd430:data<=16'h0000;
        9'd431:data<=16'h0000;
        9'd432:data<=16'h0000;
        9'd433:data<=16'h0000;
        9'd434:data<=16'h0000;
        9'd435:data<=16'h0000;
        9'd436:data<=16'h0000;
        9'd437:data<=16'h0000;
        9'd438:data<=16'h0000;
        9'd439:data<=16'h0000;
        9'd440:data<=16'h0000;
        9'd441:data<=16'h0000;
        9'd442:data<=16'h0000;
        9'd443:data<=16'h0000;
        9'd444:data<=16'h0000;
        9'd445:data<=16'h0000;
        9'd446:data<=16'h0000;
        9'd447:data<=16'h0000;
        9'd448:data<=16'h0000;
        9'd449:data<=16'h0000;
        9'd450:data<=16'h0000;
        9'd451:data<=16'h0000;
        9'd452:data<=16'h0000;
        9'd453:data<=16'h0000;
        9'd454:data<=16'h0000;
        9'd455:data<=16'h0000;
        9'd456:data<=16'h0000;
        9'd457:data<=16'h0000;
        9'd458:data<=16'h0000;
        9'd459:data<=16'h0000;
        9'd460:data<=16'h0000;
        9'd461:data<=16'h0000;
        9'd462:data<=16'h0000;
        9'd463:data<=16'h0000;
        9'd464:data<=16'h0000;
        9'd465:data<=16'h0000;
        9'd466:data<=16'h0000;
        9'd467:data<=16'h0000;
        9'd468:data<=16'h0000;
        9'd469:data<=16'h0000;
        9'd470:data<=16'h0000;
        9'd471:data<=16'h0000;
        9'd472:data<=16'h0000;
        9'd473:data<=16'h0000;
        9'd474:data<=16'h0000;
        9'd475:data<=16'h0000;
        9'd476:data<=16'h0000;
        9'd477:data<=16'h0000;
        9'd478:data<=16'h0000;
        9'd479:data<=16'h0000;
        9'd480:data<=16'h0000;
        9'd481:data<=16'h0000;
        9'd482:data<=16'h0000;
        9'd483:data<=16'h0000;
        9'd484:data<=16'h0000;
        9'd485:data<=16'h0000;
        9'd486:data<=16'h0000;
        9'd487:data<=16'h0000;
        9'd488:data<=16'h0000;
        9'd489:data<=16'h0000;
        9'd490:data<=16'h0000;
        9'd491:data<=16'h0000;
        9'd492:data<=16'h0000;
        9'd493:data<=16'h0000;
        9'd494:data<=16'h0000;
        9'd495:data<=16'h0000;
        9'd496:data<=16'h0000;
        9'd497:data<=16'h0000;
        9'd498:data<=16'h0000;
        9'd499:data<=16'h0000;
        9'd500:data<=16'h0000;
        9'd501:data<=16'h0000;
        9'd502:data<=16'h0000;
        9'd503:data<=16'h0000;
        9'd504:data<=16'h0000;
        9'd505:data<=16'h0000;
        9'd506:data<=16'h0000;
        9'd507:data<=16'h0000;
        9'd508:data<=16'h0000;
        9'd509:data<=16'h0000;
        9'd510:data<=16'h0000;
        9'd511:data<=16'h0000;
        default:data<=16'd0;
    endcase
endmodule

// 103-a1: full-resolution dual-source line compositor; c0/c2 shared with menu/rain.
// Pixel pages retire at the delayed last cache lookup, not the raw raster tail.
module theme_transition_video #(parameter KIND=3)(
 input mem_clk,mem_rst,pix_clk,pix_rst,enable,frame_start,de,
 input [10:0] hpos,vpos,read_hpos,read_vpos,input read_en,
 input [1:0] old_bank,new_bank,input [9:0] progress,input reverse,push_mode,
 input grant_mem,shared_ack,shared_finish,rd_valid,input [31:0] rd_data,
 output reg shared_req,output reg [20:0] shared_addr,output wire busy,
 output reg cache_we,output reg [1:0] cache_tile,output reg [10:0] cache_addr,
 output reg [23:0] cache_data,output wire [10:0] cache_raddr,output wire pending_pix,
 input [23:0] q_old,q_new,output wire [23:0] rgb,output reg underflow,
 output reg primed);
 reg request_tg,done_tg,done1,done2,done_seen,grant1,grant2;
 reg [9:0] request_y,next_y,tag0,tag1;reg ready0,ready1,armed,failed,line_good;
 wire pending=request_tg!=done2;assign pending_pix=pending;
 reg [1:0] frame_old,frame_new;
 wire use_push=KIND==2 ? 1'b1:KIND==1 ? 1'b0:push_mode;
 wire [10:0] sum={1'b0,read_hpos[9:0]}+{1'b0,progress};
 wire [10:0] subtract={1'b0,read_hpos[9:0]}-{1'b0,progress};
 wire [9:0] push_x=reverse ? (subtract[10] ? subtract+11'd800:subtract):
                                 (sum>=11'd800 ? sum-11'd800:sum);
 wire new_push=reverse ? read_hpos<progress:sum>=800;
 wire new_open=read_hpos>=(11'd400-{1'b0,progress[9:1]}) && read_hpos<(11'd400+{1'b0,progress[9:1]});
 assign cache_raddr={read_vpos[0],use_push ? push_x:read_hpos[9:0]};
 reg new_pixel,good_pixel;
 assign rgb=good_pixel ? (new_pixel ? q_new:q_old):24'd0;
 always @(posedge pix_clk or posedge pix_rst)begin
  if(pix_rst)begin request_tg<=0;done1<=0;done2<=0;done_seen<=0;grant1<=0;grant2<=0;
   request_y<=0;next_y<=0;tag0<=0;tag1<=0;ready0<=0;ready1<=0;armed<=0;failed<=0;line_good<=0;
   frame_old<=0;frame_new<=0;new_pixel<=0;good_pixel<=0;underflow<=0;primed<=0;end
  else begin
   done1<=done_tg;done2<=done1;done_seen<=done2;grant1<=grant_mem;grant2<=grant1;
   new_pixel<=use_push ? new_push:new_open;
   good_pixel<=enable && armed && !failed && line_good && read_en;
   if(!enable)begin armed<=0;ready0<=0;ready1<=0;primed<=0;line_good<=0;underflow<=0;end
   else if(frame_start)begin
    armed<=grant2 && !pending;ready0<=0;ready1<=0;next_y<=0;line_good<=0;failed<=0;primed<=0;
    if(!grant2 || pending)underflow<=1;
    frame_old<=old_bank;frame_new<=new_bank;
   end else if(armed && !failed)begin
    if(done2!=done_seen)begin
     if(request_y[0])begin ready1<=1;tag1<=request_y;end else begin ready0<=1;tag0<=request_y;end
     if(request_y==1)primed<=1;
    end
    if(!pending && next_y<600 && !(next_y[0] ? ready1:ready0) && !(done2!=done_seen && request_y[0]==next_y[0]))begin
     request_y<=next_y;next_y<=next_y+1'b1;request_tg<=~request_tg;
    end
    if(de && hpos==0)begin
     line_good<=vpos[0] ? ready1 && tag1==vpos[9:0]:ready0 && tag0==vpos[9:0];
     if(!(vpos[0] ? ready1 && tag1==vpos[9:0]:ready0 && tag0==vpos[9:0]))begin failed<=1;underflow<=1;end
    end
    if(read_en && read_hpos==799)begin if(read_vpos[0])ready1<=0;else ready0<=0;end
   end
  end
 end
 localparam IDLE=0,SETTLE=1,ROW=2,ADDRESS=3,REQUEST=4,RECEIVE=5,NEXT=6,DONE=7;
 reg [2:0] state;reg req1,req2,accepted;
 reg [9:0] y1,y2,held_y;reg [1:0] old1,old2,new1,new2,held_new,bank;
 reg new_source,finished;reg [10:0] received;reg [7:0] prefix;
 reg [20:0] row_addr;
 wire [20:0] row_product={11'd0,held_y}*21'd800;
 wire [20:0] bank_base=bank==0 ? 21'd0:bank==1 ? 21'd480000:21'd960000;
 wire [10:0] sample_index=received-{3'd0,prefix};
 assign busy=state!=IDLE;
 // Register the entire write tuple together. No address/data/WE skew.
 always @(posedge mem_clk or posedge mem_rst)begin
  if(mem_rst)begin cache_we<=0;cache_tile<=0;cache_addr<=0;cache_data<=0;end
  else begin
   cache_we<=state==RECEIVE && rd_valid && sample_index<800;
   cache_tile<=new_source ? 2'd2:2'd0;
   cache_addr<={held_y[0],sample_index[9:0]};cache_data<=rd_data[31:8];
  end
 end
 always @(posedge mem_clk or posedge mem_rst)begin
  if(mem_rst)begin state<=IDLE;req1<=0;req2<=0;accepted<=0;done_tg<=0;
   y1<=0;y2<=0;old1<=0;old2<=0;new1<=0;new2<=0;held_y<=0;held_new<=0;bank<=0;
   new_source<=0;finished<=0;received<=0;prefix<=0;row_addr<=0;shared_req<=0;shared_addr<=0;end
  else begin
   req1<=request_tg;req2<=req1;y1<=request_y;y2<=y1;
   old1<=frame_old;old2<=old1;new1<=frame_new;new2<=new1;
   case(state)
   IDLE:if(req2!=accepted)begin accepted<=req2;state<=SETTLE;end
   SETTLE:begin held_y<=y2;held_new<=new2;bank<=old2;new_source<=0;state<=ROW;end
   ROW:begin row_addr<=row_product;state<=ADDRESS;end
   ADDRESS:begin shared_addr<={row_addr[20:8],8'd0}+bank_base;prefix<=row_addr[7:0];state<=REQUEST;end
   REQUEST:begin shared_req<=1;received<=0;finished<=0;if(shared_ack)begin shared_req<=0;state<=RECEIVE;end end
   RECEIVE:begin if(rd_valid)received<=received+1'b1;if(shared_finish)finished<=1;
    if(received==1024 && (finished || shared_finish))state<=NEXT;end
   NEXT:if(new_source)state<=DONE;else begin new_source<=1;bank<=held_new;state<=ADDRESS;end
   DONE:begin done_tg<=accepted;state<=IDLE;end
   default:begin state<=IDLE;shared_req<=0;end
   endcase
  end
 end
endmodule

// Focused dimensions match the approved 800x600 layout. The gaps follow
// the focus while the outer margins and the vertical center stay fixed.
module menu_card_layout (
    input wire [10:0] x,y,
    input wire [1:0] focus,
    output wire [1:0] tile,
    output wire [9:0] local_x,
    output wire selected,image,plate,rim
);
    assign tile=x<(focus==0 ? 11'd301:11'd261) ? 2'd0 :
                x<(focus==2 ? 11'd507:11'd547) ? 2'd1:2'd2;
    wire [8:0] left=tile==0 ? 9'd15 :
                    tile==1 ? (focus==0 ? 9'd301:9'd261):(focus==2 ? 9'd507:9'd35);
    wire [8:0] local_coord=x[8:0]-left;
    assign local_x={1'b0,local_coord};
    assign selected=tile==focus;
    wire [8:0] width=selected ? 9'd278:9'd238;
    wire [8:0] top=selected ? 11'd192:11'd211;
    wire [8:0] bottom=selected ? 11'd459:11'd439;
    assign plate=local_x<width && y[8:0]>=top && y[8:0]<bottom;
    assign image=local_x>=4 && local_x<(selected ? 10'd274:10'd234) &&
                 y[8:0]>=(selected ? 11'd196:11'd215) && y[8:0]<(selected ? 11'd398:11'd388);
    assign rim=plate && (local_x==0 || local_x==(selected ? 10'd277:10'd237) ||
                        y[8:0]==top || y[8:0]==(selected ? 11'd458:11'd438));
endmodule
