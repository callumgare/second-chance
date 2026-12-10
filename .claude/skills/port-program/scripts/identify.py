#!/usr/bin/env python3
"""Say what a program, installer, archive or disc image is, and what to run next.

  identify.py <file or folder>…        a report for each
  identify.py --json <file>            the same, as JSON

For a file: its size and sha256, `file`'s view, then what its bytes say:

  - an MZ executable: DOS, a DOS extender (LE/LX: DOS/4GW, PMODE…), 16-bit Windows
    (NE) or 32/64-bit Windows (PE), with a PE's machine, subsystem, the DLLs it
    imports (and so what it draws and plays sound with), its version strings,
    and the installer or packer it is (Inno, NSIS, InstallShield, Wise, MSI
    wrapper, 7-Zip SFX, WinZip SFX, Setup Factory…), and copy protection markers
    (SafeDisc, SecuROM, StarForce, Armadillo, Themida, ASProtect, UPX…);
  - a disc image: ISO 9660 (with its volume name, and Joliet), an Apple
    partition map, HFS or HFS+ volumes (a classic Mac or hybrid disc), UDF;
    and what is on each side, without mounting it: the Windows side listed with
    bsdtar and its programs and setups identified (16- or 32-bit, installer),
    with the README's system requirements; the Mac side listed with hfsutils
    (if installed) and each application said to be 68k, PowerPC or fat;
  - classic Mac formats: MacBinary, BinHex, StuffIt, Disk Copy 4.2, a resource
    fork, a 68k or PowerPC application;
  - for a folder or a disc's Windows side, the engine family its files give
    away (Build, Unreal 1, Westwood, Blizzard, id Tech, AGS, Director, Unity…)
    and where to look first: a source port or ScummVM is a route of its own;
  - archives and other containers: zip, 7z, rar, cab, MSI/OLE, InstallShield cab,
    SZDD/KWAJ (a Windows 3.x setup disk's compressed files, counted for a folder).

For a folder: the files that matter (setups, executables, autorun.inf,
InstallShield's data1.hdr, .msi, …), each identified.

Only the standard library; run with python3 -I. It reads files, never runs them.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

READ = 8 * 1024 * 1024  # how much of a big file to scan for markers

INSTALLERS = [
    (rb"Inno Setup Setup Data", "Inno Setup", "innoextract -l <file>; innoextract -e -d <out> <file> (brew install innoextract)"),
    (rb"Inno Setup", "Inno Setup (probably)", "innoextract -l <file>"),
    (rb"Nullsoft Install System|NullsoftInst", "NSIS", "7z x <file> -o<out> (7-Zip unpacks most NSIS installers)"),
    (rb"InstallShield", "InstallShield", "Look for data1.hdr/data1.cab beside it or inside it (7z x); unshield -d <out> x data1.cab. 16-bit IS3 setups need _setup.lib/_inst32i.ex_ handling"),
    (rb"Wise Installation|WISE_SETUP|WiseMain", "Wise Installer", "Run under Wine with /s; or extract with E_WISE / wunpack"),
    (rb"7zS.sfx|7-Zip SFX|;!@Install@!UTF-8!", "7-Zip self-extractor", "7z x <file> -o<out>"),
    (rb"WinZip Self-Extractor|WinZip\(R\) Self-Extractor", "WinZip self-extractor", "unzip <file> or 7z x <file>"),
    (rb"Setup Factory", "Setup Factory", "Run under Wine (silent: /S); 7z sometimes lists it"),
    (rb"Smart Install Maker", "Smart Install Maker", "Run under Wine"),
    (rb"Ghost Installer", "Ghost Installer", "Run under Wine"),
    (rb"Clickteam Install Creator|Install Creator", "Clickteam Install Creator", "Run under Wine"),
    (rb"InstallAware", "InstallAware", "Run under Wine; /s"),
    (rb"(?i)gentee installer|ginstall\.dll", "Gentee/CreateInstall", "Run under Wine (CreateInstall: /S may be silent; unverified)"),
    (rb"msiexec|\.msi\x00", "MSI bootstrapper (maybe)", "Look for a .msi beside or inside it (7z x)"),
    (rb"Rar!\x1a\x07", "RAR self-extractor", "7z x <file> or unar <file>"),
]

PROTECTION = [
    (rb"BoG_ \*90\.0&!!  Yy>|\.icd\x00|SafeDisc|stxt774|stxt371", "SafeDisc"),
    (rb"\.securom|SecuROM|\.cms_t|\.cms_d", "SecuROM"),
    (rb"StarForce|protect\.dll|\.sforce", "StarForce"),
    (rb"Armadillo|\.pdata\x00\x00\x00\x00ArmAccess", "Armadillo"),
    (rb"\.themida|Themida|WinLicense", "Themida/WinLicense"),
    (rb"\.aspack|ASPack", "ASPack"),
    (rb"ASProtect|\.aspr", "ASProtect"),
    (rb"UPX0\x00|UPX!", "UPX (packed; `upx -d` unpacks)"),
    (rb"LaserLok|LaserLock", "LaserLock"),
    (rb"CD-Cops|CDCOPS", "CD-Cops"),
    (rb"\.ldr\x00|tages", "TAGES (maybe)"),
    (rb"PECompact|PEC2", "PECompact"),
    (rb"GameGuard", "GameGuard"),
]

DOS_EXTENDERS = [
    (rb"DOS/4G", "DOS/4GW"), (rb"PMODE/W", "PMODE/W"), (rb"CWSDPMI|go32", "DJGPP (CWSDPMI)"),
    (rb"DOS32A|DOS/32A", "DOS/32A"), (rb"Phar Lap|TNT DOS-Extender", "Phar Lap"), (rb"WDOSX", "WDOSX"),
    (rb"Causeway", "CauseWay"), (rb"EOS ", "EOS (maybe)"), (rb"Rational Systems", "DOS/16M"),
]

# What a Windows program's imports say about it.
IMPORT_HINTS = {
    "ddraw.dll": "DirectDraw (Second Chance: --wine.graphics=direct-draw; cnc-ddraw)",
    "d3d8.dll": "Direct3D 8 (--wine.graphics=direct-3d)",
    "d3d9.dll": "Direct3D 9 (--wine.graphics=direct-3d)",
    "d3dim.dll": "Direct3D immediate mode (DX5-7)",
    "d3d11.dll": "Direct3D 11 (needs a modern Wine/D3DMetal path; out of reach of OpenGL wined3d on macOS?)",
    "d3d10.dll": "Direct3D 10", "d3d12.dll": "Direct3D 12 (D3DMetal/GPTK only)",
    "opengl32.dll": "OpenGL", "glide2x.dll": "3dfx Glide (needs a Glide wrapper: nGlide/dgVoodoo)",
    "glide3x.dll": "3dfx Glide", "dinput.dll": "DirectInput", "dinput8.dll": "DirectInput 8",
    "dsound.dll": "DirectSound", "dplayx.dll": "DirectPlay (winetricks directplay)",
    "dmusic.dll": "DirectMusic", "winmm.dll": "WinMM (MCI: CD audio, MIDI, AVI)",
    "quartz.dll": "DirectShow (videos: winetricks quartz/lavfilters?)",
    "msvfw32.dll": "Video for Windows (AVI; Indeo/Cinepak codecs?)",
    "qtmlclient.dll": "QuickTime for Windows", "smackw32.dll": "Smacker video", "binkw32.dll": "Bink video",
    "mss32.dll": "Miles Sound System", "ir50_32.dll": "Indeo 5",
    "mfc42.dll": "MFC 4.2 (winetricks mfc42)", "msvbvm60.dll": "Visual Basic 6 runtime (winetricks vb6run)",
    "vb40032.dll": "Visual Basic 4 runtime", "msvbvm50.dll": "Visual Basic 5 runtime (vb5run)",
    "msvcp60.dll": "MSVC 6 C++", "mscoree.dll": ".NET (winetricks dotnet*; or Wine Mono)",
    "director": "Macromedia Director", "dirapi.dll": "Macromedia Director (ScummVM's director engine may run it)",
    "iml32.dll": "Director projector", "proj.dll": "Director projector",
    "flash.ocx": "Flash ActiveX", "steam_api.dll": "Steamworks", "gdi32.dll": "GDI",
}

# A Director projector's Xtras (.x32 in its Xtras folder) that need something
# installed beside it under Wine. ScummVM needs none of them.
DIRECTOR_XTRAS = {
    "qt3asset.x32": "QuickTime for Windows 3+ installed (QT3Asset; the game may check quickTimeVersion()): "
                    "prefer the disc's own QuickTime installer; Apple's 7.6 (winetricks quicktime76) fails to "
                    "initialise under Wine 10 (Bioscopia, 2026-11)",
}

# Engine families a Windows game's files give away. Each: the family, a test on
# the program's file names (lower-case paths), and where to look first. A
# family with a source port or a reimplementation is a route of its own
# (engines.md, "Source ports").
def _ext(names, *exts): return any(n.endswith(exts) for n in names)
def _has(names, *parts): return any(part in n for n in names for part in parts)

def version_info_kind(v):
    """What an exe's version resource says it is, when that's a known
    runtime or launcher rather than the program's own code (I SPY Treasure
    Hunt, 2026-12: ISPY_Treasure.exe is a renamed Director Player, and its
    shortcut's Run_Treasure.exe is AniRez)."""
    desc = (v.get("FileDescription", "") + " " + v.get("ProductName", "")).lower()
    if "director player" in desc or "macromedia director" in desc:
        ver = v.get("ProductVersion") or v.get("FileVersion", "?")
        return (f"a Macromedia Director {ver} projector (the program itself; its movies .dxr/.cxt are beside it or on "
                "the disc): ScummVM's director engine if detection_tables.h lists the game, else Wine "
                "(troubleshooting.md, Director)")
    if "anirez" in desc:
        return ("AniRez, a launcher that switches the screen mode then starts the real program (named in its "
                "binary AniRez.ini; often a projector beside it): launch that program with --wine.display-mode "
                "(and a ColorDepth AppDefaults for 8/16 bits) instead")
    return None


ENGINE_FAMILIES = [
    ("Build (Ken Silverman's)", lambda n: _ext(n, ".grp") or _has(n, "game.con", "defs.con"),
     "source ports: Raze, EDuke32 (engines.md, Source ports)"),
    ("Unreal Engine 1", lambda n: _ext(n, ".u") and _ext(n, ".utx", ".unr", ".uax"),
     "OldUnreal's patches (Unreal, UT99) have Mac builds; renderer set in System/*.ini (troubleshooting.md, Unreal)"),
    ("Westwood (C&C, Red Alert)", lambda n: _ext(n, ".mix"), "OpenRA, Vanilla Conquer (engines.md, Source ports)"),
    ("Blizzard (MPQ archives)", lambda n: _ext(n, ".mpq"), "Diablo: DevilutionX (engines.md, Source ports)"),
    ("id Tech 2/3 (Quake)", lambda n: _ext(n, ".pk3") or _has(n, "baseq2/", "baseq3/", "id1/pak0.pak"),
     "many source ports (engines.md, Source ports)"),
    ("Adventure Game Studio", lambda n: _ext(n, ".ags") or _has(n, "acsetup.cfg", "winsetup.exe"),
     "ScummVM's ags engine: scummvm --detect first"),
    ("Macromedia Director", lambda n: _ext(n, ".dxr", ".cxt", ".dir", ".cst", ".x32"),
     "ScummVM's director engine: scummvm --detect first (troubleshooting.md, Director)"),
    ("The Neverhood's engine", lambda n: _has(n, "hd.blb", "nevdemo.blb"),
     "ScummVM's neverhood engine: scummvm --detect --path=<the folder holding hd.blb> (it finds nothing from a disc's root)"),
    ("Unity", lambda n: _has(n, "unityplayer.dll", "_data/globalgamemanagers"),
     "Direct3D 11 usually: DXMT or DXVK under Wine (engines.md)"),
    ("Unreal Engine 4/5", lambda n: _ext(n, ".uasset", ".utoc", ".ucas"), "Direct3D 11/12: check which (engines.md)"),
    ("GSC (Cossacks, S.T.A.L.K.E.R.)", lambda n: _ext(n, ".db0") or _has(n, "dmcr.exe", "fsgame.ltx"),
     "DirectDraw or Direct3D; look up the game"),
]


def engine_families(names: list[str]) -> list[dict]:
    """The engine families a list of paths gives away, with where to look first."""
    lower = [n.lower() for n in names]
    return [{"family": fam, "look": hint} for fam, test, hint in ENGINE_FAMILIES if test(lower)]


PE_MACHINES = {0x14C: "i386 (32-bit)", 0x8664: "x86-64 (64-bit)", 0x1C0: "ARM", 0xAA64: "ARM64", 0x200: "Itanium"}
PE_SUBSYSTEMS = {1: "native", 2: "Windows GUI", 3: "Windows console", 5: "OS/2", 7: "POSIX", 9: "Windows CE"}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def file_cmd(path: Path) -> str:
    try:
        return subprocess.run(["file", "-b", str(path)], capture_output=True, text=True, timeout=30).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return "?"


def utf16_strings(data: bytes, keys: list[str]) -> dict:
    """Version-info strings, found as UTF-16LE key\\0\\0value."""
    out = {}
    for k in keys:
        m = re.search(k.encode("utf-16-le") + rb"\x00\x00(?:\x00\x00)?((?:[^\x00]\x00){1,120})", data)
        if m:
            out[k] = m.group(1).decode("utf-16-le", "replace").strip()
    return out


def pe_info(data: bytes, pe: int) -> dict:
    info: dict = {}
    machine, nsec, _, _, _, optsize, chars = struct.unpack_from("<HHIIIHH", data, pe + 4)
    info["machine"] = PE_MACHINES.get(machine, hex(machine))
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    is64 = magic == 0x20B
    info["subsystem"] = PE_SUBSYSTEMS.get(struct.unpack_from("<H", data, opt + 68)[0], "?")
    info["dll"] = bool(chars & 0x2000)
    sections = []
    sec = opt + optsize
    for i in range(nsec):
        name, vsize, va, rsize, rptr = struct.unpack_from("<8sIIII", data, sec + i * 40)
        sections.append((name.rstrip(b"\x00").decode("latin-1"), va, vsize, rptr, rsize))
    info["sections"] = [s[0] for s in sections]

    def rva(r: int) -> int | None:
        for _, va, vsize, rptr, rsize in sections:
            if va <= r < va + max(vsize, rsize):
                return r - va + rptr
        return None

    dd = opt + (112 if is64 else 96)
    imp_rva = struct.unpack_from("<I", data, dd + 8)[0]
    dlls = []
    off = rva(imp_rva) if imp_rva else None
    while off is not None and off + 20 <= len(data):
        name_rva = struct.unpack_from("<I", data, off + 12)[0]
        if name_rva == 0:
            break
        n = rva(name_rva)
        if n is None or n >= len(data):
            break
        dlls.append(data[n:data.index(b"\x00", n)].decode("latin-1").lower())
        off += 20
        if len(dlls) > 200:
            break
    info["imports"] = dlls
    info["import hints"] = sorted({IMPORT_HINTS[d] for d in dlls if d in IMPORT_HINTS})
    if "ddraw.dll" in dlls and {"d3d8.dll", "d3d9.dll"} & set(dlls):
        info["graphics"] = ("imports DirectDraw and Direct3D: it draws with Direct3D (DirectDraw for display modes, "
                            "as Game Maker 7/8 games do) unless shown otherwise — --wine.graphics=direct-3d, no cnc-ddraw. "
                            "Second Chance's own reading of the exe (GameGraphicsAPI) would say direct-draw, so the launch must say it")
    if not dlls and len(sections) <= 3:
        info["note"] = "few or no imports: packed or protected (its real imports are hidden)"
    return info


def mz_info(data: bytes) -> dict:
    info: dict = {}
    lfanew = struct.unpack_from("<I", data, 0x3C)[0] if len(data) > 0x40 else 0
    sig = data[lfanew:lfanew + 4] if 0 < lfanew < len(data) - 4 else b""
    if sig == b"PE\x00\x00":
        info["kind"] = "Windows PE"
        try:
            info.update(pe_info(data, lfanew))
        except (struct.error, ValueError, IndexError) as e:
            info["pe error"] = str(e)
    elif sig[:2] == b"NE":
        info["kind"] = ("16-bit Windows (NE): Win 3.x — Wine's own Win16 support is blocked on Apple Silicon (Rosetta 2 "
                        "refuses its LDT call, WineHQ bug 59042): look for a 32-bit build, else run it under otvdm in Wine "
                        "(engines.md#win16-under-otvdm)")
        target = data[lfanew + 0x36] if lfanew + 0x36 < len(data) else 0
        info["ne target os"] = {1: "OS/2", 2: "Windows", 3: "European DOS 4", 4: "Windows 386"}.get(target, target)
    elif sig[:2] in (b"LE", b"LX"):
        info["kind"] = f"{sig[:2].decode()} executable: a DOS extender program (DOS/4GW…) or a VxD/OS/2 program — DOSBox"
    else:
        info["kind"] = "DOS (MZ) program — DOSBox"
    ext = [n for pat, n in DOS_EXTENDERS if re.search(pat, data)]
    if ext:
        info["dos extender"] = ext
    return info


def iso_info(f, size: int) -> dict:
    info: dict = {}
    f.seek(0)
    head = f.read(0x10000)
    if head[0:2] == b"ER" or head[0x200:0x202] == b"PM":
        info["apple partition map"] = True
        parts = []
        blk = struct.unpack_from(">H", head, 2)[0] or 512
        for i in range(1, 64):
            o = i * blk
            if head[o:o + 2] != b"PM":
                break
            start, count = struct.unpack_from(">II", head, o + 8)
            name = head[o + 16:o + 48].split(b"\x00")[0].decode("mac_roman")
            ptype = head[o + 48:o + 80].split(b"\x00")[0].decode("mac_roman")
            parts.append({"n": i, "name": name, "type": ptype, "start": start * blk, "bytes": count * blk})
        info["partitions"] = parts
        hfs_n = 0
        for p in parts:
            if p["type"] == "Apple_HFS":
                f.seek(p["start"] + 1024)
                mdb = f.read(512)
                # hfsutils numbers a disc's HFS partitions alone, from 1, not its partition map's entries
                hfs_n += 1
                info.setdefault("hfs volumes", []).append(hfs_mdb(mdb) | {"partition": p["n"], "hmount": hfs_n})
    f.seek(1024)
    mdb = f.read(512)
    if mdb[:2] in (b"BD", b"H+", b"HX"):
        info.setdefault("hfs volumes", []).append(hfs_mdb(mdb) | {"partition": 0, "hmount": 0})
    f.seek(0x8000)
    vd = f.read(0x800 * 8)
    if vd[1:6] == b"CD001":
        info["iso9660 volume"] = vd[40:72].decode("latin-1").strip()
        info["iso9660 created"] = vd[813:829].decode("latin-1")
        for i in range(8):
            d = vd[i * 0x800:(i + 1) * 0x800]
            if d[0] == 2 and d[88:91] in (b"%/@", b"%/C", b"%/E"):
                info["joliet"] = True
    if b"NSR02" in vd or b"NSR03" in vd or b"BEA01" in vd:
        info["udf"] = True
    short = truncation(f, size, info)
    if short:
        info["truncated"] = short
    if "hfs volumes" in info and "iso9660 volume" in info:
        info["note"] = "hybrid disc: a Windows (ISO 9660) side and a classic Mac (HFS) side — each may hold a different program"
    if "hfs volumes" in info:
        info["hfs tools"] = ("macOS can't mount HFS (standard) since 10.15: use hfsutils (hmount <img> <the volume's "
                             "'hmount' number>; hls -lR; hcopy -m for MacBinary keeping resource forks), or `hfs` from "
                             "the machfs python package")
    return info


# What to pull off a disc's Windows side and identify: its programs first, then
# what installs them. Data files are left alone: their names say enough.
DISC_PICK = [re.compile(r"(?i)\.(exe|com)$"), re.compile(r"(?i)\.(msi|hdr|ex_)$"), re.compile(r"(?i)\.dll$")]
DISC_PICK_MAX = 20                 # enough for a disc's own programs; more is redistributables
DISC_PICK_BYTES = 64 * 1024 * 1024  # a bigger file is data, or an installer whose markers READ reaches anyway
README = re.compile(r"(?i)(^|/)[^/]*(read ?me|info)[^/]*\.(txt|doc|wri)$|(^|/)[^/]*\.txt$")
REQUIREMENTS = re.compile(r"(?i)(system|minimum|hardware) requirements|requirements:")
# What a real requirements section mentions, as against a table of contents naming it
HEADING = re.compile(r"^\s*([A-Z]|[IVX]+|\d{1,2})\.\s+\S")
REQUIREMENT_WORDS = re.compile(r"(?i)\b(MB|KB|MHz|RAM|processor|CPU|486|386|Pentium|CD-ROM|colou?rs?|SVGA|VGA|"
                               r"sound card|Windows|System \d|Macintosh|disk space)\b")


def run(cmd: list, **kw) -> subprocess.CompletedProcess | None:
    try:
        return subprocess.run(cmd, capture_output=True, timeout=120, **kw)
    except (OSError, subprocess.TimeoutExpired):
        return None


def requirements(text: str) -> list[str] | None:
    """The README's system requirements: the lines after its heading, up to a blank gap."""
    lines = text.replace("\r", "").split("\n")
    best: tuple[int, list[str]] = (0, [])
    for i, line in enumerate(lines):
        if REQUIREMENTS.search(line):
            out: list[str] = []
            for nxt in lines[i + 1:i + 40]:
                if not nxt.strip() and len(out) > 3 and not out[-1].strip():
                    break
                # the next section: "B.  Installation", "2. Setup" or "INSTALLING THE GAME"
                if out and (HEADING.match(nxt) or (nxt.strip().isupper() and len(nxt.strip()) > 8)):
                    break
                out.append(nxt.rstrip())
            out = [l for l in out if l.strip()][:25]
            score = sum(bool(REQUIREMENT_WORDS.search(l)) for l in out)
            if score > best[0]:
                best = (score, out)
    return best[1] if best[0] >= 2 else None


def iso_walk(img: Path) -> dict[str, tuple[int, int]]:
    """The files of an ISO 9660 side by its primary volume descriptor: path -> (byte offset, size).

    bsdtar lists nothing, and says nothing, for some discs that mount fine: The Lost Mind of
    Dr. Brain's (Sierra, 1996), which has two primary descriptors in a row and dates of zero in
    its root's records. This reader is the fallback. Plain ISO 9660 names, ';1' dropped."""
    files: dict[str, tuple[int, int]] = {}
    with open(img, "rb") as f:
        f.seek(16 * 2048)
        pvd = f.read(2048)
        if pvd[0] != 1 or pvd[1:6] != b"CD001":
            return files
        block = struct.unpack_from("<H", pvd, 128)[0] or 2048
        todo = [("", struct.unpack_from("<I", pvd, 158)[0], struct.unpack_from("<I", pvd, 166)[0])]
        seen: set[int] = set()
        while todo and len(files) < 100000:
            prefix, extent, length = todo.pop()
            if extent in seen or length > 64 * 1024 * 1024:
                continue
            seen.add(extent)
            f.seek(extent * block)
            data = f.read(length)
            o = 0
            while o < len(data):
                n = data[o]
                if n == 0:  # records don't cross a sector: on to the next one
                    o = (o // 2048 + 1) * 2048
                    continue
                rec = data[o:o + n]
                o += n
                if len(rec) < 34:
                    break
                ext, size, flags, nlen = struct.unpack_from("<I", rec, 2)[0], struct.unpack_from("<I", rec, 10)[0], rec[25], rec[32]
                raw = rec[33:33 + nlen]
                if raw in (b"\x00", b"\x01"):
                    continue
                name = raw.decode("latin-1").split(";")[0].rstrip(".")
                path = prefix + name
                if flags & 2:
                    todo.append((path + "/", ext, size))
                else:
                    files[path] = (ext * block, size)
    return files


def truncation(f, size: int, info: dict) -> str | None:
    """Whether the image stops short of what its file systems hold: files of its ISO 9660 side, or
    partitions of its map, past its end. A ripper that copies only an ISO 9660 side's declared size
    (its descriptor's volume space) loses what a hybrid disc keeps beyond it: archive.org's The Time
    Warp of Dr. Brain lost 22 MB, its game's exe among them, and bsdtar said only "Invalid location
    of extent of file"."""
    past = [p for p in info.get("partitions", []) if p["start"] + p["bytes"] > size + 512]
    ends: dict[str, int] = {}
    if "iso9660 volume" in info:
        try:
            ends = {n: off + n_bytes for n, (off, n_bytes) in iso_walk(Path(f.name)).items()}
        except (OSError, struct.error):
            ends = {}
    beyond = sorted(n for n, end in ends.items() if end > size)
    if not beyond and not past:
        return None
    need = max([end for end in ends.values()] + [p["start"] + p["bytes"] for p in past]) - size
    parts = []
    if beyond:
        parts.append(f"{len(beyond)} files end past it ({', '.join(beyond[:6])}{'…' if len(beyond) > 6 else ''})")
    if past:
        parts.append("partition " + ", ".join(f"{p['n']} ({p['name']})" for p in past) + " runs past it")
    return (f"TRUNCATED: the image is {size} bytes, about {need / 1e6:.1f} MB short: " + "; ".join(parts) +
            ". Those files can't be read from it on any side: get a complete image (a ripper that copies "
            "the whole disc, not the ISO 9660 side's declared size)")


def windows_side(img: Path) -> dict:
    """List a disc's ISO 9660 side with bsdtar and identify its programs, without mounting it."""
    if not shutil.which("bsdtar"):
        return {"error": "bsdtar not found (it comes with macOS); list it with `7z l <img>`"}
    listing = run(["bsdtar", "-tf", str(img)])
    failed = not listing or listing.returncode != 0
    entries = [] if failed else [n.rstrip("/") for n in listing.stdout.decode("utf-8", "replace").splitlines() if n.strip("./")]
    walked: dict[str, tuple[int, int]] = {}
    if not entries:
        walked = iso_walk(img)
        entries = sorted(walked)
    if not entries and failed:
        return {"error": "bsdtar couldn't list it: " + (listing.stderr.decode(errors="replace").strip() if listing else "timed out")}
    folders = {n.rsplit("/", 1)[0] for n in entries if "/" in n}
    folders |= {f.rsplit("/", 1)[0] for f in list(folders) if "/" in f}
    names = [n for n in entries if n not in folders]
    side: dict = {"files": len(names)} | ({"listed by": f"identify.py's own ISO 9660 reader (bsdtar {'failed' if failed else 'listed nothing'}): "
                                                 "mount it (hdiutil attach -readonly) to copy it out"} if walked else {})
    side |= {
                  "top level": sorted({n.split("/")[0] + ("/" if "/" in n else "") for n in names})[:40]}
    families = engine_families(names)
    if families:
        side["engine family"] = families
    autorun = next((n for n in names if n.lower() == "autorun.inf"), None)
    picks: list[str] = []
    for pat in DISC_PICK:
        picks += sorted((n for n in names if pat.search(n) and n not in picks), key=lambda n: (n.count("/"), n))
    picks = picks[:DISC_PICK_MAX]
    readmes = [n for n in names if README.search(n) and n.count("/") <= 2][:5]
    tmp = Path(tempfile.mkdtemp(prefix="identify-"))
    try:
        wanted = picks + readmes + ([autorun] if autorun else [])
        if wanted and walked:
            with open(img, "rb") as f:
                for n in wanted:
                    off, size = walked[n]
                    if size > DISC_PICK_BYTES or off + size > img.stat().st_size:
                        continue
                    (tmp / n).parent.mkdir(parents=True, exist_ok=True)
                    f.seek(off)
                    (tmp / n).write_bytes(f.read(size))
        elif wanted:
            run(["bsdtar", "-xf", str(img), "-C", str(tmp)] + wanted)
        launcher = None
        if autorun and (tmp / autorun).is_file():
            text = (tmp / autorun).read_bytes()[:4096].decode("cp1252", "replace")
            m = re.search(r"(?im)^\s*open\s*=\s*(\S+)", text)
            if m:
                launcher = m.group(1).replace("\\", "/").lstrip("/").lower()
                if "." not in launcher.rsplit("/", 1)[-1]:  # autorun may leave off the .exe
                    launcher += ".exe"
                side["autorun opens"] = m.group(1)
        found = []
        for n in picks:
            p = tmp / n
            if not p.is_file() or p.stat().st_size > DISC_PICK_BYTES:
                continue
            r = identify_file(p, look_inside=False)
            found.append({"path": n} | {k: v for k, v in r.items() if k not in ("path", "sha256", "size")})
        side["identified"] = found
        # The programs, as against their installers, the redistributables they bring and the autorun launcher
        programs = [r for r in found if r.get("executable") and re.search(r"(?i)\.(exe|com)$", r["path"])
                    and not re.search(r"(?i)(^|/)(_|setup|install|uninst|redist|directx|dxsetup|dxdiag|instmsi|"
                                      r"ar\d+[a-z]{3}\.exe|acrobat|acroread)", r["path"])
                    and r["path"].lower() != launcher]
        side["programs"] = {r["path"]: r["executable"].get("kind", "").split(":")[0] for r in programs}
        packed = [n for n in names if re.search(r"(?i)\.(msi|cab|z)$", n)]
        if packed:
            side["packed"] = (f"{len(packed)} installer archives ({', '.join(packed[:5])}{'…' if len(packed) > 5 else ''}): "
                              "programs inside them aren't listed here; unpack to see (identifying-files.md)")
        if programs and all(k.startswith("16-bit Windows") for k in side["programs"].values()):
            side["note"] = "every program here is 16-bit Windows: Wine's route is otvdm (engines.md#win16-under-otvdm)"
        for n in readmes:
            p = tmp / n
            if p.is_file():
                req = requirements(p.read_bytes()[:256 * 1024].decode("cp1252", "replace"))
                if req:
                    side["requirements"] = {"from": n, "lines": req}
                    break
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return side


# What an application's creator code says made it
MAC_CREATORS = [(rb"PJ\d\d|MD9\d|M[!*]9\d", "Macromedia Director projector (ScummVM's director engine: scummvm --detect)"),
]


def mac_side(img: Path, hmount_n: int) -> dict:
    """List an HFS volume with hfsutils and say which of its applications are 68k or PowerPC."""
    if not all(shutil.which(t) for t in ("hmount", "hls", "hcopy", "humount")):
        return {"error": "hfsutils not found (brew install hfsutils): it lists the Mac side without mounting it"}
    home = Path(tempfile.mkdtemp(prefix="identify-hfs-"))  # hfsutils keeps the current volume in $HOME/.hcwd
    env = os.environ | {"HOME": str(home)}
    try:
        mount = run(["hmount", str(img.resolve())] + ([str(hmount_n)] if hmount_n else []), env=env, cwd=home)
        if not mount or mount.returncode != 0:
            return {"error": "hmount failed: " + (mount.stderr.decode("mac_roman").strip() if mount else "timed out")}
        # Listed from the volume's name: some discs' root reads as "bad thread record" when listed as ":"
        vol = run(["hvol"], env=env, cwd=home)
        m = re.search(rb'Volume name is "(.*)"', vol.stdout) if vol else None
        root = (m.group(1) if m else b"") + b":"
        listing = run(["hls", "-lR", root], env=env, cwd=home)
        if not listing or listing.returncode != 0:
            err = listing.stderr.decode("mac_roman").strip() if listing else "timed out"
            return {"error": f"hls couldn't list it: {err}"}
        folder = root
        entries: list[tuple[bytes, bytes, bytes, int, int]] = []  # path, type, creator, rsrc, data
        for line in listing.stdout.split(b"\n"):
            if line.endswith(b":") and not re.match(rb"^[dfF]\w*\s", line):  # a folder's heading
                folder = line if line.startswith(root) or not line.startswith(b":") else root + line[1:]
            m = re.match(rb"^[fF]\w*\s+(.{4})/(.{4})\s+(\d+)\s+(\d+)\s+\w{3}\s+\d+\s+\d+\s(.*)$", line)
            if m:
                entries.append((folder + m.group(5), m.group(1), m.group(2), int(m.group(3)), int(m.group(4))))
        side: dict = {"files": len(entries)}
        apps = []
        for path, ftype, creator, rsrc_len, data_len in entries:
            if ftype != b"APPL":
                continue
            app = {"path": path[len(root):].decode("mac_roman"), "creator": creator.decode("mac_roman")}
            maker = next((what for pat, what in MAC_CREATORS if re.match(pat, creator)), None)
            if maker:
                app["made with"] = maker
            out = home / "app.bin"
            if len(apps) < 12 and run(["hcopy", "-m", path, str(out)], env=env, cwd=home) and out.is_file():
                mb = out.read_bytes()
                dlen, rlen = struct.unpack_from(">II", mb, 83)
                start = 128 + (dlen + 127) // 128 * 128
                types = resource_types(mb[start:start + rlen])
                if "cfrg" in types and "CODE" in types:
                    app["code"] = "fat: 68k and PowerPC"
                elif "cfrg" in types:
                    app["code"] = "PowerPC (SheepShaver/QEMU with Mac OS 8.6-9)"
                elif "CODE" in types:
                    app["code"] = "68k (Basilisk II)"
                out.unlink()
            apps.append(app)
        side["applications"] = apps
        return side
    finally:
        run(["humount"], env=env, cwd=home)
        shutil.rmtree(home, ignore_errors=True)


def disc_contents(img: Path, disc: dict) -> dict:
    out: dict = {}
    if "iso9660 volume" in disc:
        out["windows side" if "hfs volumes" in disc else "iso9660"] = windows_side(img)
    for vol in disc.get("hfs volumes", []):
        if vol.get("fs", "").startswith("HFS (classic"):
            out[f"mac side: {vol.get('name', '?')}"] = mac_side(img, vol["hmount"])
    return out


def hfs_mdb(mdb: bytes) -> dict:
    if mdb[:2] == b"BD":
        n = mdb[36]
        return {"fs": "HFS (classic Mac OS)", "name": mdb[37:37 + n].decode("mac_roman")}
    return {"fs": "HFS+" if mdb[:2] == b"H+" else "HFSX"}


def mac_info(path: Path, data: bytes) -> dict:
    info: dict = {}
    if len(data) > 128 and data[0] == 0 and 1 <= data[1] <= 63 and data[74] == 0 and data[82] == 0:
        n = data[1]
        info["macbinary"] = {"name": data[2:2 + n].decode("mac_roman", "replace"),
                             "type": data[65:69].decode("mac_roman", "replace"),
                             "creator": data[69:73].decode("mac_roman", "replace"),
                             "data fork": struct.unpack_from(">I", data, 83)[0],
                             "resource fork": struct.unpack_from(">I", data, 87)[0]}
    if data.startswith(b"(This file must be converted with BinHex"):
        info["binhex"] = "BinHex 4.0: unar / lsar"
    if data[:4] in (b"SIT!", b"StuffIt") or data[:8] == b"StuffIt " or b"StuffIt (c)1997" in data[:200]:
        info["stuffit"] = "StuffIt archive: unar / lsar (brew install unar)"
    if len(data) > 84 and data[82:84] == b"\x01\x00" and data[0] < 64:
        info["diskcopy 4.2"] = f"maybe a Disk Copy 4.2 image named {data[1:1 + data[0]].decode('mac_roman', 'replace')!r}"
    rsrc = Path(str(path) + "/..namedfork/rsrc")
    try:
        r = rsrc.read_bytes() if rsrc.exists() else b""
    except OSError:
        r = b""
    if r:
        info["resource fork bytes"] = len(r)
        types = resource_types(r)
        if types:
            info["resource types"] = types
            if "cfrg" in types and "CODE" in types:
                info["mac app"] = "fat: 68k and PowerPC"
            elif "cfrg" in types:
                info["mac app"] = "PowerPC (SheepShaver/QEMU with Mac OS 8.6-9)"
            elif "CODE" in types:
                info["mac app"] = "68k (Basilisk II, or Mini vMac for System 6/7 era)"
    try:
        fi = subprocess.run(["xattr", "-px", "com.apple.FinderInfo", str(path)], capture_output=True, text=True).stdout
        raw = bytes.fromhex(fi.replace(" ", "").replace("\n", ""))
        if raw[:8].strip(b"\x00"):
            info["finder type/creator"] = f"{raw[0:4].decode('mac_roman')}/{raw[4:8].decode('mac_roman')}"
    except (OSError, ValueError):
        pass
    return info


def resource_types(r: bytes) -> list[str]:
    try:
        _, map_off, _, _ = struct.unpack_from(">IIII", r, 0)
        tlist = map_off + struct.unpack_from(">H", r, map_off + 24)[0]
        n = struct.unpack_from(">H", r, tlist)[0] + 1
        return [r[tlist + 2 + i * 8:tlist + 6 + i * 8].decode("mac_roman") for i in range(n)]
    except (struct.error, IndexError):
        return []


def container(data: bytes) -> str | None:
    sigs = [(b"PK\x03\x04", "zip"), (b"7z\xbc\xaf\x27\x1c", "7z"), (b"Rar!\x1a\x07", "rar"), (b"MSCF", "Microsoft CAB (cabextract)"),
            (b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1", "OLE compound file: an MSI (msiinfo suminfo / msiextract) or other OLE doc"),
            (b"ISc(", "InstallShield cabinet (unshield)"),
            (b"SZDD\x88\xf0\x27\x33", "SZDD (Microsoft COMPRESS.EXE): one compressed file of a Windows 3.x/DOS setup disk; its real name's last (or, Maxis's, first) letter is the _, and the setup's .INF names it"),
            (b"KWAJ", "KWAJ (Microsoft COMPRESS -Z): one compressed file of a setup disk"), (b"\x13\x5d\x65\x8c", "InstallShield 3 .Z archive (unshield can't; isxunpack/i3comp)"),
            (b"koly", "DMG trailer?"), (b"\x1f\x8b", "gzip"), (b"BZh", "bzip2"), (b"\xfd7zXZ", "xz"),
            (b"FWS", "Flash SWF"), (b"CWS", "Flash SWF (compressed)"), (b"RIFX", "Director movie (big-endian)"),
            (b"XFIR", "Director movie (little-endian)"), (b"SMK2", "Smacker video"), (b"BIK", "Bink video")]
    for s, name in sigs:
        if data.startswith(s):
            return name
    return None


CD_SYNC = b"\x00" + b"\xff" * 10 + b"\x00"


def raw_sectors(path: Path, data: bytes) -> dict | None:
    """A CD image of whole 2352-byte sectors (BIN of a BIN/CUE, Alcohol 120%'s
    .mdf, CloneCD's .img), which nothing mounts as it is, and its .mds/.cue
    beside it. Says the mode and the volume, and how to make an ISO of it."""
    if data[:16] == b"MEDIA DESCRIPTOR":
        return {"format": "Alcohol 120% descriptor (.mds): the sectors are in the .mdf beside it"}
    if not data.startswith(CD_SYNC):
        return None
    out: dict = {"format": "raw CD sectors, 2352 bytes each (BIN/MDF/IMG)", "mode": data[15]}
    data_at = 16 if data[15] == 1 else 24  # mode 2 form 1 has an 8-byte subheader
    with path.open("rb") as f:
        f.seek(16 * 2352 + data_at)
        vd = f.read(2048)
    if vd[1:6] == b"CD001":
        out["iso9660 volume"] = vd[40:72].decode("latin-1").strip()
    if path.stat().st_size % 2352:
        out["note"] = "size isn't whole 2352-byte sectors: maybe 2448 (with subchannel data)"
    out["unpack with"] = (f"take bytes {data_at}..{data_at + 2048} of each 2352-byte sector into an .iso "
                          "(one data track), then bsdtar -xf; audio tracks, if any, follow it")
    return out


def cue_sheet(path: Path, data: bytes) -> dict | None:
    """A cue sheet: its files and tracks (a data track, then a mixed-mode
    disc's music tracks), and the data track's start, so the .bin beside it
    can be cut to an ISO. Second Chance keeps only the first data track."""
    if path.suffix.lower() != ".cue" or b"TRACK" not in data.upper():
        return None
    text = data.decode("latin-1", "replace")
    files = re.findall(r'(?im)^\s*FILE\s+"?([^"\r\n]+?)"?\s+(\w+)\s*$', text)
    tracks = re.findall(r"(?im)^\s*TRACK\s+(\d+)\s+(\S+)", text)
    starts = re.findall(r"(?im)^\s*INDEX\s+01\s+(\d+):(\d+):(\d+)", text)
    out: dict = {"format": "cue sheet", "files": [f"{n} ({t})" for n, t in files],
                 "tracks": [f"{int(n)} {t}" for n, t in tracks]}
    audio = sum(1 for _, t in tracks if t.upper() == "AUDIO")
    if audio:
        out["music tracks"] = audio
    if tracks and tracks[0][1].upper().startswith("MODE") and len(starts) > 1:
        m, sec, fr = (int(x) for x in starts[1])
        out["data track sectors"] = (m * 60 + sec) * 75 + fr
        out["unpack with"] = (f"the first {out['data track sectors']} sectors of the .bin are the data track: run identify.py on "
                              "the .bin, and cut those sectors to an ISO as it says")
    for name, _ in files:
        if not (path.parent / name).exists() and not any(p.name.lower() == name.lower() for p in path.parent.iterdir()):
            out.setdefault("missing", []).append(name)
    return out


def identify_file(path: Path, look_inside: bool = True) -> dict:
    size = path.stat().st_size
    rep: dict = {"path": str(path), "size": size, "file": file_cmd(path)}
    if size < 2 * 1024 * 1024 * 1024:
        rep["sha256"] = sha256(path)
    with path.open("rb") as f:
        data = f.read(READ)
        if size > READ:  # installers keep their markers near the end too
            f.seek(max(size - READ, READ))
            tail = f.read(READ)
        else:
            tail = b""
        if size >= 0x8800 or data[:2] in (b"ER",):
            iso = iso_info(f, size)
            if iso:
                rep["disc"] = iso
                if look_inside:
                    rep["disc"]["contents"] = disc_contents(path, iso)
    raw = raw_sectors(path, data)
    if raw:
        rep["disc"] = raw
    cue = cue_sheet(path, data)
    if cue:
        rep["disc"] = cue
    scan = data + tail
    c = container(data)
    if c:
        rep["container"] = c
    if data[:2] == b"MZ":
        rep["executable"] = mz_info(data)
        inst = [(n, how) for pat, n, how in INSTALLERS if re.search(pat, scan)]
        if inst:
            rep["installer"] = [n for n, _ in inst]
            rep["unpack with"] = inst[0][1]
        prot = sorted({n for pat, n in PROTECTION if re.search(pat, scan)})
        if prot:
            rep["protection markers"] = prot
        v = utf16_strings(scan, ["ProductName", "CompanyName", "FileDescription", "FileVersion", "ProductVersion", "OriginalFilename", "LegalCopyright"])
        if v:
            rep["version info"] = v
            kind = version_info_kind(v)
            if kind:
                rep["is"] = kind
        if b"PK\x03\x04" in data[0x400:] and "installer" not in rep:
            rep["note"] = "contains a zip: maybe a self-extracting archive (7z x / unzip)"
    mac = mac_info(path, data)
    if mac:
        rep["mac"] = mac
    return rep


INTERESTING = re.compile(r"(?i)(setup|install|autorun|\.(exe|com|bat|msi|cab|hdr|inf|ini|iss|ins|z|lib|pak|dat|smk|bik|dir|dxr|cxt|mov|toast|img|dsk|image|sit|hqx|bin)$)")


def identify_dir(root: Path) -> dict:
    files = [p for p in root.rglob("*") if p.is_file()]
    rep: dict = {"path": str(root), "files": len(files), "bytes": sum(p.stat().st_size for p in files)}
    exts: dict = {}
    for p in files:
        exts[p.suffix.lower()] = exts.get(p.suffix.lower(), 0) + 1
    rep["extensions"] = dict(sorted(exts.items(), key=lambda kv: -kv[1])[:20])
    families = engine_families([str(p.relative_to(root)) for p in files])
    if families:
        rep["engine family"] = families
    auto = next((p for p in files if p.name.lower() == "autorun.inf"), None)
    if auto:
        rep["autorun.inf"] = auto.read_text(errors="replace")[:1000]
    xtras = sorted({p.name for p in files if p.suffix.lower() == ".x32"})
    if xtras:
        rep["director xtras"] = xtras
        needs = [note for name, note in DIRECTOR_XTRAS.items() if name in {x.lower() for x in xtras}]
        if needs:
            rep["director xtras need"] = needs
    szdd = []
    for p in files:
        with p.open("rb") as f:
            if f.read(8) == b"SZDD\x88\xf0\x27\x33":
                szdd.append(str(p.relative_to(root)))
    if szdd:
        infs = [str(p.relative_to(root)) for p in files if p.suffix.lower() == ".inf"]
        rep["compressed setup disk"] = {
            "szdd files": len(szdd), "examples": szdd[:5], "setup .inf": infs,
            "note": ("the program is inside these: SZDD files with a letter of each name replaced by _ "
                     "(often the last; Maxis's SimAnt the first, with no letter kept in the header). "
                     "The setup's .INF lists the real names. Expand without running setup: Wine's "
                     "expand.exe, `7z x`, or the LZSS loop in Bundles/maxis/simant/notes/windows/install.pl"),
        }
    picks = [p for p in files if INTERESTING.search(p.name) and p.stat().st_size > 0]
    picks.sort(key=lambda p: (len(p.relative_to(root).parts), -p.stat().st_size))
    rep["identified"] = []
    for p in picks[:25]:
        try:
            r = identify_file(p)
        except OSError as e:  # a file a truncated disc image lacks reads as an I/O error once mounted
            r = {"error": f"unreadable: {e.strerror or e}"}
        r["path"] = str(p.relative_to(root))
        rep["identified"].append({k: v for k, v in r.items() if k != "sha256"})
    return rep


def main(argv: list[str]) -> None:
    as_json = "--json" in argv
    paths = [a for a in argv if a != "--json"]
    if not paths:
        sys.exit(__doc__)
    for a in paths:
        p = Path(a)
        rep = identify_dir(p) if p.is_dir() else identify_file(p)
        if as_json:
            print(json.dumps(rep, indent=1))
        else:
            print(json.dumps(rep, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1:])
