<#
.SYNOPSIS
    Runs DOS commands on MS-DOS 4.0z in 86Box, as an IBM PC 5150 with an XT-IDE card.

.DESCRIPTION
    Makes a hard disk image with dimg, whose AUTOEXEC.BAT carries out the commands, and starts
    86Box as an IBM PC 5150 (the 10/27/82 BIOS, an 8088 at 4.77 MHz, 640 KB, CGA) with an XT-IDE
    card running the XT-IDE Universal BIOS, both from 86Box's ROM set. When DOS has finished it
    stops 86Box and prints what the commands showed. The parameters are described in
    docs\LARGE-DISKS.md, section "Testing in 86Box". Run .\make-dos.ps1 first.

.LINK
    docs\LARGE-DISKS.md
#>
param(
    [string[]]$Run = @("ver", "diskinfo", "mem", "chkdsk c:"),
    [int]$SizeMB = 2000,
    [int]$PartitionMB = 2047,
    [string]$Box86,
    [string]$Roms,
    [int]$Seconds = 600
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "libdos-tools.ps1")
$doc = "docs\LARGE-DISKS.md, `"Testing in 86Box`""
$out = Join-Path $PSScriptRoot "output"
$dimg = Join-Path $out "dimg.exe"
$bin = Join-Path $out "bin"
if (-not (Test-Path (Join-Path $bin "io.sys"))) { throw "Build first: .\make-dos.ps1" }

if (-not $Box86) {
    $cmd = Get-Command 86Box.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    $Box86 = if ($cmd) { $cmd.Source } else { "$env:ProgramFiles\86Box\86Box.exe" }
}
if (-not (Test-Path $Box86)) { throw "86Box not found; pass -Box86 <path to 86Box.exe> (see $doc)" }
if (-not $Roms) { $Roms = Join-Path (Split-Path $Box86) "roms" }
foreach ($rom in "machines\ibmpc82", "hdd\xtide\ide_xt.bin") {
    if (-not (Test-Path (Join-Path $Roms $rom))) { throw "$Roms has no $rom; pass -Roms <86Box's ROM set> (see $doc)" }
}

# AUTOEXEC.BAT carries out the commands into C:\RUN.TXT, then writes C:\DONE.TXT
# and two more files: an emulator stopped in the middle can lose its last write.
$autoexecText = "@ECHO OFF`r`nECHO.>C:\RUN.TXT`r`n"
foreach ($command in $Run) {
    $autoexecText += "ECHO --- $($command -replace '[<>|]', ' ')>>C:\RUN.TXT`r`n$command>>C:\RUN.TXT`r`n"
}
$autoexecText += "ECHO DONE>C:\DONE.TXT`r`nCOPY C:\RUN.TXT C:\RUN2.TXT>NUL`r`nCOPY C:\RUN.TXT C:\RUN3.TXT>NUL`r`n"
$vm = New-Item -ItemType Directory -Force (Join-Path $out "86box")
$autoexec = Join-Path $vm "AUTOEXEC.BAT"
[IO.File]::WriteAllText($autoexec, $autoexecText)
$img = Join-Path $vm "hd-${SizeMB}mb.img"
$dimgArgs = @("-o", $img, "-b", $bin, "-hd", $SizeMB, "-p", $PartitionMB, "-l", "DOS4Z", "-f", $autoexec)
foreach ($f in "chkdsk.com", "diskinfo.com", "fdisk.exe", "format.com", "mem.exe") {
    $dimgArgs += @("-f", (Join-Path $bin $f))
}
$tool = Invoke-LibdosTool $dimg $dimgArgs
if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }

# dimg's geometry: 63 sectors a track, 16 heads up to 504 MB and 255 above. The
# XT-IDE BIOS presents its own, and uses LBA, past 504 MB.
$heads = if ($SizeMB -le 504) { 16 } else { 255 }
$cylinders = [math]::Floor((Get-Item $img).Length / ($heads * 63 * 512))
@"
[General]
confirm_exit = 0
confirm_reset = 0
confirm_save = 0

[Machine]
machine = ibmpc82
cpu_family = 8088
cpu_speed = 4772728
cpu_multi = 1
mem_size = 256
time_sync = local

[Video]
gfxcard = cga

[Input devices]
mouse_type = none

[Storage controllers]
hdc_1 = xtide

[PC/XT XTIDE #1]
bios = xt

[Hard disks]
hdd_01_parameters = 63, $heads, $cylinders, 0, ide
hdd_01_fn = $img
hdd_01_ide_channel = 0:0
hdd_01_speed = ramdisk

[Floppy and CD-ROM drives]
fdd_01_type = 525_2dd
fdd_02_type = none

[Other peripherals]
isamem0_type = genericxt

[Generic PC/XT Memory Expansion #1]
size = 384
start = 256
"@ | Set-Content -Path (Join-Path $vm "86box.cfg") -Encoding ASCII

# Watch C:'s root directory for DONE.TXT, reading the image as 86Box writes it.
$stream = [IO.File]::Open($img, 'Open', 'Read', 'ReadWrite')
$sector = New-Object byte[] 512
$stream.Position = 0x1C6; [void]$stream.Read($sector, 0, 4)
$start = [long][BitConverter]::ToUInt32($sector, 0)
$stream.Position = $start * 512; [void]$stream.Read($sector, 0, 512)
$root = $start + [BitConverter]::ToUInt16($sector, 14) + $sector[16] * [BitConverter]::ToUInt16($sector, 22)
$dir = New-Object byte[] ([BitConverter]::ToUInt16($sector, 17) * 32)
$stream.Close()
Write-Host "Starting 86Box: IBM PC 5150 with XT-IDE, $SizeMB MB disk ($cylinders cylinders, $heads heads, 63 sectors)"
$process = Start-Process -FilePath $Box86 -ArgumentList @("-P", "`"$vm`"", "-R", "`"$Roms`"", "-N") -PassThru
$timer = [Diagnostics.Stopwatch]::StartNew()
$done = $false
while (-not $done -and $timer.Elapsed.TotalSeconds -lt $Seconds -and -not $process.HasExited) {
    Start-Sleep -Seconds 2
    $stream = [IO.File]::Open($img, 'Open', 'Read', 'ReadWrite')
    $stream.Position = $root * 512; [void]$stream.Read($dir, 0, $dir.Length)
    $stream.Close()
    $done = [Text.Encoding]::ASCII.GetString($dir).Contains("DONE    TXT")
}
Start-Sleep -Seconds 3
if (-not $process.HasExited) { Stop-Process -Id $process.Id }
$process.WaitForExit()
$result = Join-Path $out "86box-run.txt"
Remove-Item $result -ErrorAction SilentlyContinue
$null = Invoke-LibdosTool $dimg @("-extract", $img, "C:\RUN.TXT", $result)
if (Test-Path $result) { Get-Content $result }
if (-not $done) {
    Write-Host "DOS did not finish the commands within $Seconds seconds; the image is $img" -ForegroundColor Red
    exit 1
}
