#!/usr/bin/env python3
"""Keep a port's machine-readable record, port.json, beside its log.md.

  port-record.py usage <workspace>             record this session's name, id and tokens
  port-record.py usage <workspace> --json      ...and print the whole record as JSON
  port-record.py usage <workspace> --session <id>   another session (one run elsewhere, say)
  port-record.py set <workspace> rung=3 status=working bundle=freeware/foo
  port-record.py show <workspace>              a one-line summary per session

<workspace> is the port's folder, `.local/porting/<namespace>-<name>/`.

`usage` finds this session from CLAUDE_CODE_SESSION_ID, which Claude Code sets
in every shell it runs, reads its transcript (and each subagent's) from
Claude Code's projects folder, and writes into port.json under
`sessions.<id>`: the session's display name (its title, as the chat list shows
it), its model, when it was active, and its tokens by model for the session
itself, for each subagent it started (type, description, id) and in total.
Every other session port.json already lists is read again too, so one that
ended without a last `usage` is brought up to date by the next run. It then
rewrites the "Sessions and tokens" table in log.md between its markers (it adds
the section if the log has none), so the log and the record agree.

Tokens are summed from each response's `usage`, once per message id. Cache
reads are counted apart from the rest: each call re-reads the conversation from
the cache, so they dwarf the others while costing about a tenth as much each.
Claude Code's own running total (`cost-state`: dollars, and side calls such as
web search's that leave no message in a transcript) is copied in as
`claude_code_cost_state` when the transcript has one; it's written only now and
then, so it can be behind the summed figures.

`set` stores other facts a script may want to read (rung, status, bundle,
route, program), each value parsed as JSON where it can be (3, true, null) and
kept as text otherwise.

Only the standard library; run with python3 -I. It reads transcripts, never runs them.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

SCHEMA = 1
RECORD = "port.json"
LOG = "log.md"
START = "<!-- port-record:sessions:start -->"
END = "<!-- port-record:sessions:end -->"
SECTION = "## Sessions and tokens"
# Where a log without the section gets it: before this heading if it's there.
INSERT_BEFORE = "## Looking: what it cost"
KINDS = ("input", "cache_write", "cache_read", "output")


def projects_root() -> Path:
    config = os.environ.get("CLAUDE_CONFIG_DIR")
    return (Path(config) if config else Path.home() / ".claude") / "projects"


def find_transcript(session_id: str, root: Path) -> Path | None:
    found = sorted(root.glob(f"*/{session_id}.jsonl"), key=lambda p: p.stat().st_mtime, reverse=True)
    return found[0] if found else None


def empty() -> dict:
    return {kind: 0 for kind in KINDS} | {"responses": 0}


def add(into: dict, usage: dict) -> None:
    for kind in KINDS + ("responses",):
        into[kind] = into.get(kind, 0) + usage.get(kind, 0)


def with_total(counts: dict) -> dict:
    """The counts, with `total` (every token) and `total_excluding_cache_reads`."""
    total = sum(counts.get(kind, 0) for kind in KINDS)
    return counts | {"total": total, "total_excluding_cache_reads": total - counts.get("cache_read", 0)}


def read_transcript(path: Path) -> dict:
    """Usage by model, active span, title and Claude Code's cost-state, from one JSONL file."""
    responses: dict[str, tuple[str, dict]] = {}
    first = last = None
    ai_title = custom_title = cost_state = None
    with path.open(encoding="utf-8", errors="replace") as lines:
        for number, line in enumerate(lines):
            try:
                entry = json.loads(line)
            except json.JSONDecodeError:
                continue  # a line being written as we read
            if not isinstance(entry, dict):
                continue
            kind = entry.get("type")
            if kind == "ai-title" and entry.get("aiTitle"):
                ai_title = entry["aiTitle"]
            elif kind == "custom-title" and entry.get("customTitle"):
                custom_title = entry["customTitle"]
            elif kind == "cost-state":
                cost_state = {key: value for key, value in entry.items() if key not in ("type", "sessionId")}
            stamp = entry.get("timestamp")
            if isinstance(stamp, str):
                first = first or stamp
                last = stamp
            message = entry.get("message")
            if not isinstance(message, dict) or not isinstance(message.get("usage"), dict):
                continue
            model = message.get("model") or "unknown"
            if model == "<synthetic>":
                continue  # Claude Code's own placeholder, not a call
            # A response is logged once per content block, each with its usage: keep the last.
            responses[message.get("id") or entry.get("uuid") or f"line-{number}"] = (model, message["usage"])
    by_model: dict[str, dict] = {}
    for model, usage in responses.values():
        add(by_model.setdefault(model, empty()), {
            "input": usage.get("input_tokens", 0) or 0,
            "cache_write": usage.get("cache_creation_input_tokens", 0) or 0,
            "cache_read": usage.get("cache_read_input_tokens", 0) or 0,
            "output": usage.get("output_tokens", 0) or 0,
            "responses": 1,
        })
    return {
        "title": custom_title or ai_title,
        "first_activity": first,
        "last_activity": last,
        "by_model": by_model,
        "cost_state": cost_state,
    }


def summarise(by_model: dict) -> dict:
    total = empty()
    for counts in by_model.values():
        add(total, counts)
    return {
        "models": sorted(by_model, key=lambda m: -by_model[m]["responses"]),
        "by_model": {model: with_total(counts) for model, counts in sorted(by_model.items())},
        "totals": with_total(total),
    }


def read_session(session_id: str, transcript: Path) -> dict:
    main = read_transcript(transcript)
    subagents = []
    folder = transcript.with_suffix("") / "subagents"
    for path in sorted(folder.glob("agent-*.jsonl")) if folder.is_dir() else []:
        agent_id = path.stem.removeprefix("agent-")
        meta: dict = {}
        meta_path = path.with_suffix(".meta.json")
        if meta_path.is_file():
            try:
                meta = json.loads(meta_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                meta = {}
        read = read_transcript(path)
        subagents.append({
            "agent_id": agent_id,
            "type": meta.get("agentType"),
            "description": meta.get("description"),
            "first_activity": read["first_activity"],
            "last_activity": read["last_activity"],
        } | summarise(read["by_model"]))
    subagents.sort(key=lambda agent: agent["first_activity"] or "")
    everything: dict[str, dict] = {}
    for model, counts in main["by_model"].items():
        add(everything.setdefault(model, empty()), counts)
    for agent in subagents:
        for model, counts in agent["by_model"].items():
            add(everything.setdefault(model, empty()), counts)
    record = {
        "session_id": session_id,
        "display_name": main["title"],
        "first_activity": main["first_activity"],
        "last_activity": main["last_activity"],
        "transcript": str(transcript),
        "main": summarise(main["by_model"]),
        "subagents": subagents,
        "with_subagents": summarise(everything),
    }
    if main["cost_state"]:
        record["claude_code_cost_state"] = main["cost_state"]
    return record


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def load(workspace: Path) -> dict:
    path = workspace / RECORD
    if not path.is_file():
        return {"schema": SCHEMA, "sessions": {}}
    record = json.loads(path.read_text(encoding="utf-8"))
    record.setdefault("sessions", {})
    return record


def save(workspace: Path, record: dict) -> None:
    record["schema"] = SCHEMA
    record["updated"] = now()
    totals = empty()
    for session in record["sessions"].values():
        add(totals, session.get("with_subagents", {}).get("totals", {}))
    record["totals"] = with_total(totals)
    write_atomically(workspace / RECORD, json.dumps(record, indent=2, ensure_ascii=False) + "\n")


def write_atomically(path: Path, text: str) -> None:
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    with os.fdopen(handle, "w", encoding="utf-8") as out:
        out.write(text)
    os.replace(temporary, path)


def short(number: int) -> str:
    if number >= 1_000_000:
        return f"{number / 1_000_000:.1f}M"
    if number >= 10_000:
        return f"{number / 1000:.0f}k"
    return f"{number:,}"


def row(name: str, who: str, models: list[str], totals: dict) -> str:
    cells = [name, who, ", ".join(m.removeprefix("claude-") for m in models) or "–", str(totals.get("responses", 0))]
    cells += [short(totals.get(kind, 0)) for kind in KINDS]
    cells.append(short(totals.get("total_excluding_cache_reads", 0)))
    return "| " + " | ".join(cell.replace("|", "\\|") for cell in cells) + " |"


def table(record: dict) -> str:
    lines = [
        START,
        f"Written by `scripts/port-record.py usage` from the sessions' transcripts ({record['updated']}); "
        "rerun it rather than editing this. `port.json` has the detail.",
        "",
        "| Session | Who | Models | Responses | Input | Cache write | Cache read | Output | Total less cache reads |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    sessions = sorted(record["sessions"].values(), key=lambda s: s.get("first_activity") or "")
    for session in sessions:
        name = f"{session.get('display_name') or '(untitled)'} `{session['session_id'][:8]}`"
        lines.append(row(name, "lead", session["main"]["models"], session["main"]["totals"]))
        for agent in session["subagents"]:
            what = f"↳ {agent.get('description') or agent['agent_id']} `{agent['agent_id'][:8]}`"
            lines.append(row(what, agent.get("type") or "subagent", agent["models"], agent["totals"]))
        if session["subagents"]:
            lines.append(row("  with its subagents", "", session["with_subagents"]["models"],
                             session["with_subagents"]["totals"]))
    if len(sessions) > 1:
        models = sorted({model for session in sessions for model in session["with_subagents"]["models"]})
        lines.append(row("**All sessions**", "", models, record["totals"]))
    lines.append(END)
    return "\n".join(lines)


def update_log(workspace: Path, record: dict) -> bool:
    path = workspace / LOG
    if not path.is_file():
        return False
    text = path.read_text(encoding="utf-8")
    block = table(record)
    if START in text and END in text:
        before, rest = text.split(START, 1)
        after = rest.split(END, 1)[1]
        text = before + block + after
    else:
        section = f"{SECTION}\n\n{block}\n\n"
        if f"\n{INSERT_BEFORE}" in text:
            text = text.replace(f"\n{INSERT_BEFORE}", f"\n{section}{INSERT_BEFORE}", 1)
        else:
            text = text.rstrip("\n") + f"\n\n{section.rstrip()}\n"
    write_atomically(path, text)
    return True


def summary_line(session: dict) -> str:
    main = session["main"]["totals"]
    whole = session["with_subagents"]["totals"]
    agents = len(session["subagents"])
    return (f"{session['session_id']} \"{session.get('display_name') or '(untitled)'}\": "
            f"{main['responses']} responses, {short(main['total_excluding_cache_reads'])} tokens less cache reads "
            f"({short(main['cache_read'])} cache reads); with {agents} subagent{'s' if agents != 1 else ''}: "
            f"{short(whole['total_excluding_cache_reads'])} ({short(whole['cache_read'])} cache reads)")


def command_usage(args: argparse.Namespace) -> int:
    workspace = Path(args.workspace)
    if not workspace.is_dir():
        print(f"port-record: no workspace at {workspace}", file=sys.stderr)
        return 2
    session_id = args.session or os.environ.get("CLAUDE_CODE_SESSION_ID")
    if not session_id:
        print("port-record: CLAUDE_CODE_SESSION_ID isn't set (not run by Claude Code?): pass --session <id>",
              file=sys.stderr)
        return 2
    root = Path(args.projects) if args.projects else projects_root()
    record = load(workspace)
    ids = [session_id] + [known for known in record["sessions"] if known != session_id]
    missing = []
    for known in ids:
        transcript = find_transcript(known, root)
        if transcript is None:
            missing.append(known)
            continue
        old = record["sessions"].get(known, {})
        fresh = read_session(known, transcript)
        fresh["recorded"] = now()
        # A subagent whose file has gone keeps the figures it had.
        seen = {agent["agent_id"] for agent in fresh["subagents"]}
        fresh["subagents"] += [agent for agent in old.get("subagents", []) if agent["agent_id"] not in seen]
        record["sessions"][known] = fresh
    if session_id in missing:
        print(f"port-record: no transcript for session {session_id} under {root}", file=sys.stderr)
        return 1
    save(workspace, record)
    logged = update_log(workspace, record)
    if args.json:
        print(json.dumps(record, indent=2, ensure_ascii=False))
    else:
        print(summary_line(record["sessions"][session_id]))
        print(f"wrote {workspace / RECORD}" + (f" and the table in {workspace / LOG}" if logged else
                                                f" ({LOG} not found, so no table)"))
    for known in missing:
        print(f"note: no transcript here for earlier session {known}; its figures are as last recorded")
    return 0


def command_set(args: argparse.Namespace) -> int:
    workspace = Path(args.workspace)
    if not workspace.is_dir():
        print(f"port-record: no workspace at {workspace}", file=sys.stderr)
        return 2
    record = load(workspace)
    for pair in args.pairs:
        key, separator, value = pair.partition("=")
        if not separator or not key or key in ("schema", "sessions", "totals", "updated"):
            print(f"port-record: can't set {pair!r} (want key=value; schema, sessions, totals and updated "
                  "are the script's)", file=sys.stderr)
            return 2
        try:
            record[key] = json.loads(value)
        except json.JSONDecodeError:
            record[key] = value
    save(workspace, record)
    print(f"wrote {workspace / RECORD}")
    return 0


def command_show(args: argparse.Namespace) -> int:
    record = load(Path(args.workspace))
    facts = {key: value for key, value in record.items() if key not in ("schema", "sessions", "totals", "updated")}
    if facts:
        print(", ".join(f"{key}={json.dumps(value)}" for key, value in facts.items()))
    for session in sorted(record["sessions"].values(), key=lambda s: s.get("first_activity") or ""):
        print(summary_line(session))
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    usage = commands.add_parser("usage", help="record this session's name, id and tokens")
    usage.add_argument("workspace")
    usage.add_argument("--session", help="a session id (default: $CLAUDE_CODE_SESSION_ID)")
    usage.add_argument("--projects", help="Claude Code's projects folder (default: ~/.claude/projects)")
    usage.add_argument("--json", action="store_true", help="print the whole record")
    usage.set_defaults(run=command_usage)
    setter = commands.add_parser("set", help="store facts such as rung=3 status=working")
    setter.add_argument("workspace")
    setter.add_argument("pairs", nargs="+", metavar="key=value")
    setter.set_defaults(run=command_set)
    show = commands.add_parser("show", help="a line per session")
    show.add_argument("workspace")
    show.set_defaults(run=command_show)
    args = parser.parse_args(argv)
    return args.run(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
