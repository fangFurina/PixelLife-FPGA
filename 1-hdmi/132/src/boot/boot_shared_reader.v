`timescale 1ns/1ps
// Fair transaction arbitration. Descriptors remain latched until finish.
// A full idle cycle retires the old client's ACK before selecting a new one.
module boot_shared_reader(
    input wire clk,rst,
    input wire boot_req,input wire [20:0] boot_addr,
    input wire legacy_req,input wire [20:0] legacy_addr,legacy_len,
    output wire req,output reg [20:0] addr,len,
    input wire ack,finish,rd_valid,
    output wire boot_ack,boot_finish,boot_valid,
    output wire legacy_ack,legacy_finish,legacy_valid,
    output wire busy
);
    reg active,owner,last_owner,accepted,gap;
    assign busy=active || gap;
    assign req=active && !accepted;
    assign boot_ack=active && owner && ack;
    assign boot_finish=active && owner && finish;
    assign boot_valid=active && owner && rd_valid;
    assign legacy_ack=active && !owner && ack;
    assign legacy_finish=active && !owner && finish;
    assign legacy_valid=active && !owner && rd_valid;
    wire choose_boot=boot_req && (!legacy_req || !last_owner);
    always @(posedge clk or posedge rst)begin
        if(rst)begin active<=0;owner<=0;last_owner<=0;accepted<=0;gap<=0;addr<=0;len<=0;end
        else if(gap)gap<=0;
        else if(!active)begin
            if(boot_req || legacy_req)begin
                active<=1;accepted<=0;owner<=choose_boot;
                addr<=choose_boot ? boot_addr:legacy_addr;
                len<=choose_boot ? 21'd256:legacy_len;
            end
        end else begin
            if(ack)accepted<=1;
            if(finish)begin active<=0;gap<=1;last_owner<=owner;end
        end
    end
endmodule
