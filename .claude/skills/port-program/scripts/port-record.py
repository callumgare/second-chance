#!/usr/bin/env python3
"""Keep a port's machine-readable record, port.json, beside its log.md.

  port-record.py usage <workspace>             record this session's name, id and tokens
  port-record.py usage <workspace> --json      ...and print the whole record as JSON
  port-record.py usage <workspace> --session <id>   another session (one run elsewhere, say)
  port-record.py set <workspace> rung=3 status=working bundle=freeware/foo
  port-record.py show <workspace>              a one-line summary per session
  port-record.py summary [<porting folder>]    a row per port, from every port.json (--json for all)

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

It also counts each time the person stepped in or was asked (`user_input`):
prompts they typed (and how many only said "continue"), questions put to them
with AskUserQuestion, requests in prose marked [Action needed], interrupts,
tool calls they refused, messages from other sessions, and roughly how long
the port waited on them. It lists each one in the log's "User input" table,
under which the agent says why it was needed.

And what the agent did (`activity`, for the session, each subagent and both):
tool calls by tool, pictures it was shown, failed tool calls, compactions, and
builds and wrapp launches run through sc, ./run-in or wrapp-builder (an engine
started by hand isn't counted).

`summary` puts every port's record side by side: rung, status, when it
started and how long it ran, sessions, tokens, what it needed from the user
and what it did. That's what to compare when changing the procedure.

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
import re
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
INPUT_START = "<!-- port-record:user-input:start -->"
INPUT_END = "<!-- port-record:user-input:end -->"
INPUT_SECTION = "## User input"
# A typed prompt that only tells the agent to carry on.
NUDGE = re.compile(r"^\W*(continue|keep going|go on|carry on|go ahead|proceed|resume|yes,? continue)\W*$",
                   re.IGNORECASE)
# The marker the person's instructions put before a request in prose; in code formatting it's only a mention.
ACTION_NEEDED = re.compile(r"(?<!`)\[Action needed\](?!`)")
REFUSED_BY_USER = "doesn't want to proceed with this tool use"
REFUSED_BY_CLASSIFIER = "denied by the Claude Code auto mode classifier"
BUILD = re.compile(r"\bwrapp(?:-builder)? build\b")
LAUNCH = re.compile(r"\bwrapp run\b|\bpuppet start\b")
HELP = re.compile(r"(?:^|\s)(?:--help|-h)(?:\s|$)")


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
    activity = new_activity()
    seen_tools: set = set()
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
            count_activity(activity, seen_tools, entry, message if isinstance(message, dict) else {})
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
        "activity": activity,
    }


def seconds_between(earlier: str | None, later: str | None) -> float:
    try:
        start = datetime.fromisoformat(earlier.replace("Z", "+00:00"))  # type: ignore[union-attr]
        end = datetime.fromisoformat(later.replace("Z", "+00:00"))  # type: ignore[union-attr]
    except (AttributeError, ValueError):
        return 0.0
    return max(0.0, (end - start).total_seconds())


def text_of(content) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(block.get("text", "") for block in content
                         if isinstance(block, dict) and block.get("type") == "text")
    return ""


def tool_result_text(block: dict) -> str:
    content = block.get("content")
    return content if isinstance(content, str) else text_of(content)


def read_user_input(path: Path) -> dict:
    """Each time the person stepped in or was asked, from the lead's transcript.

    Counted: prompts the person typed (`origin.kind` human), split into nudges
    ("continue", "keep going") and the rest; questions asked through
    AskUserQuestion and the time each waited for its answer; requests in prose
    marked **[Action needed]**; interrupts; tool calls the person refused, and
    those the permission classifier refused; and messages from other sessions,
    which aren't the person but are input the port didn't make itself.
    `waiting_seconds` is the time from the transcript's last line before each
    typed prompt, plus each question's wait: roughly how long the port sat
    waiting on the person (or on nobody being there).
    """
    events: list[dict] = []
    counts = {name: 0 for name in ("prompts", "nudges", "questions", "action_needed", "interrupts",
                                   "refused_by_user", "refused_by_classifier", "peer_messages")}
    waiting = 0.0
    previous = None
    asked: dict[str, str | None] = {}
    with path.open(encoding="utf-8", errors="replace") as lines:
        for line in lines:
            try:
                entry = json.loads(line)
            except json.JSONDecodeError:
                continue
            if not isinstance(entry, dict):
                continue
            stamp = entry.get("timestamp") if isinstance(entry.get("timestamp"), str) else None
            message = entry.get("message") if isinstance(entry.get("message"), dict) else {}
            content = message.get("content")
            origin = entry.get("origin") if isinstance(entry.get("origin"), dict) else {}
            if entry.get("type") == "user" and not entry.get("isSidechain"):
                text = text_of(content).strip()
                if origin.get("kind") == "human" and not entry.get("isMeta"):
                    nudge = bool(NUDGE.match(text))
                    counts["prompts"] += 1
                    counts["nudges"] += nudge
                    wait = seconds_between(previous, stamp) if previous else 0.0
                    waiting += wait
                    events.append({"at": stamp, "kind": "nudge" if nudge else "prompt",
                                   "waited_seconds": round(wait), "text": text[:300]})
                elif origin.get("kind") == "peer":
                    counts["peer_messages"] += 1
                    events.append({"at": stamp, "kind": "peer", "from": origin.get("name"),
                                   "text": str(origin.get("body", ""))[:300]})
                elif text.startswith("[Request interrupted by user"):
                    counts["interrupts"] += 1
                    events.append({"at": stamp, "kind": "interrupt"})
                for block in content if isinstance(content, list) else []:
                    if not isinstance(block, dict) or block.get("type") != "tool_result":
                        continue
                    result = tool_result_text(block)
                    if block.get("tool_use_id") in asked:
                        wait = seconds_between(asked.pop(block["tool_use_id"]), stamp)
                        waiting += wait
                        events.append({"at": stamp, "kind": "answer", "waited_seconds": round(wait),
                                       "text": result[:300]})
                    elif block.get("is_error") and REFUSED_BY_USER in result:
                        counts["refused_by_user"] += 1
                        events.append({"at": stamp, "kind": "refused", "text": result[:300]})
                    elif block.get("is_error") and REFUSED_BY_CLASSIFIER in result:
                        counts["refused_by_classifier"] += 1
            elif entry.get("type") == "assistant":
                for block in content if isinstance(content, list) else []:
                    if not isinstance(block, dict):
                        continue
                    if block.get("type") == "tool_use" and block.get("name") == "AskUserQuestion":
                        if block.get("id") not in asked:
                            counts["questions"] += 1
                            asked[block.get("id")] = stamp
                            questions = (block.get("input") or {}).get("questions") or []
                            events.append({"at": stamp, "kind": "question", "text": "; ".join(
                                str(q.get("question", "")) for q in questions if isinstance(q, dict))[:300]})
                    elif block.get("type") == "text" and ACTION_NEEDED.search(block.get("text", "")):
                        counts["action_needed"] += 1
                        after = ACTION_NEEDED.split(block["text"], 1)[1]
                        events.append({"at": stamp, "kind": "action-needed", "text": after.strip(" *")[:300]})
            # The wait is from the agent's last work (a reply or a tool's result), not Claude Code's
            # own bookkeeping lines, and the first prompt waited for nothing.
            worked = entry.get("type") == "assistant" or (
                entry.get("type") == "user" and isinstance(content, list)
                and any(isinstance(b, dict) and b.get("type") == "tool_result" for b in content))
            if stamp and worked and not entry.get("isSidechain"):
                previous = stamp
    return counts | {"waiting_seconds": round(waiting), "events": events}


def new_activity() -> dict:
    return {"tool_calls": {}, "images_viewed": 0, "failed_tool_calls": 0, "compactions": 0,
            "builds": 0, "wrapp_launches": 0}


def tool_name(name: str) -> str:
    """mcp__screen-slots__run → screen-slots:run."""
    if name.startswith("mcp__"):
        server, _, tool = name[5:].partition("__")
        return f"{server}:{tool}"
    return name


def count_activity(activity: dict, seen: set, entry: dict, message: dict) -> None:
    """What the agent did: its tool calls, the pictures it was shown, builds and launches, compactions.

    Builds and launches are those run through sc, ./run-in or wrapp-builder (`wrapp build`, `wrapp run`,
    `puppet start`), from Bash or Screen Slots' run; an engine started by hand isn't counted, as its command
    doesn't reliably say so.
    """
    activity["compactions"] += entry.get("subtype") == "compact_boundary"
    content = message.get("content")
    for block in content if isinstance(content, list) else []:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "tool_use" and block.get("id") not in seen:
            seen.add(block.get("id"))
            name = tool_name(str(block.get("name", "?")))
            activity["tool_calls"][name] = activity["tool_calls"].get(name, 0) + 1
            command = (block.get("input") or {}).get("command")
            if isinstance(command, str) and not HELP.search(command):
                activity["builds"] += len(BUILD.findall(command))
                activity["wrapp_launches"] += len(LAUNCH.findall(command))
        elif block.get("type") == "tool_result":
            activity["failed_tool_calls"] += bool(block.get("is_error"))
            inner = block.get("content")
            activity["images_viewed"] += sum(1 for part in inner if isinstance(part, dict)
                                             and part.get("type") == "image") if isinstance(inner, list) else 0


def add_activity(into: dict, more: dict) -> None:
    for key, value in more.items():
        if key == "tool_calls":
            for name, count in value.items():
                into["tool_calls"][name] = into["tool_calls"].get(name, 0) + count
        else:
            into[key] = into.get(key, 0) + value


def sorted_activity(activity: dict) -> dict:
    return activity | {"tool_calls": dict(sorted(activity["tool_calls"].items(), key=lambda item: -item[1]))}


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
            "activity": sorted_activity(read["activity"]),
        } | summarise(read["by_model"]))
    subagents.sort(key=lambda agent: agent["first_activity"] or "")
    everything: dict[str, dict] = {}
    activity = new_activity()
    add_activity(activity, main["activity"])
    for model, counts in main["by_model"].items():
        add(everything.setdefault(model, empty()), counts)
    for agent in subagents:
        add_activity(activity, agent["activity"])
        for model, counts in agent["by_model"].items():
            add(everything.setdefault(model, empty()), counts)
    record = {
        "session_id": session_id,
        "display_name": main["title"],
        "first_activity": main["first_activity"],
        "last_activity": main["last_activity"],
        "transcript": str(transcript),
        "main": summarise(main["by_model"]) | {"activity": sorted_activity(main["activity"])},
        "subagents": subagents,
        "with_subagents": summarise(everything) | {"activity": sorted_activity(activity)},
    }
    record["user_input"] = read_user_input(transcript)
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
    user_input: dict = {}
    for session in record["sessions"].values():
        for key, value in session.get("user_input", {}).items():
            if key != "events":
                user_input[key] = user_input.get(key, 0) + value
    record["user_input_totals"] = user_input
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
    lines += [
        "",
        "| Session | Who | Tool calls | Images viewed | Failed calls | Builds | Wrapp launches | Compactions "
        "| Most used |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for session in sessions:
        name = f"{session.get('display_name') or '(untitled)'} `{session['session_id'][:8]}`"
        lines.append(activity_row(name, "lead", session["main"].get("activity")))
        for agent in session["subagents"]:
            what = f"↳ {agent.get('description') or agent['agent_id']} `{agent['agent_id'][:8]}`"
            lines.append(activity_row(what, agent.get("type") or "subagent", agent.get("activity")))
    lines.append(END)
    return "\n".join(lines)


def replace_block(text: str, start: str, end: str, section: str, block: str, before: str) -> str:
    """Put block between its markers, or add the section holding it before `before` (or at the end)."""
    if start in text and end in text:
        head, rest = text.split(start, 1)
        return head + block + rest.split(end, 1)[1]
    added = f"{section}\n\n{block}\n\n"
    if f"\n{before}" in text:
        return text.replace(f"\n{before}", f"\n{added}{before}", 1)
    return text.rstrip("\n") + f"\n\n{added.rstrip()}\n"


def activity_row(name: str, who: str, activity: dict | None) -> str:
    activity = activity or new_activity()
    calls = activity["tool_calls"]
    top = ", ".join(f"{tool} {count}" for tool, count in sorted(calls.items(), key=lambda item: -item[1])[:3])
    cells = [name, who, str(sum(calls.values())), str(activity["images_viewed"]), str(activity["failed_tool_calls"]),
             str(activity["builds"]), str(activity["wrapp_launches"]), str(activity["compactions"]), top or "–"]
    return "| " + " | ".join(cell.replace("|", "\\|") for cell in cells) + " |"


def update_log(workspace: Path, record: dict) -> bool:
    path = workspace / LOG
    if not path.is_file():
        return False
    text = path.read_text(encoding="utf-8")
    text = replace_block(text, START, END, SECTION, table(record), INSERT_BEFORE)
    text = replace_block(text, INPUT_START, INPUT_END, INPUT_SECTION, input_table(record), SECTION)
    write_atomically(path, text)
    return True


def duration(seconds: int) -> str:
    minutes = round(seconds / 60)
    return f"{minutes // 60}h {minutes % 60:02d}m" if minutes >= 60 else f"{minutes}m"


def one_line(text: str, limit: int = 100) -> str:
    flat = " ".join(text.split()).replace("|", "\\|")
    return flat if len(flat) <= limit else flat[: limit - 1] + "…"


def input_table(record: dict) -> str:
    lines = [
        INPUT_START,
        f"Counted by `scripts/port-record.py usage` from the sessions' transcripts ({record['updated']}); "
        "rerun it rather than editing this. Below the end marker, say why each was needed.",
        "",
        "| Session | Prompts | Of them nudges | Questions asked | [Action needed] in prose | Interrupts "
        "| Refused by you | Messages from other sessions | Waiting |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    sessions = sorted(record["sessions"].values(), key=lambda s: s.get("first_activity") or "")
    for session in sessions:
        got = session.get("user_input")
        if not got:
            continue
        name = f"{session.get('display_name') or '(untitled)'} `{session['session_id'][:8]}`"
        cells = [name] + [str(got[key]) for key in ("prompts", "nudges", "questions", "action_needed",
                                                     "interrupts", "refused_by_user", "peer_messages")]
        cells.append(duration(got["waiting_seconds"]))
        lines.append("| " + " | ".join(cells) + " |")
    listed = [(session, event) for session in sessions for event in session.get("user_input", {}).get("events", [])
              if event["kind"] != "peer"]
    if listed:
        lines.append("")
        for session, event in listed:
            when = (event.get("at") or "")[:16].replace("T", " ")
            waited = f", after {duration(event['waited_seconds'])}" if event.get("waited_seconds", 0) >= 60 else ""
            lines.append(f"- {when} `{session['session_id'][:8]}` {event['kind']}{waited}: "
                         f"{one_line(event.get('text', '')) or '–'}")
    lines.append(INPUT_END)
    return "\n".join(lines)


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
        if not separator or not key or key in ("schema", "sessions", "totals", "updated", "user_input_totals"):
            print(f"port-record: can't set {pair!r} (want key=value; schema, sessions, totals, updated and user_input_totals "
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
    facts = {key: value for key, value in record.items() if key not in ("schema", "sessions", "totals", "updated", "user_input_totals")}
    if facts:
        print(", ".join(f"{key}={json.dumps(value)}" for key, value in facts.items()))
    for session in sorted(record["sessions"].values(), key=lambda s: s.get("first_activity") or ""):
        print(summary_line(session))
    return 0


def default_porting_root() -> Path:
    """The checkout's .local/porting, found from this script's place in .claude/skills/port-program/scripts."""
    return Path(__file__).resolve().parents[4] / ".local" / "porting"


def port_summary(folder: Path) -> dict:
    record = load(folder) if (folder / RECORD).is_file() else None
    if record is None:
        return {"port": folder.name, "recorded": False}
    sessions = list(record["sessions"].values())
    starts = [s["first_activity"] for s in sessions if s.get("first_activity")]
    ends = [s["last_activity"] for s in sessions if s.get("last_activity")]
    activity = new_activity()
    for session in sessions:
        add_activity(activity, session.get("with_subagents", {}).get("activity") or new_activity())
    user = record.get("user_input_totals", {})
    totals = record.get("totals", {})
    return {
        "port": folder.name, "recorded": True,
        "program": record.get("program"), "rung": record.get("rung"), "status": record.get("status"),
        "bundle": record.get("bundle"),
        "sessions": len(sessions), "subagents": sum(len(s.get("subagents", [])) for s in sessions),
        "started": min(starts) if starts else None, "last_activity": max(ends) if ends else None,
        "span_seconds": round(seconds_between(min(starts), max(ends))) if starts and ends else 0,
        "tokens_excluding_cache_reads": totals.get("total_excluding_cache_reads", 0),
        "cache_reads": totals.get("cache_read", 0),
        "prompts": user.get("prompts", 0), "nudges": user.get("nudges", 0), "questions": user.get("questions", 0),
        "action_needed": user.get("action_needed", 0), "waiting_seconds": user.get("waiting_seconds", 0),
        "images_viewed": activity["images_viewed"], "builds": activity["builds"],
        "wrapp_launches": activity["wrapp_launches"], "failed_tool_calls": activity["failed_tool_calls"],
    }


def command_summary(args: argparse.Namespace) -> int:
    root = Path(args.root) if args.root else default_porting_root()
    if not root.is_dir():
        print(f"port-record: no porting folder at {root}", file=sys.stderr)
        return 2
    ports = sorted((port_summary(folder) for folder in root.iterdir() if folder.is_dir()),
                   key=lambda port: (not port["recorded"], port.get("started") or "", port["port"]))
    if args.json:
        print(json.dumps(ports, indent=2, ensure_ascii=False))
        return 0
    print("| Port | Rung | Status | Started | Span | Sessions (subagents) | Tokens less cache reads | Cache reads "
          "| Prompts (nudges) | Questions | Waiting | Images | Builds | Launches |")
    print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for port in ports:
        if not port["recorded"]:
            print(f"| {port['port']} | no port.json | | | | | | | | | | | | |")
            continue
        cells = [port["port"], str(port["rung"] if port["rung"] is not None else "–"), str(port["status"] or "–"),
                 (port["started"] or "")[:10], duration(port["span_seconds"]),
                 f"{port['sessions']} ({port['subagents']})", short(port["tokens_excluding_cache_reads"]),
                 short(port["cache_reads"]), f"{port['prompts']} ({port['nudges']})",
                 str(port["questions"] + port["action_needed"]), duration(port["waiting_seconds"]),
                 str(port["images_viewed"]), str(port["builds"]), str(port["wrapp_launches"])]
        print("| " + " | ".join(cells) + " |")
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
    summary = commands.add_parser("summary", help="a row per port, from every port.json")
    summary.add_argument("root", nargs="?", help="the porting folder (default: the checkout's .local/porting)")
    summary.add_argument("--json", action="store_true", help="every port's figures as JSON")
    summary.set_defaults(run=command_summary)
    args = parser.parse_args(argv)
    return args.run(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
