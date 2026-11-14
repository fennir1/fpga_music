# Read the MUSIC status line from the board UART and print the latency fields
# in microseconds.
#
#   .\latency_monitor.ps1 -Scan          list serial ports and their devices
#   .\latency_monitor.ps1 -Port COM8     decode forever (Ctrl+C to stop)
#   .\latency_monitor.ps1 -Port COM8 -Seconds 30
#
# The board reports raw sys_clk cycles in hex:
#   LAT C=xxxxx A=xxxxx S=xxxxx F=xxxxx T=xxxxx MIN=xxxxx MAX=xxxxx SUM=xxxxxxxx N=xxxx
#   C = touch -> velocity capture done   (the 2 ms onset window lives here)
#   A = capture -> voice allocated
#   S = allocated -> first synth sample
#   F = synth -> first sample at the DAC (vibrato/bell/fx/gain)
#   T = C+A+S+F, the end-to-end number
#   MIN/MAX/SUM are statistics over T, N is how many notes were measured.
#
# Keep this file ASCII-only: Windows PowerShell 5.1 reads BOM-less UTF-8
# scripts as ANSI and mangles non-ASCII output.

param(
    [string]$Port = 'COM8',
    [int]$Baud = 115200,
    [double]$ClkHz = 50000000,
    [switch]$Scan,
    [int]$Seconds = 0
)

$ErrorActionPreference = 'Stop'

if ($Scan) {
    Write-Host 'serial ports:' -ForegroundColor Cyan
    [System.IO.Ports.SerialPort]::GetPortNames() | ForEach-Object { "  $_" }
    Write-Host 'devices with a COM port:' -ForegroundColor Cyan
    Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '\(COM\d+\)' } |
        ForEach-Object { "  $($_.Name)  [$($_.DeviceID)]" }
    return
}

$div = $ClkHz / 1e6          # cycles per microsecond
$pattern = 'LAT C=([0-9A-Fa-f]{5}) A=([0-9A-Fa-f]{5}) S=([0-9A-Fa-f]{5}) ' +
           'F=([0-9A-Fa-f]{5}) T=([0-9A-Fa-f]{5}) MIN=([0-9A-Fa-f]{5}) ' +
           'MAX=([0-9A-Fa-f]{5}) SUM=([0-9A-Fa-f]{8}) N=([0-9A-Fa-f]{4})'

function HexToUs([string]$hex) {
    return ([Convert]::ToInt32($hex, 16)) / $div
}

$sp = New-Object System.IO.Ports.SerialPort $Port, $Baud, 'None', 8, 'One'
$sp.ReadTimeout = 3000
$sp.NewLine = "`r`n"
$sp.DtrEnable = $false
$sp.RtsEnable = $false

try {
    $sp.Open()
} catch {
    Write-Host "cannot open $Port : $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'try: .\latency_monitor.ps1 -Scan' -ForegroundColor Yellow
    exit 1
}

Write-Host "listening on $Port at $Baud baud, 1 us = $div cycles (Ctrl+C to stop)" -ForegroundColor Cyan

$deadline = if ($Seconds -gt 0) { (Get-Date).AddSeconds($Seconds) } else { [DateTime]::MaxValue }
$lines = 0
$measured = 0

try {
    while ((Get-Date) -lt $deadline) {
        try { $line = $sp.ReadLine() } catch { continue }
        $lines++
        $m = [regex]::Match($line, $pattern)
        if (-not $m.Success) {
            # Not a full report (short base line, or a partial read).
            $t = $line.Trim()
            if ($t.Length -gt 0) { Write-Host "raw: $t" -ForegroundColor DarkGray }
            continue
        }

        $c = HexToUs $m.Groups[1].Value
        $a = HexToUs $m.Groups[2].Value
        $s = HexToUs $m.Groups[3].Value
        $f = HexToUs $m.Groups[4].Value
        $t = HexToUs $m.Groups[5].Value
        $mn = HexToUs $m.Groups[6].Value
        $mx = HexToUs $m.Groups[7].Value
        $sum = [Convert]::ToInt64($m.Groups[8].Value, 16)
        $n = [Convert]::ToInt32($m.Groups[9].Value, 16)

        if ($n -gt 0) {
            $avg = ($sum / $n) / $div
            $stats = "min {0,6:F2}  max {1,6:F2}  avg {2,6:F2}  n={3}" -f $mn, $mx, $avg, $n
            $measured++
        } else {
            $stats = 'no note measured yet'
        }

        if ($n -eq 0 -and $t -eq 0) {
            # Nothing pressed since reset: keep the console quiet.
            continue
        }

        $line1 = "T={0,6:F2} ms   C={1,5:F2}  A={2,5:F2}  S={3,5:F2}  F={4,5:F2}" -f $t, $c, $a, $s, $f
        $color = if ($t -lt 4.5) { 'Green' } elseif ($t -lt 10.0) { 'Yellow' } else { 'Red' }
        Write-Host $line1 -ForegroundColor $color
        Write-Host "              $stats" -ForegroundColor DarkGray
    }
} finally {
    $sp.Close()
    Write-Host "closed $Port ($lines lines, $measured reports with latency data)" -ForegroundColor Cyan
}
