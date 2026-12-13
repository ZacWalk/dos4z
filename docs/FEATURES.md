# Features and fixes

MS-DOS 4.0z retains the original MS-DOS 4.00 toolchain and 8088 compatibility while adding
the features below. See the [README](../README.md) for building and the
[test reference](LARGE-DISKS.md#testing-with-demu---boot) for automated regression coverage.

## Large disks

IO.SYS uses the INT 13h extensions (LBA) when the BIOS provides them, finds logical drives
from the LBA fields of the partition tables, and accepts partition types 0Eh/0Fh. Each drive
is FAT16 and at most 2 GB, and a disk can have up to 24 drives (C: to Z:), so DOS can use
about 48 GB of a disk. FDISK and FORMAT handle partitions up to 2 GB; FDISK sees only the
first ~8 GB of a disk, and `dimg` sets up bigger CompactFlash cards on a PC. The new
`DISKINFO` command shows what a card's BIOS offers. See
[Large disk support](LARGE-DISKS.md) for card sizes, setup and IBM PC 5150 / XT-IDE notes.

DOS does not need SHARE.EXE for drives over 32 MB. MS-DOS 4.00 loaded it at startup whenever
it found one, at a cost of 6 KB of memory, because programs using FCBs could not otherwise
use such a drive. 4.0z keeps enough of the directory sector number in the FCB for the 2 GB
of a FAT16 drive. SHARE.EXE remains available for file sharing and locking; see
[FCBs without SHARE](LARGE-DISKS.md#fcbs-without-share) for its `FCBS=` limit.

DOS counts FAT16 free space and looks for free clusters a FAT sector at a time rather than
a cluster at a time. On a 2 GB drive the first DIR after startup took 12 seconds of an emulated
4.77 MHz 8088's time, and the first write up to 8 more; each now takes under a second, besides
reading the FAT from disk. CHKDSK takes 7 seconds instead of 20. See
[Counting free space](LARGE-DISKS.md#counting-free-space) for the measurements and limits.

## F5 and F8 at startup

As in MS-DOS 6, a key pressed as DOS starts changes how it starts, handy when a driver stops a
machine without a floppy drive from starting. Press it after the startup beep, before
CONFIG.SYS is read; holding it down works too.

| Key | Does |
|-----|------|
| F5 | Skips CONFIG.SYS and AUTOEXEC.BAT |
| F8 | Shows each CONFIG.SYS command and asks whether to carry it out, then whether to run AUTOEXEC.BAT. At a question Y or Enter means yes, N no, Esc yes to the rest and F5 no to the rest |

AUTOEXEC.BAT is skipped by starting COMMAND.COM with `/D`, which also suppresses the date
and time prompts.

## Command history

COMMAND.COM's prompt has a line editor with a history of the commands typed at it:

| Key | Does |
|-----|------|
| Up, Down | Bring back an earlier or a later command |
| Left, Right | Move the cursor; Right at the end of the line copies a character of the last command, as F1 does |
| Home, End | Go to the start or the end of the line |
| Backspace, Del | Delete the character before or at the cursor |
| Ins | Inserts rather than overwrites, until Enter; the cursor does not change |
| Esc | Clears the line |
| F1, F3 | Copy one, or all the rest, of the last command from the cursor's place on |

The history keeps the last 256 bytes of commands, about 20 of them, skipping empty lines and a
command typed twice in a row. It stays in memory while programs run and costs 256 bytes. Each
copy of COMMAND.COM has its own, so a second one started from a program begins with none.

The editor is in COMMAND.COM's transient part, costing no memory while a program runs, and
handles lines that wrap onto the next row, also in 40 columns. A Tab stays in the line but
takes one column on screen. The editor is used only at the prompt and only when input and
output are the console. With input redirected or after CTTY, and in DATE, TIME, DEBUG, EDLIN
and other programs, lines are read with INT 21h AH=0Ah and DOS's own editor as before.
DOS's F2, F4 and F5 are not available at the prompt.

## Bug fixes

Most of these were found by E. C. Masloch while porting MS-DOS 4 to NASM for
[lDOS](https://hg.pushbx.org/ecm/msdos4/) and are applied here to the original sources. Those
marked PD0255, 4.01 or 6.22 are Microsoft's own, from its patch disk PD0255 for MS-DOS 4.00 and
from MS-DOS 4.01 and 6.22; they were found through hharte's reconstruction of the MS-DOS 4.01
sources and tsupplis's [msdos40-kernel](https://github.com/tsupplis/msdos40-kernel).

| Component | Fix |
|-----------|-----|
| MSDOS.SYS | A write or truncate at a file position beyond cluster 65,535 dropped the high bits of the cluster number and corrupted the file; it now fails with "disk full" |
| MSDOS.SYS | Making a directory in the cluster that spans a drive's 32 MB mark (sector 65,536) zeroed its sectors past the mark 32 MB too low, over the boot sector and the FAT (PD0255) |
| MSDOS.SYS | A file written up to exactly 32 MB, or added to when it ended within the last 512 bytes before 32 MB, kept its old size, and what was written was lost (PD0255) |
| MSDOS.SYS | `BUFFERS=n,m`'s look-ahead did nothing past a drive's first 32 MB, so a file read a little at a time there was read from the disk a sector at a time (4.01) |
| MSDOS.SYS | With buffers in expanded memory (`BUFFERS /X`), a disk error gave the program its expanded memory pages back while DOS still needed its buffer there, so Retry carried on with the wrong pages (4.01) |
| MSDOS.SYS | INT 21h/5D00h (server call) with a function number above 6Ch jumped through a random address |
| MSDOS.SYS | EXEC's environment size check never fired (`DEC` does not set the carry flag) |
| MSDOS.SYS | EXEC could copy a long program name past the 8-byte name field of the memory control block |
| MSDOS.SYS | A search for the volume label could match a character device such as `CON` (fixed the same way in MS-DOS 5) |
| MSDOS.SYS | INT 21h/5F07h and 5F08h (enable/disable drive) and the "invalid drive" error code tested the offset instead of the segment of a drive's DPB pointer, so a DPB at offset 0 looked missing |
| MSDOS.SYS | INT 21h/47h (get current directory) returns `AX=0100h` like later versions |
| IO.SYS | A generic IOCTL with an unsupported minor code (for example 440Dh with `CX=0863h`) crashed the system |
| IO.SYS | Preparing a diskette format stored the new diskette parameter table in the wrong segment when the old table was not in segment 0 |
| IO.SYS | `DEVICE=`, `INSTALL=` or `SHELL=` with no file name stored a carriage return as the name, and with LF-only line endings swallowed the next CONFIG.SYS line |
| IO.SYS | A `SHELL=` line with more than 31 characters of parameters overran a buffer: COMMAND.COM said "Too many parameters" and lost `/P` or `/E`, and an IBM PC got the 3 KB of stacks an AT gets |
| IO.SYS | `INSTALL=` with more than 80 characters of parameters gave the program rubbish for a command line, and with LF-only line endings lost the last character |
| IO.SYS | CHS requests for cylinder 1024 wrapped round to cylinder 0; a BIOS geometry of 256 heads was stored as 0 |
| IO.SYS | Hard disk volumes formatted by another system were trusted only if their boot sector named MS-DOS, PC DOS or OS/2; others such as Linux `mkfs.fat`, Windows 95 and cameras were assumed to have 1 reserved sector and 2 FATs, so reading or writing volumes with another layout used the wrong sectors |
| IO.SYS | A volume formatted by OS/2 1.x, whose boot sector says "IBM 10.0", was taken for one of an early DOS and its layout guessed (4.01) |
| SHARE | INT 2Fh with `AH=10h` and an unknown subfunction hung the machine; it is now passed on |
| COMMAND.COM, XCOPY, BACKUP | A two-digit year meant 19xx, so `DATE 12-13-26` was 1926 and refused; 80-99 are now 1980-1999 and 00-79 2000-2079, as in MS-DOS 5 |
| ATTRIB | Dates in its extended attribute display showed the year 2000 and later as 99 |
| FDISK | Sizes were calculated in 16 bits and went wrong above 4 GB; partitions were not limited to what FAT16 can use; `/PRI`, `/EXT` and `/LOG` rejected sizes above 4000 MB |
| FORMAT | "Divide overflow" on partitions with more than 65,535 tracks or starting more than ~2 GB into the disk |
| FORMAT | A bad sector more than 32 MB into a partition could be taken for one in the system area, making FORMAT call the disk unusable or refuse `/S` (4.01) |
| CHKDSK | `CHKDSK /F` on a drive whose FAT has 256 sectors (over 65,278 clusters, as `FDISK /PRI:512` gives) wrote each FAT sector it changed 258 times, over the root directory and files in the first 32 MB (6.22) |
| RECOVER | On FAT16, an unreadable cluster made it look for the file's FCB inside its FAT copy and write to whatever DOS memory that pointed at. Without SHARE, a file with an unreadable first cluster was left starting at that cluster, now marked bad, because its FCB still held it |
| RECOVER | With a FAT over 128 sectors, the second FAT was written from the second half of the first |
| FASTOPEN | Truncating a file could leave cached the clusters it no longer had (4.01) |
| GRAPHICS | Its INT 2Fh number was MSCDEX's, 15h, so programs looking for CD-ROM drives found GRAPHICS instead; it is ACh (PD0255) |

## Source and build

The build includes the original release libraries (`COMSUBS.LIB`, `MEM.LIB`, `CASSFAR.LIB`,
`SYSMAC.LIB`), printer code pages and `INDEXMAE.SYS`; MEM and SELECT link against the real
libraries, not stubs. SELECT and the message files retain their code page 437 characters,
following [hharte](https://github.com/hharte)'s fix, including repaired TREE and MEM messages.

`make-dos.ps1` reports failed components with a nonzero exit code, writes per-component logs,
and keeps generated binaries and intermediates out of source control. demu and dimg come
from the SHA-256-checked libdos release pinned in that script, or a checkout selected with
`-LibdosPath`. demu applies DOS's 8.3 filename rules and runs the original toolchain, including
ASC2HLP for `SELECT.HLP`; dimg creates floppy and partitioned hard disk images and can list
and extract their files.

The build and test scripts support Windows PowerShell 5.1 and PowerShell 7. Their shared
`libdos-tools.ps1` runner captures native stdout and stderr together and checks exit status,
so normal compiler messages on stderr do not abort Windows PowerShell builds. CI checks the
runner's success, failure and launch-error cases in both versions.

MS C 5.10 could abort with an internal compiler error in a different file on each run under
the old demu. If that moving failure recurs, retry the build before diagnosing a source bug.
