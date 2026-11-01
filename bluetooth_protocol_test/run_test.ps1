$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
New-Item -ItemType Directory -Force -Path "$here/build" | Out-Null
$sources = Get-ChildItem -LiteralPath "$here/src" -Filter '*.v' | ForEach-Object { $_.FullName }
& iverilog -g2005 -Wall -s tb_bt_protocol_test -o "$here/build/test.vvp" "$here/sim/tb_bt_protocol_test.v" @sources
if ($LASTEXITCODE -ne 0) { throw 'Verilog compilation failed' }
& vvp "$here/build/test.vvp" | Tee-Object -FilePath "$here/build/simulation.log"
if ($LASTEXITCODE -ne 0) { throw 'Simulation failed' }
