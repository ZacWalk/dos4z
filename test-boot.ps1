<#
.SYNOPSIS
    Boots the build in libdos's emulated IBM PC and checks that DOS works.

.DESCRIPTION
    Each test powers on an IBM PC 5150 (an 8088, 640 KB) with `demu --boot`,
    with the build's floppies or hard disk images made by dimg, then waits for
    text and types commands as a person would. A test fails if the text never
    comes, or if the processor meets an instruction an 8088 does not have.

    Run .\make-dos.ps1 first. The tests, their images and how to run one by
    hand are described in docs\LARGE-DISKS.md, "Testing with demu --boot".

.PARAMETER LibdosPath
    Use demu and dimg from a libdos checkout's exe\ instead of output\.

.PARAMETER Only
    Run just these tests.
#>
param(
    [string]$LibdosPath = "",
    [string[]]$Only = @()
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "libdos-tools.ps1")
$doc = "docs\LARGE-DISKS.md, `"Testing with demu --boot`""
$out = Join-Path $PSScriptRoot "output"
$bin = Join-Path $out "bin"
$tools = if ($LibdosPath) { Join-Path (Resolve-Path $LibdosPath).Path "exe" } else { $out }
$demu = Join-Path $tools "demu.exe"
$dimg = Join-Path $tools "dimg.exe"
$floppy360 = Join-Path $out "msdos4-360.img"
$floppy1440 = Join-Path $out "msdos4-1440.img"
foreach ($file in $demu, $dimg, $floppy360, $floppy1440, (Join-Path $bin "io.sys")) {
    if (-not (Test-Path $file)) { throw "$file not found - build first: .\make-dos.ps1 (see $doc)" }
}
$work = Join-Path $out "test"
New-Item -ItemType Directory -Force -Path $work | Out-Null

# Runs demu --boot; the console's output goes to <name>.log in output\test.
function Invoke-Boot([string]$Name, [string[]]$Arguments) {
    $log = Join-Path $work "$Name.log"
    $tool = Invoke-LibdosTool $demu (@("--boot") + $Arguments + @("--log", $log))
    if ($tool.ExitCode -ne 0) {
        throw "demu --boot exited $($tool.ExitCode) (log: $log)`n$($tool.Output -join "`n")"
    }
}

function New-HardDisk([string]$Name, [string[]]$Arguments) {
    $image = Join-Path $work "$Name.img"
    $autoexec = Join-Path $work "AUTOEXEC.BAT"
    [IO.File]::WriteAllText($autoexec, "@ECHO OFF`r`nPROMPT `$P`$G`r`nVER`r`n")
    $files = @("-f", $autoexec)
    foreach ($f in "chkdsk.com", "mem.exe") { $files += @("-f", (Join-Path $bin $f)) }
    $tool = Invoke-LibdosTool $dimg (@("-o", $image, "-b", $bin, "-l", "DOS4Z") + $Arguments + $files)
    if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
    return $image
}

# KEYS.COM puts keystrokes in the BIOS keyboard buffer (40:1Eh, tail at 40:1Ch)
# for COMMAND.COM's line editor to read once KEYS has ended: the keys demu has
# no name for. Each character of its command line is a key, but ~X is the
# extended key with scan code X (~G Home, ~O End, ~R Ins, ~S Del, ~K Left, ~H
# Up) and ^X the control character (^M Enter, ^C). At most 15 keys fit.
function New-KeysCom {
    $path = Join-Path $work "KEYS.COM"
    [IO.File]::WriteAllBytes($path, [byte[]](
        0xBE, 0x81, 0x00,           #         mov  si,81h       ; the command line
        0xB8, 0x40, 0x00,           #         mov  ax,40h
        0x8E, 0xC0,                 #         mov  es,ax        ; the BIOS data area
        0xFC,                       #         cld
        0xAC,                       # skip:   lodsb
        0x3C, 0x20,                 #         cmp  al,' '
        0x74, 0xFB,                 #         je   skip
        0x3C, 0x0D,                 # next:   cmp  al,0Dh
        0x74, 0x2C,                 #         je   done
        0x32, 0xE4,                 #         xor  ah,ah        ; a character
        0x3C, 0x7E,                 #         cmp  al,'~'
        0x75, 0x07,                 #         jne  control
        0xAC,                       #         lodsb             ; ~X: scan code X
        0x8A, 0xE0,                 #         mov  ah,al
        0x32, 0xC0,                 #         xor  al,al
        0xEB, 0x07,                 #         jmp  short store
        0x3C, 0x5E,                 # control: cmp al,'^'
        0x75, 0x03,                 #         jne  store
        0xAC,                       #         lodsb             ; ^X: control X
        0x24, 0x1F,                 #         and  al,1Fh
        0xFA,                       # store:  cli
        0x26, 0x8B, 0x3E, 0x1C, 0x00, #       mov  di,es:[1Ch]  ; the buffer's tail
        0xAB,                       #         stosw
        0x83, 0xFF, 0x3E,           #         cmp  di,3Eh
        0x72, 0x03,                 #         jb   wrapped
        0xBF, 0x1E, 0x00,           #         mov  di,1Eh
        0x26, 0x89, 0x3E, 0x1C, 0x00, # wrapped: mov es:[1Ch],di
        0xFB,                       #         sti
        0xAC,                       #         lodsb
        0xEB, 0xD0,                 #         jmp  next
        0xCD, 0x20))                # done:   int  20h
    return $path
}

function Copy-Floppy {
    $copy = Join-Path $work "a.img"
    Copy-Item $floppy1440 $copy -Force
    return $copy
}

# TAIL.COM shows its command line - the count of characters at 80h, then as
# many from 81h - between [ and ], followed by a full stop if the CR that must
# end it is there, and stays resident in its PSP, as INSTALL= wants.
function New-TailCom {
    $path = Join-Path $work "TAIL.COM"
    [IO.File]::WriteAllBytes($path, [byte[]](
        0xB2, 0x5B,                 #         mov  dl,'['
        0xB4, 0x02,                 #         mov  ah,2
        0xCD, 0x21,                 #         int  21h
        0x8A, 0x0E, 0x80, 0x00,     #         mov  cl,[80h]     ; the count
        0x32, 0xED,                 #         xor  ch,ch
        0xBE, 0x81, 0x00,           #         mov  si,81h
        0xE3, 0x0A,                 # next:   jcxz done
        0xAC,                       #         lodsb
        0x8A, 0xD0,                 #         mov  dl,al
        0xB4, 0x02,                 #         mov  ah,2
        0xCD, 0x21,                 #         int  21h
        0x49,                       #         dec  cx
        0xEB, 0xF4,                 #         jmp  next
        0xB2, 0x5D,                 # done:   mov  dl,']'
        0xB4, 0x02,                 #         mov  ah,2
        0xCD, 0x21,                 #         int  21h
        0x80, 0x3C, 0x0D,           #         cmp  byte ptr [si],0Dh
        0x75, 0x06,                 #         jne  stay
        0xB2, 0x2E,                 #         mov  dl,'.'
        0xB4, 0x02,                 #         mov  ah,2
        0xCD, 0x21,                 #         int  21h
        0xB8, 0x00, 0x31,           # stay:   mov  ax,3100h     ; stay resident
        0xBA, 0x10, 0x00,           #         mov  dx,10h       ; in the PSP
        0xCD, 0x21))                #         int  21h
    return $path
}

# READ64.COM reads 256 KB of C:\BIG.DAT from 34 MB in, 64 bytes at a time:
# 4096 reads of part of a sector, each of which DOS reads through its buffers.
function New-Read64Com {
    $path = Join-Path $work "READ64.COM"
    $code = [byte[]](
        0xBA, 0x2C, 0x01,           #         mov  dx,name
        0xB8, 0x00, 0x3D,           #         mov  ax,3D00h     ; open it
        0xCD, 0x21,                 #         int  21h
        0x72, 0x20,                 #         jc   done
        0x89, 0xC3,                 #         mov  bx,ax
        0xB8, 0x00, 0x42,           #         mov  ax,4200h     ; 34 MB in
        0xB9, 0x20, 0x02,           #         mov  cx,0220h
        0x31, 0xD2,                 #         xor  dx,dx
        0xCD, 0x21,                 #         int  21h
        0xBE, 0x00, 0x10,           #         mov  si,4096
        0xB4, 0x3F,                 # next:   mov  ah,3Fh       ; read 64 bytes
        0xB9, 0x40, 0x00,           #         mov  cx,64
        0xBA, 0x37, 0x01,           #         mov  dx,name+11   ; past the end
        0xCD, 0x21,                 #         int  21h
        0x4E,                       #         dec  si
        0x75, 0xF3,                 #         jnz  next
        0xB4, 0x3E,                 #         mov  ah,3Eh       ; close it
        0xCD, 0x21,                 #         int  21h
        0xCD, 0x20)                 # done:   int  20h
    [IO.File]::WriteAllBytes($path, [byte[]]($code + [Text.Encoding]::ASCII.GetBytes("C:\BIG.DAT`0")))
    return $path
}

function Set-Le([byte[]]$Bytes, [int]$Offset, [long]$Value, [int]$Size) {
    for ($i = 0; $i -lt $Size; $i++) { $Bytes[$Offset + $i] = [byte](($Value -shr (8 * $i)) -band 0xFF) }
}

# Reads a sector of an image, lets $Change alter its bytes, and writes it back.
function Edit-Sector([string]$Path, [long]$Sector, [scriptblock]$Change) {
    $stream = [IO.File]::Open($Path, 'Open', 'ReadWrite')
    try {
        $bytes = New-Object byte[] 512
        $stream.Position = $Sector * 512
        [void]$stream.Read($bytes, 0, 512)
        & $Change $bytes
        $stream.Position = $Sector * 512
        $stream.Write($bytes, 0, 512)
    } finally {
        $stream.Close()
    }
}

# Where the EBRs of a dimg image are, in the order its extended partition (the
# MBR's second entry) links them.
function Get-EbrChain([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $bytes = New-Object byte[] 512
        $read = { param([long]$at) $stream.Position = $at * 512; [void]$stream.Read($bytes, 0, 512) }
        & $read 0
        $base = [long][BitConverter]::ToUInt32($bytes, 0x1D6)
        $chain = @()
        for ($at = $base; $at -ne 0 -and $chain.Count -lt 64;) {
            $chain += $at
            & $read $at
            $linked = $bytes[0x1D2] -eq 0x05 -or $bytes[0x1D2] -eq 0x0F
            $at = if ($linked) { $base + [BitConverter]::ToUInt32($bytes, 0x1D6) } else { 0 }
        }
        return $chain
    } finally {
        $stream.Close()
    }
}

# C:, the first partition of an image, as a FAT16 volume: where it starts, its
# FAT, its root directory and its first cluster are, the first FAT and the
# first root directory sector.
function Get-Fat16([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $b = New-Object byte[] 512
        [void]$stream.Read($b, 0, 512)
        $start = [long][BitConverter]::ToUInt32($b, 0x1C6)
        $stream.Position = $start * 512
        [void]$stream.Read($b, 0, 512)
        $fat = $start + [BitConverter]::ToUInt16($b, 14)
        $size = [BitConverter]::ToUInt16($b, 22)
        $root = $fat + $b[16] * $size
        $volume = [pscustomobject]@{
            Start = $start; Fat = $fat; Size = $size; Copies = $b[16]; Root = $root
            Data = $root + [BitConverter]::ToUInt16($b, 17) / 16; ClusterBytes = $b[13] * 512
            Table = New-Object byte[] ($size * 512); Dir = New-Object byte[] 512
        }
        $stream.Position = $fat * 512
        [void]$stream.Read($volume.Table, 0, $volume.Table.Length)
        $stream.Position = $volume.Root * 512
        [void]$stream.Read($volume.Dir, 0, 512)
        return $volume
    } finally {
        $stream.Close()
    }
}

# Adds a file to the root directory Get-Fat16 read, with these clusters in this
# order and $Size bytes; Save-Fat16 writes it to the image.
function Add-File16($Volume, [string]$Name, [int[]]$Clusters, [long]$Size) {
    for ($i = 0; $i -lt $Clusters.Count; $i++) {
        Set-Le $Volume.Table ($Clusters[$i] * 2) $(if ($i -eq $Clusters.Count - 1) { 0xFFFF } else { $Clusters[$i + 1] }) 2
    }
    $at = 0
    while ($Volume.Dir[$at] -ne 0) { $at += 32 }
    [Array]::Copy([Text.Encoding]::ASCII.GetBytes($Name), 0, $Volume.Dir, $at, 11)
    $Volume.Dir[$at + 11] = 0x20; Set-Le $Volume.Dir ($at + 24) 0x5D8D 2; Set-Le $Volume.Dir ($at + 26) $Clusters[0] 2
    Set-Le $Volume.Dir ($at + 28) $Size 4
}

# Writes the FAT Get-Fat16 read, to each copy, and its first root directory sector.
function Save-Fat16([string]$Path, $Volume) {
    $stream = [IO.File]::Open($Path, 'Open', 'ReadWrite')
    try {
        for ($i = 0; $i -lt $Volume.Copies; $i++) {
            $stream.Position = ($Volume.Fat + $i * $Volume.Size) * 512
            $stream.Write($Volume.Table, 0, $Volume.Table.Length)
        }
        $stream.Position = $Volume.Root * 512
        $stream.Write($Volume.Dir, 0, 512)
    } finally {
        $stream.Close()
    }
}

# The SHA-256 of $Count sectors of an image from $Sector, to see they were left alone.
function Get-SectorHash([string]$Path, [long]$Sector, [long]$Count) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $bytes = New-Object byte[] ($Count * 512)
        $stream.Position = $Sector * 512
        $read = 0
        while ($read -lt $bytes.Length) {
            $n = $stream.Read($bytes, $read, $bytes.Length - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        return [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes))
    } finally {
        $stream.Close()
    }
}

# The first cluster of a file in the root directory Get-Fat16 read.
function Get-FirstCluster($Volume, [string]$Name) {
    for ($at = 0; $at -lt 512; $at += 32) {
        if ([Text.Encoding]::ASCII.GetString($Volume.Dir, $at, 11) -eq $Name) {
            return [BitConverter]::ToUInt16($Volume.Dir, $at + 26)
        }
    }
    throw "$Name is not in the root directory"
}

# A hard disk whose FAT16 volumes are laid out as no DOS FORMAT makes them, as
# Linux mkfs.fat can: C: with 8 reserved sectors, D: with 4 and a single FAT.
# D: has mkfs.fat's own name in its boot sector, so its BPB is trusted for
# describing a FAT volume, where C:'s "MSDOS5.0" is trusted for the name.
function New-OddFatDisk([string]$Path) {
    $spt = 63; $heads = 16; $cylinder = $spt * $heads
    $chs = {
        param([long]$lba)
        $c = [long][math]::Min([math]::Floor($lba / $cylinder), 1023); $r = $lba % $cylinder
        $h = [long][math]::Floor($r / $spt); $s = $r % $spt
        [byte[]]@($h, ((($c -shr 2) -band 0xC0) -bor ($s + 1)), ($c -band 0xFF))
    }
    $entry = {
        param([byte[]]$table, [int]$at, [int]$active, [int]$type, [long]$start, [long]$size)
        $table[$at] = $active
        [Array]::Copy((& $chs $start), 0, $table, $at + 1, 3)
        $table[$at + 4] = $type
        [Array]::Copy((& $chs ($start + $size - 1)), 0, $table, $at + 5, 3)
        Set-Le $table ($at + 8) $start 4
        Set-Le $table ($at + 12) $size 4
    }
    $stream = [IO.File]::Create($Path)
    try {
        $stream.SetLength(200L * $cylinder * 512)
        $put = { param([long]$sector, [byte[]]$bytes) $stream.Position = $sector * 512; $stream.Write($bytes, 0, $bytes.Length) }
        $volume = {
            param([long]$base, [long]$total, [int]$reserved, [int]$fats, [string]$name, [string]$text, [long]$serial,
                  [string]$oem)
            $spc = 4; $root = 512; $fat = 1
            while ($true) {
                $clusters = [math]::Floor(($total - $reserved - $fats * $fat - $root * 32 / 512) / $spc)
                $need = [math]::Floor((($clusters + 2) * 2 + 511) / 512)
                if ($need -le $fat) { break }
                $fat = $need
            }
            $boot = New-Object byte[] 512
            [Array]::Copy([byte[]](0xEB, 0x3C, 0x90), $boot, 3)
            [Array]::Copy([Text.Encoding]::ASCII.GetBytes($oem), 0, $boot, 3, 8)
            Set-Le $boot 11 512 2; $boot[13] = $spc; Set-Le $boot 14 $reserved 2; $boot[16] = $fats
            Set-Le $boot 17 $root 2; Set-Le $boot 19 $(if ($total -gt 0xFFFF) { 0 } else { $total }) 2
            $boot[21] = 0xF8; Set-Le $boot 22 $fat 2; Set-Le $boot 24 $spt 2; Set-Le $boot 26 $heads 2
            Set-Le $boot 28 $base 4; Set-Le $boot 32 $(if ($total -gt 0xFFFF) { $total } else { 0 }) 4
            $boot[36] = 0x80; $boot[38] = 0x29; Set-Le $boot 39 $serial 4
            [Array]::Copy([Text.Encoding]::ASCII.GetBytes("NO NAME    FAT16   "), 0, $boot, 43, 19)
            $boot[510] = 0x55; $boot[511] = 0xAA
            & $put $base $boot
            $table = New-Object byte[] ($fat * 512)
            [Array]::Copy([byte[]](0xF8, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF), $table, 6)
            for ($i = 0; $i -lt $fats; $i++) { & $put ($base + $reserved + $i * $fat) $table }
            $rootSector = $base + $reserved + $fats * $fat
            $entryBytes = New-Object byte[] 32
            [Array]::Copy([Text.Encoding]::ASCII.GetBytes($name), 0, $entryBytes, 0, 11)
            $entryBytes[11] = 0x20; Set-Le $entryBytes 22 0x6000 2; Set-Le $entryBytes 24 0x5552 2
            Set-Le $entryBytes 26 2 2; Set-Le $entryBytes 28 $text.Length 4
            & $put $rootSector $entryBytes
            & $put ($rootSector + 32) ([Text.Encoding]::ASCII.GetBytes($text))
        }
        $mbr = New-Object byte[] 512
        & $entry $mbr 0x1BE 0x80 0x06 $spt (120 * $cylinder - $spt)
        & $entry $mbr 0x1CE 0x00 0x05 (120 * $cylinder) (80 * $cylinder)
        $mbr[510] = 0x55; $mbr[511] = 0xAA
        & $put 0 $mbr
        $ebr = New-Object byte[] 512
        & $entry $ebr 0x1BE 0x00 0x06 $spt (80 * $cylinder - $spt)
        $ebr[510] = 0x55; $ebr[511] = 0xAA
        & $put (120 * $cylinder) $ebr
        & $volume $spt (120 * $cylinder - $spt) 8 2 "HELLO   TXT" "HELLO FROM 8 RESERVED SECTORS`r`n" 0x11112222 "MSDOS5.0"
        & $volume (120 * $cylinder + $spt) (80 * $cylinder - $spt) 4 1 "WORLD   TXT" "WORLD FROM 1 FAT, 4 RESERVED`r`n" 0x33334444 "mkfs.fat"
    } finally {
        $stream.Close()
    }
}

# DOS asks for the date and time when a disk has no AUTOEXEC.BAT.
$dateAndTime = @("--expect", "new date", "--key", "enter", "--expect", "new time", "--key", "enter")

$tests = [ordered]@{
    "floppy-360" = {
        Invoke-Boot "floppy-360" (@("-a", $floppy360, "--snapshot") + $dateAndTime + @(
            "--expect", "A>", "--line", "ver", "--expect", "Version 4.0z",
            "--expect", "A>", "--line", "chkdsk", "--expect", "bytes available on disk",
            "--expect", "A>"))
    }
    "floppy-1440" = {
        Invoke-Boot "floppy-1440" (@("-a", $floppy1440, "--snapshot") + $dateAndTime + @(
            "--expect", "A>", "--line", "mem", "--expect", "largest executable program size",
            "--expect", "A>", "--line", "dir /w", "--expect", "bytes free", "--expect", "A>"))
    }
    "hard-disk-chs" = {
        # Four drives reached by cylinder, head and sector alone: no INT 13h
        # extensions. The last EBR links back to the first, as a damaged chain
        # can, and the drives do not get a second set of letters from it.
        $image = New-HardDisk "chs" @("-hd", "100", "-p", "32")
        $chain = @(Get-EbrChain $image)
        Edit-Sector $image $chain[-1] { param($b) $b[0x1D2] = 0x05; Set-Le $b 0x1D6 0 4; Set-Le $b 0x1DA 1008 4 }
        Invoke-Boot "hard-disk-chs" @("-c", $image, "--no-lba",
            "--expect", "Version 4.0z", "--expect", "C:\>", "--line", "dir f:", "--expect", "DRIVE F",
            "--expect", "C:\>", "--line", "dir g:", "--expect", "Invalid drive specification",
            "--expect", "C:\>", "--line", "chkdsk c:", "--expect", "bytes available on disk", "--expect", "C:\>")
        Remove-Item $image
    }
    "chs-256-heads" = {
        # A BIOS that reports 256 heads (DH=FFh), which MS-DOS 4.00 took for
        # none: C: boots by CHS alone, reading across tracks head by head.
        # dimg stops at 255 heads, but DOS finds the partitions by their LBA
        # fields, so only C:'s boot sector has to be told.
        $image = New-HardDisk "h256" @("-hd", "600", "-heads", "255", "-p", "300")
        Edit-Sector $image 63 { param($b) Set-Le $b 26 256 2 }
        Invoke-Boot "chs-256-heads" @("-c", $image, "--no-lba", "--chs", "256,63",
            "--expect", "Version 4.0z", "--expect", "C:\>", "--line", "chkdsk c:", "--expect", "bytes available on disk",
            "--expect", "C:\>", "--line", "dir d:", "--expect", "DRIVE D", "--expect", "C:\>")
        Remove-Item $image
    }
    "hard-disk-lba" = {
        # 24 drives, C: to Z:, on a 49 GB disk: everything past 8 GB by LBA.
        # The EBRs are linked with type 0Fh, as other partitioners write them
        # on an LBA disk, rather than dimg's 05h.
        $image = New-HardDisk "lba" @("-hd", "50000", "-p", "2047", "-lba")
        foreach ($ebr in @(Get-EbrChain $image)) {
            Edit-Sector $image $ebr { param($b) if ($b[0x1D2] -eq 0x05) { $b[0x1D2] = 0x0F } }
        }
        Invoke-Boot "hard-disk-lba" @("-c", $image,
            "--expect", "Version 4.0z", "--expect", "C:\>", "--line", "dir z:", "--expect", "DRIVE Z",
            "--expect", "C:\>", "--line", "chkdsk z:", "--expect", "bytes available on disk", "--expect", "C:\>")
        Remove-Item $image
    }
    "fdisk-format" = {
        # FDISK and FORMAT /S on a blank disk, then boot from it.
        $floppy = Copy-Floppy
        $disk = Join-Path $work "blank.img"
        $stream = [IO.File]::Create($disk); $stream.SetLength(406L * 16 * 63 * 512); $stream.Close()
        Invoke-Boot "fdisk-format" (@("-a", $floppy, "-c", $disk) + $dateAndTime + @(
            "--expect", "A>", "--line", "fdisk 1 /pri:60 /ext:140",
            "--expect", "A>", "--line", "fdisk 1 /log:70",
            "--expect", "A>", "--line", "fdisk 1 /log:70",
            "--expect", "A>", "--reboot") + $dateAndTime + @(
            "--expect", "A>", "--line", "format c: /s /v:fdisked", "--expect", "(Y/N)?", "--line", "y",
            "--expect", "System transferred", "--expect", "A>",
            "--line", "format d: /v:data", "--expect", "(Y/N)?", "--line", "y",
            "--expect", "Format complete", "--expect", "A>"))
        $tool = Invoke-LibdosTool $dimg @("-dir", $disk)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $listing = $tool.Output -join "`n"
        foreach ($want in "Volume C: FDISKED, FAT16", "\IO.SYS", "\COMMAND.COM", "Volume D: DATA, FAT16") {
            if (-not $listing.Contains($want)) { throw "dimg -dir does not show '$want':`n$listing" }
        }
        Invoke-Boot "fdisk-format-boot" (@("-c", $disk) + $dateAndTime + @(
            "--expect", "C>", "--line", "dir", "--expect", "bytes free", "--expect", "C>"))
        Remove-Item $disk, $floppy
    }
    "odd-fat" = {
        # Reading and writing volumes with 8 reserved sectors and with a single FAT.
        $floppy = Copy-Floppy
        $disk = Join-Path $work "odd.img"
        New-OddFatDisk $disk
        Invoke-Boot "odd-fat" (@("-a", $floppy, "-c", $disk) + $dateAndTime + @(
            "--expect", "A>", "--line", "type c:\hello.txt", "--expect", "HELLO FROM 8 RESERVED SECTORS",
            "--expect", "A>", "--line", "type d:\world.txt", "--expect", "WORLD FROM 1 FAT, 4 RESERVED",
            "--expect", "A>", "--line", "copy c:\hello.txt d:\copy.txt", "--expect", "1 File(s) copied",
            "--expect", "A>", "--line", "chkdsk d:", "--expect", "bytes available on disk", "--expect", "A>"))
        $copy = Join-Path $work "copy.txt"
        $tool = Invoke-LibdosTool $dimg @("-extract", $disk, "D:\COPY.TXT", $copy)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        if ((Get-Content $copy -Raw) -ne "HELLO FROM 8 RESERVED SECTORS`r`n") {
            throw "D:\COPY.TXT did not come back from the one-FAT volume as written"
        }
        # OS/2 1.x names a volume it formats "IBM 10.0", which MS-DOS 4.00 took
        # for an old DOS whose BPB is not to be trusted, so it guessed C:'s
        # layout from its size - one reserved sector - and found no HELLO.TXT.
        Edit-Sector $disk 63 { param($b) [Array]::Copy([Text.Encoding]::ASCII.GetBytes("IBM 10.0"), 0, $b, 3, 8) }
        Invoke-Boot "odd-fat-os2" (@("-a", $floppy, "-c", $disk, "--snapshot") + $dateAndTime + @(
            "--expect", "A>", "--line", "type c:\hello.txt", "--expect", "HELLO FROM 8 RESERVED SECTORS", "--expect", "A>"))
        Remove-Item $disk, $floppy, $copy
    }
    "diskinfo" = {
        # DISKINFO from the 360 KB floppy, asking a 49 GB disk's BIOS with the
        # extensions and then without them, as a CHS-only XT-IDE BIOS would.
        $image = New-HardDisk "diskinfo" @("-hd", "50000", "-p", "2047", "-lba")
        Invoke-Boot "diskinfo-lba" (@("-a", $floppy360, "-c", $image, "--snapshot") + $dateAndTime + @(
            "--expect", "A>", "--line", "diskinfo", "--expect", "LBA:  yes", "--expect", "Size: 49999 MB",
            "--expect", "A>"))
        Invoke-Boot "diskinfo-chs" (@("-a", $floppy360, "-c", $image, "--snapshot", "--no-lba", "--chs", "16,63") +
            $dateAndTime + @("--expect", "A>", "--line", "diskinfo", "--expect", "63 sectors per track: 504 MB",
            "--expect", "LBA:  no", "--expect", "A>"))
        Remove-Item $image
    }
    "fixes" = {
        # The bug fixes a program can see. TESTFIX (tests\testfix.c, compiled
        # here by libdos's C compiler) provokes each through INT 21h, with C: a
        # 2 GB volume, among them FCB I/O there, which needed SHARE in MS-DOS
        # 4.00: SHARE.EXE is on the floppy, but nothing loads it until the
        # SHARE line, so it would say "already installed" had IO.SYS loaded it.
        # CHKDSK then finds C: as TESTFIX left it, and DEBUG sends SHARE an
        # INT 2Fh call it does not know, which used to hang the machine. Then
        # it asks INT 2Fh whether MSCDEX is there, as programs do, which
        # GRAPHICS answered, as its multiplex number was MSCDEX's 15h:
        # Microsoft's patch PD0255 moved it to ACh.
        $testfix = Join-Path $work "TESTFIX.COM"
        $tool = Invoke-LibdosTool $demu @("--cc", (Join-Path $PSScriptRoot "tests\testfix.c"), "-o", $testfix)
        if ($tool.ExitCode -ne 0) { throw "tests\testfix.c does not compile: $($tool.Output -join "`n")" }
        $floppy = Join-Path $work "testfix.img"
        $files = @("-f", $testfix)
        foreach ($f in "share.exe", "debug.com", "chkdsk.com", "graphics.com", "graphics.pro") {
            $files += @("-f", (Join-Path $bin $f))
        }
        $tool = Invoke-LibdosTool $dimg (@("-o", $floppy, "-b", $bin, "-s", "1440") + $files)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $disk = New-HardDisk "fixes" @("-hd", "2100", "-p", "2047", "-nosys")
        Invoke-Boot "fixes" (@("-a", $floppy, "-c", $disk) + $dateAndTime + @(
            "--expect", "A>", "--line", "testfix", "--expect", "TESTFIX:", "--expect", " passed, 0 failed", "--expect", "A>",
            "--line", "chkdsk c:", "--expect", "bytes available on disk", "--expect", "A>",
            "--line", "share", "--expect", "A>", "--line", "graphics", "--expect", "A>",
            "--line", "debug", "--expect", "-", "--line", "a 100", "--line", "mov ax,1001", "--line", "int 2f",
            "--line", "mov ax,1500", "--line", "xor bx,bx", "--line", "int 2f", "--line", "mov cx,ax",
            "--line", "mov ax,ac00", "--line", "int 2f", "--line", "int 3", "--key", "enter",
            "--line", "g=100", "--expect", "AX=FFFF  BX=0000  CX=1500", "--line", "q", "--expect", "A>"))
        $log = [IO.File]::ReadAllText((Join-Path $work "fixes.log"))
        foreach ($text in "already installed", "lost allocation units", "Errors found") {
            if ($log.Contains($text)) { throw "fixes.log says '$text'" }
        }
        Remove-Item $disk, $floppy, $testfix
    }
    "fat16-scans" = {
        # Counting the free clusters of a 2 GB drive, and finding a free one to
        # write to, look through each FAT sector once instead of unpacking each
        # cluster's entry: the first DIR took 11.5 emulated seconds and the
        # first write after start-up 8, and now each must take under 3. BIG.DAT
        # holds clusters 2 to 45001 but 40000, so DIR and CHKDSK must count the
        # rest as free, a one-cluster write must get cluster 40000 and a
        # two-cluster copy 45002 and 45003.
        $floppy = Copy-Floppy
        $disk = Join-Path $work "scans.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $disk, "-b", $bin, "-l", "DOS4Z", "-hd", "2100", "-p", "2047", "-nosys")
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $v = Get-Fat16 $disk
        $used = @(2..45001 | Where-Object { $_ -ne 40000 })
        Add-File16 $v "BIG     DAT" $used ([long]$used.Count * $v.ClusterBytes)
        Save-Fat16 $disk $v
        Invoke-Boot "fat16-scans" (@("-a", $floppy, "-c", $disk) + $dateAndTime + @("--expect", "A>",
            "--line", "dir c:", "--timeout", "3", "--expect", "bytes free", "--timeout", "120", "--expect", "A>",
            "--line", "echo hello>c:\new.txt", "--timeout", "3", "--expect", "A>", "--timeout", "120",
            "--line", "copy a:\fdisk.exe c:\two.exe", "--expect", "1 File(s) copied", "--expect", "A>",
            "--line", "dir c:", "--expect", "bytes free", "--expect", "A>",
            "--line", "chkdsk c:", "--expect", "available allocation units", "--expect", "A>"))
        $log = [IO.File]::ReadAllText((Join-Path $work "fat16-scans.log"))
        $free = [long][regex]::Match($log, '(\d+) total allocation units').Groups[1].Value - $used.Count
        foreach ($text in " $($free * $v.ClusterBytes) bytes free", " $(($free - 3) * $v.ClusterBytes) bytes free",
                          " $($free - 3) available allocation units") {
            if (-not $log.Contains($text)) { throw "fat16-scans.log does not say '$($text.Trim())'" }
        }
        foreach ($text in "Errors found", "lost allocation") {
            if ($log.Contains($text)) { throw "fat16-scans.log says '$text'" }
        }
        $v = Get-Fat16 $disk
        $entry = { param([int]$cluster) [BitConverter]::ToUInt16($v.Table, $cluster * 2) }
        $got = "NEW.TXT at {0}, TWO.EXE at {1} -> {2} -> {3:X}" -f (Get-FirstCluster $v "NEW     TXT"),
            (Get-FirstCluster $v "TWO     EXE"), (& $entry 45002), (& $entry 45003)
        if ($got -ne "NEW.TXT at 40000, TWO.EXE at 45002 -> 45003 -> FFFF") { throw "the writes got $got" }
        Remove-Item $disk, $floppy
    }
    "big-fat" = {
        # FDISK /PRI:512 gives C: more than 65,278 clusters, and so a FAT of 256
        # sectors. CHKDSK /F wrote each FAT sector it changed once for each of
        # 258 FATs rather than 2 - over the root directory and the first 32 MB
        # of files - having counted the FATs in CX with whatever was in CH
        # (MS-DOS 6.22 put it right). RECOVER wrote the FAT 128 sectors at a
        # time, which moved the registers it then wrote the second FAT from, so
        # that got the first FAT's second half. Cluster 3000 is lost here, and
        # the 32 MB past KEEP.TXT's cluster are filled with K: once CHKDSK /F
        # has freed the cluster and RECOVER has read KEEP.TXT back, the FATs
        # must be the same and the 32 MB as they were.
        $keep = Join-Path $work "KEEP.TXT"
        $text = ("KEEP ME " * 40) + "`r`n"
        [IO.File]::WriteAllText($keep, $text)
        $disk = Join-Path $work "bigfat.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $disk, "-b", $bin, "-l", "BIGFAT", "-hd", "600", "-heads", "16",
            "-p", "512", "-nosys", "-f", $keep)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $v = Get-Fat16 $disk
        if ($v.Size -ne 256) { throw "C: has a FAT of $($v.Size) sectors, not 256" }
        Set-Le $v.Table (3000 * 2) 0xFFFF 2
        Save-Fat16 $disk $v
        $from = $v.Data + $v.ClusterBytes / 512
        $count = $v.Fat + 258 * $v.Size - $from
        $stream = [IO.File]::Open($disk, 'Open', 'ReadWrite')
        try {
            $fill = [Text.Encoding]::ASCII.GetBytes("K" * 1MB)
            $stream.Position = $from * 512
            for ($left = $count * 512; $left -gt 0; $left -= $fill.Length) {
                $stream.Write($fill, 0, [math]::Min($left, $fill.Length))
            }
        } finally {
            $stream.Close()
        }
        $hash = Get-SectorHash $disk $from $count
        $floppy = Copy-Floppy
        Invoke-Boot "big-fat" (@("-a", $floppy, "-c", $disk) + $dateAndTime + @("--expect", "A>",
            "--line", "chkdsk c: /f", "--expect", "(Y/N)?", "--line", "n", "--expect", "8192 bytes disk space freed",
            "--expect", "A>", "--line", "recover c:keep.txt", "--expect", "recovery", "--key", "enter",
            "--expect", "322 of 322 bytes recovered", "--expect", "A>"))
        $v = Get-Fat16 $disk
        $second = New-Object byte[] $v.Table.Length
        $stream = [IO.File]::OpenRead($disk)
        try {
            $stream.Position = ($v.Fat + $v.Size) * 512
            [void]$stream.Read($second, 0, $second.Length)
        } finally {
            $stream.Close()
        }
        if (-not [Linq.Enumerable]::SequenceEqual([byte[]]$v.Table, [byte[]]$second)) { throw "the FATs differ" }
        if ([BitConverter]::ToUInt16($v.Table, 3000 * 2) -ne 0) { throw "cluster 3000 is still in use" }
        if ((Get-SectorHash $disk $from $count) -ne $hash) { throw "the 32 MB after the FATs changed" }
        $copy = Join-Path $work "keep-copy.txt"
        $tool = Invoke-LibdosTool $dimg @("-extract", $disk, "C:\KEEP.TXT", $copy)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        if ((Get-Content $copy -Raw) -ne $text) { throw "C:\KEEP.TXT is not as it was" }
        Remove-Item $disk, $floppy, $keep, $copy
    }
    "32mb-line" = {
        # Sector 65536 of a volume, 32 MB in, where MS-DOS 4.00 went wrong in
        # three ways that Microsoft's patch PD0255 put right. A directory made
        # in the cluster that spans it was cleared a sector at a time without
        # carrying into the sector number's high word, so its sectors past the
        # line were zeroed 32 MB too low, over the boot sector and the FAT. And
        # a file written up to the line exactly, or from within a sector of it,
        # kept its old size, losing what was written. ONE.DAT and TWO.DAT have
        # every cluster up to 2050 but the one spanning the line, which MD
        # gets; ONE.DAT is 100 bytes over 65535 sectors long, and TWO.DAT is
        # 65535 sectors, which SECTOR.BIN brings to the line.
        $disk = Join-Path $work "line.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $disk, "-b", $bin, "-l", "LINE32", "-hd", "2100", "-p", "2047", "-nosys")
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $v = Get-Fat16 $disk
        $before = 65536 - ($v.Data - $v.Start)
        $perCluster = $v.ClusterBytes / 512
        if ($before % $perCluster -eq 0) { throw "no cluster of C: spans sector 65536" }
        $spanning = 2 + [math]::Floor($before / $perCluster)
        Add-File16 $v "ONE     DAT" (@(2..($spanning - 1)) + @(($spanning + 1)..1026)) 33554020
        Add-File16 $v "TWO     DAT" @(1027..2050) 33553920
        Save-Fat16 $disk $v
        $sector = Join-Path $work "SECTOR.BIN"
        $pattern = [byte[]](0..511 | ForEach-Object { 0x41 + $_ % 26 })
        [IO.File]::WriteAllBytes($sector, $pattern)
        $floppy = Join-Path $work "line-a.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $floppy, "-b", $bin, "-s", "1440", "-f", $sector,
            "-f", (Join-Path $bin "chkdsk.com"))
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        Invoke-Boot "32mb-line" (@("-a", $floppy, "-c", $disk) + $dateAndTime + @("--expect", "A>",
            "--line", "md c:\new", "--expect", "A>",
            "--line", "echo 0123456789>>c:\one.dat", "--expect", "A>",
            "--line", "type sector.bin>>c:\two.dat", "--expect", "A>",
            "--line", "chkdsk c:", "--expect", "bytes available on disk", "--expect", "A>"))
        $log = [IO.File]::ReadAllText((Join-Path $work "32mb-line.log"))
        foreach ($text in "Errors found", "lost allocation", "Abort, Retry") {
            if ($log.Contains($text)) { throw "32mb-line.log says '$text'" }
        }
        $at = Get-FirstCluster (Get-Fat16 $disk) "NEW        "
        if ($at -ne $spanning) { throw "C:\NEW got cluster $at, not $spanning, the one spanning the line" }
        $ends = @{ "ONE.DAT" = @(33554032, [Text.Encoding]::ASCII.GetBytes("0123456789`r`n")); "TWO.DAT" = @(33554432, $pattern) }
        foreach ($name in $ends.Keys) {
            $copy = Join-Path $work $name
            $tool = Invoke-LibdosTool $dimg @("-extract", $disk, "C:\$name", $copy)
            if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
            $bytes = [IO.File]::ReadAllBytes($copy)
            $size, $end = $ends[$name]
            $tail = [byte[]]$bytes[($bytes.Length - $end.Length)..($bytes.Length - 1)]
            if ($bytes.Length -ne $size -or -not [Linq.Enumerable]::SequenceEqual($tail, [byte[]]$end)) {
                throw "C:\$name is $($bytes.Length) bytes, not $size ending in what was added"
            }
            Remove-Item $copy
        }
        Remove-Item $disk, $floppy, $sector
    }
    "look-ahead" = {
        # BUFFERS=20,8 reads 8 sectors ahead for a file read a little at a
        # time, but past the first 32 MB of a volume MS-DOS 4.00 noted where
        # they came from with the wrong high word, never found them again, and
        # read each sector from the disk by itself (fixed in MS-DOS 4.01).
        # READ64.COM reads 512 sectors of BIG.DAT from 34 MB in, 64 bytes at a
        # time, which must take the BIOS 64 to 99 reads, not 512.
        $config = Join-Path $work "CONFIG.SYS"
        [IO.File]::WriteAllText($config, "BUFFERS=20,8`r`n")
        $read64 = New-Read64Com
        $floppy = Join-Path $work "ahead-a.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $floppy, "-b", $bin, "-s", "1440", "-f", $config, "-f", $read64)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $disk = Join-Path $work "ahead.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $disk, "-b", $bin, "-l", "DOS4Z", "-hd", "2100", "-p", "2047", "-nosys")
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $v = Get-Fat16 $disk
        Add-File16 $v "BIG     DAT" @(2..1201) (1200L * $v.ClusterBytes)
        Save-Fat16 $disk $v
        $reads = {
            param([string]$Command)
            $tool = Invoke-LibdosTool $demu (@("--boot", "-a", $floppy, "-c", $disk, "--snapshot", "--trace") +
                $dateAndTime + @("--expect", "A>", "--line", $Command, "--expect", "A>"))
            if ($tool.ExitCode -ne 0) {
                throw "demu --boot exited $($tool.ExitCode) running $Command`n$($tool.Output -join "`n")"
            }
            @($tool.Output | Where-Object { $_ -match '^INT 13h AX=(02|42)' }).Count
        }
        $count = (& $reads "read64") - (& $reads "rem")
        if ($count -lt 64 -or $count -gt 99) { throw "READ64 took $count BIOS reads" }
        Remove-Item $disk, $floppy, $config, $read64
    }
    "small-memory" = {
        # An IBM PC with 128 KB: DOS starts, MEM and CHKDSK run, and a program
        # can still have 64 KB. It needs a demu with --mem, which libdos 1.1.1's
        # has not; with that one the test is skipped.
        # demu --help exits non-zero, as a usage message does; only its text matters.
        $help = (Invoke-LibdosTool $demu @("--help")).Output -join "`n"
        if (-not $help.Contains("--mem")) { return "skipped: this demu has no --mem" }
        Invoke-Boot "small-memory" (@("-a", $floppy1440, "--snapshot", "--mem", "128") + $dateAndTime + @(
            "--expect", "A>", "--line", "mem", "--expect", "largest executable program size", "--expect", "A>",
            "--line", "chkdsk", "--expect", "bytes free", "--expect", "A>"))
        $log = [IO.File]::ReadAllText((Join-Path $work "small-memory.log"))
        $largest = [long][regex]::Match($log, '(\d+) largest executable program size').Groups[1].Value
        if ($largest -lt 65536) { throw "MEM leaves $largest bytes for a program in 128 KB" }
    }
    "dates" = {
        # Two-digit years: 80 to 99 are 1980 to 1999, 00 to 79 are 2000 to
        # 2079, in DATE and in the commands that read a date with the same
        # parser, such as XCOPY /D. MS-DOS 4.00 took 26 for 1926, which it
        # cannot hold, and asked for the date again.
        $floppy = Copy-Floppy
        $date = {
            param([string]$Typed, [string]$Shown)
            @("--line", "date $Typed", "--expect", "A>",
              "--line", "date", "--expect", "Current date is $Shown", "--key", "enter", "--expect", "A>")
        }
        Invoke-Boot "dates" (@("-a", $floppy) + $dateAndTime + @("--expect", "A>") +
            (& $date "12-13-26" "Sun 12-13-2026") + @(
            "--line", "echo y2k>new.txt", "--expect", "A>",
            "--line", "dir new.txt", "--expect", "12-13-26", "--expect", "A>",
            "--line", "md out", "--expect", "A>",
            "--line", "xcopy new.txt out /d:12-14-26", "--expect", "0 File(s) copied", "--expect", "A>",
            "--line", "xcopy new.txt out /d:12-13-26", "--expect", "1 File(s) copied", "--expect", "A>") +
            (& $date "6-15-99" "Tue 06-15-1999") + (& $date "2-29-00" "Tue 02-29-2000") +
            (& $date "12-31-79" "Sun 12-31-2079") + (& $date "1-1-80" "Tue 01-01-1980"))
        if ([IO.File]::ReadAllText((Join-Path $work "dates.log")).Contains("Invalid date")) {
            throw "dates.log says 'Invalid date'"
        }
        Remove-Item $floppy
    }
    "boot-keys" = {
        # F5 and F8 as DOS starts, as in MS-DOS 6. Without them CONFIG.SYS and
        # AUTOEXEC.BAT run as usual: ANSI.SYS is loaded, and the SHELL= line,
        # whose 90 characters of parameters overran a 32-byte buffer in SYSINIT
        # before - COMMAND.COM said "Too many parameters", lost /P and /E, and
        # the 5150 got an AT's STACKS - starts COMMAND.COM with /P. F8 asks about
        # each command - FILES and BUFFERS yes, DEVICE=ANSI.SYS no, SHELL yes -
        # and then about AUTOEXEC.BAT, no, which gives COMMAND.COM /D: no
        # AUTOEXEC.BAT and no date and time. F5 skips both files. Esc at the
        # first question carries everything out without asking more, and F5 at
        # the second skips the rest.
        $config = Join-Path $work "CONFIG.SYS"
        $wide = " " * 40
        # INSTALL='s 130 characters of parameters overran its 80-byte buffer
        # into the EXEC block, and TAIL.COM got rubbish for a command line. Now
        # it gets a space, the first 123 characters and the CR that ends a
        # command line. A line that ends in LF alone lost its last character
        # and the CR before; the second INSTALL= line is one.
        $digits = "0123456789" * 13
        [IO.File]::WriteAllText($config, "FILES=20`r`nDEVICE=ANSI.SYS`r`nREM nothing to ask about`r`n" +
            "BUFFERS=10`r`nSHELL=A:\COMMAND.COM A:\$wide/E:512$wide/P`r`nINSTALL=A:\TAIL.COM $digits`r`n" +
            "INSTALL=A:\TAIL.COM SHORT`n")
        $autoexec = Join-Path $work "AUTOEXEC.BAT"
        [IO.File]::WriteAllText($autoexec, "@ECHO OFF`r`nECHO AUTOEXEC RAN`r`n")
        $tail = New-TailCom
        $floppy = Join-Path $work "keys.img"
        $files = @("-f", $config, "-f", $autoexec, "-f", $tail)
        foreach ($f in "ansi.sys", "mem.exe") { $files += @("-f", (Join-Path $bin $f)) }
        $tool = Invoke-LibdosTool $dimg (@("-o", $floppy, "-b", $bin, "-s", "1440") + $files)
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $ask = { param([string]$Line, [string[]]$Answer) @("--expect", "$Line [Y,N]?") + $Answer }
        $check = @("--expect", "A>", "--line", "mem /debug", "--expect", "largest executable", "--expect", "A>")
        $boots = [ordered]@{
            "plain" = @("--expect", "AUTOEXEC RAN") + $check + @("--line", "exit", "--expect", "A>")
            "f8" = @("--key", "f8", "--expect", "confirm each CONFIG.SYS command") +
                (& $ask "FILES=20" "--type", "y") + (& $ask "DEVICE=ANSI.SYS" "--type", "n") +
                (& $ask "BUFFERS=10" "--type", "y") + (& $ask "/P" "--type", "y") + (& $ask "56789" "--type", "y") +
                (& $ask "SHORT" "--type", "y") + (& $ask "Process AUTOEXEC.BAT" "--type", "n") + $check
            "f5" = @("--key", "f5", "--expect", "bypassing your CONFIG.SYS and AUTOEXEC.BAT") + $check
            "f8-esc" = @("--key", "f8") + (& $ask "FILES=20" "--key", "esc") + @("--expect", "AUTOEXEC RAN") + $check
            "f8-f5" = @("--key", "f8") + (& $ask "FILES=20" "--type", "y") + (& $ask "DEVICE=ANSI.SYS" "--key", "f5") + $check
        }
        # Whether ANSI.SYS, AUTOEXEC.BAT and both INSTALL= lines ran
        $expected = [ordered]@{ "plain" = "yes yes yes"; "f8" = "no no yes"; "f5" = "no no no"; "f8-esc" = "yes yes yes"
            "f8-f5" = "no no no" }
        $tailShown = "[ " + ("0123456789" * 12) + "012].[ SHORT]."
        foreach ($boot in $boots.Keys) {
            Invoke-Boot "boot-keys-$boot" (@("-a", $floppy, "--snapshot") + $boots[$boot])
            $log = [IO.File]::ReadAllText((Join-Path $work "boot-keys-$boot.log"))
            $ran = (($log -match 'ANSI\s+[0-9A-F]{6}\s+DEVICE='), $log.Contains("AUTOEXEC RAN"), $log.Contains($tailShown) |
                ForEach-Object { if ($_) { "yes" } else { "no" } }) -join " "
            if ($ran -ne $expected[$boot]) {
                throw "boot-keys-$boot.log: ANSI.SYS, AUTOEXEC.BAT and TAIL.COM ran: $ran, not $($expected[$boot])"
            }
            foreach ($text in "Enter new date", "Bad command", "Unrecognized command", "Error in CONFIG.SYS",
                              "Too many parameters", "STACKS=") {
                if ($log.Contains($text)) { throw "boot-keys-$boot.log says '$text'" }
            }
        }
        Remove-Item $floppy, $config, $autoexec, $tail
    }
    "history" = {
        # COMMAND.COM's line editor and history. demu presses the keys it has
        # names for, and KEYS.COM the others. Each line run is VER unless an
        # edit went wrong, so the log must show "Version 4.0z" once for each
        # step that expects it and never "Bad command or file name". Between
        # them: DEBUG overwrites the transient, which COMMAND loads again from
        # the floppy, and a second COMMAND reads its commands from CMDS.TXT.
        # Last, twelve 24-character REM lines fill the history's 256 bytes, so
        # Up cannot reach a VER line any more.
        $keys = New-KeysCom
        $commands = Join-Path $work "CMDS.TXT"
        [IO.File]::WriteAllText($commands, "ver`r`nexit`r`n")
        $floppy = Join-Path $work "history.img"
        $tool = Invoke-LibdosTool $dimg @("-o", $floppy, "-b", $bin, "-s", "1440", "-f", $keys, "-f", $commands,
            "-f", (Join-Path $bin "debug.com"))
        if ($tool.ExitCode -ne 0) { throw "dimg failed: $($tool.Output -join "`n")" }
        $ver = @("--expect", "Version 4.0z", "--expect", "A>")
        $vol = @("--expect", "Volume in drive A", "--expect", "A>")
        $steps = @("-a", $floppy) + $dateAndTime + @("--expect", "A>",
            "--line", "ver") + $ver + @("--line", "vol") + $vol + @(
            "--key", "up", "--key", "up", "--key", "enter") + $ver + @(
            "--key", "up", "--key", "up", "--key", "up", "--key", "down", "--key", "down", "--key", "enter") + $ver + @(
            "--key", "up", "--key", "down", "--line", "ver") + $ver + @(
            "--type", "verx", "--key", "backspace", "--key", "enter") + $ver + @(
            "--type", "vxr", "--key", "left", "--key", "left", "--type", "e", "--key", "enter") + $ver + @(
            "--type", "garbage", "--key", "esc", "--line", "ver") + $ver + @(
            "--key", "f3", "--key", "enter") + $ver + @(
            "--type", "v", "--key", "f1", "--key", "right", "--key", "enter") + $ver + @(
            "--line", "keys xver~G~S^M") + $ver + @(
            "--line", "keys vr~K~Re^M") + $ver + @(
            "--line", "keys ve~G~Or^M") + $ver + @(
            "--type", "vol", "--key", "tab", "--line", "a:") + $vol + @(
            "--line", "keys garbage^C", "--expect", "keys garbage^C", "--expect", "garbage^C", "--expect", "A>",
            "--line", "ver") + $ver + @(
            "--line", "vol") + $vol + @("--line", "vol") + $vol + @(
            "--key", "up", "--key", "up", "--key", "enter") + $ver + @(
            "--line", "debug", "--expect", "-", "--line", "f 9000:0 ffff 0", "--expect", "-", "--line", "q",
            "--expect", "A>", "--key", "up", "--key", "up", "--key", "enter") + $ver + @(
            "--line", "command < cmds.txt", "--expect", "Version 4.0z") + $ver
        for ($i = 10; $i -lt 22; $i++) { $steps += @("--line", "rem $i abcdefghijklmnopq", "--expect", "A>") }
        for ($i = 0; $i -lt 12; $i++) { $steps += @("--key", "up") }
        $steps += @("--key", "enter", "--expect", "A>", "--line", "vol") + $vol
        Invoke-Boot "history" $steps
        $log = [IO.File]::ReadAllText((Join-Path $work "history.log"))
        if ($log.Contains("Bad command or file name")) { throw "history.log says 'Bad command or file name'" }
        $expected = @($steps | Where-Object { $_ -eq "Version 4.0z" }).Count + 1
        $count = ([regex]::Matches($log, "Version 4\.0z")).Count
        if ($count -ne $expected) { throw "history.log says 'Version 4.0z' $count times, not $expected" }
        Remove-Item $floppy, $keys, $commands
    }
}

$failed = @()
foreach ($name in $tests.Keys) {
    if ($Only.Count -gt 0 -and $Only -notcontains $name) { continue }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    try {
        $skipped = @(@(& $tests[$name]) | Where-Object { "$_" -like "skipped: *" })
        if ($skipped.Count -gt 0) {
            Write-Host ("  SKIP  {0,-14} {1}" -f $name, "$($skipped[0])".Substring(9)) -ForegroundColor Yellow
        } else {
            Write-Host ("  PASS  {0,-14} {1,5:N1} s" -f $name, $timer.Elapsed.TotalSeconds) -ForegroundColor Green
        }
    } catch {
        Write-Host ("  FAIL  {0,-14} {1}" -f $name, $_.Exception.Message) -ForegroundColor Red
        $failed += $name
    }
}
if ($failed.Count -gt 0) {
    Write-Host "$($failed.Count) test(s) failed: $($failed -join ', ') - the console logs are in $work" -ForegroundColor Red
    exit 1
}
Write-Host "All boot tests passed" -ForegroundColor Green
