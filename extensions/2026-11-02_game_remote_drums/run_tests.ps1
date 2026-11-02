param([switch]$AllowCompilerExitCrash)
$ErrorActionPreference = 'Stop'
$packRoot = $PSScriptRoot
$testRoot = Join-Path $packRoot 'tests'
$runRoot = Join-Path $packRoot 'work'
New-Item -ItemType Directory -Force -Path $runRoot | Out-Null
$rtlFiles = @(Get-ChildItem -LiteralPath (Join-Path $packRoot 'rtl') -Filter '*.v' | ForEach-Object FullName)
Push-Location $packRoot
try {
    foreach ($test in @('tb_features', 'tb_audio_router', 'tb_drum_audio', 'tb_tx_mux')) {
        $binary = Join-Path $runRoot ($test + '.vvp')
        # Never allow a stale simulation binary to mask a failed compile.
        if (Test-Path -LiteralPath $binary) { Remove-Item -LiteralPath $binary }
        & iverilog -g2005 -Wall -s $test -o $binary @rtlFiles (Join-Path $testRoot ($test + '.v'))
        if ($LASTEXITCODE -ne 0) {
            # Local Icarus 12 Windows driver crashes during exit even for a hello-world.
            # Explicit opt-in only, exact crash code, freshly created output, then run vvp.
            if (!$AllowCompilerExitCrash -or $LASTEXITCODE -ne -1073741819 -or
                !(Test-Path -LiteralPath $binary) -or (Get-Item -LiteralPath $binary).Length -eq 0) {
                throw "Compile failed: $test (exit $LASTEXITCODE)"
            }
            Write-Warning "Icarus exit crash after output generation; running fresh simulation: $test"
        }
        & vvp $binary
        if ($LASTEXITCODE -ne 0) { throw "Simulation failed: $test" }
    }
} finally { Pop-Location }
