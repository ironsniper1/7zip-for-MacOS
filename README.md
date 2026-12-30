# 7-Zip for Mac (unofficial)

A native macOS app and command-line tool built from the [7-Zip](https://7-zip.org) 26.07 source code.

This is a fork of [ip7z/7zip](https://github.com/ip7z/7zip). It adds a Mac app and a macOS fix to the original
code. **It is not made, reviewed or supported by Igor Pavlov, the author of 7-Zip.** Please report problems with
the Mac app [in this repository](https://github.com/ironsniper1/7zip/issues), not to the 7-Zip project.

![An open archive](CPP/7zip/UI/Mac/Images/archive.png)

**Contents:**
[Download](#download) ·
[Install](#install) ·
[Using the app](#using-the-app) ·
[Command line](#command-line) ·
[Formats](#supported-formats) ·
[Security](#security-and-privacy) ·
[Limits](#known-limits) ·
[Troubleshooting](#troubleshooting) ·
[Build](#build-from-source) ·
[How it works](#how-it-works) ·
[What changed](#what-this-fork-changes) ·
[License](#license)

## Download

Get the files from the [Releases page](https://github.com/ironsniper1/7zip/releases/latest).

| File | What it is |
| --- | --- |
| `7-Zip-26.07-mac.dmg` | The app, in a disk image. Choose this one if you are not sure. |
| `7-Zip-26.07-mac.zip` | The same app, in a ZIP file |
| `7zz-26.07-mac.tar.gz` | Only the `7zz` command-line tool |
| `SHA256SUMS.txt` | Checksums of the files above |

### Requirements

| | Intel Mac | Apple Silicon Mac (M1 and later) |
| --- | --- | --- |
| App | macOS 11 Big Sur or later | macOS 11 Big Sur or later |
| Command-line tool | macOS 10.15 Catalina or later | macOS 11 Big Sur or later |

Every file is universal: the same download has native code for both kinds of Mac. Nothing else has to be installed.

> **Test status:** this version was tested on an Intel Mac with macOS 13. The Apple Silicon code is built from the
> same source, but it has not been run on an Apple Silicon Mac yet. Reports are welcome.

This is a Mac app, so it does not run on Windows or Linux. Those systems have
[official 7-Zip downloads](https://7-zip.org/download.html).

## Install

1. Open `7-Zip-26.07-mac.dmg`.
2. Drag **7-Zip** to the **Applications** folder.
3. Open 7-Zip from Applications. macOS blocks it the first time. See below.

### The first launch

macOS says that it can't check the app, because the app is not notarized: that needs a paid Apple Developer
account. You have to allow it once.

**macOS 15 Sequoia and later**

1. Open the app, and close the warning with **Done**.
2. Open **System Settings → Privacy & Security** and scroll down to the message about 7-Zip.
3. Click **Open Anyway** and confirm.

**macOS 11 to 14**

1. In Finder, Control-click the app and choose **Open**.
2. Click **Open** in the warning.

Only do this for a file that you downloaded from this repository. To check the download first, see
[Check a download](#check-a-download).

### Check a download

Put the download and `SHA256SUMS.txt` in the same folder, then run this in Terminal from that folder:

```bash
shasum -a 256 --check --ignore-missing SHA256SUMS.txt
```

The line of your file must end with `OK`.

### Uninstall

Move 7-Zip from Applications to the Trash. The app installs nothing else.

## Using the app

![The start window](CPP/7zip/UI/Mac/Images/start.png)

### Open an archive

- Drop it on the start window, or
- choose **File → Open Archive…**, or
- Control-click it in Finder and choose **Open With → 7-Zip**.

The app does not make itself the default for any file type. To do this yourself, select an archive in Finder, press
⌘I, choose 7-Zip under **Open with** and click **Change All…**.

Double-click a folder to enter it, and use **Up** to leave it. Click a column title to sort. The search field looks
in all folders of the archive.

`.tar.gz`, `.tar.xz` and similar archives open directly to the files inside.

### Extract

| To extract | Do this |
| --- | --- |
| Everything | **Archive → Extract All…**, or **Extract** in the toolbar with nothing selected |
| Some items | Select them and click **Extract** |
| By dragging | Drag items from the window to Finder |

- Existing files are never replaced. If a name is taken, the new item gets a number, such as `Photos 2`.
- If an archive has several items at its top level, Extract All puts them in one new folder.
- If you cancel, no partial files are left.

Double-click a file to look at it without extracting. It opens as a temporary read-only copy, so changes are not
saved to the archive. The copies are deleted when you quit 7-Zip.

### Create an archive

Drop files or folders on the start window, or choose **File → New Archive…**.

![Options for a new archive](CPP/7zip/UI/Mac/Images/options.png)

| Option | Meaning |
| --- | --- |
| Format | 7z, ZIP, TAR.GZ, TAR.XZ or TAR. 7z is usually the smallest. ZIP opens everywhere. |
| Compression | From Store (no compression, fast) to Ultra (small, slow, needs more memory) |
| Password | Encrypts the files with AES-256. Only for 7z and ZIP. |
| Also hide file names | Without the password, the list of files can't be seen either. Only for 7z. |
| Split into parts of | Makes several files (`.001`, `.002`, …) of this size in MB |
| Leave out .DS_Store files | Skips the files that Finder makes to remember folder views |

**A lost password can't be recovered.** The Archive Utility of macOS may not open ZIP files with AES-256 encryption,
so the other person may need 7-Zip or a similar app.

### Change an archive

You can add and delete files in 7z, ZIP, TAR and WIM archives. New files go into the folder that is open in the
window. A file with the same name is replaced. Deleting from an archive can't be undone.

If the archive is encrypted, the app checks the password before it adds files, so all files keep the same password.

Other formats, split archives, and `.tar.gz` and similar archives are read-only.

### Test an archive

**Test** reads the whole archive and compares it with its checksums. Nothing is written to the disk.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘N | New archive |
| ⌘O | Open archive |
| ⌘E | Extract selected |
| ⇧⌘E | Extract all |
| ⌘D | Add files |
| ⌘⌫ | Delete selected from the archive |
| ⌘T | Test |
| ⌘I | Archive information |
| ⌘↓ or Return | Open the selected item |
| ⌘↑ | Go to the enclosing folder |
| ⌘W | Close window |

## Command line

The command-line tool is `7zz`, the full standalone version of 7-Zip. It is also inside the app:

```bash
/Applications/7-Zip.app/Contents/MacOS/7zz
```

To install the separate download:

```bash
tar -xzf 7zz-26.07-mac.tar.gz
```

```bash
sudo mkdir -p /usr/local/bin && sudo cp 7zz-26.07-mac/7zz /usr/local/bin/
```

If macOS blocks it, allow it in **System Settings → Privacy & Security**, the same as the app.

### Examples

| Task | Command |
| --- | --- |
| Create an archive | `7zz a backup.7z Documents` |
| Best compression | `7zz a -mx=9 backup.7z Documents` |
| Create a ZIP | `7zz a backup.zip Documents` |
| Encrypt files and names (asks for a password) | `7zz a -p -mhe=on private.7z Documents` |
| Keep symbolic links as links | `7zz a -snl backup.7z Project` |
| Leave out .DS_Store files | `7zz a '-xr!.DS_Store' backup.7z Documents` |
| Split into 100 MB parts | `7zz a -v100m backup.7z Documents` |
| List files | `7zz l backup.7z` |
| Extract with folders | `7zz x backup.7z` |
| Extract to a folder | `7zz x backup.7z -oOutput` |
| Extract a disk image | `7zz x image.dmg -oOutput` |
| Test | `7zz t backup.7z` |
| Checksum | `7zz h -scrcSHA256 file.bin` |
| Speed test | `7zz b` |

There is no space after `-o`. Avoid `-pPASSWORD`: other programs can see it. Use `-p` alone, and `7zz` will ask.

Run `7zz` without arguments for all commands and switches.

## Supported formats

| | Formats |
| --- | --- |
| Create in the app | 7z, ZIP, TAR.GZ, TAR.XZ, TAR |
| Create with `7zz` | 7z, ZIP, TAR, GZIP, BZIP2, XZ, WIM |
| Open and extract | All of the above, and APFS, AR, ARJ, CAB, CHM, CPIO, CramFS, DMG, EXT, FAT, GPT, HFS, IHEX, ISO, LZH, LZMA, MBR, MSI, NTFS, QCOW2, RAR, RPM, SquashFS, UDF, UEFI, VDI, VHD, VHDX, VMDK, XAR, Z, ZSTD |

`7zz i` prints the exact list. RAR archives can be opened, but not created.

## Security and privacy

- The app has no network code: no accounts, analytics or update checks.
- The app gives passwords to `7zz` through a private pipe, not in the command line where other programs could see
  them. Passwords are not saved.
- Files from a downloaded archive keep the "downloaded" mark of macOS, so Gatekeeper still checks them.
- The app first extracts to a hidden folder next to the destination. Items with unsafe paths, such as `../../file`,
  are refused.
- 7-Zip refuses symbolic links that could lead outside of the extracted folder.
- The app is not sandboxed. It has the same access to files as other apps that you run.

## Known limits

- The app is not notarized by Apple. See [The first launch](#the-first-launch).
- The Apple Silicon version has not been tested on real hardware.
- The app shows archives only. It is not a copy of the Windows File Manager: there are no two panes for disk folders,
  benchmark window or Finder context menu.
- Archives that you create do not save extended attributes of macOS, such as Finder tags and resource forks. These
  attributes are restored when you extract APFS and HFS+ disk images.
- In an encrypted archive, dragging files out works only after you have entered the password, for example to extract
  or open a file.
- A file with a line break in its name can't be extracted alone. Use Extract All.
- The app is in English only and has no automatic updates.

## Troubleshooting

**"7-Zip can't be opened" or "Apple could not verify…"**
See [The first launch](#the-first-launch).

**"Dangerous link path was ignored"**
The archive has a symbolic link that 7-Zip considers unsafe, often a link with `../`. Other files are extracted. If you
trust the archive, extract it with `7zz x -snld archive.7z`.

**"The password is not correct"**
Check the keyboard layout and Caps Lock. With ZIP archives, a damaged file can give the same message.

**Files can't be added or deleted**
The status bar shows "read-only" if the format can't be changed, or if you don't have permission to write the file.

**A split archive does not open**
Put all parts in the same folder and open the one that ends with `.001`.

**Something else**
[Open an issue](https://github.com/ironsniper1/7zip/issues) with your macOS version, the kind of Mac, the archive
format and the message. Do not attach private archives.

## Build from source

You need macOS and the free Command Line Tools from Apple. Xcode is not needed.

```bash
xcode-select --install
```

```bash
git clone https://github.com/ironsniper1/7zip.git
```

```bash
cd 7zip && ./CPP/7zip/UI/Mac/build.sh
```

The result is `CPP/7zip/UI/Mac/b/7-Zip.app`, a universal app. To choose another folder, add its path:
`build.sh ~/Desktop`. To reuse a universal `7zz` that you already have, add its path as the second argument.

### Only the command-line tool

```bash
cd CPP/7zip/Bundles/Alone2
```

| Mac | Command | Result |
| --- | --- | --- |
| Apple Silicon | `make -j8 -f ../../cmpl_mac_arm64.mak` | `b/m_arm64/7zz` |
| Intel | `make -j8 -f ../../cmpl_mac_x64.mak` | `b/m_x64/7zz` |

The makefiles do not track changes in header files. If you change a `.h` file, delete the `b` folder before you build
again. Otherwise the program can crash.

### Tests

Run these from the root of the repository after `build.sh`. They work in a temporary folder.

```bash
swiftc -parse-as-library -o /tmp/engine-tests CPP/7zip/UI/Mac/Sources/Engine.swift CPP/7zip/UI/Mac/Tests/EngineTests.swift && /tmp/engine-tests CPP/7zip/UI/Mac/b/7-Zip.app/Contents/MacOS/7zz
```

```bash
swiftc -parse-as-library -o /tmp/ui-tests $(ls CPP/7zip/UI/Mac/Sources/*.swift | grep -v main.swift) CPP/7zip/UI/Mac/Tests/UITests.swift && /tmp/ui-tests CPP/7zip/UI/Mac/b/7-Zip.app/Contents/MacOS/7zz /tmp
```

The second one shows windows for a few seconds and saves pictures of them to the last folder.

## How it works

The app is a Swift and AppKit interface. For each operation it starts its own copy of `7zz` and reads the output.

| File in `CPP/7zip/UI/Mac` | Purpose |
| --- | --- |
| `Sources/Engine.swift` | Runs `7zz`: list, extract, create, add, delete, test |
| `Sources/ArchiveTree.swift` | Makes folders from the flat list of items |
| `Sources/ArchiveWindow.swift` | The main window, toolbar, table, dragging |
| `Sources/CreatePanel.swift` | Options for a new archive |
| `Sources/ProgressSheet.swift` | Progress and Cancel |
| `Sources/AppDelegate.swift`, `main.swift` | Menus, windows, start of the app |
| `Info.plist`, `MakeIcon.swift`, `build.sh` | Packaging |
| `Tests/` | Tests of the engine and the interface |

## What this fork changes

The original project already has makefiles for the command-line version on macOS. This fork adds:

1. **The Mac app**, in [`CPP/7zip/UI/Mac`](CPP/7zip/UI/Mac).
2. **Extended attributes from disk images.** Windows can store extra data in a path such as `file.txt:stream`. On
   macOS the original code makes a separate file with that name, so extracting a DMG left files such as
   `photo.jpg:com.apple.ResourceFork`. Now the data is set as a real extended attribute of the file, and the dates and
   permissions of the file are kept. The change is in `CPP/7zip/UI/Common/ArchiveExtractCallback.cpp` and `.h`, and it
   is compiled only on macOS.

To see the changes, [compare this fork with the original](https://github.com/ip7z/7zip/compare/main...ironsniper1:7zip:main).

## License

7-Zip is Copyright © 1999-2026 Igor Pavlov. Most of the code is under the GNU LGPL, some parts are under the BSD
licenses, and the RAR code has the unRAR license restriction: it can't be used to make a RAR-compatible archiver. See
[DOC/License.txt](DOC/License.txt), [DOC/copying.txt](DOC/copying.txt) and
[DOC/unRarLicense.txt](DOC/unRarLicense.txt).

The Mac code of this fork is under the GNU LGPL 2.1 or later, the same as 7-Zip.

Original project: [7-zip.org](https://7-zip.org) · [ip7z/7zip](https://github.com/ip7z/7zip)
