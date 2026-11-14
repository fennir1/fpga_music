# Poll USB/Ports device list and log add/remove events.
# Usage: powershell -File usb_watch.ps1 [-Seconds 180]
param([int]$Seconds = 180)

$log = Join-Path $PSScriptRoot 'usb_watch.log'
$deadline = (Get-Date).AddSeconds($Seconds)

function Get-DevMap {
    $map = @{}
    Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.Class -in 'USB', 'Ports', 'MEDIA', 'AudioEndpoint' } |
        ForEach-Object { $map[$_.InstanceId] = "$($_.Class): $($_.FriendlyName)" }
    return $map
}

"=== watch start $(Get-Date -Format 'HH:mm:ss') for ${Seconds}s ===" | Out-File -Append -Encoding utf8 $log
$prev = Get-DevMap
"baseline: $($prev.Count) devices" | Out-File -Append -Encoding utf8 $log

while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 2
    $now = Get-DevMap
    foreach ($k in $now.Keys) {
        if (-not $prev.ContainsKey($k)) {
            "$(Get-Date -Format 'HH:mm:ss') ADD  $($now[$k])  [$k]" | Out-File -Append -Encoding utf8 $log
        }
    }
    foreach ($k in $prev.Keys) {
        if (-not $now.ContainsKey($k)) {
            "$(Get-Date -Format 'HH:mm:ss') REM  $($prev[$k])  [$k]" | Out-File -Append -Encoding utf8 $log
        }
    }
    $prev = $now
}

"=== watch end $(Get-Date -Format 'HH:mm:ss') ===" | Out-File -Append -Encoding utf8 $log
