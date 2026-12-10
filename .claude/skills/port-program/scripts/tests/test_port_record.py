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
            code, _ = self.run_script("usage", str(self.workspace), "--projects", str(self.projects), "--find-wait", "0")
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

    def test_user_input_is_counted_with_its_waits(self):
        def human(stamp, text):
            return {"type": "user", "timestamp": stamp, "origin": {"kind": "human"},
                    "message": {"role": "user", "content": [{"type": "text", "text": text}]}}

        def said(stamp, text, tool=None):
            content = [{"type": "text", "text": text}] + ([tool] if tool else [])
            return {"type": "assistant", "timestamp": stamp,
                    "message": {"id": f"m{stamp}", "model": "claude-opus-5-5", "content": content,
                                "usage": {"input_tokens": 1, "output_tokens": 1}}}

        def result(stamp, tool_id, text, error=False):
            return {"type": "user", "timestamp": stamp, "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": tool_id, "content": text, "is_error": error}]}}

        question = {"type": "tool_use", "id": "q1", "name": "AskUserQuestion",
                    "input": {"questions": [{"question": "Which disc?"}]}}
        write_lines(self.projects / "-repo" / f"{LEAD}.jsonl", [
            {"type": "ai-title", "aiTitle": "Input port", "sessionId": LEAD},
            human("2026-12-07T10:00:00Z", "Port it"),
            said("2026-12-07T10:01:00Z", "Asking.", question),
            result("2026-12-07T10:11:00Z", "q1", "Disc 2"),
            said("2026-12-07T10:12:00Z", "Mentioning `[Action needed]` isn't a request."),
            said("2026-12-07T10:13:00Z", "**[Action needed]** Insert disc 2."),
            {"type": "system", "timestamp": "2026-12-07T10:19:00Z"},  # bookkeeping: not the agent's work
            human("2026-12-07T10:20:00Z", "Continue."),
            said("2026-12-07T10:21:00Z", "Running.", {"type": "tool_use", "id": "b1", "name": "Bash", "input": {}}),
            result("2026-12-07T10:21:30Z", "b1", "The user doesn't want to proceed with this tool use.", error=True),
            {"type": "user", "timestamp": "2026-12-07T10:22:00Z",
             "message": {"role": "user", "content": [{"type": "text", "text": "[Request interrupted by user]"}]}},
            {"type": "user", "timestamp": "2026-12-07T10:23:00Z",
             "origin": {"kind": "peer", "name": "wine-builds", "body": "A fix is ready"},
             "message": {"role": "user", "content": "<cross-session-message>A fix is ready</cross-session-message>"}},
        ])
        self.usage()
        got = self.record()["sessions"][LEAD]["user_input"]
        self.assertEqual({key: got[key] for key in ("prompts", "nudges", "questions", "action_needed", "interrupts",
                                                     "refused_by_user", "peer_messages")},
                         {"prompts": 2, "nudges": 1, "questions": 1, "action_needed": 1, "interrupts": 1,
                          "refused_by_user": 1, "peer_messages": 1})
        self.assertEqual(got["waiting_seconds"], 600 + 420)  # the answer's 10 min and the nudge's 7
        self.assertEqual([e["kind"] for e in got["events"]],
                         ["prompt", "question", "answer", "action-needed", "nudge", "refused", "interrupt", "peer"])
        self.assertEqual(got["events"][3]["text"], "Insert disc 2.")
        self.assertEqual(self.record()["user_input_totals"]["prompts"], 2)
        log = (self.workspace / "log.md").read_text()
        self.assertIn("| Input port `11111111` | 2 | 1 | 1 | 1 | 1 | 1 | 1 | 17m |", log)
        self.assertIn("nudge, after 7m: Continue.", log)
        self.assertLess(log.index("## User input"), log.index("## Sessions and tokens"))

    def test_activity_is_counted_for_the_session_and_its_subagents(self):
        def call(stamp, tool_id, name, command=None):
            tool = {"type": "tool_use", "id": tool_id, "name": name, "input": {"command": command} if command else {}}
            return {"type": "assistant", "timestamp": stamp,
                    "message": {"id": f"m{tool_id}", "model": "claude-opus-5-5", "content": [tool],
                                "usage": {"input_tokens": 1, "output_tokens": 1}}}

        def result(stamp, tool_id, content, error=False):
            return {"type": "user", "timestamp": stamp, "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": tool_id, "content": content, "is_error": error}]}}

        image = [{"type": "image", "source": {"type": "base64", "data": ""}}, {"type": "text", "text": "shot"}]
        write_lines(self.projects / "-repo" / f"{LEAD}.jsonl", [
            call("2026-12-07T10:00:00Z", "t1", "Bash", "./run-in --purpose x -- wrapp build --bundle b"),
            result("2026-12-07T10:00:01Z", "t1", "ok"),
            call("2026-12-07T10:00:02Z", "t1", "Bash", "./run-in --purpose x -- wrapp build --bundle b"),  # same id
            call("2026-12-07T10:00:03Z", "t2", "mcp__screen-slots__run", "./sc wrapp run --bundle b"),
            result("2026-12-07T10:00:04Z", "t2", "failed", error=True),
            call("2026-12-07T10:00:05Z", "t3", "Bash", "./sc wrapp build --help"),
            call("2026-12-07T10:00:06Z", "t4", "mcp__screen-slots__screenshot"),
            result("2026-12-07T10:00:07Z", "t4", image),
            {"type": "system", "subtype": "compact_boundary", "timestamp": "2026-12-07T10:00:08Z"},
        ])
        self.usage()
        session = self.record()["sessions"][LEAD]
        main = session["main"]["activity"]
        self.assertEqual(main["tool_calls"], {"Bash": 2, "screen-slots:run": 1, "screen-slots:screenshot": 1})
        self.assertEqual({key: main[key] for key in ("images_viewed", "failed_tool_calls", "compactions", "builds",
                                                      "wrapp_launches")},
                         {"images_viewed": 1, "failed_tool_calls": 1, "compactions": 1, "builds": 1,
                          "wrapp_launches": 1})
        self.assertEqual(session["subagents"][0]["activity"]["tool_calls"], {})
        self.assertEqual(session["with_subagents"]["activity"]["tool_calls"]["Bash"], 2)
        self.assertIn("| Example port `11111111` | lead | 4 | 1 | 1 | 1 | 1 | 1 | Bash 2,", (
            self.workspace / "log.md").read_text().replace("(untitled)", "Example port"))

    def test_summary_puts_ports_side_by_side(self):
        self.usage()
        self.run_script("set", str(self.workspace), "rung=3", "status=done")
        (self.workspace.parent / "freeware-unrecorded").mkdir()
        code, out = self.run_script("summary", str(self.workspace.parent), "--json")
        self.assertEqual(code, 0)
        ports = json.loads(out)
        self.assertEqual([(p["port"], p["recorded"]) for p in ports],
                         [("freeware-example", True), ("freeware-unrecorded", False)])
        port = ports[0]
        self.assertEqual((port["rung"], port["status"], port["sessions"], port["subagents"]), (3, "done", 1, 1))
        self.assertEqual(port["span_seconds"], 360)
        code, out = self.run_script("summary", str(self.workspace.parent))
        self.assertIn("| freeware-example | 3 | done | 2026-12-07 | 6m | 1 (1) |", out)
        self.assertIn("| freeware-unrecorded | no port.json |", out)

    def add_nested_agents(self):
        """A porter (abc123's sibling) the lead started, and a player that porter started."""
        agents = self.projects / "-repo" / LEAD / "subagents"
        write_lines(agents / "agent-porter1.jsonl", [
            response("msg_p", "claude-opus-5-5", "2026-12-07T10:02:00Z", 4, 100, 100, 4)])
        (agents / "agent-porter1.meta.json").write_text(json.dumps(
            {"agentType": "general-purpose", "description": "Port Example"}))
        write_lines(agents / "agent-player1.jsonl", [
            response("msg_q", "claude-sonnet-5-5", "2026-12-07T10:03:00Z", 6, 10, 10, 6)])
        (agents / "agent-player1.meta.json").write_text(json.dumps(
            {"agentType": "porting-player", "description": "Play Example", "parentAgentId": "porter1"}))
        return agents

    def test_nested_subagents_sit_under_the_one_that_started_them(self):
        self.add_nested_agents()
        self.usage()
        agents = self.record()["sessions"][LEAD]["subagents"]
        self.assertEqual([(a["agent_id"], a["depth"]) for a in agents],
                         [("abc123", 1), ("porter1", 1), ("player1", 2)])
        log = (self.workspace / "log.md").read_text()
        self.assertIn("| ↳↳ Play Example `player1` | porting-player |", log)

    def test_agent_records_only_that_subagent_and_those_it_started(self):
        self.add_nested_agents()
        self.usage()
        code, out = self.run_script("usage", str(self.workspace), "--session", LEAD, "--agent", "porter",
                                    "--projects", str(self.projects))
        self.assertEqual(code, 0)
        record = self.record()
        # The whole session held this port's work and others': it's replaced, not counted beside it.
        self.assertEqual(list(record["sessions"]), [f"{LEAD}/porter1"])
        entry = record["sessions"][f"{LEAD}/porter1"]
        self.assertEqual((entry["display_name"], entry["agent_type"]), ("Port Example", "general-purpose"))
        self.assertEqual([a["agent_id"] for a in entry["subagents"]], ["player1"])
        self.assertEqual(entry["with_subagents"]["totals"]["responses"], 2)
        self.assertEqual(record["totals"]["responses"], 2)
        log = (self.workspace / "log.md").read_text()
        self.assertIn("| Port Example `11111111/porter1` | general-purpose | opus-5-5 | 1 |", log)
        self.assertIn("| ↳ Play Example `player1` |", log)
        self.assertNotIn("Research", log)
        # Read again by a later run, it stays scoped to its subagent.
        self.usage(EARLIER)
        self.assertEqual(self.record()["sessions"][f"{LEAD}/porter1"]["with_subagents"]["totals"]["responses"], 2)

    def test_an_unknown_agent_fails(self):
        code, _ = self.run_script("usage", str(self.workspace), "--session", LEAD, "--agent", "nobody",
                                  "--projects", str(self.projects))
        self.assertEqual(code, 1)

    def test_a_subagent_running_usage_records_its_own_part(self):
        agents = self.add_nested_agents()
        call = {"type": "tool_use", "id": "u1", "name": "Bash", "input": {
            "command": f"python3 -I scripts/port-record.py usage {self.workspace}"}}
        finished = {"type": "tool_use", "id": "u0", "name": "Bash", "input": {
            "command": f"python3 -I scripts/port-record.py usage {self.workspace}"}}
        write_lines(agents / "agent-porter1.jsonl", [
            response("msg_p", "claude-opus-5-5", "2026-12-07T10:02:00Z", 4, 100, 100, 4),
            # The lead's earlier call has its result; the porter's is still running.
            {"type": "assistant", "timestamp": "2026-12-07T10:04:00Z",
             "message": {"id": "msg_u", "model": "claude-opus-5-5", "content": [call], "usage": {}}}])
        write_lines(self.projects / "-repo" / f"{LEAD}.jsonl", [
            {"type": "assistant", "timestamp": "2026-12-07T10:00:00Z",
             "message": {"id": "msg_l", "model": "claude-opus-5-5", "content": [finished], "usage": {}}},
            {"type": "user", "timestamp": "2026-12-07T10:00:01Z", "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": "u0", "content": "ok"}]}}])
        pr.os.environ["CLAUDE_CODE_SESSION_ID"] = LEAD
        try:
            code, _ = self.run_script("usage", str(self.workspace), "--projects", str(self.projects),
                                      "--find-wait", "0")
            self.assertEqual(code, 0)
            self.assertEqual(list(self.record()["sessions"]), [f"{LEAD}/porter1"])
            self.run_script("usage", str(self.workspace), "--projects", str(self.projects), "--whole-session")
            self.assertEqual(list(self.record()["sessions"]), [LEAD])
        finally:
            del pr.os.environ["CLAUDE_CODE_SESSION_ID"]

    def test_an_unknown_session_fails(self):
        code, _ = self.usage("00000000-0000-0000-0000-000000000000")
        self.assertEqual(code, 1)
        self.assertFalse((self.workspace / "port.json").exists())


if __name__ == "__main__":
    unittest.main()
