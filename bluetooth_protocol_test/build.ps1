param([string]$Gowin='C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe', [ValidateSet('syn','pnr')][string]$Stage='pnr')
$ErrorActionPreference = 'Stop'
& $Gowin "$PSScriptRoot/run_build.tcl" $Stage
if ($LASTEXITCODE -ne 0) { throw 'Gowin build failed; inspect build/gowin reports' }
