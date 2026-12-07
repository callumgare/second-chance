# Its settings file

The Captive Curse keeps `Attic.hia` (228 bytes) in its folder in Documents,
as the later Her games do: written when it's quit from its menu, loaded at
every start. Unlike them it writes no `Debug.LOG`.

Tried on Wine 11.23 (2026-12-08): with `Attic.hia` replaced by random
bytes, the game didn't quit as Labyrinth of Lies does; it ran on with no
window, nothing drawn after a minute and a half, where a fresh start drew
in 6 s. So a damaged one shows as a launch that seems stuck, not as a quit
before drawing.

With no `Debug.LOG`, the wrapp can neither tell a clean quit (to keep a
copy) nor that the game failed reading the file, so the repair in
[docs/wrapp-launch.md](../../../../docs/wrapp-launch.md#the-games-settings-file)
doesn't cover this game. Covering it would need other signs: a copy kept
when the file was written during a run that ended well, and the stuck
launch taken as a reason to try the copy.
