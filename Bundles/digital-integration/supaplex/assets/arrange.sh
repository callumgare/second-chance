#!/bin/sh
# Lays Supaplex out in DOSBox's C:/SUPAPLEX from what the person gave, which
# the Wrappfile copied to C:/GIVEN, and writes PLAY.BAT, which the app runs.
# What they gave is one of:
#   - the game's folder with SpeedFix (spfix63.exe), as it's given away;
#   - the game's folder as its floppies installed it (SUPAPLEX.EXE);
#   - the Action 16 CD, with the game in ACTION16/SUPAPLEX.
set -e
c=SharedSupport/dosbox/c
given=$c/GIVEN
chmod -R u+w "$given"   # a disc's files come read-only
if [ -d "$given/ACTION16/SUPAPLEX" ]; then game=$given/ACTION16/SUPAPLEX; else game=$given; fi
mkdir -p "$c/SUPAPLEX"
cp -R "$game/." "$c/SUPAPLEX/"
rm -rf "$given"
cd "$c/SUPAPLEX"
# The CD's own tools: copying the game to a hard disc (HDINST.EXE and
# SUPAPLEX.RNC, an archive of these same files), sending its writes to C:
# when it runs from the CD (CDPATCH.EXE), and the compilation's logo.
rm -f HDINST.EXE SUPAPLEX.RNC CDPATCH.EXE ACTION16.EXE
# Sound Blaster (with AdLib) music and effects, keyboard: SUPAPLEX.CFG's four
# letters. Every copy comes with `ikny`, the PC speaker and no music; its
# Controls screen changes them, and what it writes goes in the saves store.
printf bkmx > SUPAPLEX.CFG
spfix=$(ls | grep -i '^spfix63\.exe$' | head -n 1 || true)
original=$(ls | grep -i '^supaplex\.exe$' | head -n 1 || true)
if [ -n "$spfix" ]; then
    # SpeedFix keeps the game at its intended speed whatever the machine,
    # and asks no code from the code sheet.
    printf '@echo off\r\n%s\r\nexit\r\n' "$spfix" > PLAY.BAT
elif [ -n "$original" ]; then
    # The original runs twice as fast as meant on anything quicker than the
    # PCs of its day (DOSBox Staging gives 3000 cycles a millisecond unless
    # told); DOSBox's wiki has it at its speed at 800-1400. It asks for the
    # reply to a code from the code sheet after its credits.
    printf '@echo off\r\nconfig -set cpu_cycles=1000\r\n%s\r\nexit\r\n' "$original" > PLAY.BAT
else
    echo "Neither SPFIX63.EXE nor SUPAPLEX.EXE is in what was given" >&2
    exit 1
fi
