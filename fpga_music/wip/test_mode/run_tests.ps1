param([string]$Gowin = 'C:/Gowin/Gowin_V1.9.12.04_x64/IDE', [switch]$DirectBackend)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
$build = Join-Path $PSScriptRoot 'build'
New-Item -ItemType Directory -Path $build -Force | Out-Null
function Invoke-Checked([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe failed: $LASTEXITCODE" }
}
function Compile-Icarus([string]$Top, [string]$Output, [string[]]$Sources) {
    if (!$DirectBackend) {
        $options = @('-g2005','-s',$Top,'-o',$Output)
        if ($Top -eq 'top') { $options += @('-s','GSR') }
        Invoke-Checked 'iverilog' ($options + $Sources)
        return
    }
    # Optional workaround for a Windows Icarus driver crash after code generation.
    # Run its own preprocessor/compiler separately and check both exit codes.
    $bin = Split-Path (Get-Command iverilog).Source
    $lib = [IO.Path]::GetFullPath((Join-Path $bin '../lib/ivl'))
    $preprocessed = Join-Path $build "$Top.pre.v"
    $config = Join-Path $build "$Top.conf"
    $lines = @("root:$Top", "basedir:$lib", 'generation:2005',
        'generation:no-specify','generation:xtypes','generation:icarus-misc',
        'ignore_missing_modules:false',"out:$Output",'iwidth:32','widthcap:65536')
    if ($Top -eq 'top') { $lines += 'root:GSR' }
    $lines += @('system','vhdl_sys','vhdl_textio','v2005_math','va_math') | ForEach-Object { "module:$lib/$_.vpi" }
    [IO.File]::WriteAllLines($config,$lines,(New-Object Text.UTF8Encoding($false)))
    Invoke-Checked (Join-Path $lib 'ivlpp.exe') (@('-L',"-o$preprocessed") + $Sources)
    Invoke-Checked (Join-Path $lib 'ivl.exe') @("-C$config","-C$lib/vvp.conf",$preprocessed)
}
Push-Location $repo
try {
    foreach ($test in @('tb_performance_controls','tb_bend_freq_word')) {
        $sources = @("fpga_music/sim/$test.v",'fpga_music/src/bend_freq_word.v')
        if ($test -eq 'tb_performance_controls') { $sources += 'fpga_music/src/slider_controls.v' }
        $compiled = Join-Path $build "$test.vvp"
        Compile-Icarus $test $compiled $sources
        $result = & vvp $compiled 2>&1
        $result | Tee-Object -FilePath (Join-Path $build "$test.log")
        if ($LASTEXITCODE -ne 0 -or "$result" -notmatch 'PASS:' -or "$result" -match 'FAIL') {
            throw "$test failed"
        }
    }
    $control = Join-Path $build 'control.vvp'
    Compile-Icarus 'tb_test_mode_control' $control @(
        'fpga_music/sim/tb_test_mode_control.v','fpga_music/wip/test_mode/test_mode_control.v')
    $result = & vvp $control 2>&1
    $result | Tee-Object -FilePath (Join-Path $build 'control.log')
    if ($LASTEXITCODE -ne 0 -or "$result" -notmatch 'PASS: test mode control' -or "$result" -match 'FAIL') {
        throw 'Controller test failed'
    }
    $timbre = Join-Path $build 'timbre.vvp'
    Compile-Icarus 'tb_test_timbre' $timbre @(
        'fpga_music/sim/tb_test_timbre.v','fpga_music/src/timbre_presets.v',
        'fpga_music/src/instrument_voice_shared.v','fpga_music/src/adsr_envelope.v',
        'fpga_music/src/sine_rom.v')
    Invoke-Checked 'vvp' @($timbre)
    $tcl = Get-Content 'fpga_music/synth/run_syn.tcl' -Raw
    $sources = foreach ($m in [regex]::Matches($tcl, '(?m)^add_file "([^"]+\.v)"')) {
        $m.Groups[1].Value.Replace('C:/Users/gzgz5/projects/fpga_music/', '').Replace('$root/', '')
    }
    # Vendor primitive simulation library is used only for elaboration, never run.
    $vendor = Join-Path $Gowin 'simlib/gw5a/prim_sim.v'
    if (!(Test-Path -LiteralPath $vendor)) { throw "Missing Gowin primitive library: $vendor" }
    Compile-Icarus 'top' (Join-Path $build 'top.vvp') ($sources + @($vendor))
    Write-Output 'PASS: full top elaboration with Gowin primitives'
    $audio = Join-Path $build 'audio.vvp'
    Compile-Icarus 'tb_test_audio' $audio @(
        'fpga_music/wip/test_mode/tb_test_audio.v','fpga_music/src/timbre_presets.v',
        'fpga_music/src/instrument_voice_shared.v','fpga_music/src/adsr_envelope.v',
        'fpga_music/src/sine_rom.v')
    Invoke-Checked 'vvp' @($audio)
    Invoke-Checked 'node' @('fpga_music/wip/test_mode/check_spectrum.cjs')
} finally { Pop-Location }
