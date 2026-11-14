`timescale 1ns/1ps
// tb_bright_contrast.v -- E4 亮度/对比度模型逐值比对
// 覆盖: 全部 255 组三通道像素 x 11x11 档位组合 vs 整数参考模型(floor 除法对齐 >>> 算术移位);
//       中性档(5,5)逐位直通; 七路信号统一 1 拍延迟. 采样统一在时钟沿后 #1, 避开 NBA 竞态.
module tb_bright_contrast;
    reg clk = 0, rst_n = 0;
    always #12.5 clk = ~clk;   // 40 MHz

    reg  [3:0]  bright_lvl = 5, contrast_lvl = 5;
    reg  [23:0] rgb_in = 0;
    reg         hs_in = 0, vs_in = 0, de_in = 0;
    reg  [10:0] hpos_in = 0, vpos_in = 0;
    wire [23:0] rgb_out;
    wire        hs_out, vs_out, de_out;
    wire [10:0] hpos_out, vpos_out;

    bright_contrast dut(
        .clk_pixel(clk), .rst_n(rst_n),
        .bright_lvl(bright_lvl), .contrast_lvl(contrast_lvl),
        .rgb_in(rgb_in), .hs_in(hs_in), .vs_in(vs_in), .de_in(de_in),
        .hpos_in(hpos_in), .vpos_in(vpos_in),
        .rgb_out(rgb_out), .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out),
        .hpos_out(hpos_out), .vpos_out(vpos_out)
    );

    integer errors = 0;

    function integer flrdiv16; input integer v; begin
        flrdiv16 = (v >= 0) ? (v / 16) : -(((-v) + 15) / 16);  // floor, matches >>>
    end endfunction

    integer m_g, m_c, m_o;   // 模型临时(函数非重入, 串行调用无碍)
    real    m_p, m_o2;
    function real p_of; input [3:0] bl;   // 亮度档 -> gamma 指数(与 gen_gamma_lut.py 同表)
        case (bl)
            4'd0: p_of = 2.0;  4'd1: p_of = 1.6;  4'd2: p_of = 1.35;
            4'd3: p_of = 1.18; 4'd4: p_of = 1.08; 4'd5: p_of = 1.0;
            4'd6: p_of = 0.92; 4'd7: p_of = 0.8;  4'd8: p_of = 0.7;
            4'd9: p_of = 0.6;  default: p_of = 0.5;
        endcase
    endfunction
    // 参考模型(方案B v2.9): 对比度=绕100增益(floor 对齐 >>>), 亮度=gamma(两端钉死, round-half-up)
    function [7:0] model; input [7:0] px; input [3:0] bl; input [3:0] cl;
        begin
            m_g = (cl < 5) ? (cl * 2 + 6) : (cl * 4 - 4);
            m_c = flrdiv16((px - 100) * m_g) + 100;
            if (m_c < 0)   m_c = 0;
            if (m_c > 255) m_c = 255;
            m_p = p_of(bl);
            m_o2 = 255.0 * ((m_c / 255.0) ** m_p) + 0.5;   // round-half-up, 与生成脚本一致
            m_o = $rtoi(m_o2);
            if (m_o < 0)   m_o = 0;
            if (m_o > 255) m_o = 255;
            model = m_o[7:0];
        end
    endfunction

    task check_pix(input [7:0] r, input [7:0] g, input [7:0] b);
        begin
            @(posedge clk); #1;
            if (rgb_out !== {model(r, bright_lvl, contrast_lvl),
                             model(g, bright_lvl, contrast_lvl),
                             model(b, bright_lvl, contrast_lvl)}) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("FAIL bl=%0d cl=%0d px=(%0d,%0d,%0d) got=%h exp=%h",
                             bright_lvl, contrast_lvl, r, g, b, rgb_out,
                             {model(r, bright_lvl, contrast_lvl),
                              model(g, bright_lvl, contrast_lvl),
                              model(b, bright_lvl, contrast_lvl)});
            end
        end
    endtask

    integer bl_i, cl_i, v;
    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (4) @(posedge clk); #1;

        // 1) 全档位 x 全像素扫描 (三通道异值, 通道独立比对)
        for (bl_i = 0; bl_i <= 10; bl_i = bl_i + 1) begin
            for (cl_i = 0; cl_i <= 10; cl_i = cl_i + 1) begin
                bright_lvl = bl_i; contrast_lvl = cl_i;
                de_in = 1;
                for (v = 0; v <= 255; v = v + 1) begin
                    rgb_in = {v[7:0], ~v[7:0], v[7:0] ^ 8'h5A};
                    check_pix(v[7:0], ~v[7:0], v[7:0] ^ 8'h5A);
                end
            end
        end

        // 2) 中性档(5,5)逐位直通
        bright_lvl = 5; contrast_lvl = 5; de_in = 1;
        for (v = 0; v <= 255; v = v + 1) begin
            rgb_in = {v[7:0], v[7:0], v[7:0]};
            @(posedge clk); #1;
            if (rgb_out !== rgb_in) begin
                errors = errors + 1;
                if (errors <= 20) $display("FAIL neutral passthrough px=%02h got=%h", v, rgb_out);
            end
        end

        // 3) 七路统一 1 拍延迟: 第 N 拍驱动, 第 N+1 拍输出必须等于该驱动
        hs_in = 1; vs_in = 0; de_in = 0; hpos_in = 11'd777; vpos_in = 11'd123;
        @(posedge clk); #1;
        if (hs_out !== 1'b1 || vs_out !== 1'b0 || de_out !== 1'b0 ||
            hpos_out !== 11'd777 || vpos_out !== 11'd123) begin
            errors = errors + 1; $display("FAIL latency vec1 got hs=%b vs=%b de=%b h=%0d v=%0d",
                                          hs_out, vs_out, de_out, hpos_out, vpos_out);
        end
        hs_in = 0; vs_in = 1; de_in = 1; hpos_in = 11'd640; vpos_in = 11'd45;
        @(posedge clk); #1;
        if (hs_out !== 1'b0 || vs_out !== 1'b1 || de_out !== 1'b1 ||
            hpos_out !== 11'd640 || vpos_out !== 11'd45) begin
            errors = errors + 1; $display("FAIL latency vec2 got hs=%b vs=%b de=%b h=%0d v=%0d",
                                          hs_out, vs_out, de_out, hpos_out, vpos_out);
        end

        if (errors == 0) $display("TB_BRIGHT_CONTRAST: ALL PASS");
        else             $display("TB_BRIGHT_CONTRAST: %0d ERRORS", errors);
        $finish;
    end
endmodule
