# constraints — 物理与时序约束

主 `pic_sdram.al` 登记的两份约束（全工程唯一约束入口）：

- **`top.adc`** — 引脚分配：HDMI 差分对（LVDS33，CLK_P/D0~D2_P）、母时钟 `clk`=R7、按键 key1/2/4、
  复位 rst_n=A2、红外 `ir_in`=P4、拨码 sw[1:0]、数码管/UART 等。
- **`top.sdc`** — 时序约束（190 行）：`create_clock` 50MHz 母时钟 + `derive_pll_clocks`；PLL 输出改名
  （sd_card_clk / ext_mem_clk(_sft) / video_clk / tmds_clk）；**异步时钟组两两互切**；
  **CDC `set_max_delay -datapath_only` 成对上界**（55 定稿的约束机制，跨域路径逐对给界，不成对=漏约束）。

> ⚠ 红外 `ir_in` 按方案卡带 `set_false_path` 口径；改引脚或新增端口须同步此目录并重跑四关。
