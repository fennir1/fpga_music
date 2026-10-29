param(
    [string]$Raw = "ambient_bell.raw",
    [string]$Wav = "ambient_bell.wav",
    [int]$Rate = 48000
)
# Wrap the s16le mono raw file from tb_ambient_voice into a playable wav.
# Keep this file ASCII-only: Windows PowerShell 5.1 reads BOM-less .ps1
# as ANSI, and a Chinese comment can swallow the following newline.
$rawPath = (Resolve-Path $Raw).Path
$bytes = [IO.File]::ReadAllBytes($rawPath)
$out = [IO.File]::Create((Join-Path (Split-Path $rawPath -Parent) $Wav))
$bw = New-Object IO.BinaryWriter($out)
try {
    $bw.Write([Text.Encoding]::ASCII.GetBytes("RIFF"))
    $bw.Write([int](36 + $bytes.Length))
    $bw.Write([Text.Encoding]::ASCII.GetBytes("WAVE"))
    $bw.Write([Text.Encoding]::ASCII.GetBytes("fmt "))
    $bw.Write([int]16)
    $bw.Write([int16]1)              # PCM
    $bw.Write([int16]1)              # mono
    $bw.Write([int]$Rate)
    $bw.Write([int]($Rate * 2))      # byte rate
    $bw.Write([int16]2)              # block align
    $bw.Write([int16]16)             # bits
    $bw.Write([Text.Encoding]::ASCII.GetBytes("data"))
    $bw.Write([int]$bytes.Length)
    $bw.Write($bytes)
} finally {
    $bw.Close()
    $out.Close()
}
Write-Output ("wrote " + $Wav + " (" + $bytes.Length + " bytes PCM)")
