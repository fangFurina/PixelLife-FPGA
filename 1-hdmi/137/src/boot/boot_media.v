`timescale 1ns/1ps
// V17 shared-SDRAM player. All addresses refer to the lifetime-exclusive bank3.
// Registered RAM ports; control mailboxes settle before their toggle is consumed.
module boot_media #(parameter FLIP_EN=0,parameter HELP_FONT=0, parameter integer START_GUARD_BIT=8)(
    input wire flip_event,flip_allow,
    input wire help_font_active,input wire [11:0] help_font_addr,output wire [15:0] help_font_word,
    input wire [8:0] title_addr,output wire [15:0] title_word,
    input wire mem_clk,mem_rst,pix_clk,pix_rst,
    input wire resident,input wire failed,input wire main_ready,
    input wire vs_frame,de,input wire [10:0] hpos,vpos,
    input wire [23:0] main_rgb,
    output wire shared_req,output reg [20:0] shared_addr,
    input wire shared_ack,shared_finish,rd_valid,input wire [31:0] rd_data,
    input wire sample_tick,
    output wire audio_active,output wire [31:0] audio_pcm,
    output reg intro_done,output wire [23:0] rgb_out,
    output reg fault
);
    // Count raster frames only before playback, using the otherwise idle audio
    // frame counter. HDMI sync and asset preload continue during this black wait.

    localparam [20:0] BASE=21'd1440000,PCM_BASE=21'd1769728;
    localparam [17:0] SAMPLES=18'd216000;
    wire [31:0] table_q,command_q,audio_q;
    wire [7:0] index_q;
    reg [9:0] table_ra;
    wire [7:0] command_ra;
    wire line_we,line_busy,line_done,line_error;
    wire [10:0] line_wa;wire [6:0] line_wd;
    reg line_start,line_page;reg [1:0] line_prefix;
    boot_rle_line u_decode(mem_clk,mem_rst,line_start,line_page,line_prefix,
        command_ra,command_q,line_we,line_wa,line_wd,line_busy,line_done,line_error);
    // Requests emitted at end-of-line, two lines before use. Blank rows600/601
    // seed rows0/1, leaving26us per request and >600us vertical blank margin.
    reg request_t;
    reg [9:0] request_y;reg [6:0] request_frame;
    reg vs_d;
    reg [17:0] samples;
    reg [10:0] frame_samples;
    reg [6:0] frame_index;
    reg started,ending,source_main;
    reg [8:0] level;
    reg res1,res2,fail1,fail2;
    reg [19:0] ready0_m,ready1_m,ready0_p1,ready0_p2,ready1_p1,ready1_p2;
    reg [2:0] audio_last_m,audio_last_p1,audio_last_p2;
    wire [2:0] audio_last_count;
    genvar ai;
    generate for(ai=0;ai<3;ai=ai+1)begin:g_audio_gray
        assign audio_last_count[ai]=^audio_last_p2[2:ai];
    end endgenerate
    wire frame_edge=vs_d && !vs_frame;
    wire guard_elapsed=started || frame_samples[START_GUARD_BIT];
    wire pcm_ready=samples[10:8]!=audio_last_count;
    wire consume_audio=started && samples<SAMPLES && pcm_ready && !intro_done;
    // After intro, reuse the physically allocated PCM RAM as an immutable UI cache.
    // The WAV FIFO, file cursor and SD arbiter are never touched by a flip event.
    reg fx_ready_m,fx_r1,fx_r2,fx_end1,fx_end2,fx_ended_pix;
    reg [2:0] fx_block;
    reg [12:0] fx_index;
    reg fx_play,fx_event_d;
    wire fx_run=FLIP_EN && intro_done && fx_play && flip_allow;
    wire [7:0] fx_byte=audio_q >> {fx_index[1:0],3'b000};
    function [15:0] decode_mulaw;
      input [7:0] code;reg [7:0] u;reg [15:0] magnitude;
      begin u=~code;
        magnitude=({12'd0,u[3:0]}<<3)+16'd132;
        magnitude=(magnitude<<u[6:4])-16'd132;
        decode_mulaw=u[7] ? -magnitude:magnitude;
      end
    endfunction
    wire [15:0] fx_pcm; // post-intro decode reuses the palette ROM read port
    assign audio_active=consume_audio || fx_run;
    assign audio_pcm=fx_run ? {fx_pcm,fx_pcm}:audio_q;
    always @(posedge pix_clk or posedge pix_rst)begin
      if(pix_rst)begin fx_r1<=0;fx_r2<=0;fx_index<=0;fx_play<=0;fx_event_d<=0;fx_ended_pix<=0;end
      else begin
        fx_r1<=fx_ready_m;fx_r2<=fx_r1;fx_event_d<=flip_event;
        if(samples>=SAMPLES)fx_ended_pix<=1; // source-registered monotonic CDC flag
        if(!flip_allow)begin fx_play<=0;fx_index<=0;end
        else if(FLIP_EN && intro_done && fx_r2 && flip_event && !fx_event_d)begin fx_play<=1;fx_index<=0;end
        else if(fx_play && sample_tick)begin
          if(fx_index==13'd7679)begin fx_play<=0;fx_index<=0;end
          else fx_index<=fx_index+1'b1;
        end
      end
    end
    wire wrap_line=hpos[10:1]==10'd527; // legal raster0..1055, wrap only1054/1055
    wire [10:0] look_x=wrap_line ? {10'd0,hpos[0]}:hpos+11'd2;
    wire [10:0] look_y=wrap_line ? (vpos==11'd627 ? 11'd0:vpos+1'b1):vpos;
    // Current sample address is stable for833/834 pixel clocks. No tick-path RAM latency.
    wire [23:0] art_rgb;
    boot_v17_palette #(.FLIP_ENABLE(FLIP_EN),.HELP_FONT(HELP_FONT)) u_palette(.clk(pix_clk),.addr(index_q[6:0]),.decode(intro_done),.code(fx_byte),.pcm(fx_pcm),.help_font_active(help_font_active),.help_font_addr(help_font_addr),.help_font_word(help_font_word),.title_addr(title_addr),.title_word(title_word),.data(art_rgb));
    wire [19:0] wanted_tag={3'd0,request_frame,request_y};
    wire [19:0] display_tag={3'd0,request_frame,vpos[9:0]};
    wire row_ready=vpos[0] ? ready1_p2==display_tag:ready0_p2==display_tag;
    wire [23:0] src=source_main ? main_rgb:(row_ready ? art_rgb:24'd0);
    // Black fade, identity exactly at256; same three-DSP budget as old intro.
    wire [23:0] fade_rgb;
    boot_fade_rgb u_fade_rgb(pix_clk,src,level[8:4],fade_rgb);
    assign rgb_out=intro_done ? main_rgb:(!de || !started) ? 24'd0:fade_rgb;
    always @(posedge pix_clk or posedge pix_rst)begin
        if(pix_rst)begin
            res1<=0;res2<=0;fail1<=0;fail2<=0;vs_d<=0;request_t<=0;request_y<=0;
            request_frame<=0;samples<=0;frame_samples<=0;frame_index<=0;
            started<=0;ending<=0;source_main<=0;level<=256;intro_done<=0;
            ready0_p1<=20'hfffff;ready0_p2<=20'hfffff;ready1_p1<=20'hfffff;ready1_p2<=20'hfffff;
            audio_last_p1<=0;audio_last_p2<=0;
        end else begin
            res1<=resident;res2<=res1;fail1<=failed || fault;fail2<=fail1;vs_d<=vs_frame;
            ready0_p1<=ready0_m;ready0_p2<=ready0_p1;ready1_p1<=ready1_m;ready1_p2<=ready1_p1;
            audio_last_p1<=audio_last_m;audio_last_p2<=audio_last_p1;
            if(!started && frame_edge && !guard_elapsed)frame_samples<=frame_samples+11'd1;
            if(!intro_done && res2 && hpos==11'd820)begin
                if(vpos<11'd598 || vpos==11'd600 || vpos==11'd601)begin
                    request_y<=vpos<598 ? vpos[9:0]+10'd2:{9'd0,vpos[0]};
                    if(vpos==600)request_frame<=frame_index;
                    request_t<=!request_t;
                end
            end
            if(!started && guard_elapsed && res2 && audio_last_count>=4 && frame_edge &&
                ready0_p2==0 && ready1_p2==1)begin started<=1;frame_samples<=0;end
            if(consume_audio && sample_tick)begin
                samples<=samples+1'b1;
                if(frame_samples==1599)begin
                    frame_samples<=0;if(frame_index<108)frame_index<=frame_index+1'b1;
                end else frame_samples<=frame_samples+1'b1;
            end
            // Preserve the designed last frame, then cross black during the tail.
            // Main readiness can delay the visual exit, but never cut the audio.
            if(started && samples>=18'd190400 && main_ready)ending<=1;
            if(frame_edge && ending && !intro_done)begin
                if(!source_main)begin
                    if(level<=16)begin level<=0;source_main<=1;end
                    else level<=level-9'd16;
                end else if(level>=240)begin level<=256;
                    if(samples>=SAMPLES && (!FLIP_EN || fx_r2))intro_done<=1;
                end else level<=level+9'd16;
            end
            if(guard_elapsed && fail2 && main_ready && frame_edge)begin intro_done<=1;source_main<=1;level<=256;end
        end
    end
    // Memory request mailbox and PCM progress. Counter snapshots only schedule
    // prefetch; every read remains within package bounds even on skipped values.
    reg rq1,rq2,accepted,resm1,resm2,donem1,donem2;
    reg [9:0] y1,y2;
    reg [6:0] f1,f2,loaded_frame;
    // Registered Gray progress avoids sampling a torn binary carry.
    reg [2:0] sample_gray,samp1,samp_gray2;
    wire [2:0] samp2;
    genvar gi;
    generate for(gi=0;gi<3;gi=gi+1)begin:g_gray
        assign samp2[gi]=^samp_gray2[2:gi];
    end endgenerate
    always @(posedge pix_clk or posedge pix_rst)
        if(pix_rst)sample_gray<=0;
        else sample_gray<=(samples[10:8]>>1)^samples[10:8];
    reg [9:0] pcm_block;
    wire [9:0] next_pcm_block=pcm_block+10'd1;
    reg [2:0] sampled_pcm_block;
    wire pcm_full=pcm_block[2:0]=={~sampled_pcm_block[2],sampled_pcm_block[1:0]};
    reg pointer_ok;
    reg [2:0] table_block;
    reg [8:0] count;
    reg [9:0] row_y;
    reg [6:0] row_frame;
    reg [2:0] kind;
    reg [3:0] state;
    reg finish_seen;
    localparam IDLE=0,REQ=1,READ=2,POINTER_WAIT=3,POINTER_USE=4,DECODE_START=5,DECODE_WAIT=6,POINTER_VALID=7,RETIRE=8;
    reg need_pcm_q,need_fx_q;
    always @(posedge mem_clk or posedge mem_rst)
      if(mem_rst)begin need_pcm_q<=0;need_fx_q<=0;end
      else begin need_pcm_q<=pcm_block<10'd844 && !pcm_full;
        need_fx_q<=FLIP_EN && fx_end2 && !fx_ready_m;end
    localparam PCM=0,TABLE=1,COMMAND=2,FLIP=3;
    assign shared_req=state==REQ;
    // Private return stage: old main/rain consumers keep their original latency.
    reg rd_valid_q;reg [31:0] rd_data_q;
    always @(posedge mem_clk or posedge mem_rst)begin
        if(mem_rst)begin rd_valid_q<=0;rd_data_q<=0;end
        else begin rd_valid_q<=rd_valid;if(rd_valid)rd_data_q<=rd_data;end
    end
    wire receive=state==READ && rd_valid_q;
    boot_ram32_seq u_table(mem_clk,receive && kind==TABLE,
        {table_block[1:0],count[7:0]},rd_data_q,table_ra,table_q);
    boot_ram32_seq u_command(mem_clk,receive && kind==COMMAND,
        {2'd0,count[7:0]},rd_data_q,{2'd0,command_ra},command_q);
    boot_ram32_cdc u_audio(mem_clk,receive && (kind==PCM || (FLIP_EN && kind==FLIP)),
        (FLIP_EN && kind==FLIP) ? {fx_block,count[7:0]}:{1'b0,pcm_block[1:0],count[7:0]},
        rd_data_q,pix_clk,(FLIP_EN && intro_done) ? fx_index[12:2]:{1'b0,samples[9:0]},audio_q);
    boot_ram8_cdc u_line(mem_clk,line_we,line_wa,{1'b0,line_wd},
        pix_clk,{look_y[0],look_x[9:0]},index_q);
    always @(posedge mem_clk or posedge mem_rst)begin
        if(mem_rst)begin
            rq1<=0;rq2<=0;y1<=0;y2<=0;f1<=0;f2<=0;samp1<=0;samp_gray2<=0;
            resm1<=0;resm2<=0;donem1<=0;donem2<=0;sampled_pcm_block<=0;fx_end1<=0;fx_end2<=0;
        end else begin
            rq1<=request_t;rq2<=rq1;y1<=request_y;y2<=y1;f1<=request_frame;f2<=f1;
            samp1<=sample_gray;samp_gray2<=samp1;resm1<=resident;resm2<=resm1;
            donem1<=intro_done;donem2<=donem1;
            sampled_pcm_block<=samp2;fx_end1<=fx_ended_pix;fx_end2<=fx_end1;
        end
    end
    always @(posedge mem_clk or posedge mem_rst)begin
        if(mem_rst)begin
            state<=RETIRE;accepted<=0;loaded_frame<=127;pcm_block<=0;table_block<=0;
            count<=0;row_y<=0;row_frame<=0;kind<=0;shared_addr<=0;table_ra<=0;
            line_start<=0;line_page<=0;line_prefix<=0;finish_seen<=0;fault<=0;pointer_ok<=0;
            fx_ready_m<=0;fx_block<=0;audio_last_m<=0;ready0_m<=20'hfffff;ready1_m<=20'hfffff;
        end else begin
            line_start<=0;
            case(state)
            RETIRE:state<=IDLE;
            IDLE: if(resm2 && !donem2 && !fault)begin
                if(need_fx_q)begin
                    kind<=FLIP;shared_addr<=21'd1985792+{10'd0,fx_block,8'd0};state<=REQ;
                end else if(need_pcm_q)begin
                    kind<=PCM;shared_addr<=PCM_BASE+{3'd0,pcm_block,8'd0};state<=REQ;
                end else if(rq2!=accepted)begin
                    accepted<=rq2;row_y<=y2;row_frame<=f2;table_ra<=y2;
                    if(f2!=loaded_frame)begin
                        kind<=TABLE;table_block<=0;
                        shared_addr<=BASE+21'd256+{4'd0,f2,10'd0};state<=REQ;
                    end else state<=POINTER_WAIT;
                end
            end
            REQ: if(shared_ack)begin count<=0;finish_seen<=0;state<=READ;end
            READ:begin
                if(shared_finish)finish_seen<=1;
                if(rd_valid_q)count<=count+1'b1;
                if(count==256 && (finish_seen || shared_finish))begin
                    if(FLIP_EN && kind==FLIP)begin
                        if(fx_block==7)fx_ready_m<=1;else fx_block<=fx_block+1'b1;
                        state<=RETIRE;
                    end else if(kind==PCM)begin
                        pcm_block<=next_pcm_block;
                        // Publish completed-block count as registered Gray.
                        audio_last_m<=(next_pcm_block[2:0]>>1)^next_pcm_block[2:0];
                        state<=RETIRE;
                    end
                    else if(kind==TABLE)begin
                        if(table_block==3)begin loaded_frame<=row_frame;state<=POINTER_WAIT;end
                        else begin table_block<=table_block+1'b1;shared_addr<=shared_addr+21'd256;state<=REQ;end
                    end else state<=DECODE_START;
                end
            end
            POINTER_WAIT: state<=POINTER_USE;
            POINTER_USE:begin
                // Both limits are256-word aligned: low8 bits cannot affect membership.
                pointer_ok<=table_q[31:21]==0 && table_q[20:8]>=13'd6062 && table_q[20:8]<13'd6913;
                state<=POINTER_VALID;
            end
            POINTER_VALID:begin
                if(!pointer_ok)begin fault<=1;state<=RETIRE;end
                else begin
                    line_prefix<=table_q[1:0];line_page<=row_y[0];
                    // PackageV2 stores checked absolute word pointers: no125MHz base adder.
                    shared_addr<={table_q[20:2],2'd0};kind<=COMMAND;state<=REQ;
                end
            end
            DECODE_START:begin line_start<=1;state<=DECODE_WAIT;end
            DECODE_WAIT:if(line_done)begin
                if(line_error)fault<=1;
                else if(row_y[0])ready1_m<={3'd0,row_frame,row_y};
                else ready0_m<={3'd0,row_frame,row_y};
                state<=RETIRE;
            end
            default:begin fault<=1;state<=RETIRE;end
            endcase
        end
    end
endmodule

module boot_v17_palette #(parameter FLIP_ENABLE=0,parameter HELP_FONT=0)(input wire clk,input wire [6:0] addr,
 input wire decode,input wire [7:0] code,output wire [15:0] pcm,output wire [23:0] data,
 input wire [8:0] title_addr,output wire [15:0] title_word,
 input wire help_font_active,input wire [11:0] help_font_addr,output wire [15:0] help_font_word);
// One32K two-port ROM instead of two9K macros. Both ports read the same palette.
wire [15:0] lo,hi;
assign data={hi[7:0],lo};
assign pcm=lo;
// Keep decrement-sign blank words physically zero; help spill words alias identical ROM values.
function [10:0] spill_address;input [11:0] i;begin
if(i<896)spill_address=11'd1152+i[10:0];
else if(i<1024)spill_address=i[10:0]-11'd768;
else case(i[7:0])
8'd0:spill_address=11'd255;
8'd1:spill_address=11'd1968;
8'd2:spill_address=11'd575;
8'd3:spill_address=11'd574;
8'd4:spill_address=11'd1897;
8'd5:spill_address=11'd573;
8'd6:spill_address=11'd157;
8'd7:spill_address=11'd157;
8'd8:spill_address=11'd698;
8'd9:spill_address=11'd643;
8'd10:spill_address=11'd645;
8'd11:spill_address=11'd157;
8'd12:spill_address=11'd162;
8'd13:spill_address=11'd636;
8'd14:spill_address=11'd164;
8'd15:spill_address=11'd156;
8'd16:spill_address=11'd239;
8'd17:spill_address=11'd228;
8'd18:spill_address=11'd126;
8'd19:spill_address=11'd126;
8'd20:spill_address=11'd126;
8'd21:spill_address=11'd126;
8'd22:spill_address=11'd239;
8'd23:spill_address=11'd548;
8'd24:spill_address=11'd244;
8'd25:spill_address=11'd126;
8'd26:spill_address=11'd126;
8'd27:spill_address=11'd239;
8'd28:spill_address=11'd228;
8'd29:spill_address=11'd228;
8'd30:spill_address=11'd228;
8'd31:spill_address=11'd228;
8'd32:spill_address=11'd228;
8'd33:spill_address=11'd228;
8'd34:spill_address=11'd228;
8'd35:spill_address=11'd126;
8'd36:spill_address=11'd126;
8'd37:spill_address=11'd239;
8'd38:spill_address=11'd239;
8'd39:spill_address=11'd571;
8'd40:spill_address=11'd576;
8'd41:spill_address=11'd635;
8'd42:spill_address=11'd1956;
8'd43:spill_address=11'd1956;
8'd44:spill_address=11'd1956;
8'd45:spill_address=11'd1956;
8'd46:spill_address=11'd1508;
8'd47:spill_address=11'd572;
8'd48:spill_address=11'd513;
8'd49:spill_address=11'd877;
8'd50:spill_address=11'd877;
8'd51:spill_address=11'd1626;
8'd52:spill_address=11'd1626;
8'd53:spill_address=11'd512;
8'd54:spill_address=11'd512;
8'd55:spill_address=11'd496;
8'd56:spill_address=11'd496;
8'd57:spill_address=11'd505;
8'd58:spill_address=11'd505;
8'd59:spill_address=11'd230;
8'd60:spill_address=11'd230;
8'd61:spill_address=11'd2028;
8'd62:spill_address=11'd2028;
8'd63:spill_address=11'd1400;
8'd64:spill_address=11'd1400;
8'd65:spill_address=11'd641;
8'd66:spill_address=11'd641;
8'd67:spill_address=11'd569;
8'd68:spill_address=11'd569;
8'd69:spill_address=11'd228;
8'd70:spill_address=11'd228;
8'd71:spill_address=11'd239;
8'd72:spill_address=11'd126;
8'd73:spill_address=11'd228;
8'd74:spill_address=11'd228;
8'd75:spill_address=11'd228;
8'd76:spill_address=11'd228;
8'd77:spill_address=11'd228;
8'd78:spill_address=11'd228;
8'd79:spill_address=11'd1138;
8'd80:spill_address=11'd126;
8'd81:spill_address=11'd126;
8'd82:spill_address=11'd126;
8'd83:spill_address=11'd126;
8'd84:spill_address=11'd141;
8'd85:spill_address=11'd126;
8'd86:spill_address=11'd126;
8'd87:spill_address=11'd1138;
8'd88:spill_address=11'd228;
8'd89:spill_address=11'd228;
8'd90:spill_address=11'd228;
8'd91:spill_address=11'd228;
8'd92:spill_address=11'd228;
8'd93:spill_address=11'd228;
8'd94:spill_address=11'd228;
8'd95:spill_address=11'd228;
8'd96:spill_address=11'd228;
8'd97:spill_address=11'd1146;
8'd98:spill_address=11'd1146;
8'd99:spill_address=11'd1146;
8'd100:spill_address=11'd778;
8'd101:spill_address=11'd778;
8'd102:spill_address=11'd1146;
8'd103:spill_address=11'd1119;
8'd104:spill_address=11'd1119;
8'd105:spill_address=11'd126;
8'd106:spill_address=11'd126;
8'd107:spill_address=11'd228;
8'd108:spill_address=11'd239;
8'd109:spill_address=11'd228;
8'd110:spill_address=11'd642;
8'd111:spill_address=11'd702;
8'd112:spill_address=11'd700;
8'd113:spill_address=11'd700;
8'd114:spill_address=11'd701;
8'd115:spill_address=11'd699;
8'd116:spill_address=11'd579;
8'd117:spill_address=11'd577;
8'd118:spill_address=11'd637;
8'd119:spill_address=11'd2010;
8'd120:spill_address=11'd1200;
8'd121:spill_address=11'd638;
8'd122:spill_address=11'd640;
8'd123:spill_address=11'd639;
8'd124:spill_address=11'd854;
8'd125:spill_address=11'd126;
8'd126:spill_address=11'd126;
8'd127:spill_address=11'd126;
8'd128:spill_address=11'd126;
8'd129:spill_address=11'd126;
8'd130:spill_address=11'd126;
8'd131:spill_address=11'd126;
8'd132:spill_address=11'd126;
8'd133:spill_address=11'd126;
8'd134:spill_address=11'd126;
8'd135:spill_address=11'd126;
8'd136:spill_address=11'd126;
8'd137:spill_address=11'd126;
8'd138:spill_address=11'd126;
8'd139:spill_address=11'd126;
8'd140:spill_address=11'd126;
8'd141:spill_address=11'd126;
8'd142:spill_address=11'd126;
8'd143:spill_address=11'd126;
8'd144:spill_address=11'd126;
8'd145:spill_address=11'd126;
8'd146:spill_address=11'd126;
8'd147:spill_address=11'd126;
default:spill_address=11'd1152;endcase end endfunction
function [15:0] title_used;input [4:0] i;begin case(i)
5'd0:title_used=16'hFFFC;
5'd1:title_used=16'hFFFF;
5'd2:title_used=16'hFFFF;
5'd3:title_used=16'h07FF;
5'd4:title_used=16'hFFF4;
5'd5:title_used=16'hFFFF;
5'd6:title_used=16'hFFFF;
5'd7:title_used=16'h07FF;
5'd8:title_used=16'hFFD0;
5'd9:title_used=16'hFFFF;
5'd10:title_used=16'hFFFF;
5'd11:title_used=16'h03FF;
5'd12:title_used=16'hF5F0;
5'd13:title_used=16'hF7FF;
5'd14:title_used=16'hFFFF;
5'd15:title_used=16'h00FF;
5'd16:title_used=16'hFFF8;
5'd17:title_used=16'hFFFF;
5'd18:title_used=16'hFFFF;
5'd19:title_used=16'h05FF;
5'd20:title_used=16'h0000;
5'd21:title_used=16'hFED8;
5'd22:title_used=16'hFFFF;
5'd23:title_used=16'hFFFF;
5'd24:title_used=16'h06FF;
5'd25:title_used=16'h0000;
5'd26:title_used=16'h0000;
5'd27:title_used=16'hB6D8;
5'd28:title_used=16'hDB6D;
5'd29:title_used=16'h6DFF;
5'd30:title_used=16'h06DB;
5'd31:title_used=16'h0000;
default:title_used=0;endcase end endfunction
wire [15:0] title_mask=title_used(title_addr[8:4]);
assign title_word=(HELP_FONT && FLIP_ENABLE && decode && !title_mask[title_addr[3:0]]) ? 16'd0:hi;
assign help_font_word=hi;
// Post-intro port B: native32 title512..767 and unit768..831; port A independently decodes audio.
wire [10:0] read_b=(HELP_FONT && help_font_active) ? spill_address(help_font_addr):(FLIP_ENABLE && decode) ? {2'd1,title_addr}:{1'b1,3'd0,addr};
// Palette occupies0..127 and1024..1151;256..511 holds the exact mu-law table.
wire [10:0] read_a=(FLIP_ENABLE && decode) ? {3'd1,code}:{4'd0,addr};
EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),
.REGMODE_A("NOREG"),.REGMODE_B("NOREG"),
.INIT_00(256'hDDB3D9B0D2C5CF95D19CD3C4D3C7D3C8DAB6E9CFF5F2F2E5F2EAF2E1F6EFFDFD),
.INIT_01(256'h28302C313437383E444C66525A5C808E9BEBB2CD8E6F9488B2BCCBA8D9C8DECD),
.INIT_02(256'h1B261A121C261C291D271E271E281C1F1F2820291E2321291F182628262C2630),
.INIT_03(256'h100B1212151217181724110B110C120C130D130D140D160F1824192518181A25),
.INIT_04(256'h0D0C0C080D080D080D090D0A0D090E090E090E0A0F0A0F0A0F0B100A100A100B),
.INIT_05(256'h0808080508070B0C0806090609060A060A070B0A0A070B070B070B080C080C0C),
.INIT_06(256'h0404040204030503050506060503050406040604060607040704070507070705),
.INIT_07(256'h0000000001000101010102020201020203030201020203020303040403020402),
.INIT_08(256'h03000300FFFC030323103FF023103FF023103FF0084010600F833DE330636033),
.INIT_09(256'hFF0020002000300018200CE08BA0FB2089208920892088208FE08300E3001FF0),
.INIT_0A(256'h80CD804F804F80CD80CCC18C778C3E0CC3006E00180018003C002400E4006600),
.INIT_0B(256'h00800080008000800086008C00B800E00080008000803FFF3E0CF78CC18C80CC),
.INIT_0C(256'h1888FEFC2E404A400FCE00420042FF62006A0067FFE3400240027FFF40024002),
.INIT_0D(256'h70717FF07FF070777077707070707070C10C3ED83C706620FE701050CB507D88),
.INIT_0E(256'hC000060006000000000000008000000006000600000080007077707770777073),
.INIT_0F(256'h1FFC198801C001C001C0C000000000000000800080C080C00000000000008000),
.INIT_10(256'hBE84BA84B684B284AE84AA84A684A2849E849A84968492848E848A8486848284),
.INIT_11(256'hDF84DD84DB84D984D784D584D384D184CF84CD84CB84C984C784C584C384C184),
.INIT_12(256'hF004EF04EE04ED04EC04EB04EA04E904E804E704E604E504E404E304E204E104),
.INIT_13(256'hF844F7C4F744F6C4F644F5C4F544F4C4F444F3C4F344F2C4F244F1C4F144F0C4),
.INIT_14(256'hFC64FC24FBE4FBA4FB64FB24FAE4FAA4FA64FA24F9E4F9A4F964F924F8E4F8A4),
.INIT_15(256'hFE74FE54FE34FE14FDF4FDD4FDB4FD94FD74FD54FD34FD14FCF4FCD4FCB4FC94),
.INIT_16(256'hFF7CFF6CFF5CFF4CFF3CFF2CFF1CFF0CFEFCFEECFEDCFECCFEBCFEACFE9CFE8C),
.INIT_17(256'h0000FFF8FFF0FFE8FFE0FFD8FFD0FFC8FFC0FFB8FFB0FFA8FFA0FF98FF90FF88),
.INIT_18(256'h417C457C497C4D7C517C557C597C5D7C617C657C697C6D7C717C757C797C7D7C),
.INIT_19(256'h207C227C247C267C287C2A7C2C7C2E7C307C327C347C367C387C3A7C3C7C3E7C),
.INIT_1A(256'h0FFC10FC11FC12FC13FC14FC15FC16FC17FC18FC19FC1AFC1BFC1CFC1DFC1EFC),
.INIT_1B(256'h07BC083C08BC093C09BC0A3C0ABC0B3C0BBC0C3C0CBC0D3C0DBC0E3C0EBC0F3C),
.INIT_1C(256'h039C03DC041C045C049C04DC051C055C059C05DC061C065C069C06DC071C075C),
.INIT_1D(256'h018C01AC01CC01EC020C022C024C026C028C02AC02CC02EC030C032C034C036C),
.INIT_1E(256'h0084009400A400B400C400D400E400F401040114012401340144015401640174),
.INIT_1F(256'h0000000800100018002000280030003800400048005000580060006800700078),
.INIT_20(256'hC1C03FFC61803FFC73000300370003001E0003001E0003000C000100020E00FC),
.INIT_21(256'hC1C030C0C0E018C0C04018C0C00818C4001C0CCE00380CC780700C03C0E00601),
.INIT_22(256'hC0183FE0C01807FCC01000CCE00000C0F80000C0DC0000C0CE003FF8C7803FF8),
.INIT_23(256'h07E0067004100219020F00C07FE000C0FFF000C0C03000C0C03800C0C01830C0),
.INIT_24(256'h18C03FC318703FC618200604D800061FFFF8061F00F806000FCC06000F8C0E19),
.INIT_25(256'h181C07DC187807C798E00643D9800601DB000600FFFC061FFFFC063F18800601),
.INIT_26(256'h1830060C1830060CFFF0060F1830060C1830060CFFF0360FFFF03E2F00040F78),
.INIT_27(256'h371F318C300F2C001E113C0000303E0CFFF0060FFFF0060F1830060C1830060C),
.INIT_28(256'h0018180000180080001801C0FFF8038FFFF8030FA6000600A4008FCF3FC0378C),
.INIT_29(256'hFC18183F0C1818300C1818300C1818300C181830FC18183FFC18183F00181800),
.INIT_2A(256'h00181830FC18183FFC18183F0C1818300C1818300C1818300C181830FC18183F),
.INIT_2B(256'h0000FFCFFCCFED8CECCFA80007F018000FF81800001818000018180000181830),
.INIT_2C(256'hFFE018C3FFE018C3800018C080001860FFFC1FEFFFFC1FEF80008000C0000000),
.INIT_2D(256'hFFF8186FFFF818CF800018C000201983FFE01983FFE019830020198300201983),
.INIT_2E(256'h0C18180C0C18180CFFD81FCCFFD81FCD231818EC6318186C6198186C4118186C),
.INIT_2F(256'h0E19020FC000C00000000000800080000DF0180C0DF8180C0C18180C0C18180C),
.INIT_30(256'h8C6003018C6003018C4003010C003F800C003FF00C0000700C00021002101E11),
.INIT_31(256'h0C0007460C0007060C0807060C0C03030C1C3FF30C183FF38C3803038C300301),
.INIT_32(256'h070023000380730001C0330000E033000C701B100C301B380C380F700C100FE2),
.INIT_33(256'h03FF020E02190211021003180210031FC0000307F0000300380003001E000300),
.INIT_34(256'h3FC01F801F800F000F0006000600003000300078007800FC00FC01FE01FE03FF),
.INIT_35(256'h00F7000E800000FF000E8000007F80008000001F8000800000077FE07FE03FC0),
.INIT_36(256'h8000F00703FF80000007000E80000007000E80000007000E80000047000E8000),
.INIT_37(256'h000E80000007000E80000007000E80000007000E8000F00703FF8000F00703FF),
.INIT_38(256'h80008000800080000000F80000FFC000F80000FF000EF80000FF000E80000007),
.INIT_39(256'h80008000800080008000000300000000FFFC0000000000000000000380008000),
.INIT_3A(256'h0000800000000000000600000000030100000000000100000000800000000000),
.INIT_3B(256'h00F70000800000FF00008000007F00008000001F00008000000700008FCF0000),
.INIT_3C(256'h8000000700008000000700008000000700008000000700008000004700008000),
.INIT_3D(256'h00008000000700008000000700008000F00701FF8000F00701FF8000F00701FF),
.INIT_3E(256'h00000000000000000000F80000FF0000F80000FF0000F80000FF000080000007),
.INIT_3F(256'h0000000000000000000000000000000000000000000000000000000000000000),
.INIT_40(256'h00B400CC00DA00E900F600DA00D900DA00EE00EE00F400F600F600F700F900FD),
.INIT_41(256'h001A001E0027002500350032004D006D008A008200A4009C00B400DF0075007C),
.INIT_42(256'h0011001C00120012001200130013001400140014001500150020001A00180019),
.INIT_43(256'h0013000D000E0011000F00130014001400150016001600180010001000110011),
.INIT_44(256'h000D000E000E000F000F000F0010000F00100010001000110011001100120012),
.INIT_45(256'h0006000900090008000A000A000B000B000B000B000C000C000D000D000D000D),
.INIT_46(256'h0004000500050005000500040006000600060007000700070008000800080009),
.INIT_47(256'h0000000100010001000200010002000200020003000300030003000300040004),
.INIT_48(256'hFFC00700FF000700FF000700FF000700FF00C000FF80C000FF003380FF80001F),
.INIT_49(256'h18CC990C5E0C3C0CFFCC180CE78C24BC249DE79D000CFF0CC104FF060006FFC0),
.INIT_4A(256'h000C003BFFC90808080808090838FF9D808F638922098088FFBE080818080008),
.INIT_4B(256'h000900100C000C300C190C0F0C060C0E0C12FFD30C190C090C090C3F0C08FF8C),
.INIT_4C(256'h1030F860004000030036001C000800080008000B00090009003800000000000C),
.INIT_4D(256'h01801FFF00C000C000087C4C64666473FC6964616460FC60646065E0FC003010),
.INIT_4E(256'h1FFF000F3FFF3FFF030C000C0038007001980206000707FF020003003FFF0100),
.INIT_4F(256'h0C7F0C1CBF230C410CFF0C00006010603C630E67076C01F81FFF3FFF0C661FF7),
.INIT_50(256'h0C313C310F910C10CC310CFF0C003808CC080C088DFF8C08BC089EFF0E08CCC1),
.INIT_51(256'h0F880E4B8C3E8DFF3E4A0C8B0DFF0C070100019F08C10E610FA10CA10C310C31),
.INIT_52(256'hFFFC101F100CFF8C823E9A0C110CFD0C0F80388188FF8C898C890CFF2C893FFF),
.INIT_53(256'h0FFF0E078FFF80E0BFFFC0E01FFF19991D9B1FFFFFC0003D010CFF0C910C100C),
.INIT_54(256'h1FFF1FFF1CC61CC69FFFDFFF1FFF1FFF1C011FFF1FFF9FFFFFFF0C030FFF0C03),
.INIT_55(256'hFC478044FE4466443E4718441C44A44766407F18A033202091869B8619C618C6),
.INIT_56(256'h33FEF1DEF1D8F198F199F1BFF3BFF781F7FFF17F3381338133010040FF408044),
.INIT_57(256'h1000100010001F801000100010001F801000900090007FC040006000F100F33C),
.INIT_58(256'h8000800086008600800080008000C00000000600C60000000000000080001000),
.INIT_59(256'hB000F000A0008000C0000000000000000000000000000000C000000080008000),
.INIT_5A(256'hC000C000C000C0007000F000F800D800D000C000C000C000C0008000F800F800),
.INIT_5B(256'hF77AF36281FEFB7EFA0004000C00180010003000A000A000C000C000C000C000),
.INIT_5C(256'h60FA304F18460C620CF9000113423B67E33EC39CB198B17AF07AF17AF1FA337A),
.INIT_5D(256'h026FFE1C227FFA49227F0208FE7F0008000C06440C7E185B305A615AC1DBC0DA),
.INIT_5E(256'h002C00260026002700E6000700160036002700201EFF02118211FA019A7FFAC8),
.INIT_5F(256'h00600060C0608FFF80608060806080601FFF00200060004000180008002C003C),
.INIT_60(256'hC3FC320412251A6100408C030FFF0C030FFF0C038FFF0C030FFF00C0BFFF0060),
.INIT_61(256'h9FE8020801F007FC0FFE0E0E1E0F1C071C071C071C071E0F0E0E0FFE07FC01F0),
.INIT_62(256'h0700070103010380BFFF8460847F80609FFFB2199BCF87069FC792699FD9821F),
.INIT_63(256'h19FF09980BFF058404FE06606000700030003800180018001C000C000E010601),
.INIT_64(256'h000070C07F80218031001200180008000B780888086D099D084B0B3E08D339F1),
.INIT_65(256'h0B2609BE098009FF398801FE05880D80C9FF080041807F804180418041807F80),
.INIT_66(256'h8834881889FFB8899C898E89888989FF8884BE42887F0820060702000B200F3E),
.INIT_67(256'h3041197F0F4106410E41127FD3001970097F09213F3108128C180C083B8108E3),
.INIT_68(256'h1C701C7813FF1018181808180818081801FF0818D8183018001885FF0C181010),
.INIT_69(256'h10BF9F8C10841FBF1C781C701CF01CE01DC01DC01F801F801D801DC01CE01CE0),
.INIT_6A(256'h030C030C030C030C030C1FFF03FFF6001A601B9B1A0E02253FE500251FA510A1),
.INIT_6B(256'h310C33FC3000F60F030C1108310821F8100C0C0C060C020C020C030C030C3FFF),
.INIT_6C(256'h6002C0038003003F00038003C00360033003301F0C06379E38F0347030983108),
.INIT_6D(256'h00400040004000410043004E005800700040004000C03FFF0010000C18063002),
.INIT_6E(256'hC00000008000000000008000800080008000800080000000000080000040C040),
.INIT_6F(256'h0000FE0080003FFF00608060006000600FFF00601060D860086007FF04608660),
.INIT_70(256'hE25902490248FE7B2E0022002200FE005200DA008A03FE030000FC000400FC00),
.INIT_71(256'h0200030001001FFF018000803E4202420242E27B224A224A224AE24B22502251),
.INIT_72(256'h00C000C000C000C000FF00C000C000C000C027FF103018300C300430063003FF),
.INIT_73(256'hF1CE39DC19F819F8F1F8E1DC39DE19CE39C0F1C0E1C001C03FFF00C000C000C0),
.INIT_74(256'h26643FFC03FF36000D0709C40844086408643BFF001805980DFFC8D818D8E1CF),
.INIT_75(256'h00000000000080008000FFFF300C3FFC300C3FFC300C3FFC01807FFE01803FFC),
.INIT_76(256'h019A031D0E09033E010811080E380006800080000000000000000000C000C000),
.INIT_77(256'h003E00F700C101800180018001800180018000C10077003E000B1E08112801A8),
.INIT_78(256'h03C603C601C300C13FFF00800080008000800080008000FE0080008000800080),
.INIT_79(256'h36630D8C06501FFE01840FFC0618013000C100C33FF73FF638C61CC30CC306C7),
.INIT_7A(256'h00C010C60CD803E03FFF0418088C1FC0003C02103FFF02100E0001C00E300388),
.INIT_7B(256'h88A408A83820062007800CC018401860186018601CC01F8018000C00064003C0),
.INIT_7C(256'h070003C001C000E000E008E00FC007800B0008C02830A8189A2C9D248920BEA6),
.INIT_7D(256'h40A77F9148997F894C89FF8F48C83F08FFFF2B007F8407841FE01FE01C000E00),
.INIT_7E(256'h00C000C009800F000C188C308C60CCC0CD804F004F00CD80CCC08C608C300C30),
.INIT_7F(256'h6033601360136033603330631DE30F831F0019C000C0004000C001800F000180)) palette_ram(
.clka(clk),.addra(read_a),.doa(lo),.dia(16'd0),.wea(1'b0),
.bytea(1'b0),.bytewea(1'b0),.csa(1'b1),.rsta(1'b0),.ocea(1'b1),
.clkb(clk),.addrb(read_b),.dob(hi),.dib(16'd0),.web(1'b0),
.byteb(1'b0),.byteweb(1'b0),.csb(1'b1),.rstb(1'b0),.oceb(1'b1));
endmodule

// Use both16-bit ports for a32-bit sequential port. Fill and lookup are exclusive.
module boot_ram32_seq(input wire clk,we,input wire [9:0] wa,input wire [31:0] wd,
 input wire [9:0] ra,output wire [31:0] q);
 wire [9:0] a=we ? wa:ra;
 EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),
 .REGMODE_A("NOREG"),.REGMODE_B("NOREG")) ram(
 .clka(clk),.addra({1'b0,a}),.dia(wd[15:0]),.doa(q[15:0]),.wea(we),
 .bytea(1'b0),.bytewea(1'b0),.csa(1'b1),.rsta(1'b0),.ocea(1'b1),
 .clkb(clk),.addrb({1'b1,a}),.dib(wd[31:16]),.dob(q[31:16]),.web(we),
 .byteb(1'b0),.byteweb(1'b0),.csb(1'b1),.rstb(1'b0),.oceb(1'b1));
endmodule
module boot_ram32_cdc(input wire wc,we,input wire [10:0] wa,input wire [31:0] wd,
 input wire rc,input wire [10:0] ra,output wire [31:0] q);
 genvar i;
 generate for(i=0;i<2;i=i+1)begin:half
 EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),
 .REGMODE_A("NOREG"),.REGMODE_B("NOREG")) ram(
 .clka(wc),.addra(wa),.dia(wd[i*16+:16]),.doa(),.wea(we),
 .bytea(1'b0),.bytewea(1'b0),.csa(1'b1),.rsta(1'b0),.ocea(1'b1),
 .clkb(rc),.addrb(ra),.dib(16'd0),.dob(q[i*16+:16]),.web(1'b0),
 .byteb(1'b0),.byteweb(1'b0),.csb(1'b1),.rstb(1'b0),.oceb(1'b1));
 end endgenerate
endmodule
module boot_ram8_cdc(input wire wc,we,input wire [10:0] wa,input wire [7:0] wd,
 input wire rc,input wire [10:0] ra,output wire [7:0] q);
 wire [15:0] qr;
 assign q=qr[7:0];
 EG_PHY_BRAM32K #(.MODE("DP16K"),.DATA_WIDTH_A("16"),.DATA_WIDTH_B("16"),
 .REGMODE_A("NOREG"),.REGMODE_B("NOREG")) ram(
 .clka(wc),.addra(wa),.dia({8'd0,wd}),.doa(),.wea(we),
 .bytea(1'b0),.bytewea(1'b0),.csa(1'b1),.rsta(1'b0),.ocea(1'b1),
 .clkb(rc),.addrb(ra),.dib(16'd0),.dob(qr),.web(1'b0),
 .byteb(1'b0),.byteweb(1'b0),.csb(1'b1),.rstb(1'b0),.oceb(1'b1));
endmodule

module boot_fade_rgb(input wire clk,input wire [23:0] rgb,input wire [4:0] k,output wire [23:0] out);
wire [35:0] rg,b;
EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("DISABLE"),.MODE("MULT9X9C")) mul_rg(
 .a({1'b0,rgb[23:16],1'b0,rgb[15:8]}),.b({4'd0,k,4'd0,k}),.p(rg),.signeda(1'b0),.signedb(1'b0),
 .acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
 .rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk),.acout(),.bcout());
EG_PHY_MULT18 #(.INPUTREGA("DISABLE"),.INPUTREGB("DISABLE"),.OUTPUTREG("DISABLE"),.MODE("MULT9X9C")) mul_b(
 .a({9'd0,1'b0,rgb[7:0]}),.b({9'd0,4'd0,k}),.p(b),.signeda(1'b0),.signedb(1'b0),
 .acin(18'd0),.bcin(18'd0),.sourcea(1'b1),.sourceb(1'b1),.cea(1'b1),.ceb(1'b1),.cepd(1'b1),
 .rstan(1'b1),.rstbn(1'b1),.rstpdn(1'b1),.clk(clk),.acout(),.bcout());
assign out={rg[29:22],rg[11:4],b[11:4]};
endmodule

module boot_load_watchdog #(parameter BITS=31)(
 input wire clk,rst,enable,output wire expired);
 reg [BITS-1:0] count;
 assign expired=count[BITS-1];
 always @(posedge clk or posedge rst)begin
  if(rst)count<=0;
  else if(enable && !count[BITS-1])count<=count+1'b1;
 end
endmodule
