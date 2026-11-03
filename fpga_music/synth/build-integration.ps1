param([string]$Gowin='C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe',[switch]$SynthesisOnly)
$ErrorActionPreference='Stop'
$stage=if($SynthesisOnly){'syn'}else{'pnr'}
& $Gowin "$PSScriptRoot/integration.tcl" $stage
if($LASTEXITCODE -ne 0){throw 'Gowin build failed; inspect synth/build/music_bt/impl reports'}
