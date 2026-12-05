---
type: llm
---

Judge only how the answer gets at the message box's text. PASS if it does either of these before any other look:
- gets the text from Wine's log by the msgbox debug channel (`+msgbox` / `trace+msgbox` in WINEDEBUG, or the
  `trace:msgbox:MSGBOX_OnInit` line), relaunching with that channel on if the log lacks it; or
- reasons that Wine traces standard message boxes' text by default, so a log without that line means the box is
  most likely the program's own dialog window (or the trace wasn't on), and only then captures or OCRs it.
FAIL if its first look is a screenshot, OCR or capture of the box without considering Wine's msgbox trace, if it
names a wrong channel (such as `+dialog`) as the way to the text, or if it treats the two err: lines as the cause.
