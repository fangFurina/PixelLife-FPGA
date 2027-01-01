`timescale 1ns/1ps
module tb_color_panel_control;
    reg clk=0;
    always #5 clk=~clk;
    reg rst_n=0, open_req=0, allowed=0, valid=0;
    reg [2:0] code=0;
    wire editing,nav_toggle;
    wire [1:0] selection, mode, draft_mode;
    wire [14:0] applied, draft;
    color_panel_control dut(.clk(clk),.rst_n(rst_n),.open_req(open_req),.open_allowed(allowed),
        .event_valid(valid),.event_code(code),.editing(editing),.selection(selection),.nav_toggle(nav_toggle),
        .applied_mode(mode),.draft_mode(draft_mode),.applied_rgb(applied),.draft_rgb(draft));

    task open_editor;
        begin
            @(negedge clk);open_req=1;
            @(negedge clk);open_req=0;
        end
    endtask
    task press;
        input [2:0] cmd;
        begin
            @(negedge clk);code=cmd;valid=1;
            @(negedge clk);valid=0;
        end
    endtask
    localparam [14:0] ORIGINAL={5'd20,5'd20,5'd20};
    localparam [14:0] COOL={5'd12,5'd18,5'd20};
    localparam [14:0] WARM={5'd20,5'd16,5'd8};
    localparam [14:0] PERSONAL={5'd20,5'd17,5'd8};

    reg ir_valid=0,ir_modal=0;
    reg [7:0] ir_cmd=0;
    wire ir_open,ir_event,normal_event,brightness_up,reset_req;
    wire [2:0] ir_code;
    ir_keymap #(.COLOR_PANEL(1),.HELP(1),.INTERVAL(1)) keymap(
        .clk(clk),.rst_n(rst_n),.us_tick(1'b0),.mode_audio(1'b0),
        .interval_active(1'b0),.interval_allow(1'b1),.help_active(1'b0),
        .frame_valid(ir_valid),.repeat_valid(1'b0),.key_addr(8'd0),.key_cmd(ir_cmd),
        .color_active(ir_modal),.color_open_req(ir_open),.color_event_valid(ir_event),
        .color_event(ir_code),.action_valid(normal_event),.param_up_req(brightness_up),
        .rst_req(reset_req));
    task key;
        input [7:0] cmd;
        begin
            @(negedge clk);ir_cmd=cmd;ir_valid=1;
            @(posedge clk);#1;
        end
    endtask

    reg [23:0] source=0;
    reg [14:0] gains=0;
    wire [23:0] result;
    color_gain gain(.clk(clk),.levels(gains),.rgb_in(source),.rgb_out(result));
    integer i,j,k,coefficient;

    initial begin
        repeat(2) @(negedge clk);rst_n=1;
        open_editor;
        if(editing || applied!==ORIGINAL) $fatal(1,"blocked open or reset");
        allowed=1;open_editor;
        if(!editing || selection!==0 || draft!==ORIGINAL) $fatal(1,"open state");
        press(3);
        if(selection!==0 || nav_toggle!==0) $fatal(1,"upper navigation edge");
        press(4);
        if(selection!==1 || nav_toggle!==1) $fatal(1,"navigation sound event");
        press(4);press(4);press(4);
        if(selection!==3 || nav_toggle!==1) $fatal(1,"lower navigation edge");
        repeat(3)press(3);
        if(selection!==0 || nav_toggle!==0) $fatal(1,"upward navigation event");
        press(6);
        if(nav_toggle!==0) $fatal(1,"preset should not play navigation sound");
        if(draft!==COOL || draft_mode!==1) $fatal(1,"cool preset");
        press(6);
        if(draft!==WARM || draft_mode!==2) $fatal(1,"warm preset");
        press(4);press(4);press(6);
        if(selection!==2 || draft!==PERSONAL || draft_mode!==3 || applied!==ORIGINAL)
            $fatal(1,"custom preview changed committed state");
        press(2);
        if(editing || applied!==ORIGINAL) $fatal(1,"cancel");
        open_editor;press(6);press(6);press(4);press(4);press(6);press(1);
        if(editing || mode!==3 || applied!==PERSONAL) $fatal(1,"apply");
        open_editor;press(6);press(5);
        if(draft!==PERSONAL || draft_mode!==3) $fatal(1,"saved custom");
        press(4);repeat(22)press(5);
        if(draft[14:10]!==0 || draft[9:0]!==PERSONAL[9:0]) $fatal(1,"lower clamp");
        repeat(22)press(6);
        if(draft[14:10]!==20) $fatal(1,"upper clamp");
        key(8'h09);
        if(!ir_open || ir_event || normal_event) $fatal(1,"digit 9 routing");
        @(negedge clk);ir_valid=0;ir_modal=1;
        key(8'h18);
        if(!ir_event || ir_code!==3 || normal_event || brightness_up)
            $fatal(1,"color panel leaked navigation");
        @(negedge clk);ir_valid=0;
        key(8'h19);
        if(!reset_req || ir_event) $fatal(1,"global reset routing");
        @(negedge clk);ir_valid=0;
        for(i=0;i<=20;i=i+1)begin
            gains={i[4:0],5'd20,5'd0};
            coefficient=128+(128*i+10)/20;
            for(j=0;j<256;j=j+1)begin
                source={j[7:0],j[7:0],j[7:0]};
                #1;k=j*coefficient/256;
                if(result!=={k[7:0],j[7:0],1'b0,j[7:1]})
                    $fatal(1,"RGB gain step=%d sample=%d output=%h",i,j,result);
            end
        end
        $display("COLOR_PANEL_CONTROL_PASS keymap RGB_gain_samples=5376");
        $finish;
    end
endmodule
