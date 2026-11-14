/*********************************************************************
 * 05_hdmi_tx_display — tmds_serializer (重构版 2026-09-02)
 * -------------------------------------------------------------------
 * 修复要点（针对"大彩条轮廓对 + 叠加流动碎块、换显示器正常"现象）:
 *   旧版问题: 25M 下降沿锁存 data_hold + 125M 下降沿读取 + toggle 跨域
 *             同步链。data_hold 更新时刻与 125M 读取时刻相位紧邻（约 4ns
 *             窗口），hold 裕量极低（构建 HWNS≈0.098ns），挑剔显示器
 *             采样窗口苛刻时逐行错位 -> 滚动碎块。
 *   新版方案: 全部逻辑使用 125M 上升沿（建立/保持窗口=整个 8ns 周期）：
 *             1) data_in 在 125M 域双拍同步（async_reg），消除异步直读；
 *             2) 5:1 字边界计数器 + 10:1 并转串全部在 125M 上升沿；
 *             3) ODDR 双沿输出保持 LSB-first 位序（d0=bit0 先发）。
 *********************************************************************/
module tmds_serializer (
    input  wire       clk_x5,        // 125MHz 串行 5x 时钟
    input  wire       clk_pixel,     // 25MHz 像素时钟（保留端口，逻辑不再直接使用）
    input  wire       rst_pixel_n,   // 25M 域复位（保留端口）
    input  wire       rst_x5_n,      // 125M 域复位
    input  wire [9:0] data_in,       // 25M 域 TMDS 10bit 符号（上升沿更新）
    output wire       out            // 250Mbps 串行输出
);
    // ---- 1) 数据跨域: 25M -> 125M 双拍同步 (async_reg) ----
    // data_in 每 40ns 变一次，125M 每 8ns 采样；双拍后 data_sync 延迟 2 拍
    // 仍远小于 1 像素周期，字边界对齐由 5:1 计数器保证。
    (* async_reg = "true" *) reg [9:0] data_meta;
    (* async_reg = "true" *) reg [9:0] data_sync;
    always @(posedge clk_x5 or negedge rst_x5_n) begin
        if (!rst_x5_n) begin
            data_meta <= 10'd0;
            data_sync <= 10'd0;
        end else begin
            data_meta <= data_in;
            data_sync <= data_meta;
        end
    end

    // ---- 2) 5:1 计数 + 10:1 并转串（全 125M 上升沿）----
    // 每 5 个 125M 周期 = 1 个像素周期；cnt==4 锁存新字的高 8 位到 shift、
    // 低 2 位到 pair；cnt 0..3 每拍右移 2 位输出下一对。
    reg [2:0] cnt;
    reg [9:0] shift;
    reg [1:0] pair;
    always @(posedge clk_x5 or negedge rst_x5_n) begin
        if (!rst_x5_n) begin
            cnt   <= 3'd0;
            shift <= 10'd0;
            pair  <= 2'b00;
        end else if (cnt == 3'd4) begin
            cnt   <= 3'd0;
            shift <= {2'b00, data_sync[9:2]};
            pair  <= data_sync[1:0];      // LSB first: bit0/bit1 先发
        end else begin
            cnt   <= cnt + 1'b1;
            pair  <= shift[1:0];
            shift <= {2'b00, shift[9:2]};
        end
    end

    // ---- 3) ODDR 双沿输出：125M 双沿 = 250Mbps ----
    // d0=bit0 上升沿先发，d1=bit1 下降沿发（LSB first，与 TMDS 规范一致）
    EG_LOGIC_ODDR u_oddr (
        .q  (out),
        .clk(clk_x5),
        .d1 (pair[1]),
        .d0 (pair[0]),
        .rst(~rst_x5_n)
    );
endmodule
