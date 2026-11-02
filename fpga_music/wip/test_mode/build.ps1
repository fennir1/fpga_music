param([string]$Gowin = 'C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path.Replace('\','/')
$build = Join-Path $PSScriptRoot 'build'
New-Item -ItemType Directory -Path $build -Force | Out-Null
# Keep the upstream source list; relocate paths and all generated files to this directory.
$tcl = Get-Content (Join-Path $repo 'fpga_music/synth/run_syn.tcl') -Raw
$tcl = $tcl.Replace('C:/Users/gzgz5/projects/fpga_music', $repo)
$project = (Join-Path $build 'gowin').Replace('\','/')
$tcl = $tcl.Replace('set prjdir "$root/fpga_music/synth/prj/touch_audio"', "set prjdir `"$project`"")
$script = Join-Path $build 'run_syn.tcl'
[IO.File]::WriteAllText($script,$tcl,(New-Object Text.UTF8Encoding($false)))
Push-Location $repo
try {
    $started = Get-Date
    & $Gowin $script 2>&1 | Tee-Object -FilePath (Join-Path $build 'gowin.log')
    if ($LASTEXITCODE -ne 0) { throw "Gowin failed: $LASTEXITCODE" }
    $firmware = Join-Path $build 'gowin/touch_audio/impl/pnr/touch_audio.fs'
    if (!(Test-Path -LiteralPath $firmware)) { throw "No generated bitstream: $firmware" }
    & (Join-Path $PSScriptRoot 'verify_build.ps1') -NotBefore $started
    Write-Output "Generated: $firmware"
} finally { Pop-Location }
