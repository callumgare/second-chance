# SimAnt for Windows 3.x under otvdm

The Windows build (SIMANTW.EXE, 1992-3) was the first route tried, from the
"Win3xO" pack's original install disk (`CD/`: APPSETUP.INF, ANTSETUP.EXE and
47 SZDD-compressed files whose first letter is `_`). It is not an edition:
under otvdm it GP-faults in play. What was found, for whoever takes it up:

- **The install, without the setup.** `install.pl` expands the SZDD files by
  APPSETUP.INF's `1:<name>,` lines (LZSS, a 4096-byte window filled with
  spaces) and stamps the exe as ANTSETUP does: APPSETUP.INF's `[exe]
  simantw.exe, 74046` names an offset holding `YYYY`, which setup overwrites
  with 4 bytes, and 46 bytes on with a Unix time. Unstamped, the game says
  "Program not installed correctly. Please re-install." The stamp also
  carries the registration name its splash shows; the bytes in `install.pl`
  are one installed copy's.
- **Its working folder.** otvdm runs the program in otvdm's own folder, and
  the game opens SIMANT.CFG by name: "SimAnt configuration file missing".
  `wine start /wait /d C:\MAXIS\ANTWIN C:\otvdm\otvdmw.exe SIMANTW.EXE`
  fixes it. Second Chance has no launch option for this; the port drafted
  `LAUNCH --wine.working-dir=<C:/folder>` (`start /d` from WineRuntime).
- **Its window.** It maximises its frame. `--wine.display-mode=640x480`
  scales it ×3, and `--wine.window=fullscreen` didn't apply to a maximised
  window: the window host offers a fullscreen Space only to a window with
  `.fullScreenPrimary`. The port drafted taking a maximised top-level window
  into one when the launch asks, which worked (2560x1440).
- **The fault.** With all of that it reaches its title, registration splash,
  Select a Game and a Quick Game's windows, clicks working. A few seconds
  into play, and at once on unchecking Options ▸ Music, otvdm shows
  "Interrupt 0D #GP (FFFF:0FA2) flags 0202 err FFFC" (CS FFFF, DS/ES/SS
  125F). The same at 640x480, 800x600 and no display mode. A `+mci,+midi`
  trace shows MCI sequencer MIDI use (midiOutReset) just before. Continue
  carries on. A guess, untested: a 16-bit MIDI or MCI callback thunked to a
  bad selector in otvdm's mmsystem. Wine's `Audio=""` (no sound driver)
  isn't a way round it: mmdevapi asserts. otvdm's issues have nothing on
  SimAnt or Maxis (2026-12-10).

`Wrappfile.windows` here is the one that got that far (wine@11.23-macfixes.6, otvdm's
CI build as Lost Mind of Dr. Brain uses), with the drafted options.
