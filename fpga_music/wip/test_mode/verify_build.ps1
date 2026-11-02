param([datetime]$NotBefore = [datetime]::MinValue)
$ErrorActionPreference = 'Stop'
$pnr = Join-Path $PSScriptRoot 'build/gowin/touch_audio/impl/pnr'
$firmware = Join-Path $pnr 'touch_audio.fs'
foreach ($name in @('touch_audio.fs','touch_audio.rpt.txt','touch_audio.tr')) {
    $item = Get-Item -LiteralPath (Join-Path $pnr $name)
    if ($item.Length -eq 0 -or $item.LastWriteTime -lt $NotBefore) { throw "Missing, empty or stale build output: $name" }
}
$timing = Get-Content (Join-Path $pnr 'touch_audio.tr') -Raw
foreach ($kind in @('Setup','Hold')) {
    $count = [regex]::Match($timing,"<Numbers of $kind Violated Endpoints>:(\d+)")
    if (!$count.Success -or $count.Groups[1].Value -ne '0') { throw "$kind timing did not pass; inspect touch_audio.tr" }
}
$setup = [regex]::Match($timing,'(?ms)^3\.1\.1 Setup Paths Table\r?\n.*?\r?\n[ \t]*1[ \t]+(-?[\d.]+)[ \t]')
$hold = [regex]::Match($timing,'(?ms)^3\.1\.2 Hold Paths Table\r?\n.*?\r?\n[ \t]*1[ \t]+(-?[\d.]+)[ \t]')
if (!$setup.Success -or !$hold.Success) { throw 'Unable to read setup/hold slack' }
Write-Output "PASS: generated bitstream and timing; setup=$($setup.Groups[1].Value) ns, hold=$($hold.Groups[1].Value) ns"
Get-FileHash -LiteralPath $firmware -Algorithm SHA256 | Select-Object Algorithm,Hash
