<#
.SYNOPSIS
    Boot MS-DOS 4.0z in DOSBox with a partitioned hard disk image.

.DESCRIPTION
    Makes a hard disk image with dimg and starts DOSBox or DOSBox-X with it, or with -Run
    carries out DOS commands in it unattended, with no window, and prints what they
    showed. The parameters, the image it makes, which DOSBox tests what, and examples are
    described in docs\LARGE-DISKS.md, section "Testing in DOSBox". Run .\make-dos.ps1 first.

.LINK
    docs\LARGE-DISKS.md
#>
param(
    [int]$SizeMB = 2000,
    [int]$PartitionMB = 1000,
    [switch]$Lba,
    [switch]$Floppy,
    [switch]$New,
    [string]$DosBox,
    [string[]]$Run = @(),
    [int]$Seconds = 120
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "libdos-tools.ps1")
$doc = "docs\LARGE-DISKS.md, `"Testing in DOSBox`""
$out = Join-Path $PSScriptRoot "output"
$dimg = Join-Path $out "dimg.exe"
$bin = Join-Path $out "bin"
$floppyImg = Join-Path $out "msdos4-1440.img"
if (-not (Test-Path (Join-Path $bin "io.sys")) -or -not (Test-Path $floppyImg)) {
    throw "Build first: .\make-dos.ps1"
}
if ($Run.Count -gt 0 -and $Floppy) { throw "-Run starts DOS from C:, where its AUTOEXEC.BAT is; leave out -Floppy" }

if (-not $DosBox) {
    $found = @("${env:ProgramFiles(x86)}\DOSBox-0.74-3\DOSBox.exe", "$env:ProgramFiles\DOSBox-X\dosbox-x.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $found) {
        $cmd = Get-Command dosbox-x.exe, dosbox.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $found = $cmd.Source }
    }
    if (-not $found) { throw "DOSBox not found; pass -DosBox <path to DOSBox.exe or dosbox-x.exe> (see $doc)" }
    $DosBox = $found
}
$isX = (Split-Path -Leaf $DosBox) -match 'dosbox-x'
if (-not $isX -and $SizeMB -gt 2000) { Write-Warning "DOSBox 0.74-3 cannot use images much larger than 2 GB; use DOSBox-X (see $doc)." }
if (-not $isX -and $Lba) { Write-Warning "DOSBox 0.74-3 has no INT 13h extensions, so DOS will not see 0Eh/0Fh partitions (see $doc)." }

# Same geometry as dimg -hd: 63 sectors/track, 16 heads up to 504 MB, else 255
$heads = if ($SizeMB -le 504) { 16 } else { 255 }
$cylinders = [math]::Floor($SizeMB * 2048 / ($heads * 63))
$bytes = [long]$cylinders * $heads * 63 * 512
$name = if ($Lba) { "hd-${SizeMB}mb-lba" } else { "hd-${SizeMB}mb" }
$name += if ($Run.Count -gt 0) { "-run.img" } else { ".img" }
$img = Join-Path $out $name

# With -Run, AUTOEXEC.BAT carries out the commands into C:\RUN.TXT, then writes
# C:\DONE.TXT and two more files: DOSBox can lose the last write to an image
# when it is stopped.
$autoexecText = "@ECHO OFF`r`nPROMPT `$P`$G`r`nVER`r`n"
if ($Run.Count -gt 0) {
    $autoexecText = "@ECHO OFF`r`nECHO.>C:\RUN.TXT`r`n"
    foreach ($command in $Run) {
        $autoexecText += "ECHO --- $($command -replace '[<>|]', ' ')>>C:\RUN.TXT`r`n$command>>C:\RUN.TXT`r`n"
    }
    $autoexecText += "ECHO DONE>C:\DONE.TXT`r`nCOPY C:\RUN.TXT C:\RUN2.TXT>NUL`r`nCOPY C:\RUN.TXT C:\RUN3.TXT>NUL`r`n"
}

if ($New -or $Run.Count -gt 0 -or -not (Test-Path $img) -or (Get-Item $img).Length -ne $bytes) {
    $tmp = New-Item -ItemType Directory -Force (Join-Path $out "tmp")
    $autoexec = Join-Path $tmp "AUTOEXEC.BAT"
    [IO.File]::WriteAllText($autoexec, $autoexecText)
    $dimgArgs = @("-o", $img, "-b", $bin, "-hd", $SizeMB, "-p", $PartitionMB, "-l", "DOS4Z", "-f", $autoexec)
    if ($Lba) { $dimgArgs += "-lba" }
    foreach ($f in "chkdsk.com", "fdisk.exe", "format.com", "mem.exe") {
        $dimgArgs += @("-f", (Join-Path $bin $f))
    }
    $tool = Invoke-LibdosTool $dimg $dimgArgs
    if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
    if ($Run.Count -eq 0) { $tool.Output }
}

$boot = if ($Floppy) { "boot `"$floppyImg`" -l a" } else { "boot -l c" }
$conf = Join-Path $out "dosbox-dos4z.conf"
$cpu = if ($Run.Count -gt 0) { "[cpu]`r`ncycles=max`r`n" } else { "" }
@"
[sdl]
autolock=false
$cpu[autoexec]
imgmount 2 "$img" -size 512,63,$heads,$cylinders -fs none
$boot
"@ | Set-Content -Path $conf -Encoding ASCII

if ($Run.Count -eq 0) {
    Write-Host "Starting $(Split-Path -Leaf $DosBox) with $name ($cylinders cylinders, $heads heads, 63 sectors)"
    Start-Process -FilePath $DosBox -ArgumentList @("-conf", "`"$conf`"") -WorkingDirectory $out
    return
}

# Headless: SDL's dummy video driver, no window. Watch C:'s root directory for
# DONE.TXT, reading the image as DOSBox writes it, then stop DOSBox.
$stream = [IO.File]::Open($img, 'Open', 'Read', 'ReadWrite')
$sector = New-Object byte[] 512
$stream.Position = 0x1C6; [void]$stream.Read($sector, 0, 4)
$start = [long][BitConverter]::ToUInt32($sector, 0)
$stream.Position = $start * 512; [void]$stream.Read($sector, 0, 512)
$root = $start + [BitConverter]::ToUInt16($sector, 14) + $sector[16] * [BitConverter]::ToUInt16($sector, 22)
$dir = New-Object byte[] ([BitConverter]::ToUInt16($sector, 17) * 32)
$stream.Close()
$driver = $env:SDL_VIDEODRIVER
$env:SDL_VIDEODRIVER = "dummy"
$arguments = @("-conf", "`"$conf`"") + $(if ($isX) { @() } else { @("-noconsole") })
try {
    $process = Start-Process -FilePath $DosBox -ArgumentList $arguments -WorkingDirectory $out -PassThru
} finally {
    $env:SDL_VIDEODRIVER = $driver
}
$timer = [Diagnostics.Stopwatch]::StartNew()
$done = $false
while (-not $done -and $timer.Elapsed.TotalSeconds -lt $Seconds -and -not $process.HasExited) {
    Start-Sleep -Seconds 1
    $stream = [IO.File]::Open($img, 'Open', 'Read', 'ReadWrite')
    $stream.Position = $root * 512; [void]$stream.Read($dir, 0, $dir.Length)
    $stream.Close()
    $done = [Text.Encoding]::ASCII.GetString($dir).Contains("DONE    TXT")
}
Start-Sleep -Seconds 2
if (-not $process.HasExited) { Stop-Process -Id $process.Id }
$process.WaitForExit()
$result = Join-Path $out "dosbox-run.txt"
Remove-Item $result -ErrorAction SilentlyContinue
$null = Invoke-LibdosTool $dimg @("-extract", $img, "C:\RUN.TXT", $result)
if (Test-Path $result) { Get-Content $result }
if (-not $done) {
    Write-Host "DOS did not finish the commands within $Seconds seconds; the image is $img" -ForegroundColor Red
    exit 1
}
