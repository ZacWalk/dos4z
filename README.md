# MS-DOS 4.0 *modified*

[![Build](https://github.com/ZacWalk/dos4z/actions/workflows/build.yml/badge.svg)](https://github.com/ZacWalk/dos4z/actions/workflows/build.yml)

<p align="center">
  <img src="msdos-logo.png" alt="MS-DOS Logo" width="250">
</p>

This fork of Microsoft's MS-DOS 4.00 source builds on modern Windows with the *original*
1988 DOS tools, run by **demu** from [libdos](https://github.com/ZacWalk/libdos). It is intended
for retro PCs, still runs on an 8088, and reports **4.0z** with `VER`.

- Large hard disks and CompactFlash cards through CHS or LBA: FAT16 drives up to 2 GB,
  up to 24 hard disk drive letters, and no SHARE requirement for large drives.
- Command history and line editing at the prompt, plus F5/F8 startup controls.
- Faster FAT16 free-space scans and fixes for disk corruption, configuration parsing,
  two-digit years and other original DOS bugs.

See [Features and fixes](docs/FEATURES.md) for the details, and
[Large disk support](docs/LARGE-DISKS.md) for limits and IBM PC 5150 / XT-IDE setup.
The build produces 360 KB and 1.44 MB bootable floppy images for emulators or real media.

## Requirements

- Windows 10/11 with Windows PowerShell 5.1 or PowerShell 7+
- Internet access for the first build, which downloads demu and dimg from a pinned
  [libdos release](https://github.com/ZacWalk/libdos/releases) and checks the zip's SHA-256

## Building

```powershell
.\make-dos.ps1                   # Build everything
.\make-dos.ps1 -Clean            # Clean rebuild
.\make-dos.ps1 -Component bios   # Build one component
.\make-dos.ps1 -Verbose          # Show full tool output
```

This uses demu to run the original DOS toolchain (NMAKE, MASM, LINK, CL, …) to compile the OS.
Components build in this order: `messages`, `mapper`, `boot`, `bios`, `dos`, `cmd`, `dev`,
`select`, `memm`, then `diskinfo`, which libdos's C compiler builds. A full build takes a few
minutes. `-Component` does not build prerequisites; use it for iteration after a full build.

demu and dimg are developed in [libdos](https://github.com/ZacWalk/libdos), where this build is
the test that every binary still comes out byte for byte the same. To build with a libdos
checkout instead of the release, build it there (`.\dd.ps1 build release`) and run:

```powershell
.\make-dos.ps1 -LibdosPath ..\libdos
```

### Build output

| Path | Contents |
|------|----------|
| `output/bin/` | Final DOS binaries (`io.sys`, `msdos.sys`, `command.com`, utilities, drivers) |
| `output/logs/` | Per-component build logs — first place to look when something fails |
| `output/msdos4-360.img` | 360 KB bootable floppy image with the essential utilities |
| `output/msdos4-1440.img` | 1.44 MB bootable floppy image with the full utility set |
| `output/demu.exe`, `output/dimg.exe` | The tools the build used, from libdos |

## Testing

```powershell
.\tests\test-tools.ps1       # native tool output/error handling
.\test-boot.ps1              # automated boot and regression tests, no window
.\test-boot.ps1 -Only boot-keys, dates   # selected tests
.\test-dosbox.ps1 -Run "chkdsk c:", "mem"   # unattended DOSBox check, no window
.\test-86box.ps1 -Box86 <86Box.exe> -Roms <roms>   # an IBM 5150 with XT-IDE in 86Box
```

`test-boot.ps1` tests floppies, CHS/LBA disks, FDISK/FORMAT, FAT layouts and corruption
regressions, free-space scan performance, startup controls, dates and command history on an
emulated 8088. It rejects instructions the CPU does not support. The pinned libdos v1.1.1
skips the 128 KB memory test because it has no `--mem`; run with
`-LibdosPath <newer-libdos-checkout>` to include it.

DOSBox and 86Box are optional independent checks. DOSBox 0.74-3 tests CHS; DOSBox-X also
supports LBA. Without `-Run`, the DOSBox script starts an interactive session. 86Box opens a
window and uses the real IBM and XT-IDE BIOSes from its separately supplied ROM set.
See the [boot test reference](docs/LARGE-DISKS.md#testing-with-demu---boot),
[DOSBox instructions](docs/LARGE-DISKS.md#testing-in-dosbox) and
[86Box instructions](docs/LARGE-DISKS.md#testing-in-86box) for parameters and coverage.

## Repository Layout

| Directory | Contents |
|-----------|----------|
| `dos/` | Boot sector, BIOS, kernel, commands, drivers, installer and shared sources |
| `dos/TOOLS/` | Original 16-bit build tools (MASM, CL, LINK, NMAKE, etc.) |
| `docs/` | [Features and fixes](docs/FEATURES.md), [disk setup and testing](docs/LARGE-DISKS.md) |
| `tests/` | DOS regression programs `test-boot.ps1` compiles with libdos, and `test-tools.ps1` |
| `output/` | Build artifacts, test images and logs, demu and dimg (untracked) |

## Continuous Integration

[`.github/workflows/build.yml`](.github/workflows/build.yml) checks native tool handling in
both supported PowerShell versions, builds the whole OS with the pinned libdos release on
`windows-latest`, then boots the result with `test-boot.ps1`. It runs for every push and pull
request against `master`.

## License

[MIT](LICENSE) — Copyright IBM and Microsoft Corporation.
