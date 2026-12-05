"""wine-digest.py on logs shaped as a wrapp's launch log and Wine's raw stderr.

  python3 -I -m unittest discover -s .claude/skills/port-program/scripts/tests
"""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("wine_digest", SCRIPTS / "wine-digest.py")
wd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wd)

# Lines as a wrapp's launch log has them (Icy Tower's integration run, 2026-11,
# and Key Fairy Demo's play log, 2026-12), with a message box added.
ATTEMPT_3 = """\
16:20:36.519  error  Wine  0054:err:vulkan:vulkan_init_once Failed to load libvulkan.1.dylib
16:20:37.019  error  Wine  004c:err:ole:CoMarshalInterface Failed to marshal the interface {6d5140c1-7436-11ce-8034-00aa006009fa}, hr 0x80004002
16:20:38.100  error  Wine  0130:err:dsound:DSOUND_PrimaryOpen 0x80004001
16:20:38.200  error  Wine  0130:err:dsound:DSOUND_PrimaryOpen 0x80004001
16:20:38.300  error  Wine  0130:err:module:import_dll Library MSVBVM60.DLL (needed by L"C:\\\\Game\\\\game.exe") not found
16:20:38.301  debug  Wine  0130:fixme:dsound:IDirectSoundBufferImpl_SetFX stub
16:20:38.302  debug  Wine  0130:fixme:ntdll:NtQuerySystemInformation info_class SYSTEM_PERFORMANCE_INFORMATION
16:20:39.000  notice  Wine  0130:trace:msgbox:MSGBOX_OnInit L"DirectDraw Init Failed\\nThe game will now quit."
"""
ATTEMPT_4 = """\
0130:err:dsound:DSOUND_PrimaryOpen 0x80004001
0130:err:d3d:wined3d_debug_callback 0x123: "GL_INVALID_ENUM error generated." {pid=2377 program=wine game.exe}
0131:err:d3d:wined3d_debug_callback 0x456: "GL_INVALID_ENUM error generated." {pid=2378 program=wine game.exe}
"""
ROUTINE = '- pattern: ":err:vulkan:"\n  why: "no Vulkan"\n'


class WineDigestTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        (self.root / "routine.yaml").write_text(ROUTINE)
        self.routine = wd.routine_patterns(str(self.root / "routine.yaml"), None)

    def tearDown(self):
        self.dir.cleanup()

    def write(self, name, text):
        p = self.root / name
        p.write_text(text)
        return p

    def test_errors_by_kind_without_the_routine_ones(self):
        d = wd.digest(self.write("3.log", ATTEMPT_3), self.routine)
        self.assertEqual(d["routine dropped"], 1)
        self.assertEqual(d["errors"]["dsound:DSOUND_PrimaryOpen #"]["count"], 2)
        self.assertIn("module:import_dll Library MSVBVM60.DLL", " ".join(d["errors"]))
        self.assertNotIn("vulkan:vulkan_init_once Failed to load libvulkan.1.dylib", d["errors"])

    def test_fixme_kept_only_where_its_channel_failed(self):
        d = wd.digest(self.write("3.log", ATTEMPT_3), self.routine)
        self.assertEqual(d["fixme in failing channels"], {"dsound": 1})
        self.assertEqual(d["fixme dropped"], 1)

    def test_message_box_text_with_escapes_undone(self):
        d = wd.digest(self.write("3.log", ATTEMPT_3), self.routine)
        self.assertEqual(d["message boxes"], ["DirectDraw Init Failed\nThe game will now quit."])

    def test_the_same_error_from_two_processes_is_one_kind(self):
        d = wd.digest(self.write("4.log", ATTEMPT_4), self.routine)
        gl = [k for k in d["errors"] if "GL_INVALID_ENUM" in k]
        self.assertEqual(len(gl), 2)  # 0x123 and 0x456 are short enough to be told apart
        self.assertTrue(all("pid=" not in k for k in gl))

    def test_since_the_last_attempt(self):
        now = wd.digest(self.write("4.log", ATTEMPT_4), self.routine)
        before = wd.digest(self.write("3.log", ATTEMPT_3), self.routine)
        diff = wd.compare(now, before)
        self.assertEqual(set(diff["persistent"]), {"dsound:DSOUND_PrimaryOpen #"})
        self.assertTrue(any("MSVBVM60" in k for k in diff["resolved"]))
        self.assertTrue(all("GL_INVALID_ENUM" in k for k in diff["new"]))
        self.assertEqual(diff["message boxes gone"], ["DirectDraw Init Failed\nThe game will now quit."])
        text = wd.summary(now, diff)
        self.assertIn("since the last attempt:", text)
        self.assertIn("resolved:", text)

    def test_crashes_are_shown(self):
        d = wd.digest(self.write("c.log", "wine: Unhandled page fault on read access to 00000000 at address 0045A1B2\n"),
                      self.routine)
        self.assertEqual(len(d["crashes"]), 1)

    def test_a_file_with_no_wine_lines_says_so(self):
        p = self.write("x.log", "nothing here\n")
        self.assertEqual(wd.main([str(p), "--routine", str(self.root / "routine.yaml")]), 0)

    def test_a_missing_file_is_one_line_and_exit_2(self):
        self.assertEqual(wd.main([str(self.root / "missing.log")]), 2)

    def test_json(self):
        d = wd.digest(self.write("3.log", ATTEMPT_3), self.routine)
        json.dumps(d)


if __name__ == "__main__":
    unittest.main()
