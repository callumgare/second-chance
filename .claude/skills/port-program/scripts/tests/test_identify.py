"""identify.py on small files made here: executables' headers, a README, a disc image.

  python3 -I -m unittest discover -s .claude/skills/port-program/scripts/tests
"""

import importlib.util
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("identify", SCRIPTS / "identify.py")
identify = importlib.util.module_from_spec(spec)
spec.loader.exec_module(identify)


def mz(new_header: bytes) -> bytes:
    """An MZ stub whose e_lfanew points at `new_header`, padded to look like a program."""
    stub = bytearray(0x80)
    stub[0:2] = b"MZ"
    struct.pack_into("<I", stub, 0x3C, 0x80)
    return bytes(stub) + new_header + bytes(512)


def ne() -> bytes:
    header = bytearray(0x40)
    header[0:2] = b"NE"
    header[0x36] = 2  # target OS: Windows
    return mz(bytes(header))


def pe32(imports: list[str] = ()) -> bytes:
    """A PE32 with no sections: enough for its machine and kind."""
    coff = struct.pack("<4sHHIIIHH", b"PE\0\0", 0x14C, 0, 0, 0, 0, 0xE0, 0x0102)
    opt = bytearray(0xE0)
    struct.pack_into("<H", opt, 0, 0x10B)
    struct.pack_into("<H", opt, 68, 2)  # Windows GUI
    return mz(coff + bytes(opt))


README = """WELCOME!

TABLE OF CONTENTS
I.  Software Usage Instructions:
\tA.  System Requirements  (Windows/Macintosh)
\tB.  Software Installation  (Windows/Macintosh)

I.  SOFTWARE USAGE INSTRUCTIONS
A.  System Requirements
IBM or 100% Compatible PC
* 486 with 33 MHz or faster processor
* 8 MB of RAM
* Microsoft Windows(R) version 3.1 or later or Windows 95

B.  Software Installation:
There are two ways to install it.
"""


class IdentifyTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)

    def tearDown(self):
        self.dir.cleanup()

    def test_a_16_bit_program_is_blocked_on_apple_silicon(self):
        p = self.root / "GAME.EXE"
        p.write_bytes(ne())
        kind = identify.identify_file(p)["executable"]["kind"]
        self.assertTrue(kind.startswith("16-bit Windows (NE)"))
        self.assertIn("Rosetta", kind)

    def test_a_32_bit_program(self):
        p = self.root / "GAME.EXE"
        p.write_bytes(pe32())
        ex = identify.identify_file(p)["executable"]
        self.assertEqual(ex["kind"], "Windows PE")
        self.assertEqual(ex["machine"], "i386 (32-bit)")

    def test_requirements_are_the_section_not_the_table_of_contents(self):
        lines = identify.requirements(README)
        self.assertEqual(lines[0], "IBM or 100% Compatible PC")
        self.assertIn("* 8 MB of RAM", lines)
        self.assertNotIn("B.  Software Installation:", lines)

    def test_engine_families_from_file_names(self):
        fams = [f["family"] for f in identify.engine_families(
            ["System/UnrealTournament.ini", "System/Engine.u", "Textures/Faces.utx", "Maps/DM-Deck16.unr"])]
        self.assertEqual(fams, ["Unreal Engine 1"])
        self.assertEqual([f["family"] for f in identify.engine_families(["DUKE3D.GRP", "GAME.CON"])],
                         ["Build (Ken Silverman's)"])
        self.assertEqual(identify.engine_families(["GAME.EXE", "DATA/LEVEL1.PAK", "README.TXT"]), [])
        self.assertEqual([f["family"] for f in identify.engine_families(["SETUP95.EXE", "DATA/HD.BLB", "DATA/C.BLB"])],
                         ["The Neverhood's engine"])

    def test_a_folder_reports_its_engine_family(self):
        game = self.root / "game"
        (game / "baseq3").mkdir(parents=True)
        (game / "baseq3" / "pak0.pk3").write_bytes(b"PK\x03\x04")
        (game / "quake3.exe").write_bytes(pe32())
        rep = identify.identify_dir(game)
        self.assertEqual(rep["engine family"][0]["family"], "id Tech 2/3 (Quake)")

    @unittest.skipUnless(shutil.which("hdiutil") and shutil.which("bsdtar"), "needs macOS's hdiutil and bsdtar")
    def test_a_disc_image_says_what_its_windows_side_holds(self):
        disc = self.root / "disc"
        (disc / "GAME").mkdir(parents=True)
        (disc / "GAME" / "GAME.EXE").write_bytes(ne())
        (disc / "WIN95").mkdir()
        (disc / "WIN95" / "LAUNCH.EXE").write_bytes(pe32())
        (disc / "SETUP.EXE").write_bytes(ne())
        (disc / "AUTORUN.INF").write_text("[AutoRun]\r\nOPEN=WIN95\\LAUNCH.EXE\r\n")
        (disc / "README.TXT").write_text(README)
        iso = self.root / "disc.iso"
        made = subprocess.run(["hdiutil", "makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "TEST",
                               "-o", str(iso), str(disc)], capture_output=True, timeout=120)
        self.assertEqual(made.returncode, 0, made.stderr)
        side = identify.identify_file(iso)["disc"]["contents"]["iso9660"]
        self.assertEqual(side["autorun opens"], "WIN95\\LAUNCH.EXE")
        self.assertEqual(list(side["programs"]), ["GAME/GAME.EXE"])
        self.assertIn("otvdm", side["note"])
        self.assertEqual(side["requirements"]["from"], "README.TXT")


if __name__ == "__main__":
    unittest.main()
