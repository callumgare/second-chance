#!/bin/bash
#
# pointer-checks.sh: a hosted cnc-ddraw game's pointer, Space, start, quit
# and close button, checked end to end in a Screen Slots slot
# (docs/testing.md#pointer-checks).
#
# It drives the slot's real pointer from outside with `screen-slots act`
# (whose moves macOS's confinement doesn't hold, so what's checked is what
# the host decides: held or free, the cursor, what's under the pointer, not
# `system=`, macOS's cursor where the slot pins its own pointer) and
# reads the decisions from `sc puppet status`'s pointer line and the host's
# log. It starts the wrapp itself, twice: once for the pointer and the quit,
# once for the close button.
#
# Usage: pointer-checks.sh <slot> <checkout in the slot> <wrapp in the checkout>
#   e.g. pointer-checks.sh slot-1 runtime "built-apps/Nancy Drew - Secret of the Old Clock.app"
#
# The slot must be claimed by the caller, its display 2560x1440 points, and
# the checkout (a path from the slot's home) a runtime copy with the wrapp
# built. The expectations are Old Clock's: a 640x480 picture scaled to
# 1920x1440, centred, and a main menu with "Exit Game".
#
# What it can't check, as the slot's pointer can't do it: the physical stop
# at the picture's edges, and the Dock, which wants the pointer pushed
# against the bottom edge.

set -uo pipefail

if [[ $# -ne 3 ]]; then
    sed -n '/^# Usage/,/^#   e.g./p' "$0" | sed 's/^# //'
    exit 64
fi
SLOT=$1
CHECKOUT=$2
WRAPP=$3
NAME=pointer-checks
FAILED=0
PASSED=0

in_slot() {
    screen-slots run "$SLOT" --no-project -- sh -c "cd ~/'$CHECKOUT' && $1" 2>&1 | grep -v '^screen-slots:'
}

move() {
    screen-slots act --points --screenshot none "$SLOT" mouse-move "$1" "$2" >/dev/null 2>&1
}

key() {
    screen-slots act --screenshot none "$SLOT" key "$1" >/dev/null 2>&1
}

pass() { PASSED=$((PASSED + 1)); echo "✔ $1"; }
fail() { FAILED=$((FAILED + 1)); echo "✘ $1"; [[ -n ${2:-} ]] && echo "    $2"; }

# expect <label> <line> <regex>...: every regex is in the line.
expect() {
    local label=$1 line=$2
    shift 2
    for pattern in "$@"; do
        if ! grep -qE -- "$pattern" <<<"$line"; then
            fail "$label" "wanted /$pattern/ in: $line"
            return
        fi
    done
    pass "$label"
}

# pointer_at <x> <y>: the host's pointer line once the pointer is there.
# Moved there last, from a point beside it: anything else the host decides
# on (the game's clip arriving, a Space settling) asks AppKit where the
# pointer is, which in a slot says 10,10, where its own is pinned.
pointer_at() {
    move $(($1 + 2)) "$2"
    move "$1" "$2"
    sleep 0.6
    in_slot "./sc puppet status '$NAME' | grep '^pointer'"
}

# text_at <text>: "x=<centre x> y=<centre y>" of the first line of the
# game's picture holding it, in points within its window, as OCR reads it.
text_at() {
    in_slot "./sc puppet text '$NAME'" | grep -F -- "$1" | head -1 |
        sed -E 's/.*centre ([0-9]+),([0-9]+).*/x=\1 y=\2/'
}

state() {
    in_slot "./sc puppet status '$NAME' | grep '^state'"
}

# wait_state <regex> <seconds>: until the state line matches.
wait_state() {
    local deadline=$((SECONDS + $2)) line
    while ((SECONDS < deadline)); do
        line=$(state)
        grep -qE -- "$1" <<<"$line" && { echo "$line"; return 0; }
        sleep 1
    done
    echo "$line"
    return 1
}

host_log() {
    in_slot "./sc puppet log '$NAME' --grep '$1' --lines 400"
}

# line_number <text> <log>: the first line holding it, or 0.
line_number() {
    local n
    n=$(grep -nF -- "$1" <<<"$2" | head -1 | cut -d: -f1)
    echo "${n:-0}"
}

start() {
    in_slot "./sc puppet stop '$NAME' >/dev/null 2>&1; ./sc puppet start '$NAME' --wrapp '$WRAPP' --purpose 'pointer checks' | tail -1" >/dev/null
    in_slot "./sc puppet wait '$NAME' --text 'Exit Game' --timeout 90" >/dev/null
}

echo "Starting the game"
start

# N1: cursor lock without a click, from the host.
expect "N1: the game holds the pointer before any click" "$(state)" 'cursorlock=locked'

# N3: held until drawn, then shown, then into its Space.
log=$(host_log 'held back until the game draws|no longer held back|into a fullscreen Space')
waited=$(line_number 'held back until the game draws' "$log")
shown=$(line_number 'no longer held back' "$log")
space=$(line_number 'into a fullscreen Space' "$log")
if ((waited > 0 && shown > waited && space > shown)); then
    pass "N3: the window waited for the game's picture, then went into its Space"
else
    fail "N3: the window waited for the game's picture, then went into its Space" "log order: waited $waited, shown $shown, Space $space"
fi
expect "N2: the game is in a fullscreen Space" "$(state)" 'native=1'

# S2-S5 in the Space.
expect "S2: over the picture, held to its sides, the game's cursor" "$(pointer_at 1280 720)" \
    'held=1' 'hold=320,0,1920,1440' 'under=picture' 'cursor=program'
expect "S2: over the bar beside it, still held" "$(pointer_at 100 720)" 'held=1' 'under=window'
expect "S3: over the menu bar, free, the arrow" "$(pointer_at 1280 0)" 'held=0' 'under=other' 'cursor=arrow'
expect "S3: over the title bar below it, free, the arrow" "$(pointer_at 1280 30)" 'held=0' 'under=other' 'cursor=arrow'
expect "S5: back over a bar, still free" "$(pointer_at 100 720)" 'held=0' 'under=window' 'cursor=arrow'
expect "S5: over the picture again, held again" "$(pointer_at 1280 720)" 'held=1' 'under=picture' 'cursor=program'
expect "S2: the right-hand bar, still held" "$(pointer_at 2500 720)" 'held=1' 'under=window'

# S6, S1, W1: out of its Space into a window and back, three times. Each
# time the picture fills what it's in: the menu's "Exit Game" low in the
# window, scaled down with it (Old Clock's cnc-ddraw once went on drawing
# for the whole screen in the small window), and back where it was in the
# Space.
for round in 1 2 3; do
    move 1280 720
    key ctrl+cmd+f
    if ! wait_state 'native=0' 20 >/dev/null; then
        fail "S6: out of its Space ($round)" "$(state)"
        break
    fi
    pass "S6: out of its Space ($round)"
    sleep 1
    expect "W1: in a window, the picture scaled into it ($round)" "$(text_at 'Exit Game')" \
        'x=(1[0-9]{2}|[2-5][0-9]{2}) ' 'y=(3[89][0-9]|4[0-7][0-9])$'
    expect "S1: in a window, over it, free, the game's cursor ($round)" "$(pointer_at 1280 720)" 'held=0' 'mode=window' 'cursor=program'
    expect "S1: in a window, off it, the arrow ($round)" "$(pointer_at 60 1300)" 'held=0' 'under=other' 'cursor=arrow'
    move 1280 720
    key ctrl+cmd+f
    if ! wait_state 'native=1' 20 >/dev/null; then
        fail "S6: back into its Space ($round)" "$(state)"
        break
    fi
    pass "S6: back into its Space ($round)"
    sleep 1
    expect "F1: in its Space, the picture fills the screen again ($round)" "$(text_at 'Exit Game')" \
        'x=(9|1[0-4])[0-9]{2} ' 'y=1[23][0-9]{2}$'
    expect "S6: held again over the picture ($round)" "$(pointer_at 1280 720)" 'held=1' 'mode=fullScreen'
done

# N4: quitting from the game's own menu closes it in its Space.
in_slot "./sc puppet do '$NAME' click --text 'Exit Game'" >/dev/null
sleep 3
log=$(host_log 'closes in its Space|out of a fullscreen Space')
if grep -qF 'closes in its Space' <<<"$log" && ! grep -qF 'out of a fullscreen Space' <<<"$(tail -1 <<<"$log")"; then
    pass "N4: quitting, the window closed in its Space"
else
    fail "N4: quitting, the window closed in its Space" "$(tail -2 <<<"$log")"
fi

# N5: the close button asks; Escape carries on, Quit ends the game.
echo "Starting the game again"
start
move 1280 0
sleep 1
screen-slots act --points --screenshot none "$SLOT" left-click 16 46 >/dev/null 2>&1
sleep 1
key Escape
sleep 1
if grep -qF 'the player carried on' <<<"$(host_log 'Close button')"; then
    pass "N5: the close button asked, and Escape carried on"
else
    fail "N5: the close button asked, and Escape carried on" "$(host_log 'Close button' | tail -2)"
fi
move 1280 0
sleep 1
screen-slots act --points --screenshot none "$SLOT" left-click 16 46 >/dev/null 2>&1
sleep 1
# The sheet's Quit, centred on the screen's top half (its title says Quit too).
screen-slots act --points --screenshot none "$SLOT" left-click 1338 774 >/dev/null 2>&1
sleep 4
log=$(host_log 'Close button: closing|Close button: pressing|Game exited')
if grep -qE 'Close button: (closing|pressing)' <<<"$log" && grep -qF 'Game exited 0' <<<"$log"; then
    pass "N5: Quit ended the game"
else
    fail "N5: Quit ended the game" "$(tail -2 <<<"$log")"
fi

# W2: quitting from the game's own menu in a window ends it cleanly.
echo "Starting the game a third time"
start
move 1280 720
key ctrl+cmd+f
if wait_state 'native=0' 20 >/dev/null; then
    sleep 1
    in_slot "./sc puppet do '$NAME' click --text 'Exit Game'" >/dev/null
    sleep 4
    if grep -qF 'Game exited 0' <<<"$(host_log 'Game exited')"; then
        pass "W2: quitting from the game's menu in a window ended it"
    else
        fail "W2: quitting from the game's menu in a window ended it" "$(state)"
    fi
else
    fail "W2: out of its Space to quit from a window" "$(state)"
fi
in_slot "./sc puppet stop '$NAME' >/dev/null 2>&1"

echo
echo "$PASSED passed, $FAILED failed"
((FAILED == 0))
