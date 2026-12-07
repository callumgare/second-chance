"""port-record.py on transcripts shaped as Claude Code writes them.

  python3 -I -m unittest discover -s .claude/skills/port-program/scripts/tests
"""

import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("port_record", SCRIPTS / "port-record.py")
pr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pr)

LEAD = "11111111-2222-3333-4444-555555555555"
EARLIER = "99999999-8888-7777-6666-555555555555"


def response(message_id, model, timestamp, input_tokens=1, cache_write=0, cache_read=0, output=0):
    return {"type": "assistant", "timestamp": timestamp, "sessionId": LEAD, "message": {
        "id": message_id, "model": model, "role": "assistant",
        "usage": {"input_tokens": input_tokens, "cache_creation_input_tokens": cache_write,
                  "cache_read_input_tokens": cache_read, "output_tokens": output}}}


def write_lines(path, entries):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(entry) + "\n" for entry in entries) + '{"type": "assistant", "mess')


class PortRecordTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        root = Path(self.dir.name)
        self.projects = root / "projects"
        self.workspace = root / "porting" / "freeware-example"
        self.workspace.mkdir(parents=True)
        project = self.projects / "-repo"
        write_lines(project / f"{LEAD}.jsonl", [
            {"type": "user", "timestamp": "2026-12-07T10:00:00Z", "message": {"role": "user", "content": "port it"}},
            {"type": "ai-title", "aiTitle": "Old title", "sessionId": LEAD},
            # One response logged twice (one line per content block): counted once.
            response("msg_1", "claude-opus-5-5", "2026-12-07T10:00:05Z", 3, 1000, 0, 10),
            response("msg_1", "claude-opus-5-5", "2026-12-07T10:00:06Z", 3, 1000, 0, 50),
            response("msg_2", "claude-opus-5-5", "2026-12-07T10:05:00Z", 2, 100, 1000, 20),
            {"type": "assistant", "timestamp": "2026-12-07T10:06:00Z",
             "message": {"id": "x", "model": "<synthetic>", "usage": {"input_tokens": 99}}},
            {"type": "ai-title", "aiTitle": "Example port", "sessionId": LEAD},
            {"type": "cost-state", "sessionId": LEAD, "totalCostUSD": 1.5},
        ])
        agents = project / LEAD / "subagents"
        write_lines(agents / "agent-abc123.jsonl", [
            response("msg_a", "claude-sonnet-5-5", "2026-12-07T10:01:00Z", 1, 500, 2000, 7),
        ])
        (agents / "agent-abc123.meta.json").write_text(json.dumps(
            {"agentType": "porting-researcher", "description": "Research | Example"}))
        write_lines(project / f"{EARLIER}.jsonl", [
            {"type": "custom-title", "customTitle": "Renamed", "sessionId": EARLIER},
            {"type": "ai-title", "aiTitle": "Generated", "sessionId": EARLIER},
            response("msg_e", "claude-opus-5-5", "2026-12-06T09:00:00Z", 5, 0, 0, 5),
        ])
        (self.workspace / "log.md").write_text("# Example — porting log\n\n## Subagents' notes\n\n"
                                               "## Looking: what it cost\n\nPictures: 3.\n")

    def tearDown(self):
        self.dir.cleanup()

    def run_script(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = pr.main(list(args))
        return code, out.getvalue()

    def usage(self, session=LEAD):
        return self.run_script("usage", str(self.workspace), "--session", session, "--projects", str(self.projects))

    def record(self):
        return json.loads((self.workspace / "port.json").read_text())

    def test_records_name_id_and_tokens_for_the_session_and_its_subagents(self):
        code, out = self.usage()
        self.assertEqual(code, 0)
        self.assertIn(f'{LEAD} "Example port"', out)
        session = self.record()["sessions"][LEAD]
        self.assertEqual(session["display_name"], "Example port")
        self.assertEqual(session["main"]["totals"]["responses"], 2)
        self.assertEqual(session["main"]["totals"]["output"], 70)  # msg_1's last line, not both
        self.assertEqual(session["main"]["totals"]["cache_read"], 1000)
        agent = session["subagents"][0]
        self.assertEqual((agent["agent_id"], agent["type"]), ("abc123", "porting-researcher"))
        self.assertEqual(agent["models"], ["claude-sonnet-5-5"])
        whole = session["with_subagents"]
        self.assertEqual(whole["totals"]["responses"], 3)
        self.assertEqual(whole["by_model"]["claude-sonnet-5-5"]["total"], 2508)
        self.assertEqual(whole["totals"]["total_excluding_cache_reads"],
                         whole["totals"]["total"] - whole["totals"]["cache_read"])
        self.assertEqual(session["claude_code_cost_state"], {"totalCostUSD": 1.5})
        self.assertEqual((session["first_activity"], session["last_activity"]),
                         ("2026-12-07T10:00:00Z", "2026-12-07T10:06:00Z"))

    def test_the_session_comes_from_claude_codes_environment(self):
        pr.os.environ["CLAUDE_CODE_SESSION_ID"] = LEAD
        try:
            code, _ = self.run_script("usage", str(self.workspace), "--projects", str(self.projects))
        finally:
            del pr.os.environ["CLAUDE_CODE_SESSION_ID"]
        self.assertEqual(code, 0)
        self.assertIn(LEAD, self.record()["sessions"])

    def test_a_custom_title_wins_and_earlier_sessions_are_refreshed(self):
        self.usage(EARLIER)
        self.usage(LEAD)
        record = self.record()
        self.assertEqual(record["sessions"][EARLIER]["display_name"], "Renamed")
        self.assertEqual(record["totals"]["responses"], 4)

    def test_log_table_is_added_once_then_replaced(self):
        self.usage()
        self.usage()
        log = (self.workspace / "log.md").read_text()
        self.assertEqual(log.count(pr.START), 1)
        self.assertLess(log.index("## Sessions and tokens"), log.index("## Looking: what it cost"))
        self.assertIn("| Example port `11111111` | lead | opus-5-5 | 2 |", log)
        self.assertIn("Research \\| Example", log)  # a pipe in a description doesn't break the table
        self.assertIn("Pictures: 3.", log)

    def test_set_stores_facts_and_refuses_the_scripts_own_keys(self):
        self.usage()
        self.assertEqual(self.run_script("set", str(self.workspace), "rung=3", "status=working")[0], 0)
        record = self.record()
        self.assertEqual((record["rung"], record["status"]), (3, "working"))
        self.assertIn(LEAD, record["sessions"])
        self.assertEqual(self.run_script("set", str(self.workspace), "sessions=1")[0], 2)

    def test_an_unknown_session_fails(self):
        code, _ = self.usage("00000000-0000-0000-0000-000000000000")
        self.assertEqual(code, 1)
        self.assertFalse((self.workspace / "port.json").exists())


if __name__ == "__main__":
    unittest.main()
