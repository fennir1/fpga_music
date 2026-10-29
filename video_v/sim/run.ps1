# video_v simulation launcher (Windows PowerShell 5.1)
#
#   .\run.ps1                # run every testbench
#   .\run.ps1 -Only tmds     # run one
#                            #   timing | tmds | pattern | serializer | pll | top | frame
#
# The serializer, pll, top and frame suites run against Gowin's behavioural
# primitive models.  The
# vendor file refers to GSR.GSRO, which only resolves when a GSR primitive sits
# at the top level of the netlist (Gowin's synthesis inserts one, Icarus does
# not), so run.ps1 writes a patched copy into build\ with that reference tied
# to 1'b1.  Nothing of the vendor file is copied into the repository.
#
# Edit $iverilog / $vvp / $gowinPrim if the tools live somewhere else.

param(
    [ValidateSet("all", "timing", "tmds", "pattern", "serializer", "pll", "top", "frame")]
    [string]$Only = "all"
)

$ErrorActionPreference = "Stop"

$root      = Split-Path -Parent $PSScriptRoot
$iverilog  = "C:\iverilog\bin\iverilog.exe"
$vvp       = "C:\iverilog\bin\vvp.exe"
$gowinPrim = "C:\Gowin\Gowin_V1.9.12.04_x64\IDE\simlib\gw5a\prim_sim.v"

foreach ($exe in @($iverilog, $vvp)) {
    if (-not (Test-Path $exe)) {
        Write-Error "$exe not found"
    }
}

# iverilog prints harmless warnings from Gowin's primitive models on stderr,
# and PowerShell 5.1 turns native stderr into a terminating error when the
# preference is Stop.  Everything below therefore relies on $LASTEXITCODE.
$ErrorActionPreference = "Continue"

# Each suite is self-contained: one testbench, the RTL it exercises, and
# whether it needs the Gowin primitive models.
$suites = @(
    @{ Name = "timing";     Tb = "tb_video_timing.v";     Rtl = @("video_timing.v");     Out = "tb_timing.vvp";     Prim = $false },
    @{ Name = "tmds";       Tb = "tb_tmds_encoder.v";     Rtl = @("tmds_encoder.v");     Out = "tb_tmds.vvp";       Prim = $false },
    @{ Name = "pattern";    Tb = "tb_video_pattern.v";    Rtl = @("video_pattern.v");    Out = "tb_pattern.vvp";    Prim = $false },
    @{ Name = "serializer"; Tb = "tb_hdmi_serializer.v";  Rtl = @("hdmi_serializer.v");  Out = "tb_ser.vvp";        Prim = $true  },
    @{ Name = "pll";        Tb = "tb_pll_hdmi.v";         Rtl = @("pll_hdmi.v");         Out = "tb_pll.vvp";        Prim = $true  },
    @{ Name = "top";        Tb = "tb_hdmi_top.v";         Rtl = @("hdmi_top.v", "pll_hdmi.v", "video_timing.v",
                                                                   "video_pattern.v", "tmds_encoder.v",
                                                                   "hdmi_serializer.v");
                                                          Out = "tb_top.vvp";            Prim = $true  },
    @{ Name = "frame";      Tb = "tb_hdmi_frame.v";       Rtl = @("hdmi_top.v", "pll_hdmi.v", "video_timing.v",
                                                                   "video_pattern.v", "tmds_encoder.v",
                                                                   "hdmi_serializer.v");
                                                          Out = "tb_frame.vvp";          Prim = $true  }
)

# Patched primitive models, generated once per Gowin install.
$patchedPrim = $null
if (Test-Path $gowinPrim) {
    $build = Join-Path $PSScriptRoot "build"
    if (-not (Test-Path $build)) {
        New-Item -ItemType Directory $build | Out-Null
    }
    $patchedPrim = Join-Path $build "prim_gw5a_iv.v"
    $stale = (-not (Test-Path $patchedPrim)) -or
             ((Get-Item $gowinPrim).LastWriteTime -gt (Get-Item $patchedPrim).LastWriteTime)
    if ($stale) {
        $text = (Get-Content -Raw $gowinPrim) -replace 'GSR\.GSRO', "1'b1"
        [IO.File]::WriteAllText($patchedPrim, $text, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "patched vendor primitive models -> $patchedPrim"
    }
}

$failed  = @()
$skipped = @()

Push-Location $PSScriptRoot
try {
    foreach ($s in $suites) {
        if ($Only -ne "all" -and $Only -ne $s.Name) { continue }

        Write-Host ""
        Write-Host "=== $($s.Name) ==="

        $src = @("$root\sim\$($s.Tb)")
        foreach ($f in $s.Rtl) { $src += "$root\rtl\$f" }

        if ($s.Prim) {
            if ($null -eq $patchedPrim) {
                Write-Host "SKIP: $gowinPrim not found"
                $skipped += $s.Name
                continue
            }
            $src += $patchedPrim
        }

        & $iverilog -g2005 -o $s.Out @src
        if ($LASTEXITCODE -ne 0) {
            $failed += $s.Name
            continue
        }

        & $vvp $s.Out
        if ($LASTEXITCODE -ne 0) {
            $failed += $s.Name
        }
    }
} finally {
    Pop-Location
}

Write-Host ""
if ($skipped.Count -gt 0) {
    Write-Host "SKIPPED (missing Gowin primitive models): $($skipped -join ', ')"
}
if ($failed.Count -eq 0) {
    Write-Host "ALL VIDEO_V SIMULATIONS PASSED"
} else {
    Write-Host "FAILED: $($failed -join ', ')"
    exit 1
}
