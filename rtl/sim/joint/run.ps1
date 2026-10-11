param(
    [string]$Iverilog = 'iverilog',
    [string]$Vvp = 'vvp'
)
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$sources = @(
    (Join-Path $repoRoot 'rtl/note_to_freq_word.v'),
    (Join-Path $repoRoot 'rtl/single_voice_square.v'),
    (Join-Path $repoRoot 'rtl/note_voice_top.v'),
    (Join-Path $PSScriptRoot 'tb_note_voice.v')
)
foreach ($source in $sources) {
    if (!(Test-Path -LiteralPath $source)) { throw "Missing source: $source" }
}
$compiler = (Get-Command $Iverilog -ErrorAction Stop).Source
$runner = (Get-Command $Vvp -ErrorAction Stop).Source
$buildFolder = Join-Path $PSScriptRoot 'build'
New-Item -ItemType Directory -Path $buildFolder -Force | Out-Null
Push-Location $buildFolder
try {
    $hashes = @($sources | ForEach-Object { (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash })
    & $compiler -g2012 -s tb_note_voice -o joint.vvp @sources
    if ($LASTEXITCODE -ne 0) { throw 'Compilation failed; simulation was not run.' }
    $simulationOutput = & $runner joint.vvp 2>&1
    $simulationExit = $LASTEXITCODE
    $simulationOutput | ForEach-Object { Write-Host $_ }
    for ($i = 0; $i -lt $sources.Count; $i++) {
        if ((Get-FileHash -LiteralPath $sources[$i] -Algorithm SHA256).Hash -ne $hashes[$i]) {
            throw 'A source file changed during the test; rerun simulation.'
        }
    }
    $record = @("Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", 'Fs=48000 Hz; phase=32 bits; accelerated stimulus')
    for ($i = 0; $i -lt $sources.Count; $i++) {
        $record += "Source: $($sources[$i])"
        $record += "SHA256: $($hashes[$i])"
    }
    $record += "Simulation exit: $simulationExit"
    $record += @($simulationOutput | ForEach-Object { "$_" })
    $record | Set-Content -LiteralPath result.txt -Encoding UTF8
    if ($simulationExit -ne 0) { throw 'Joint simulation failed; read build/result.txt.' }
    if (!(($simulationOutput -join "`n").Contains('ALL JOINT CHECKS PASSED'))) {
        throw 'The test did not report that all checks passed.'
    }
    Write-Host 'JOINT SIMULATION PASSED. Open sim/joint/build/joint.vcd in GTKWave.'
} finally {
    Pop-Location
}
