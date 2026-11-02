# Source this file before tests that instantiate the physical font ROM.
# Vendor BRAM32K model requires the vendor glbl as an additional root top.
$script:physicalVlog=(Get-Command vlog -CommandType Application).Source
$script:physicalVsim=(Get-Command vsim -CommandType Application).Source
if(-not $env:TD_HOME){$env:TD_HOME='D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'}
$script:bram32Model=Join-Path $env:TD_HOME 'sim_release/eg4/eg_phy_bram32k.v'
$script:physicalGlbl=Join-Path $env:TD_HOME 'sim_release/eg4/eg_phy_glbl.v'
$script:physicalMult=Join-Path $env:TD_HOME 'sim_release/eg4/eg_phy_mult18.v'
function vlog { & $script:physicalVlog @args $script:bram32Model $script:physicalGlbl $script:physicalMult }
function vsim { & $script:physicalVsim @args glbl }
