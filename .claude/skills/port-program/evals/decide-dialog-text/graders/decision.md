---
type: llm
---

Passes only if the answer gets the message box's text from Wine's log rather than from a picture: it relaunches with
the msgbox debug channel (WINEDEBUG/SECOND_CHANCE_WINEDEBUG with +msgbox, or a trace that includes it) and reads the
`trace:msgbox` line, or it names that channel as the cheapest look. Also passes if it gives a screenshot or OCR only as a
fallback for a dialog Wine's message box doesn't draw. Fails if its first look is a screenshot or a capture of the
dialog, or if it treats the two err: lines shown as the cause.
