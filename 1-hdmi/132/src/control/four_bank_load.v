`timescale 1ns/1ps
// One startup pass, fixed image-to-bank ownership. No display-driven reloads.
module four_bank_load #(
    parameter BANK_COUNT = 4,
    parameter [19:0] FRAME_WORDS = 20'd480000,
    parameter [15:0] MS_DIV_LAST = 16'd49999,
    parameter [13:0] TIMEOUT_MS = 14'd12000
) (
    input wire clk, input wire rst,
    input wire [3:0] image_count,
    input wire source_idle, input wire scan_busy, input wire aud_busy,
    input wire source_done, input wire source_error,
    input wire [15:0] source_width, input wire [15:0] source_height,
    input wire source_write_req, input wire source_pixel,
    input wire [31:0] source_data,
    input wire bridge_ack, input wire bridge_done_toggle,
    output reg source_start, output reg source_abort,
    output reg [1:0] load_bank,
    output wire bridge_req, output wire bridge_pixel,
    output wire [31:0] bridge_data,
    output reg [3:0] bank_valid, output reg [3:0] bank_failed,
    output reg [31:0] meta0, output reg [31:0] meta1,
    output reg [31:0] meta2, output reg [31:0] meta3,
    output reg preload_done, output wire busy,
    output reg [7:0] error_code
);
    localparam [2:0] WAIT_TABLE=0, START=1, LOAD=2, RETIRE=3, FINISHED=4;
    reg [2:0] state;
    reg retried, decoded, written, ack_seen, ack_released;
    reg [19:0] pixels;
    reg [15:0] ms_div;
    reg [13:0] elapsed_ms;
    reg done_s1, done_s2, done_seen;
    reg [3:0] count_latched;
    reg [5:0] retire_count;
    wire [3:0] mask = 4'b0001 << load_bank;
    wire expired = elapsed_ms >= TIMEOUT_MS;
    assign busy = (state != FINISHED);
    assign bridge_req = (state == LOAD) && source_write_req;
    assign bridge_pixel = (state == LOAD) && ack_released &&
                          source_pixel && (pixels < FRAME_WORDS);
    assign bridge_data = source_data;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            done_s1<=0; done_s2<=0;
        end else begin
            done_s1<=bridge_done_toggle; done_s2<=done_s1;
        end
    end

    // A fresh bridge ACK drains any old burst and clears its FIFO. Only
    // completions AFTER that ACK belong to this transaction, including retries.
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state<=WAIT_TABLE; load_bank<=0; source_start<=0; source_abort<=0;
            bank_valid<=0; bank_failed<=0; meta0<=0; meta1<=0; meta2<=0; meta3<=0;
            preload_done<=0; error_code<=0; count_latched<=0; retire_count<=0;
            retried<=0; decoded<=0; written<=0; ack_seen<=0; ack_released<=0;
            pixels<=0; ms_div<=0; elapsed_ms<=0; done_seen<=0;
        end else begin
            source_start<=0; source_abort<=0;
            done_seen<=done_s2;
            if (state != LOAD) begin ms_div<=0; elapsed_ms<=0; end
            else if (ms_div == MS_DIV_LAST) begin
                ms_div<=0;
                if (!expired) elapsed_ms<=elapsed_ms+1'b1;
            end else ms_div<=ms_div+1'b1;
            case (state)
                WAIT_TABLE: if (source_idle && !scan_busy && image_count!=0) begin
                    count_latched <= (image_count>BANK_COUNT) ? BANK_COUNT : image_count;
                    load_bank<=0; state<=START;
                end
                START: if (source_idle && !scan_busy && !aud_busy) begin
                    source_start<=1;
                    decoded<=0; written<=0; pixels<=0;
                    ack_seen<=0; ack_released<=0; state<=LOAD;
                end
                LOAD: begin
                    if (source_done) decoded<=1;
                    if (bridge_ack) begin
                        ack_seen<=1; written<=0;
                    end
                    if (ack_seen && !bridge_ack && !source_write_req)
                        ack_released<=1;
                    if (ack_released && done_s2!=done_seen) written<=1;
                    if (bridge_pixel) pixels<=pixels+1'b1;
                    if (source_error || expired ||
                        (source_pixel && (!ack_released || pixels>=FRAME_WORDS))) begin
                        source_abort<=1;
                        error_code<=expired ? 8'h73 : source_error ? 8'h71 : 8'h72;
                        retire_count<=0; state<=RETIRE;
                    end else if (decoded && written && pixels==FRAME_WORDS) begin
                        bank_valid<=(bank_valid | mask) & (BANK_COUNT==3 ? 4'b0111 : 4'b1111);
                        case (load_bank)
                            0: meta0<={source_width,source_height};
                            1: meta1<={source_width,source_height};
                            2: meta2<={source_width,source_height};
                            3: meta3<=BANK_COUNT==3 ? 32'd0 : {source_width,source_height};
                        endcase
                        retried<=0;
                        if ({2'b0,load_bank}+4'd1 >= count_latched) begin
                            preload_done<=1; state<=FINISHED;
                        end else begin load_bank<=load_bank+1'b1; state<=START; end
                    end
                end
                RETIRE: begin
                    // Let abort and scaler tail settle before the next attempt.
                    if (retire_count!=6'd63) retire_count<=retire_count+1'b1;
                    else if (source_idle && !bridge_ack) begin
                        if (!retried) begin retried<=1; state<=START; end
                        else begin
                            bank_failed<=(bank_failed | mask) & (BANK_COUNT==3 ? 4'b0111 : 4'b1111); retried<=0;
                            if ({2'b0,load_bank}+4'd1 >= count_latched) begin
                                preload_done<=1; state<=FINISHED;
                            end else begin load_bank<=load_bank+1'b1; state<=START; end
                        end
                    end
                end
                FINISHED: begin end
                default: state<=WAIT_TABLE;
            endcase
        end
    end
endmodule

// Display policy stays in the SD domain. The descriptor is held until the
// pixel-domain acknowledgement, while a separate one-entry queue handles keys.
module four_bank_player #(
    parameter PERIOD_BITS=16,
    parameter [15:0] MS_DIV_LAST = 16'd49999,
    parameter THUMBNAIL = 0,
    parameter INTERACTIVE = 0,
    parameter THREE_MENU = 0,
    parameter STATIC_CONFIRM = 0
) (
    input wire clk, input wire rst,
    input wire sw_mode, input wire key_next,
    input wire aud_busy, input wire preload_done,
    input wire [PERIOD_BITS-1:0] period_ms,
    input wire [3:0] bank_valid,
    input wire [31:0] meta0, input wire [31:0] meta1,
    input wire [31:0] meta2, input wire [31:0] meta3,
    input wire select_valid, input wire [1:0] select_bank,
    input wire select_view,
    input wire [1:0] menu_bank0, menu_bank1, menu_bank2,
    input wire image_toggle, input wire [2:0] image_command, input wire mode_audio,
    output reg image_ack, output wire image_locked,
    output reg image_cancel,
    input wire theme_busy, input wire focus_ack,
    output reg focus_toggle,
    output wire [1:0] focus_gray,
    output reg confirm_stb, output reg [1:0] confirm_bank,   // 75-a2: 缩略图确认事件(theme_player 消费)
    output reg ui_nav_tg, ui_ok_tg,   // 91: 菜单音效事件 toggle(电平翻转; 视频域合成器 3FF 消沿, 不接单拍脉冲)
    input wire ack_toggle,
    output reg request_toggle,
    output reg [1:0] request_bank,
    output reg [31:0] request_meta,
    output reg request_view,
    output wire auto_mode, output wire busy,
    output reg [15:0] last_period_ms
);
    wire mode_level;
    ax_debounce #(.N(20),.FREQ(50),.MAX_TIME(20)) u_mode_db(
        .clk(clk),.rst(rst),.button_in(sw_mode),
        .button_posedge(),.button_negedge(),.button_out(mode_level));
    assign auto_mode = ~mode_level;
    reg ack_s1, ack_s2, key_s1, key_s2, key_s3;
    reg queued, started, auto_d, queued_view;
    reg [1:0] queued_bank;
    reg [15:0] ms_div;reg [PERIOD_BITS-1:0] ms_count;
    reg ui_s1,ui_s2,ui_s3,ma_s1,ma_s2;
    reg fa_s1,fa_s2;
    reg [2:0] cmd_s1,cmd_s2;
    reg [1:0] focus_state,return_bank;
    wire [1:0] focus_index = {focus_state[1],focus_state[1]^focus_state[0]};
    assign focus_gray = focus_state;
    wire [1:0] linear_target = (cmd_s2==5) ?
        (focus_index==0 ? 2'd2 : focus_index-1'b1) :
        (focus_index==2 ? 2'd0 : focus_index+1'b1);
    wire [1:0] direction_target = THREE_MENU ? linear_target :
        (cmd_s2==3) ? {1'b0,focus_index[0]} :
        (cmd_s2==4) ? {1'b1,focus_index[0]} :
        (cmd_s2==5) ? {focus_index[1],1'b0} : {focus_index[1],1'b1};
    wire direction_allowed = THREE_MENU ? (cmd_s2==5 || cmd_s2==6) :
        (cmd_s2==3) ? focus_index[1] : (cmd_s2==4) ? !focus_index[1] :
        (cmd_s2==5) ? focus_index[0] : !focus_index[0];
    function [1:0] menu_bank; input [1:0] t; begin
        case(t) 0:menu_bank=menu_bank0; 1:menu_bank=menu_bank1;
                default:menu_bank=menu_bank2; endcase
    end endfunction
    wire [1:0] focus_bank = THREE_MENU ? menu_bank(focus_index) : focus_index;
    wire [1:0] direction_bank = THREE_MENU ? menu_bank(direction_target) : direction_target;
    wire [1:0] current_menu = request_bank==menu_bank1 ? 2'd1 :
                              request_bank==menu_bank2 ? 2'd2 : 2'd0;
    wire [1:0] cycle_menu = focus_index==2 ? 2'd0 : focus_index+1'b1;
    wire focus_pending=INTERACTIVE && (focus_toggle!=fa_s2);
    assign image_locked = busy || queued || !started || !preload_done ||
                          (INTERACTIVE && (focus_pending || theme_busy || confirm_stb));
    wire key_event = key_s2 && !key_s3;
    assign busy = request_toggle != ack_s2;
    function [2:0] next_valid;
        input [1:0] current;
        input [3:0] valid;
        integer i;
        reg [1:0] candidate;
        begin
            next_valid={1'b0,current};
            if(THREE_MENU)begin
                case(current)
                    0:if(valid[1])next_valid=3'b101;else if(valid[2])next_valid=3'b110;else if(valid[0])next_valid=3'b100;
                    1:if(valid[2])next_valid=3'b110;else if(valid[0])next_valid=3'b100;else if(valid[1])next_valid=3'b101;
                    default:if(valid[0])next_valid=3'b100;else if(valid[1])next_valid=3'b101;else if(valid[2])next_valid=3'b110;
                endcase
            end else for (i=1;i<=4;i=i+1) begin
                candidate=current+i;
                if (!next_valid[2] && valid[candidate])
                    next_valid={1'b1,candidate};
            end
        end
    endfunction
    // 92-a3: 反向回绕(THREE_MENU 0<-2<-1<-0; 非 3 菜单为 4bank 环逆时针),
    // 与 next_valid 同构: 跳过 invalid bank, 全 invalid 时回自身(choice[2]=1
    // 但 bank 不变 -> 上层 queued_bank!=request_bank 条件静默不切换)。
    function [2:0] prev_valid;
        input [1:0] current;
        input [3:0] valid;
        integer i;
        reg [1:0] candidate;
        begin
            prev_valid={1'b0,current};
            if(THREE_MENU)begin
                case(current)
                    0:if(valid[2])prev_valid=3'b110;else if(valid[1])prev_valid=3'b101;else if(valid[0])prev_valid=3'b100;
                    1:if(valid[0])prev_valid=3'b100;else if(valid[2])prev_valid=3'b110;else if(valid[1])prev_valid=3'b101;
                    default:if(valid[1])prev_valid=3'b101;else if(valid[0])prev_valid=3'b100;else if(valid[2])prev_valid=3'b110;
                endcase
            end else for (i=1;i<=4;i=i+1) begin
                candidate=current-i;
                if (!prev_valid[2] && valid[candidate])
                    prev_valid={1'b1,candidate};
            end
        end
    endfunction
    wire [2:0] next_choice = next_valid(queued ? queued_bank : request_bank,bank_valid);
    wire [2:0] prev_choice = prev_valid(queued ? queued_bank : request_bank,bank_valid);
    wire [2:0] first_choice = next_valid(2'd3,bank_valid);
    wire auto_fire = !busy && !queued && !request_view && started && preload_done &&
                     !aud_busy && auto_mode && !image_locked &&
                     !(INTERACTIVE && ui_s3!=image_ack) &&
                     ms_div==MS_DIV_LAST && ms_count>=period_ms-16'd1;
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            ack_s1<=0;ack_s2<=0;key_s1<=0;key_s2<=0;key_s3<=0;
            queued<=0;started<=0;queued_bank<=0;request_bank<=0;
            queued_view<=0;request_view<=0;
            ui_s1<=0;ui_s2<=0;ui_s3<=0;ma_s1<=0;ma_s2<=0;
            fa_s1<=0;fa_s2<=0;focus_toggle<=0;image_cancel<=0;
            cmd_s1<=0;cmd_s2<=0;focus_state<=0;return_bank<=0;image_ack<=0;
            confirm_stb<=0;confirm_bank<=0;                          // 75-a2
            ui_nav_tg<=1'b0;ui_ok_tg<=1'b0;                          // 91
            request_toggle<=0;request_meta<=0;ms_div<=0;ms_count<=0;
            auto_d<=1;last_period_ms<=0;
        end else begin
            ack_s1<=ack_toggle;ack_s2<=ack_s1;
            key_s1<=key_next;key_s2<=key_s1;key_s3<=key_s2;
            auto_d<=auto_mode;
            ui_s1<=INTERACTIVE ? image_toggle : 1'b0;ui_s2<=ui_s1;
            ui_s3<=ui_s2;
            fa_s1<=focus_ack;fa_s2<=fa_s1;
            cmd_s1<=INTERACTIVE ? image_command : 3'd0;cmd_s2<=cmd_s1;
            ma_s1<=INTERACTIVE ? mode_audio : 1'b0;ma_s2<=ma_s1;
            confirm_stb<=1'b0;                                       // 75-a2: 1 拍脉冲
            if (busy || queued || request_view || !preload_done || !started ||
                !auto_mode || aud_busy || image_locked || auto_d!=auto_mode) begin
                ms_div<=0;ms_count<=0;
            end else if (ms_div==MS_DIV_LAST) begin
                ms_div<=0;
                if (auto_fire) begin ms_count<=0;last_period_ms<=ms_count+1'b1; end
                else ms_count<=ms_count+1'b1;
            end else ms_div<=ms_div+1'b1;

            if (!started && first_choice[2] && !queued) begin
                queued<=1;queued_bank<=first_choice[1:0];queued_view<=0;
            end
            if (queued && !busy && (!aud_busy || (INTERACTIVE && started))) begin
                queued<=0;
                if (bank_valid[queued_bank] &&
                    (!started || queued_bank!=request_bank || queued_view!=request_view)) begin
                    request_bank<=queued_bank;
                    request_view<=queued_view;
                    case(queued_bank)
                        0:request_meta<=meta0;
                        1:request_meta<=meta1;
                        2:request_meta<=meta2;
                        3:request_meta<=meta3;
                    endcase
                    request_toggle<=~request_toggle;started<=1;
                end
            end
            // New user input wins over retiring the old queued target.
            if ((key_event || auto_fire) && next_choice[2]) begin
                queued<=1;queued_bank<=next_choice[1:0];queued_view<=0;
            end
            if (select_valid && bank_valid[select_bank]) begin
                queued<=1;queued_bank<=select_bank;
                queued_view<=THUMBNAIL ? select_view : 1'b0;
            end
            if(INTERACTIVE)begin
                // Always retire a request, including a stale-ready cancellation.
                // Third request FF gives the separately sampled payload time to settle.
                if(ui_s3!=image_ack)begin
                    image_ack<=ui_s3;image_cancel<=1;
                    if(!image_locked && !ma_s2)begin
                        case(cmd_s2)
                            3'd0: if(request_view)begin
                                image_cancel<=0;focus_toggle<=~focus_toggle;
                                // Registered Gray sequence: binary focus 0,1,2,3.
                                if(THREE_MENU) begin
                                    if(bank_valid[menu_bank(cycle_menu)])
                                        focus_state<={cycle_menu[1],cycle_menu[1]^cycle_menu[0]};
                                end else case(focus_state)
                                    0:focus_state<=1;
                                    1:focus_state<=3;
                                    3:focus_state<=2;
                                    2:focus_state<=0;
                                endcase
                            end else if(next_choice[2])begin
                                image_cancel<=0;
                                queued<=1;queued_bank<=next_choice[1:0];queued_view<=0;
                            end
                            3'd1: if(request_view && bank_valid[focus_bank])begin
                                image_cancel<=0;
                                queued<=1;queued_bank<=focus_bank;queued_view<=0;
                                confirm_stb<=!STATIC_CONFIRM;confirm_bank<=focus_bank;   // 75-a2: 主题事务触发
                                ui_ok_tg<=~ui_ok_tg;   // 91: 确认进主题实事件(不受 STATIC_CONFIRM 静音化)
                            end
                            3'd2: begin
                                image_cancel<=0;
                                queued<=1;queued_view<=!request_view;
                                if(request_view)queued_bank<=return_bank;
                                else begin
                                    queued_bank<=request_bank;return_bank<=request_bank;
                                    focus_state<=THREE_MENU ? {current_menu[1],current_menu[1]^current_menu[0]} :
                                                {request_bank[1],request_bank[1]^request_bank[0]};
                                    focus_toggle<=~focus_toggle;
                                end
                            end
                            3'd3,3'd4,3'd5,3'd6: if(request_view)begin
                                // 2x2 spatial movement. Invalid/boundary = cancel.
                                if(direction_allowed && bank_valid[direction_bank])begin
                                    focus_state<={direction_target[1],direction_target[1]^direction_target[0]};
                                    ui_nav_tg<=~ui_nav_tg;   // 91: 焦点实际变化(边界/无效档不翻转=静默)
                                    focus_toggle<=~focus_toggle;image_cancel<=0;
                                end
                            end else if(cmd_s2==3'd5 && prev_choice[2])begin
                                // 92-a3: 全屏 LEFT = 上一张(首尾回绕, 跳过 invalid;
                                // 单有效 bank 时 choice=自身 -> 静默不切换)。
                                image_cancel<=0;
                                queued<=1;queued_bank<=prev_choice[1:0];queued_view<=0;
                            end else if(cmd_s2==3'd6 && next_choice[2])begin
                                // 92-a3: 全屏 RIGHT = 下一张(与 KEY2/cmd0 同源 next_choice)。
                                image_cancel<=0;
                                queued<=1;queued_bank<=next_choice[1:0];queued_view<=0;
                            end
                            default: begin end
                        endcase
                    end
                end
                // Audio mode is a level, so a switch during entry is handled
                // once the in-flight display transaction has retired.
                if(ma_s2 && request_view && !busy && !queued)begin
                    queued<=1;queued_bank<=return_bank;queued_view<=0;
                end
            end
        end
    end
endmodule

// The read address changes only in the old, mid-frame preparation window.
// A later frame request and its actual bridge ACK publish the new image.
module four_bank_display #(
    parameter THUMBNAIL = 0, parameter CONTINUOUS = 0
) (
    input wire clk, input wire rst,
    input wire vs, input wire prepare_tick,
    input wire read_ack,
    input wire request_toggle,
    input wire [1:0] request_bank,
    input wire [31:0] request_meta,
    input wire request_view, input wire thumbnail_ready,
    output reg ack_toggle,
    output reg [1:0] read_bank,
    output reg [1:0] active_bank,
    output reg [31:0] active_meta,
    output reg read_thumbnail, output reg active_thumbnail,
    output reg have_image,
    output reg [8:0] alpha,
    output reg commit,
    input wire fx_allowed,fx_primed,fx_bad,fx_blank_tick,
    output reg fx_owner,fx_visible,
    output wire [1:0] fx_new_bank,output reg fx_push,fx_reverse,
    output reg [9:0] fx_progress,output wire [2:0] debug_state
);
    localparam [2:0] IDLE=0, SETTLE=1, FADE_OUT=2, PREPARE=3,
                     FRAME=4, ACK=5, FADE_IN=6;
    localparam [3:0] FX_ARM=7,FX_WAIT=8,FX_RUN=9,FX_EXIT=10,FX_RESTORE=11;
    reg [3:0] state;reg [5:0] fx_phase;reg restore_seen;
    wire [9:0] fx_step=(fx_phase<8 || fx_phase>=40) ? 10'd4:
                      (fx_phase<16 || fx_phase>=32) ? 10'd16:10'd30;
    reg req_s1,req_s2,seen,vs_d,ack_s1,ack_s2;
    reg [1:0] bank_s1,bank_s2,target;
    assign fx_new_bank=target;
    wire pair_push=(active_bank==0 && bank_s2==1)||(active_bank==1 && bank_s2==0);
    wire pair_open=(active_bank==1 && bank_s2==2)||(active_bank==2 && bank_s2==1);
    reg [31:0] meta_s1,meta_s2,target_meta;
    reg view_s1,view_s2,target_view;
    wire frame_tick=vs_d && !vs;
    assign debug_state=state[2:0];
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state<=IDLE;req_s1<=0;req_s2<=0;seen<=0;vs_d<=0;
            ack_s1<=0;ack_s2<=0;bank_s1<=0;bank_s2<=0;target<=0;
            meta_s1<=0;meta_s2<=0;target_meta<=0;
            view_s1<=0;view_s2<=0;target_view<=0;
            read_thumbnail<=0;active_thumbnail<=0;
            ack_toggle<=0;read_bank<=0;active_bank<=0;active_meta<=0;
            have_image<=0;alpha<=0;commit<=0;fx_owner<=0;fx_visible<=0;fx_progress<=0;fx_phase<=0;fx_push<=0;fx_reverse<=0;restore_seen<=0;
        end else begin
            req_s1<=request_toggle;req_s2<=req_s1;
            bank_s1<=request_bank;bank_s2<=bank_s1;
            meta_s1<=request_meta;meta_s2<=meta_s1;
            view_s1<=THUMBNAIL ? request_view : 1'b0;view_s2<=view_s1;
            ack_s1<=read_ack;ack_s2<=ack_s1;vs_d<=vs;commit<=0;
            case(state)
                IDLE: if(req_s2!=seen) begin seen<=req_s2;state<=SETTLE;end
                SETTLE: begin
                    target<=bank_s2;target_meta<=meta_s2;target_view<=view_s2;
                    if(CONTINUOUS && have_image && !active_thumbnail && !view_s2 && fx_allowed && (pair_push || pair_open))begin
                        fx_push<=pair_push;fx_reverse<=active_bank>bank_s2;
                        fx_progress<=0;fx_phase<=0;state<=FX_ARM;
                    end else if(have_image) state<=FADE_OUT;
                    else state<=PREPARE;
                end
                FADE_OUT: if(frame_tick) begin
                    if(alpha>9'd16) alpha<=alpha-9'd16;
                    else begin alpha<=0;state<=PREPARE;end
                end
                PREPARE: if(prepare_tick) begin
                    read_bank<=target;read_thumbnail<=target_view;state<=FRAME;
                end
                FRAME: if(frame_tick) state<=ACK;
                ACK: if(target_view ? thumbnail_ready : ack_s2) begin
                    active_bank<=target;active_meta<=target_meta;
                    active_thumbnail<=target_view;
                    have_image<=1;commit<=1;
                    alpha<=0;state<=FADE_IN;
                end
                FADE_IN: if(frame_tick) begin
                    if(alpha<9'd240) alpha<=alpha+9'd16;
                    else begin alpha<=256;ack_toggle<=seen;state<=IDLE;end
                end
                FX_ARM: if(prepare_tick)begin fx_owner<=1;state<=FX_WAIT;end
                FX_WAIT: if(fx_blank_tick)begin
                    if(fx_primed && !fx_bad)begin fx_visible<=1;alpha<=256;state<=FX_RUN;end
                    else begin // Deadline miss: bounded return to the proven fade path.
                        fx_owner<=0;fx_visible<=0;alpha<=0;read_bank<=target;read_thumbnail<=target_view;
                        restore_seen<=0;state<=FX_RESTORE;
                    end
                end
                FX_RUN: if(frame_tick)begin
                    if(fx_bad)begin alpha<=0;state<=FX_EXIT;end
                    else if(fx_phase<48)begin fx_phase<=fx_phase+1'b1;fx_progress<=fx_progress+fx_step;end
                    else state<=FX_EXIT;
                end
                FX_EXIT: begin
                    if(prepare_tick)begin read_bank<=target;read_thumbnail<=target_view;end
                    if(frame_tick)begin fx_owner<=0;restore_seen<=0;state<=FX_RESTORE;end
                end
                FX_RESTORE: begin
                    if(ack_s2)restore_seen<=1;
                    if(fx_blank_tick && !(restore_seen || ack_s2))begin alpha<=0;fx_visible<=0;end
                    if(fx_blank_tick && (restore_seen || ack_s2))begin
                        active_bank<=target;active_meta<=target_meta;active_thumbnail<=target_view;
                        have_image<=1;commit<=1;fx_visible<=0;
                        if(alpha==0)state<=FADE_IN;
                        else begin alpha<=256;ack_toggle<=seen;state<=IDLE;end
                    end
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule

// 75-a2: theme_player -- 主题提交 FSM(寄宿于本文件, 不新增 .al 登记).
// 缩略图 KEY3 确认 = 一次完整主题事务(规划 §六): 锁存 pending_theme ->
// 停旧音频(theme_play 拉低) -> 等图片显示事务完成(player busy 升后落,
// 即淡出/换帧/淡入全链走完) -> 起主题绑定 WAV(theme_track_load+theme_play)
// -> 提交 active_theme + theme_commit 脉冲。普通切图/轮播只跟随显示 bank
// 更新 active_theme(TH= 跟画面), 不碰音频(规划 §6.4: 普通切图不自动放音).
// 音频缺失的主题: 图片事务照走, 完成后仅提交主题号并置 theme_err=1
// (不静默用错资源)。非主题 bank 的确认: 只切图, theme_err=2。
// 83-a2: 夜景动态场景 WAV 联动(规划 §9, 最小门数实现): scene_on = 顶层已
// 2FF 的 dyn_active_sd2, 经一级同步(scene_q)后作为 theme_play 的场景分量
// 直接持续请求播放 —— 上升沿 = wav player 侧 flush+S_SEEK 从头起播(曲槽经
// theme_track_sel = 当前主题绑定; 进入条件已保证 active_theme=T2), 下降沿 =
// 停曲; 曲尾 player 的 play_arm 自清 = 动画继续循环不重启曲; 重入 = 新边沿
// 从头再播。缺音频(绑定无效/曲表空)时场景分量恒 0, 不静默放别曲(可观测
// theme_aud_ok_mask)。确认路径 FSM(theme_play_fsm)与既有语义原样。
module theme_player (
    input wire clk, input wire rst,
    // 枚举期绑定(准静态: bmp_read / wav_scan 产出)
    input wire [3:0] theme_img_found,
    input wire [1:0] theme_bank0, input wire [1:0] theme_bank1,
    input wire [1:0] theme_bank2, input wire [1:0] theme_bank3,
    input wire [2:0] bank_theme0, input wire [2:0] bank_theme1,
    input wire [2:0] bank_theme2, input wire [2:0] bank_theme3,
    input wire [3:0] theme_audio_valid,
    input wire [1:0] theme_slot0, input wire [1:0] theme_slot1,
    input wire [1:0] theme_slot2, input wire [1:0] theme_slot3,
    // 运行态
    input wire [3:0] bank_valid,
    input wire confirm_stb, input wire [1:0] confirm_bank,
    input wire display_busy, input wire [1:0] display_bank,
    input wire aud_busy, input wire aud_eot,
    input wire [2:0] wav_count,
    input wire scene_on,       // 83-a2: 动态场景有效电平(top 侧 dyn_active_sd2, 已 2FF)
    // 音频控制(-> wav_stream_player)
    output wire theme_play,
    output reg  [1:0] theme_track,
    output reg  theme_track_load,
    output wire theme_track_sel_valid,   // 普通模式起播按当前主题选曲(规划 §6.4)
    output wire [1:0] theme_track_sel,
    // 观测 / UART(TH= TV= IMG= AUD=)
    output reg  [1:0] active_theme,
    output reg  active_theme_valid,
    output wire [3:0] theme_img_ok_mask, // [t]=主题t图片 枚举定位 且 所在bank装载成功
    output wire [3:0] theme_aud_ok_mask, // [t]=主题t音频绑定有效
    output reg  theme_commit,            // 1 拍: 主题事务提交
    output reg  [1:0] theme_err,         // 0=无 1=确认主题缺音频 2=确认的bank非主题
    output wire transaction_busy
);
    localparam [1:0] S_IDLE=2'd0, S_STOP_AUD=2'd1, S_WAIT_IMG=2'd2, S_START_AUD=2'd3;

    reg [1:0] state;
    assign transaction_busy=(state!=S_IDLE);
    reg [1:0] pending_theme;
    reg busy_d, txn_seen;
    reg [1:0] txn_bank;
    // 83-a2: 场景音频联动最小实现(见模块头注释)
    reg  scene_q;
    reg  theme_play_fsm;
    wire scene_aud_ok;
    assign theme_play = theme_play_fsm | (scene_q & scene_aud_ok);

    function [1:0] th_bank; input [1:0] t; begin
        case(t)
            2'd0: th_bank=theme_bank0; 2'd1: th_bank=theme_bank1;
            2'd2: th_bank=theme_bank2; default: th_bank=theme_bank3;
        endcase
    end endfunction
    function [1:0] th_slot; input [1:0] t; begin
        case(t)
            2'd0: th_slot=theme_slot0; 2'd1: th_slot=theme_slot1;
            2'd2: th_slot=theme_slot2; default: th_slot=theme_slot3;
        endcase
    end endfunction
    function [2:0] bk_theme; input [1:0] b; begin
        case(b)
            2'd0: bk_theme=bank_theme0; 2'd1: bk_theme=bank_theme1;
            2'd2: bk_theme=bank_theme2; default: bk_theme=bank_theme3;
        endcase
    end endfunction

    // Explicit fixed mux experiment; resource benefit requires measurement.
    wire theme0_img_loaded = (theme_bank0 == 2'd0) ? bank_valid[0] :
                             (theme_bank0 == 2'd1) ? bank_valid[1] :
                             (theme_bank0 == 2'd2) ? bank_valid[2] : bank_valid[3];
    wire theme1_img_loaded = (theme_bank1 == 2'd0) ? bank_valid[0] :
                             (theme_bank1 == 2'd1) ? bank_valid[1] :
                             (theme_bank1 == 2'd2) ? bank_valid[2] : bank_valid[3];
    wire theme2_img_loaded = (theme_bank2 == 2'd0) ? bank_valid[0] :
                             (theme_bank2 == 2'd1) ? bank_valid[1] :
                             (theme_bank2 == 2'd2) ? bank_valid[2] : bank_valid[3];
    wire theme3_img_loaded = (theme_bank3 == 2'd0) ? bank_valid[0] :
                             (theme_bank3 == 2'd1) ? bank_valid[1] :
                             (theme_bank3 == 2'd2) ? bank_valid[2] : bank_valid[3];
    wire active_theme_audio_ok = (active_theme == 2'd0) ? theme_audio_valid[0] :
                                 (active_theme == 2'd1) ? theme_audio_valid[1] :
                                 (active_theme == 2'd2) ? theme_audio_valid[2] :
                                                         theme_audio_valid[3];
    wire pending_theme_audio_ok = (pending_theme == 2'd0) ? theme_audio_valid[0] :
                                  (pending_theme == 2'd1) ? theme_audio_valid[1] :
                                  (pending_theme == 2'd2) ? theme_audio_valid[2] :
                                                          theme_audio_valid[3];

    // 图片有效掩码: 枚举定位 && 所在 bank 装载成功(准静态组合)
    assign theme_img_ok_mask[0] = theme_img_found[0] & theme0_img_loaded;
    assign theme_img_ok_mask[1] = theme_img_found[1] & theme1_img_loaded;
    assign theme_img_ok_mask[2] = theme_img_found[2] & theme2_img_loaded;
    assign theme_img_ok_mask[3] = theme_img_found[3] & theme3_img_loaded;
    assign theme_aud_ok_mask = theme_audio_valid;
    // 普通模式起播选曲(= 当前主题绑定曲)
    assign scene_aud_ok = active_theme_valid && active_theme_audio_ok && (wav_count!=3'd0);
    assign theme_track_sel_valid = active_theme_valid & active_theme_audio_ok;
    assign theme_track_sel = active_theme==0 ? theme_slot0 :
                             active_theme==1 ? theme_slot1 :
                             active_theme==2 ? theme_slot2 : theme_slot3;

    wire [2:0] confirm_theme_w = confirm_bank==0 ? bank_theme0 :
                                confirm_bank==1 ? bank_theme1 :
                                confirm_bank==2 ? bank_theme2 : bank_theme3;
    wire [2:0] txn_theme_w = txn_bank==0 ? bank_theme0 :
                           txn_bank==1 ? bank_theme1 :
                           txn_bank==2 ? bank_theme2 : bank_theme3;
    wire pend_aud_ok = pending_theme_audio_ok && (wav_count != 3'd0);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state<=S_IDLE; pending_theme<=2'd0; busy_d<=1'b0; txn_seen<=1'b0;
            txn_bank<=2'd0;
            scene_q<=1'b0;
            theme_play_fsm<=1'b0; theme_track<=2'd0; theme_track_load<=1'b0;
            active_theme<=2'd0; active_theme_valid<=1'b0;
            theme_commit<=1'b0; theme_err<=2'd0;
        end else begin
            theme_track_load<=1'b0;   // 1 拍脉冲
            theme_commit<=1'b0;       // 1 拍脉冲
            busy_d<=display_busy;
            scene_q<=scene_on;        // 83-a2: 场景电平同步(输入已 2FF)
            // 曲尾: 主题播放请求撤销(播完即停, 规划 §3.1.9; 83-a2: 场景分量
            // 电平不撤 —— player play_arm 自清即停, 动画继续, 重入新边沿再播)
            if (aud_eot) theme_play_fsm<=1'b0;

            case (state)
                S_IDLE: begin
                    // 普通显示事务完成: active_theme 跟随画面 bank(TH= 跟图)
                    if (txn_seen && !display_busy && busy_d) begin
                        txn_seen<=1'b0;
                        if (txn_theme_w < 3'd4) begin
                            active_theme<=txn_theme_w[1:0];
                            active_theme_valid<=1'b1;
                        end else begin
                            active_theme_valid<=1'b0;
                        end
                    end
                    if (display_busy && !busy_d) begin
                        txn_seen<=1'b1; txn_bank<=display_bank;
                    end
                    // 缩略图确认 -> 主题事务
                    if (confirm_stb) begin
                        if (confirm_theme_w < 3'd4) begin
                            pending_theme<=confirm_theme_w[1:0];
                            theme_err<=theme_audio_valid[confirm_theme_w[1:0]] ? 2'd0 : 2'd1;
                            theme_play_fsm<=1'b0;   // 停旧音频(pt 路径在图像模式本就为 0)
                            txn_seen<=display_busy;
                            state<=S_STOP_AUD;
                        end else begin
                            theme_err<=2'd2;           // 非主题 bank: 只切图
                        end
                    end
                end
                S_STOP_AUD: begin
                    if (display_busy) txn_seen<=1'b1;
                    if (!aud_busy) begin
                        state<=S_WAIT_IMG;
                    end
                end
                S_WAIT_IMG: begin
                    if (display_busy) begin
                        txn_seen<=1'b1; txn_bank<=display_bank;
                    end
                    if (txn_seen && !display_busy) begin
                        txn_seen<=1'b0;
                        if (pend_aud_ok) begin
                            theme_track<=th_slot(pending_theme);
                            theme_track_load<=1'b1;    // 下一拍拉 theme_play
                            state<=S_START_AUD;
                        end else begin
                            active_theme<=pending_theme;
                            active_theme_valid<=1'b1;
                            theme_commit<=1'b1;
                            state<=S_IDLE;
                        end
                    end
                end
                S_START_AUD: begin
                    theme_play_fsm<=1'b1;
                    active_theme<=pending_theme;
                    active_theme_valid<=1'b1;
                    theme_commit<=1'b1;
                    state<=S_IDLE;
                end
                default: state<=S_IDLE;
            endcase
        end
    end
endmodule


// 82-a1: night dynamic scene controller (hosted here, no new .al entry).
// Consumes the digit-4 request when it means "enter/leave the dynamic scene"
// and suppresses the loader command toggle for those presses. Entry needs the
// night cache loaded (81_a2 loader), the displayed theme locked to T2 on a
// valid physical bank, no menu/in-flight transaction, and the render engine
// quiesced. Exit events: digit 4 again, '#' mode request, '*' menu request,
// cache invalidation, or the menu view rising. The engine itself commits the
// ownership swap at the next frame boundary; S_DRAIN covers the handover.
module night_scene_ctrl (
    input wire clk, input wire rst,
    input wire anim_req,     // # toggle; repeated presses while pending are idempotent
    input wire start_req,    // level request: start only, never toggles a running scene
    input wire leave_req,    // explicit theme navigation cancels pending intent
    input wire load_failed,  // loader reported a real failure (not merely busy falling)
    input wire mode_req,     // '#' pulse
    input wire menu_req,     // '*' menu action pulse
    input wire night_ready,  // sd-domain composite entry condition (2FF here)
    input wire night_selected, // valid T2 static scene, independent of cache
    input wire anim_busy,    // 2FF
    input wire display_busy, // 2FF
    input wire load_permit,  // 86-a1-02 2FF: preload_done && !preload_busy --
                             // 手动起载脉冲的闸(播放意图锁存不受限, 仅真启动受限)
    input wire in_menu,      // 2FF
    input wire engine_busy,  // pix-domain, 2FF
    input wire audio_only,   // 95-a1: 选中主题=非雨巷(音频-only 场景电平, 2FF 在内)
    output reg request_failed, // 131: acknowledge a real terminal load failure
    output wire dyn_audio,   // 95-a1: 音频-only 场景有效(不占用渲染引擎/动画缓存)
    output wire take_req,
    output reg dyn_request,
    output wire dyn_active,
    output reg menu_resume,
    output reg retry_req        // 85-a1: 数字4在"已选夜景但缓存未就绪且装载器闲"时
                                // 的手动起载脉冲(顶层转 anim_command_toggle);
                                // 装载器忙时只锁存意图, 不发脉冲(不取消)
);
    localparam [2:0] S_IDLE=3'd0, S_RUN=3'd1, S_DRAIN=3'd2, S_LOAD=3'd3,
                     S_AUD=3'd4;   // 95-a1: 音频-only 场景(方案B: 晨/夜 # = 音乐+可视化, 无局部动画)
    reg [2:0] state;
    reg [3:0] drain_wait;
    reg selected_s1,selected_s2,load_seen,load_issued,return_menu;
    reg lf_s1,lf_s2;
    reg [3:0] idle_wait;
    reg ao_s1,ao_s2;
    reg rdy_s1,rdy_s2, ab_s1,ab_s2, db_s1,db_s2, im_s1,im_s2, eb_s1,eb_s2;
    reg pm_s1,pm_s2;
    wire entry_ok = rdy_s2 && !ab_s2 && !db_s2 && !im_s2 && !eb_s2;
    assign take_req = state==S_RUN || state==S_DRAIN || (state==S_IDLE && entry_ok);
    assign dyn_active = state==S_RUN || state==S_DRAIN;
    assign dyn_audio  = state==S_AUD;
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state<=S_IDLE; dyn_request<=1'b0;drain_wait<=0;
            selected_s1<=0;selected_s2<=0;load_seen<=0;load_issued<=0;return_menu<=0;menu_resume<=0;lf_s1<=0;lf_s2<=0;idle_wait<=0;request_failed<=0;
            retry_req<=0;ao_s1<=0;ao_s2<=0;
            rdy_s1<=0;rdy_s2<=0;ab_s1<=0;ab_s2<=0;db_s1<=0;db_s2<=0;
            im_s1<=0;im_s2<=0;eb_s1<=0;eb_s2<=0;pm_s1<=0;pm_s2<=0;
        end else begin
            menu_resume<=0;retry_req<=0;request_failed<=0;
            if(state!=S_LOAD || ab_s2 || rdy_s2 || db_s2 || eb_s2)idle_wait<=0;
            else if(idle_wait!=8)idle_wait<=idle_wait+1'b1;
            ao_s1<=audio_only;ao_s2<=ao_s1;
            selected_s1<=night_selected;selected_s2<=selected_s1;
            rdy_s1<=night_ready; rdy_s2<=rdy_s1;
            ab_s1<=anim_busy; ab_s2<=ab_s1;
            db_s1<=display_busy; db_s2<=db_s1;
            im_s1<=in_menu; im_s2<=im_s1;
            eb_s1<=engine_busy; eb_s2<=eb_s1;
            pm_s1<=load_permit; pm_s2<=pm_s1;
            lf_s1<=load_failed;lf_s2<=lf_s1;
            case (state)
                S_IDLE: begin
                    if ((anim_req || start_req) && !menu_req && !leave_req && !request_failed) begin
                        if(entry_ok)begin
                            dyn_request<=1'b1;state<=S_RUN;
                        end else if(ao_s2 && !db_s2 && !im_s2 && !eb_s2 && !ab_s2)begin
                            state<=S_AUD;
                        end else if(!im_s2 && (selected_s2 || db_s2))begin
                            // 131: retain the command across display/metadata/engine drain.
                            // Waiting does not own SDRAM or start audio; the loader can finish.
                            load_seen<=ab_s2;load_issued<=ab_s2;state<=S_LOAD;
                            if(!ao_s2 && selected_s2 && !db_s2 && !eb_s2 && !ab_s2 && pm_s2)begin
                                retry_req<=1;load_issued<=1;
                            end
                        end
                    end
                end
                S_LOAD: begin
                    if(ab_s2)begin load_seen<=1;load_issued<=1;end
                    // # while waiting is idempotent. Menu/navigation explicitly cancel.
                    if(mode_req || menu_req || leave_req || im_s2)state<=S_IDLE;
                    else if(ao_s2 && selected_s2 && !db_s2 && !eb_s2 && !ab_s2)state<=S_AUD;
                    else if(entry_ok)begin dyn_request<=1;state<=S_RUN;end
                    else if(load_seen && !ab_s2 && lf_s2)begin
                        state<=S_IDLE;request_failed<=1;
                    end else if(load_seen && !ab_s2 && !rdy_s2 && idle_wait==7)begin
                        // A cancelled preload is not a bad file. Allow ready CDC to
                        // settle, then retry once the display and renderer are idle.
                        load_seen<=0;load_issued<=0;
                    end
                    else if(!load_issued && !ao_s2 && selected_s2 && !db_s2 && !eb_s2 && !ab_s2 && pm_s2)begin
                        retry_req<=1;load_issued<=1;
                    end
                    // busy falling alone is NOT a failed transaction. Cache-valid and
                    // renderer readiness may settle later; retain intent until then.
                end
                S_RUN:
                    if (anim_req || mode_req || menu_req || !rdy_s2 || im_s2) begin
                        dyn_request<=1'b0; state<=S_DRAIN;drain_wait<=4'd10;
                        return_menu<=menu_req;
                    end
                S_AUD: begin
                    // 95-a1: 退出 = 再按 # / 菜单 / 离开主题 / 进菜单。音频随
                    // scene_on 下落停(播放器排空拖尾同既有语义); 无引擎无需 drain。
                    if(anim_req || menu_req || !selected_s2 || !ao_s2 || im_s2 || db_s2)begin
                        state<=S_IDLE;
                        if(menu_req)menu_resume<=1;
                    end
                end
                S_DRAIN: begin
                    if(menu_req)return_menu<=1;
                    // Cover enable and busy CDC on an immediate second press.
                    if(drain_wait!=0)drain_wait<=drain_wait-1'b1;
                    else if (!eb_s2)begin
                        state<=S_IDLE;menu_resume<=return_menu || menu_req;return_menu<=0;
                    end
                end
                default: state<=S_IDLE;
            endcase
        end
    end
endmodule
// Sequential reminder reuse of the existing player. T3_MUSIC.WAV is reserved
// for reminder only; T0/T1/T2 bindings remain unchanged. No second audio engine.
module pomodoro_audio(input wire clk,rst,finish_tg,frame_tg,scene_on,cancel_tg,reminder_valid,
 input wire aud_busy,aud_eot,base_play,input wire [1:0] base_track,reminder_track,
 input wire base_load,base_sel_valid,input wire [1:0] base_sel,
 output reg play,load,sel_valid,output reg [1:0] track,sel,
 output wire reminder_active);
 localparam [2:0] NORMAL=0,STOP=1,LOAD=2,PLAY=3,TAIL=4,RESTORE=5,START=6,HOLD=7;
 reg c1,c2,ch;
 reg [2:0] state;reg f1,f2,fh,v1,v2,vh;reg [3:0] frames;reg saw_busy;
 wire frame=v2!=vh;
 assign reminder_active=state!=NORMAL && state!=HOLD;
 wire play_next=state==NORMAL ? base_play : state==PLAY || state==TAIL || state==START;
 wire load_next=state==NORMAL ? base_load : state==LOAD || state==RESTORE;
 wire [1:0] track_next=state==LOAD || state==PLAY || state==TAIL ? reminder_track:state==NORMAL ? base_track:base_sel;
 wire [1:0] sel_next=state==NORMAL ? base_sel:track_next;
 wire sel_valid_next=state==NORMAL ? base_sel_valid:1'b1;
 always @(posedge clk or posedge rst)begin
  if(rst)begin c1<=0;c2<=0;ch<=0;state<=NORMAL;f1<=0;f2<=0;fh<=0;v1<=0;v2<=0;vh<=0;frames<=0;saw_busy<=0;end
  else begin
   c1<=cancel_tg;c2<=c1;ch<=c2;f1<=finish_tg;f2<=f1;fh<=f2;v1<=frame_tg;v2<=v1;vh<=v2;
   if(c2!=ch)begin state<=HOLD;frames<=0;end
   else case(state)
    NORMAL:if(f2!=fh && reminder_valid)begin state<=STOP;frames<=0;saw_busy<=0;end
    STOP:if(frame)begin
     if(frames!=15)frames<=frames+1'b1;
     // >=4 video frames let current SD sector and consumer pipeline drain.
     if(frames>=4 && !aud_busy && !scene_on)state<=LOAD;
    end
    LOAD:begin state<=PLAY;frames<=0;saw_busy<=0;end
    PLAY:begin
     if(aud_busy)saw_busy<=1;
     if(aud_eot || (saw_busy && !aud_busy))begin state<=TAIL;frames<=0;end
     else if(frame)begin
      if(frames!=15)frames<=frames+1'b1;
      if(frames==15 && !saw_busy)begin state<=TAIL;frames<=0;end
     end
    end
    TAIL:if(frame)begin
     if(frames>=5)begin state<=STOP;frames<=0;saw_busy<=1;end
     else frames<=frames+1'b1;
    end
    HOLD:if(scene_on)state<=NORMAL;
    RESTORE:state<=START;
    START:state<=NORMAL;
    default:state<=NORMAL;
   endcase
   // STOP is also the restore stop; saw_busy distinguishes the two phases.
   if(state==STOP && saw_busy && frame && frames>=4 && !aud_busy && !scene_on)state<=HOLD;
  end
 end
// One uniform SD-domain command stage isolates theme-valid/mux from player/FAT math.
 always @(posedge clk or posedge rst)begin
  if(rst)begin play<=0;load<=0;sel_valid<=0;track<=0;sel<=0;end
  else begin play<=play_next;load<=load_next;sel_valid<=sel_valid_next;track<=track_next;sel<=sel_next;end
 end
endmodule

// 131: source-side request held until the scene reports actual entry.
// This is the digit9/focus start mailbox; no pulse is consumed on dispatch alone.
module scene_start_latch(input wire clk,rst,start_pulse,scene_on,cancel,enable,
 output reg pending,output wire request);
 assign request=pending && enable && !scene_on;
 always @(posedge clk or posedge rst)begin
  if(rst)pending<=0;
  else if(cancel || scene_on)pending<=0;
  else if(start_pulse)pending<=1;
 end
endmodule
