set root [file normalize [file join [file dirname [info script]] ..]]
if {[file tail $root] ne "132"} {error "Project identity mismatch"}
if {![info exists env(BUILD_132_TAG)]} {error "Run through build_132.ps1"}
set tag $env(BUILD_132_TAG)
if {![regexp {^132_[a-z][0-9]+_[0-9]+$} $tag]} {error "Invalid build tag"}
set seed 1
if {[info exists env(P6_SEED)]} {set seed $env(P6_SEED)}
if {![string is integer -strict $seed]} {error "Invalid seed"}
set out "$root/run_td/${tag}_seed$seed"
set snapshot "$out/source_snapshot"
if {![file exists "$snapshot/pic_sdram.al"]} {error "Missing pre-build snapshot"}
if {[file exists "$out/rtl.area"]} {error "Refusing to reuse build output"}
if {[catch {
cd $snapshot
open_project "$snapshot/pic_sdram.al"
import_device eagle_s20.db -package EG4S20BG256
elaborate -top {top}
read_adc "$snapshot/constraints/top.adc"
read_sdc "$snapshot/constraints/top.sdc"
optimize_rtl
report_area -file "$out/rtl.area"
if {[info exists env(BUILD_132_GATEAREAHIGH)] && $env(BUILD_132_GATEAREAHIGH) eq "1"} {
    set_param gate opt_area high
}
if {[info exists env(BUILD_132_GATETIMINGHIGH)] && $env(BUILD_132_GATETIMINGHIGH) eq "1"} {
    set_param gate opt_timing high
}
set_param gate pack_effort high
report_param -detail -stage gate -file "$out/gate_parameters.txt"
report_param -all -detail -file "$out/all_parameters_before_gate.txt"
optimize_gate -maparea "$out/gate.area"
if {[info exists env(BUILD_132_STAGE)] && $env(BUILD_132_STAGE) eq "gate"} {export_db "$out/gate.db";exit}
legalize_phy_inst
export_db "$out/gate.db"
set_param place seed $seed
set_param place pr_strategy 2
# 91_a2_01 (2026-10-03): setup thin-margin family (thumbnail fetch -> scaches
# wea, ext_mem 125MHz) missed 8 seed throws with best -0.105ns after the UI
# loudness constants reshuffled placement. TD means before RTL: the official
# placement phys_opt knob (doc/scripts/PRFlow.tcl exposes set_param place
# phys_opt; default off). Env-gated so the default flow stays byte-identical.
if {[info exists env(BUILD_132_PLACEROPT)] && $env(BUILD_132_PLACEROPT) eq "1"} {
    set_param place phys_opt on
}
if {[info exists env(BUILD_132_PLACEHIGH)] && $env(BUILD_132_PLACEHIGH) eq "1"} {
    set_param place effort high
    set_param place hfn_opt_effort high
    set_param place opt_timing high
    set_param place post_place_opt high
}
if {[info exists env(BUILD_132_MAXFANOUT)] && $env(BUILD_132_MAXFANOUT) != 0} {
    set_param place max_fanout $env(BUILD_132_MAXFANOUT)
}
if {[info exists env(BUILD_132_POSTAUTO)] && $env(BUILD_132_POSTAUTO) eq "1"} {set_param place post_place_opt auto}
if {[info exists env(BUILD_132_LOGICLEVEL)] && $env(BUILD_132_LOGICLEVEL) eq "1"} {set_param place logic_level_opt on}
report_param -detail -stage place -file "$out/place_parameters.txt"
place
# Preserve placement for isolated routing retries; no checkpoint is publishable.
export_db "$out/placed.db"
# 88-A2 T0 (user-directed timing track): official TD hold-repair sequence
# from doc/scripts/DefaultFlow.tcl opt_route_fun (drHoldFix path): route with
# fix_hold off, then the dedicated fix_hold pass, then re-enable. Env-gated so
# the default flow stays byte-identical. (phys_opt -hold_fix only targets
# SEVERE violations -- measured no-op on our -20..-70ps FF->BRAM family;
# phys_opt -post_route -mode reroute coredumps on this design, seed12.)
if {[info exists env(BUILD_132_HOLDFIX)] && $env(BUILD_132_HOLDFIX) eq "1"} {
    set_param route fix_hold off
    set_param flow qor_monitor off
}
if {[info exists env(BUILD_132_ROUTEHIGH)] && $env(BUILD_132_ROUTEHIGH) eq "1"} {
    set_param route effort high
}
if {[catch {route} route_failure]} {
    # Keep failed routing for diagnostics/ECO experiments without repeating synth.
    catch {export_db "$out/route_failed.db"}
    error $route_failure
}
if {[info exists env(BUILD_132_HOLDFIX)] && $env(BUILD_132_HOLDFIX) eq "1"} {
    fix_hold
    set_param route fix_hold on
    set_param flow qor_monitor on
}
report_area -io_info -file "$out/phy.area"
update_timing -mode final
report_qor -step route -file "$out/route.qor"
report_timing_summary -viol_only -file "$out/timing.rpt"
report_timing_summary -file "$out/timing_full.rpt"
export_db "$out/pr.db"
# Refuse bit generation before route/resource/identity/snapshot acceptance.
if {![info exists env(BUILD_132_PWSH)]} {error "Missing BUILD_132_PWSH"}
set check_output [exec $env(BUILD_132_PWSH) -NoProfile -ExecutionPolicy Bypass -File "$root/_script_logs/check_132_build.ps1" -Build "${tag}_seed$seed" -RouteOnly]
puts $check_output
bitgen -bit "$out/pic_sdram.bit"
} failure]} {
    puts stderr "BUILD_FAILED: $failure"
    exit 1
}
exit
