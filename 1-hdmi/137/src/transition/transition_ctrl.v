// transition_ctrl.v -- picture-change transition engine (project 16, extension E2, v2.5)
// Consumes the SD loader's ready-level handshake (busy rising = a new picture
// starts loading into the HIDDEN SDRAM region, busy falling = load finished)
// and drives one of THREE display-side effects (mode latched at ARMED time):
//
//   fade  (mode 01): FADE_OUT 16 frames (alpha 256->0, step 16/frame) -> swap
//           -> FADE_IN 16 frames. ~267 ms per direction at 60 Hz.
//   slide (mode 00): slide_k 600->0 step 40 rows/frame; top muxes the read base
//           DIRECTIONALLY (v2.4.3): old picture in A -> base = B-k*800 (new
//           pushes in from screen bottom), old in B -> base = k*800 (new pushes
//           in from top). Both directions end exactly on the new picture's base
//           at k=0, so the swap is seamless. Full brightness throughout.
//   grid  (mode 01): scattered mosaic reveal, swap-first (v2.5.2 semantics,
//           v2.5.3 pacing). At entry the region swap happens immediately (one
//           full-black beat), then 40x40 cells of the NEW picture light up
//           (grid_cnt 0->300, +10/frame = 30 frames, ~500 ms: horizontal
//           column-major progression at half the v2.5.2 speed). Unrevealed
//           cells stay black; alpha stays 256; the mask lives in grid_mask.v
//           chained after av_blend. NOTE: keeping OLD content in unrevealed
//           tiles is impossible with the official single linear read burst
//           (per-tile A/B address jumps cannot be expressed) -- the black
//           unrevealed state is the closest achievable, with no long
//           degradation phase and no double-reveal glitch (v2.5 GIN polarity
//           bug: the reveal phase ran backwards, ending all-black then
//           popping the full picture).
//
// Fixed rules (E2 doc sections 5.1 / 7 + v2.4.x board lessons):
//   * sw[1:0] is the INVERTED dip-switch value (board reads up=0/down=1; top
//     provides sw_eff = ~sw so UP = 1). Mode = sw[1:0]:
//       11 = LEGACY coverage-scan transition (engine idle, top muxes both bases
//            to region A and forces alpha passthrough -- original behavior)
//       01 = fade, 10 = grid, 00 = slide
//   * mode latched at ARMED time; flipping SW mid-effect cannot corrupt the
//     running round (TB T7).
//   * busy rising during any effect re-enters ARMED: alpha restored to 256,
//     slide/grid dropped. The display region is never written, so this is
//     always safe.
//   * arm_hidden latches the enable bit at busy RISE: a round that started
//     while legacy was selected writes the DISPLAY region (visible coverage
//     scan); completing it with an effect would swap to a stale hidden region,
//     so it finishes silently (screen already shows the freshly scanned
//     picture, content correct).
//   * ARMED watchdog (WATCHDOG_FRAMES vs-ticks = 6 s at 60 Hz) recovers from a
//     stuck/bad card. Busy falling with no ST_FILE seen is silent.
//   * boot_done gates alpha to 0 until the first picture is ready (new-engine
//     modes only; legacy bypasses in top). Boot round always uses the fade
//     path: slide needs a valid old picture, grid would reveal into garbage.
//   * reset (KEY1) -> IDLE, alpha gate closed (black) until next load: matches
//     the existing whole-machine reset semantics.
//
// Effects are frame-aligned: all counters move on vs falling edges (the same
// edge video_timing_data uses to raise read_req).
module transition_ctrl #(
    parameter integer FADE_FRAMES     = 16,   // frames per fade direction
    parameter integer SLIDE_STEP      = 40,   // rows per frame, 600/40 = 15 frames
    parameter integer GRID_STEP       = 10,   // 40x40 cells per frame: 300/10 = 30 frames
    parameter integer GRID_CELLS      = 300,  // 20 cols x 15 rows
    parameter integer GUARD_FRAMES    = 2,    // frames after busy fall (drain write path)
    // v2.7.1: 180 帧(3s)在 800x600 大图(SPI 读 ~2-5s)正常加载中途就会超时 ->
    // 转场被静默取消、交换推迟到 busy_fall 之后(分辨率先变、画面迟迟不切的观感)。
    // 360 帧(6s)覆盖最慢合法加载; 真卡死仍由 bmp_read 自身 2s/4s 看门狗先恢复。
    parameter integer WATCHDOG_FRAMES = 360   // ARMED timeout, frames (~6 s at 60 Hz)
)(
    input  wire        clk_pixel,
    input  wire        rst_n,
    input  wire        vs,           // vsync, falling edge = frame tick
    input  wire        ev_busy,      // sd_card_bmp busy, 2FF synchronized
    input  wire        ev_st_file,   // state_code==ST_FILE (really writing), 2FF sync
    input  wire [1:0]  sw,           // INVERTED dip value: 11 legacy / 01 fade / 10 grid / 00 slide
    output wire [8:0]  alpha,        // 256 = passthrough, 0 = black (boot-gated)
    output reg         swap,         // 1-cycle pulse: top flips disp_region
    output reg  [9:0]  slide_k,      // rows still to push (600 -> 0), valid in SLIDE
    output reg         slide_active, // 1 while top must use the sliding read base
    output reg         grid_active,  // 1 while grid_mask must black cells out
    output reg  [8:0]  grid_cnt,     // revealed-cell threshold, 0..300
    output wire [2:0]  dbg_state     // 0 IDLE 1 ARMED 2 GUARD 3 FOUT 4 FIN 5 SLIDE 6 GRID
);
    localparam [2:0] S_IDLE = 3'd0, S_ARMED = 3'd1, S_GUARD = 3'd2,
                     S_FOUT = 3'd3, S_FIN   = 3'd4, S_SLIDE = 3'd5,
                     S_GRID = 3'd6;
    localparam [8:0] ALPHA_MAX  = 9'd256;
    localparam [8:0] FADE_STEP  = ALPHA_MAX / FADE_FRAMES;
    localparam [8:0] WD_LIMIT   = WATCHDOG_FRAMES;
    localparam [8:0] GRID_LIMIT = GRID_CELLS;
    localparam [8:0] GRID_STEP_W  = GRID_STEP;
    localparam [9:0] SLIDE_STEP_W = SLIDE_STEP;
    localparam [9:0] SLIDE_START  = 10'd600;   // 800x600 rows

    reg  [2:0]  state;
    reg  [8:0]  alpha_fsm;
    reg         boot_done;
    reg         real_seen;
    reg         arm_hidden;
    reg         slide_sel;
    reg         grid_sel;
    reg  [1:0]  guard_cnt;
    reg  [8:0]  wd_cnt;

    reg         vs_d;
    reg         busy_d;

    assign alpha     = boot_done ? alpha_fsm : 9'd0;
    assign dbg_state = state;

    // frame tick: vs falling edge, same edge that raises read_req upstream
    always @(posedge clk_pixel or negedge rst_n)
        if (!rst_n) vs_d <= 1'b0;
        else        vs_d <= vs;
    wire vs_tick = vs_d & ~vs;

    // busy edges (long levels, 2FF-synchronized upstream: no pulse loss)
    always @(posedge clk_pixel or negedge rst_n)
        if (!rst_n) busy_d <= 1'b0;
        else        busy_d <= ev_busy;
    wire busy_rise = ev_busy & ~busy_d;
    wire busy_fall = ~ev_busy & busy_d;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_IDLE;
            alpha_fsm      <= ALPHA_MAX;
            boot_done      <= 1'b0;
            real_seen      <= 1'b0;
            arm_hidden     <= 1'b0;
            slide_sel      <= 1'b0;
            grid_sel       <= 1'b0;
            guard_cnt      <= 2'd0;
            wd_cnt         <= 9'd0;
            swap           <= 1'b0;
            slide_k        <= 10'd0;
            slide_active   <= 1'b0;
            grid_active    <= 1'b0;
            grid_cnt       <= 9'd0;
        end
        else begin
            swap <= 1'b0;
            // "really wrote something" witness: level, sampled every cycle
            if (ev_busy && ev_st_file)
                real_seen <= 1'b1;
            // did THIS load go to the hidden region? the enable bit at busy
            // rise decides where frame_fifo_write latches its base (S_ACK
            // comes later); quasi-static over the whole load
            if (busy_rise)
                arm_hidden <= ~(sw[0] & sw[1]);   // legacy = both up = 11
            case (state)
                S_IDLE: begin
                    if (busy_rise) begin
                        if (~(sw[0] & sw[1])) begin
                            state     <= S_ARMED;
                            real_seen <= 1'b0;
                            slide_sel <= ~sw[0] & ~sw[1];   // 00 = slide
                            grid_sel  <=  sw[0] & ~sw[1];   // 10 = grid
                            wd_cnt    <= 9'd0;
                        end
                        // sw==11: legacy mode, engine stays IDLE (top muxes
                        // both bases to region A and forces alpha passthrough)
                    end
                    else if (busy_fall && real_seen) begin
                        // watchdog fired while busy was stuck, load finished late:
                        // lift the boot gate; run the effect only if the new
                        // engine was already selected when THIS load started AND
                        // it wrote the hidden region (else silent, content correct)
                        real_seen <= 1'b0;
                        boot_done <= 1'b1;
                        if (~(sw[0] & sw[1]) && arm_hidden) begin
                            state     <= S_GUARD;
                            guard_cnt <= 2'd0;
                        end
                    end
                end
                S_ARMED: begin
                    if (busy_fall) begin
                        if (real_seen && arm_hidden) begin
                            state     <= S_GUARD;   // hidden-region write: run the effect
                            guard_cnt <= 2'd0;
                        end
                        else begin
                            state     <= S_IDLE;    // failed round, or a legacy-started
                            if (real_seen)          // round finishing late: silent,
                                boot_done <= 1'b1;  // screen already shows the new picture
                        end
                    end
                    else if (vs_tick) begin
                        if (wd_cnt >= WD_LIMIT - 9'd1)
                            state <= S_IDLE;   // watchdog: silent, alpha restored
                        else
                            wd_cnt <= wd_cnt + 9'd1;
                    end
                end
                S_GUARD: begin
                    if (busy_rise) begin
                        state     <= S_ARMED;
                        real_seen <= 1'b0;
                        slide_sel <= ~sw[0] & ~sw[1];
                        grid_sel  <=  sw[0] & ~sw[1];
                        wd_cnt    <= 9'd0;
                    end
                    else if (vs_tick) begin
                        if (guard_cnt == GUARD_FRAMES - 1) begin
                            if (slide_sel && boot_done) begin
                                state        <= S_SLIDE;  // full-brightness push
                                slide_active <= 1'b1;
                                slide_k      <= SLIDE_START;
                            end
                            else if (grid_sel && boot_done) begin
                                // swap FIRST (one full-black beat), then the
                                // scattered mosaic assembles the new picture
                                state       <= S_GRID;
                                swap        <= 1'b1;
                                grid_active <= 1'b1;
                                grid_cnt    <= 9'd0;      // all cells black
                            end
                            else
                                state <= S_FOUT;           // fade (forced at boot)
                        end
                        else
                            guard_cnt <= guard_cnt + 2'd1;
                    end
                end
                S_FOUT: begin
                    if (busy_rise) begin
                        state     <= S_ARMED;   // interrupted: back to full light
                        real_seen <= 1'b0;
                        slide_sel <= ~sw[0] & ~sw[1];
                        grid_sel  <=  sw[0] & ~sw[1];
                        wd_cnt    <= 9'd0;
                        alpha_fsm <= ALPHA_MAX;
                    end
                    else if (vs_tick) begin
                        if (alpha_fsm > FADE_STEP)
                            alpha_fsm <= alpha_fsm - FADE_STEP;
                        else begin
                            alpha_fsm <= 9'd0;
                            swap      <= 1'b1;  // black instant: flip regions
                            boot_done <= 1'b1;
                            state     <= S_FIN;
                        end
                    end
                end
                S_FIN: begin
                    if (busy_rise) begin
                        state     <= S_ARMED;
                        real_seen <= 1'b0;
                        slide_sel <= ~sw[0] & ~sw[1];
                        grid_sel  <=  sw[0] & ~sw[1];
                        wd_cnt    <= 9'd0;
                        alpha_fsm <= ALPHA_MAX;
                    end
                    else if (vs_tick) begin
                        if (alpha_fsm < ALPHA_MAX - FADE_STEP)
                            alpha_fsm <= alpha_fsm + FADE_STEP;
                        else begin
                            alpha_fsm <= ALPHA_MAX;
                            state     <= S_IDLE;
                        end
                    end
                end
                S_SLIDE: begin
                    if (busy_rise) begin
                        state        <= S_ARMED;   // interrupted: drop the slide
                        real_seen    <= 1'b0;
                        slide_sel    <= ~sw[0] & ~sw[1];
                        grid_sel     <=  sw[0] & ~sw[1];
                        wd_cnt       <= 9'd0;
                        slide_active <= 1'b0;
                        slide_k      <= 10'd0;
                    end
                    else if (vs_tick) begin
                        if (slide_k > SLIDE_STEP_W)
                            slide_k <= slide_k - SLIDE_STEP_W;
                        else begin
                            slide_k      <= 10'd0;
                            slide_active <= 1'b0;
                            swap         <= 1'b1;      // k=0 frame showed the new picture
                            boot_done    <= 1'b1;
                            state        <= S_IDLE;
                        end
                    end
                end
                S_GRID: begin
                    if (busy_rise) begin
                        state       <= S_ARMED;   // interrupted: clear the mask
                        real_seen   <= 1'b0;
                        slide_sel   <= ~sw[0] & ~sw[1];
                        grid_sel    <=  sw[0] & ~sw[1];
                        wd_cnt      <= 9'd0;
                        grid_active <= 1'b0;      // full new picture instantly
                        grid_cnt    <= 9'd0;
                    end
                    else if (vs_tick) begin
                        if (grid_cnt >= GRID_LIMIT - GRID_STEP_W) begin
                            grid_cnt    <= GRID_LIMIT;   // every cell revealed
                            grid_active <= 1'b0;
                            boot_done   <= 1'b1;
                            state       <= S_IDLE;
                        end
                        else
                            grid_cnt <= grid_cnt + GRID_STEP_W;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
