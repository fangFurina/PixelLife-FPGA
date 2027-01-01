
#**************************************************************
# Set Input Delay
#**************************************************************



#**************************************************************
# Set Output Delay
#**************************************************************



#**************************************************************
# Set Clock Groups
#**************************************************************
create_clock -name clk -period 20 -waveform {0 10} [get_ports {clk}]
derive_pll_clocks
# 50M -> sys_pll: C0=50M(SD) C1=125M(SDRAM) C2=125M@180;  video_pll: C0=40M(pixel 800x600) C1=200M(tmds 5x)
# (2026-09-12 42-S0 更正: 原注释写 C0=100M, 与 al_ip/sys_pll.v:18 实测不符; 板上实测 3s 轮播(计数段 3.00s)亦证明 SD 域是 50MHz —— 见案例08)
rename_clock -name {sd_card_clk} -source [get_ports {clk}] -master_clock {clk} [get_pins {sys_pll_m0/pll_inst.clkc[0]}]
rename_clock -name {ext_mem_clk} -source [get_ports {clk}] -master_clock {clk} [get_pins {sys_pll_m0/pll_inst.clkc[1]}]
rename_clock -name {ext_mem_clk_sft} -source [get_ports {clk}] -master_clock {clk} [get_pins {sys_pll_m0/pll_inst.clkc[2]}]
rename_clock -name {video_clk} -source [get_ports {clk}] -master_clock {clk} [get_pins {video_pll_m0/pll_inst.clkc[0]}]
rename_clock -name {tmds_clk} -source [get_ports {clk}] -master_clock {clk} [get_pins {video_pll_m0/pll_inst.clkc[1]}]
# ================= 55-P1: CDC 补盲（成对豁免 + set_max_delay -datapath_only） =================
# 背景: 54 期 A4/S2 两案坐实「六域全互切豁免的跨域路径被布局推过线 = 板级随机/恒定
# 症状家族」，而"六域全 0"对这类症状无判别力（豁免面根本不进 STA 分析）。本步给
# 真数据跨域路径设上界，让 STA 与布线器看见并兜住它们。
#
# ★ TD 6.2.1 实测机制（55-P1 探针，证据 = run_td/p1probe{,2}_timing.rpt + _script_logs/）：
#   - probe1: 在 set_clock_groups -asynchronous 之下**追加** max_delay 0.001ns
#     => 六域全 0、Inter clock 节空 = **完全惰性**（时钟组豁免压过 max_delay，
#     无任何告警）。⇒ 方案卡「只补盲、不撤销豁免」在 TD 上不可行；必须把被约束的
#     时钟对从豁免里拿出来 —— 单一六组互切语句改写成**成对**语句，缺谁谁被暴露。
#   - probe2: sd<->video 对暴露 + 0.001ns 上界 => SWNS -1.684 / STNS -31.48
#     （HWNS/HTNS 仍 0，datapath_only 正确跳过 hold）= 机制成立；顺带量得
#     现状最差 sd->video 飞行时间 ≈1.685ns（seed1、本次约束布局）。
#
# 覆盖面（本件 = Tier A，对症板级病家族的观测/控制跨域面；每对均在 RTL 逐一核对
# 过接收侧同步器存在：2FF/3FF/toggle-XOR/慢节拍快照）：
#   clk<->sd     : 正向 pms_eff->pms_q1(16b)/k2_img_ev->kn_s1..3/mode_audio+play_toggle
#                  +track_next->wav_stream_player(ma/pt/tn)；反向 reporter 200ms 快照、
#                  error_collect 采样+req/ack、pms_rp、disp_state_track idx
#   clk<->video  : 正向 bc_v_q1、bridge 模式与 tone_en_3s 2FF；反向 obs_*_c1/2、
#                  reporter r_reg/r_leg（disp_region/legacy_mode）
#   sd<->video   : 正向 lt_req/lt_done toggle 契约、disp_state_track w/h、media_id；
#                  反向 write_addr_0->frame_fifo_write、error_collect tr_s1/2
# 取值规则 = 目的时钟一个周期（教科书口径）。现状飞行 ~1.7ns，上界宽松不为收紧，
# 只兜「被布局推过线」的尾部；豁免面对这些路径本来就是 0 约束，本步只会更严不会更松。
#
# 暂不覆盖（Tier B 期权，板级 Tier A 验收后再议，见交付记录）：sd<->mem、video<->mem
# （帧 FIFO 内部）、video->tmds（串化器 2FF）—— 无板级症状牵连，保持原豁免。
#
# ★ 纪律沿用 51-S2：本步只改约束（另加横幅/BIT_ID 身份两常量），不改功能 RTL。
#   下方成对豁免语句 = 原单一互切语句的等价改写（15 对中缺 3 对 = 被上界约束者）；
#   无数据路径的对全部保留豁免，覆盖面与 51-S2 时代一致。
#   ⚠ 教训(首扫 4 seed 全违例的根因)：首版漏写 mem<->video 一对豁免 => 该对被暴露
#   且无上界 => TD 按边沿展开做默认分析(40M vs 125M 最紧边距 ~1ns) => 20 端点违例
#   + 连带 video 域内 17 端点变负。改写后必须**程序化数对**(15 = 豁免 + 有界)，证据
#   = run_td/seedscan_55c1.txt 首段 + 本文件此注释。
# T0: clk<->mem rewritten to bounded pair (census-located lock_m1 2FF + reset family)
set_clock_groups -asynchronous -group {clk} -group {ext_mem_clk_sft}
set_clock_groups -asynchronous -group {clk} -group {tmds_clk}
set_clock_groups -asynchronous -group {sd_card_clk} -group {tmds_clk}
set_clock_groups -asynchronous -group {ext_mem_clk} -group {ext_mem_clk_sft}
set_clock_groups -asynchronous -group {ext_mem_clk} -group {tmds_clk}
set_clock_groups -asynchronous -group {ext_mem_clk_sft} -group {tmds_clk}
# T0d: video<->tmds removed (same-PLL derived pair analyzed for real; 30-endpoint census double-positive)
# ---- 被暴露（不再豁免）的三个时钟对：上界 = 目的时钟一个周期 ----
set_max_delay -datapath_only -from [get_clocks {clk}]          -to [get_clocks {sd_card_clk}] 20.000
set_max_delay -datapath_only -from [get_clocks {sd_card_clk}]  -to [get_clocks {clk}]         20.000
set_max_delay -datapath_only -from [get_clocks {clk}]          -to [get_clocks {video_clk}]   25.000
set_max_delay -datapath_only -from [get_clocks {video_clk}]    -to [get_clocks {clk}]         20.000
set_max_delay -datapath_only -from [get_clocks {sd_card_clk}]  -to [get_clocks {video_clk}]   25.000
set_max_delay -datapath_only -from [get_clocks {video_clk}]    -to [get_clocks {sd_card_clk}] 20.000
# ---- 58-S1b: Tier B 期权兑现(双转场复发根治, 见 run_td/58_双转场复发_根因排查_20260919.md) ----
# sd/video <-> mem 四对真数据跨域摘除豁免, 全部进 STA。上界按 0.001ns 卷尺实测
# (最差飞行 ~4.7ns)取 2 倍余量: 目的端 mem=10ns; 目的端 video=25ns(一周期);
# 目的端 sd=20ns(一周期)。豁免面从 12 对缩至 8 对, 覆盖面 = 全部真数据跨域。
set_max_delay -datapath_only -from [get_clocks {sd_card_clk}] -to [get_clocks {ext_mem_clk}]      10.000
set_max_delay -datapath_only -from [get_clocks {ext_mem_clk}]      -to [get_clocks {sd_card_clk}] 8.000   # T0e: source=mem-side gray, 8ns update interval
set_max_delay -datapath_only -from [get_clocks {sd_card_clk}] -to [get_clocks {ext_mem_clk_sft}]  10.000
set_max_delay -datapath_only -from [get_clocks {ext_mem_clk_sft}] -to [get_clocks {sd_card_clk}] 20.000
set_max_delay -datapath_only -from [get_clocks {video_clk}]   -to [get_clocks {ext_mem_clk}]      10.000
set_max_delay -datapath_only -from [get_clocks {ext_mem_clk}] -to [get_clocks {video_clk}]        8.000   # T0e: source=mem-side gray, 8ns update interval
set_max_delay -datapath_only -from [get_clocks {video_clk}]   -to [get_clocks {ext_mem_clk_sft}]  10.000
set_max_delay -datapath_only -from [get_clocks {ext_mem_clk_sft}] -to [get_clocks {video_clk}]    25.000



#**************************************************************
# Set False Path
#**************************************************************
# ================= 51-S2: 时序约束卫生(讲义第六讲 §2.3 五条) =================
# 目的只有一个: **让伪违例不再淹没真违例**。本工程每个 seed 都要人工分辨时序报告,
# 单步都停在"这条到底是真违例还是 guardband 造出来的", 案例08/25 发绿事故/48 薄余量族
# 都在这里耗时间。约束干净 = 后续所有 seed 判读提速, 属"系统优化"不是功能改动。
#
# ★ 纪律: 本步**只改约束、不改 RTL**; 与改 RTL 的步骤不混(改约束会改布局自由度 ->
#   落点/时序行为变化, 本项目有"改约束/改结构后 seed 行为全变"的前史)。故单独出件、
#   单独 seed 扫描、单独板级 A/B。

# ① 复位是异步信号, 不做时序分析。
#    (S1 之后 rst_n 的扇出 = 5 个 reset_sync 的异步置位端 + POR 计数器异步置位端,
#     全是异步 preset/clear, 本来就不该走数据路径分析。)
set_false_path -from [get_ports {rst_n}]

# ①-b 60-IR-S1: 红外接收头输出是 ms 级慢速异步输入(接收头自带包络整形),
#     模块内 2FF 同步(u_ir_dec/ir_s1..ir_d), 不进任何计时通路(照 ① rst_n 先例)。
set_false_path -from [get_ports {ir_in}]

# ② 同步器第一级是异步采样点, 不分析。
#    ★★ 51-S4 订正: 讲义原文的 {*/s1} 通配在本设计里**过宽**, 已收窄为 {u_rst_*/s1}。
#
#    讲义原文照抄 `get_regs -hier {*/s1}` 在本设计解析出 **6 个**对象 ——
#    5 个是 51-S1 新加的 reset_sync 第一级(本意, 名字叫 s1 正是为了这条约束能命中),
#    第 6 个是 `u_aud_bridge/u_ctr/s1` = pcm_contract_adapter 的 **三拍节拍流水第一级**。
#    ⇒ 本设计里名字恰为 `s1` 的寄存器**总共只有这 6 个**, 逐一查证如下:
#       · 5 × `reset_sync.v:'reg s1, s2'`(实例 u_rst_{sys,sd,mem,pix,x5})
#       · 1 × `audio/pcm_contract_adapter.v:53 'reg s1, s2, s3'`
#          (实例路径 top.v:1043 `u_aud_bridge` → hdmi_audio_bridge.v:119 `u_ctr`)
#
#    ★ 为什么第 6 个不该被切掉(51-S4 独立查证, **不是同步器**):
#      它采的是 `a48_strobe`, 而 a48_strobe 的来源是 hdmi_audio_bridge.v:59-64 的
#      `hdmi_test_tone u_tone`, **时钟就是 clk_pixel** —— 与 u_ctr 同一个域。
#      ⇒ `a48_strobe -> s1` 是**同域寄存器到寄存器**的功能流水路径(拍0->拍1->拍2->拍3
#        生成 enc_strobe), 不是跨域采样点, 没有"异步采样点不分析"的理由。
#      被 false_path 切掉 = **给音频契约层开了一个 STA 盲区**(屏蔽的是真路径)。
#      (另: 5 个 reset_sync 的 s1 其 D 端由 ext_rst_n 驱动, 本属复位分配网,
#       保持豁免是刻意的、与①同口径。)
#
#    子模块里另有手写的跨域 2FF(sw_s1/sd_busy_s1/stcode_s1/kn_s1/obs_*_c1/pms_q1 等),
#    命名不统一、本步**不改名**(改名 = 动 RTL + 连带 TB), 且它们的跨域路径已被上面那条
#    `set_clock_groups -asynchronous` 豁免, 无缺口 —— 待后续"sync_2ff 收公共件"一步再统一。
set_false_path -to [get_regs -hier {u_rst_*/s1}]
# T0 (P4/P5 probe-verified): second-stage async reset distribution cut.
# Pin-level isolation (get_pins {u_rst_*/s2.sr}) is silently inert in TD 6.2.1
# (probe P5: reset paths remained uncut); reg-level cut is the only working form.
# KNOWN over-cut: this also cuts the s1->s2 synchronizer DATA path (quasi-static
# level, same-domain single hop; worst-case effect = reset held one extra cycle,
# benign). Release correctness = 2FF structure itself (per-domain sync release
# since 51-S1, board-proven five generations), not the cut check.
set_false_path -to [get_regs -hier {u_rst_*/s2}]

# ③ SDRAM 移位时钟: 硬 IP 的 I/O 采样窗口, 不做 fabric 时序分析。
#    ★ 诚实标注: 本工程上面那条 set_clock_groups -asynchronous 已经把 ext_mem_clk 与
#      ext_mem_clk_sft 分在**两个互斥组**, 路径早已被切。所以这两条是**文档性**的
#      (写明"这里是有意切掉的"), **没有引入任何新的布局自由度** —— 讲义里这两条是给
#      "没分组"的工程用的。
set_false_path -from [get_clocks {ext_mem_clk}] -to [get_clocks {ext_mem_clk_sft}]
set_false_path -from [get_clocks {ext_mem_clk_sft}] -to [get_clocks {ext_mem_clk}]


#**************************************************************
# Set Multicycle Path
#**************************************************************



#**************************************************************
# Set Maximum Delay
#**************************************************************
# ④ 逐条给 HDMI 的 ODDR->pad 路径上限(数字侧每 lane 延迟上限, 不是上升/下降沿眼图承诺)。
#    ★ 取值说明: 讲义原文写 8.000 —— 那是**按其 5x 时钟周期 8ns**取的(即"一个 5x 周期")。
#      本工程 tmds_clk = 200MHz(tmds 5x), 一周期 **5ns**, 故取 5.000 与讲义口径一致。
#      照抄 8.000 会放宽到 1.6 个周期, 属误用(讲义亦注明"以你的工程实际命名为准")。
set_max_delay -from [get_clocks {tmds_clk}] \
    -to [get_ports {HDMI_CLK_P HDMI_D0_P HDMI_D1_P HDMI_D2_P}] \
    5.000 -datapath_only


#**************************************************************
# Set Minimum Delay
#**************************************************************



#**************************************************************
# Set Input Transition
#**************************************************************



#**************************************************************
# 51-S2 新增: 时钟不确定性(hold)
#**************************************************************
# ⑤ 工具默认 hold uncertainty = 0.100ns。在 40~200MHz 的本设计里它**大于**真实
#    "PLL 抖动 + 时钟树偏斜"预算, 于是把一批 ±10~20ps 的寄存器->异步 RAM 读地址
#    局部路径反复判负(seed 之间还会轮换, 看起来像"每掷一次就换个地方违例")。
#    改为 0.050ns: 留真实 guardband, 又不让 guardband 假象去驱动人工插延迟单元。
#
#  ★★ 本步**只动 hold 侧, 不动 setup 侧默认不确定性** —— 这是刻意的:
#     51-S1 的 seed1 违例(-0.045ns, frame_read_write CDC 族)算下来, 整条违例量**全部**
#     来自默认的 0.100ns setup uncertainty(去掉它反而是 +0.055ns)。把 setup guardband
#     也砍掉就能"消掉"这条违例 —— 但那是**为了报告好看而砍掉真实裕量**, 正是案例08/25
#     发绿事故的教训。真违例要治结构, 不许改约束把它藏起来。
set_clock_uncertainty -hold 0.050 [get_clocks {clk sd_card_clk ext_mem_clk ext_mem_clk_sft video_clk tmds_clk}]

# ==== T0: clk<->mem bounded (census evidence) ====
set_max_delay -datapath_only -from [get_clocks {clk}] -to [get_clocks {ext_mem_clk}] 8.000
set_max_delay -datapath_only -from [get_clocks {ext_mem_clk}] -to [get_clocks {clk}] 20.000
# T0 note: afifo fifo_aclr -> asy_w_rst1.sr (reset-class, mem->sd) passes under the 8ns bound; documented, no extra constraint

# External asynchronous I2C inputs, first-stage synchronizers only.
set_false_path -from [get_ports {als_scl als_sda}] -to [get_registers {u_sensors/ac1 u_sensors/ad1}]

# 98 SHT45 asynchronous pad inputs: first synchronizer only.
set_false_path -from [get_ports {th_scl th_sda}] -to [get_registers {u_sensors/tc1 u_sensors/td1}]

#105 volume held-payload handshake: only first synchronizer stages are exempt.
set_false_path -to [get_regs -hier {u_volume/req_v1 u_volume/ack_s1 u_volume/allow_s1}]
set_max_delay -from [get_regs -hier {u_volume/payload[*]}] -to [get_regs -hier {u_volume/level[*] u_volume/muted}] 8.000 -datapath_only

# 129: DFF1 packs into each input PAD IREG (verified routed netlist).
# A path from a raw asynchronous port ends at this first register; paths
# launched by its registered output into DFF2 remain timed.
set_false_path -from [get_ports {key3_n key4_n}]

# Digit 8 HUD visibility: only the first video synchronizer stage is asynchronous.
set_false_path -to [get_regs -hier {corners_hidden_s1}]

# Color panel handshake and held payload are sampled only after synchronization.
set_false_path -to [get_regs -hier {color_ack_s1 color_req_v1 color_nav_sd1 color_edit_v1}]
# Bound the held 20-bit payload to one pixel period, before the synchronized request can commit it.
set_max_delay -datapath_only -from [get_regs -hier {color_hold[*]}] -to [get_regs -hier {color_state_pix[*]}] 25.000
