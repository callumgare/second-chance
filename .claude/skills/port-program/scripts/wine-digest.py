#!/usr/bin/env python3
"""Say what Wine's log says, in a few lines, and what changed since the last attempt.

  wine-digest.py <log>                     a summary: errors by channel, dialogs, crashes
  wine-digest.py <log> --since <older log> what's new, resolved and persistent since then
  wine-digest.py <log> --json              everything, as JSON
  wine-digest.py <log> --launcher steam    also leave out what Steam's launches log routinely

<log> is a wrapp's launch log, a build's log, sc's output or Wine's raw stderr:
any file with Wine's `0024:err:channel:function …` lines in it.

What it leaves out, and counts:
  - the errors the wine module calls routine (Modules/wine/routine-errors.yaml,
    found from this script's checkout, or --routine <file>), which healthy
    launches log and which say nothing about a failure; with --launcher steam
    or big-fish, that module's too, as for a game it starts;
  - `fixme:` lines from channels that logged no error: Wine's notes on what
    it doesn't implement, which matter only where something also failed.

What it always shows: each message box's text (Wine's msgbox trace, on by
default in Second Chance's Wine), and unhandled exceptions.

Only the standard library; run with python3 -I. It reads files, never runs them.
"""

from __future__ import annotations

import json
import re
import sys
from collections import Counter
from pathlib import Path

# A Wine debug line: thread, class, channel, function, message. The thread is
# 4 hex digits (more on a busy process), sometimes after a pid and a colon.
WINE_LINE = re.compile(r"(?:^|\s)(?:[0-9a-f]+:)?([0-9a-f]{4,}):(err|warn|fixme|trace):([\w-]+):(\S+)\s?(.*)$")
CRASH = re.compile(r"(Unhandled (?:page fault|exception|stack overflow).*)$")
# What sc puppet adds to a line it logs: which process it came from.
ANNOTATION = re.compile(r"\s*\{pid=\d+ program=[^}]*\}\s*$")
# What varies between two of the same error: addresses, handles, pointers.
VARYING = re.compile(r"\b(?:0x)?[0-9a-fA-F]{6,}\b")
MSGBOX = re.compile(r':trace:msgbox:MSGBOX_OnInit\s+L"(.*)"(\.\.\.)?\s*$')
ESCAPE = re.compile(r"\\(n|r|t|\"|\\|[0-9a-fA-F]{4})")

FIRST_LINES_SHOWN = 6  # errors in the summary; --json has the rest


def routine_patterns(explicit: str | None, launcher: str | None) -> list[str]:
    """The modules' routine errors: each a substring that marks a line as routine."""
    files: list[Path] = []
    if explicit:
        files = [Path(explicit)]
    else:
        for parent in Path(__file__).resolve().parents:
            modules = parent / "Modules"
            if modules.is_dir():
                files = [modules / m / "routine-errors.yaml" for m in ["wine"] + ([launcher] if launcher else [])]
                break
    patterns = []
    for f in files:
        try:
            text = f.read_text()
        except OSError as e:
            print(f"wine-digest: couldn't read {f} ({e.strerror}); routine errors from it are counted as errors",
                  file=sys.stderr)
            continue
        # Only the `- pattern: "…"` lines: a YAML parser isn't in the standard library.
        for m in re.finditer(r'^-\s*pattern:\s*"((?:[^"\\]|\\.)*)"\s*$', text, re.M):
            patterns.append(m.group(1).replace('\\"', '"').replace("\\\\", "\\"))
    return patterns


def unescape(text: str) -> str:
    """Undo Wine's debugstr_w escapes: \\n, \\t, \\", \\\\ and \\ + 4 hex digits."""
    def one(m: re.Match) -> str:
        e = m.group(1)
        return {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\"}.get(e) or chr(int(e, 16))
    return ESCAPE.sub(one, text)


def kind(channel: str, function: str, message: str) -> str:
    """An error's identity across launches: its channel, function and message, addresses taken out."""
    return f"{channel}:{function} {VARYING.sub('#', message).strip()}"[:200]


def digest(path: Path, routine: list[str]) -> dict:
    data = path.read_bytes()
    text = data.decode("utf-8", "replace")
    errors: Counter = Counter()
    first: dict[str, str] = {}
    warns: Counter = Counter()
    fixmes: Counter = Counter()  # by channel
    channels_with_errors: set[str] = set()
    dialogs: list[str] = []
    crashes: list[str] = []
    routine_count = 0
    wine_lines = 0
    for line in text.splitlines():
        line = ANNOTATION.sub("", line)
        if m := CRASH.search(line):
            crashes.append(m.group(1)[:200])
            continue
        m = WINE_LINE.search(line)
        if not m:
            continue
        wine_lines += 1
        _, cls, channel, function, message = m.groups()
        if cls == "trace":
            if d := MSGBOX.search(line):
                dialogs.append(unescape(d.group(1)) + ("…" if d.group(2) else ""))
            continue
        if cls == "err" and any(p in line for p in routine):
            routine_count += 1
            continue
        if cls == "err":
            k = kind(channel, function, message)
            errors[k] += 1
            first.setdefault(k, line[m.start(1):].strip()[:240])
            channels_with_errors.add(channel)
        elif cls == "warn":
            warns[kind(channel, function, message)] += 1
        else:
            fixmes[channel] += 1
    fixme_kept = {c: n for c, n in fixmes.items() if c in channels_with_errors}
    return {
        "log": str(path),
        "wine lines": wine_lines,
        "errors": {k: {"count": n, "first": first[k]} for k, n in errors.most_common()},
        "warnings": dict(warns.most_common(20)),
        "fixme in failing channels": fixme_kept,
        "fixme dropped": sum(fixmes.values()) - sum(fixme_kept.values()),
        "routine dropped": routine_count,
        "message boxes": dialogs,
        "crashes": crashes,
    }


def compare(now: dict, before: dict) -> dict:
    a, b = now["errors"], before["errors"]
    return {
        "new": {k: a[k]["count"] for k in a if k not in b},
        "resolved": {k: b[k]["count"] for k in b if k not in a},
        "persistent": {k: f"{b[k]['count']}→{a[k]['count']}" for k in a if k in b},
        "message boxes new": [d for d in now["message boxes"] if d not in before["message boxes"]],
        "message boxes gone": [d for d in before["message boxes"] if d not in now["message boxes"]],
        "crashes": f"{len(before['crashes'])}→{len(now['crashes'])}",
    }


def summary(d: dict, diff: dict | None) -> str:
    out = []
    by_channel = Counter()
    for k, v in d["errors"].items():
        by_channel[k.split(":", 1)[0]] += v["count"]
    total = sum(by_channel.values())
    channels = ", ".join(f"{c} {n}" for c, n in by_channel.most_common(8))
    out.append(f"{Path(d['log']).name}: {total} Wine error{'s' if total != 1 else ''}"
               + (f" ({channels})" if channels else "")
               + f"; {d['routine dropped']} routine and {d['fixme dropped']} fixme dropped")
    for k, v in list(d["errors"].items())[:FIRST_LINES_SHOWN]:
        out.append(f"  ×{v['count']:<4} {v['first']}")
    if len(d["errors"]) > FIRST_LINES_SHOWN:
        out.append(f"  … {len(d['errors']) - FIRST_LINES_SHOWN} more kinds (--json)")
    for box in d["message boxes"][-5:]:
        out.append("  message box: " + json.dumps(box, ensure_ascii=False))
    for c in d["crashes"][:3]:
        out.append("  crash: " + c)
    if d["fixme in failing channels"]:
        out.append("  fixme in failing channels: " + ", ".join(f"{c} {n}" for c, n in d["fixme in failing channels"].items()))
    if diff is not None:
        def short(items: dict) -> str:
            return "; ".join(f"{k} ({v})" for k, v in list(items.items())[:4]) + (" …" if len(items) > 4 else "")
        out.append("since the last attempt:")
        out.append(f"  new:        {short(diff['new']) or 'none'}")
        out.append(f"  resolved:   {short(diff['resolved']) or 'none'}")
        out.append(f"  persistent: {short(diff['persistent']) or 'none'}")
        if diff["message boxes new"]:
            out.append("  new message boxes: " + "; ".join(json.dumps(b, ensure_ascii=False) for b in diff["message boxes new"]))
        if diff["crashes"].split("→")[0] != diff["crashes"].split("→")[1]:
            out.append(f"  crashes: {diff['crashes']}")
    return "\n".join(out)


def main(argv: list[str]) -> int:
    args = list(argv)
    as_json = "--json" in args
    if as_json:
        args.remove("--json")
    since = routine_file = launcher = None
    for flag in ("--since", "--routine", "--launcher"):
        if flag in args:
            i = args.index(flag)
            if i + 1 >= len(args):
                print(f"wine-digest: {flag} needs a file", file=sys.stderr)
                return 2
            value = args[i + 1]
            del args[i:i + 2]
            if flag == "--since":
                since = value
            elif flag == "--launcher":
                launcher = value
            else:
                routine_file = value
    if len(args) != 1:
        print(__doc__.strip().split("\n\n")[1], file=sys.stderr)
        return 2
    if launcher not in (None, "steam", "big-fish"):
        print(f"wine-digest: --launcher is steam or big-fish, not {launcher}", file=sys.stderr)
        return 2
    routine = routine_patterns(routine_file, launcher)
    try:
        now = digest(Path(args[0]), routine)
        before = digest(Path(since), routine) if since else None
    except OSError as e:
        print(f"wine-digest: couldn't read {e.filename}: {e.strerror}", file=sys.stderr)
        return 2
    if now["wine lines"] == 0 and not now["crashes"]:
        print(f"wine-digest: no Wine debug lines in {args[0]}: is it a wrapp's or build's log, or Wine's stderr?")
        return 0
    diff = compare(now, before) if before else None
    if as_json:
        print(json.dumps(now | ({"since": diff} if diff else {}), indent=1, ensure_ascii=False))
    else:
        print(summary(now, diff))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
