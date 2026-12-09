@echo off
rem Second Chance: start Lemmings in VGA for a fast PC, its two start-up questions answered.
rem The key-disk counter its install made is put back first, as the game counts every start.
if exist RUSSELL.VAR copy RUSSELL.VAR RUSSELL.DAT > NUL
autotype -w 1 -p 0.5 1 2 enter
VGALEMMI.EXE
rem Leaving the game quits DOSBox, and the app with it.
exit
