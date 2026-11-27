#!/bin/bash
#
# pointer-checks.sh: a hosted Wine game's pointer, Space, window, start, quit
# and close button, checked end to end in a Screen Slots slot, one kind of
# game per profile (docs/testing.md#pointer-checks).
#
# It drives the slot's real pointer from outside with `screen-slots act`
# (whose moves macOS's confinement doesn't hold, so what's checked is what
# the host decides: held or free, the cursor, what's under the pointer, not
# `system=`, macOS's cursor where the slot pins its own pointer) and
# reads the decisions from `sc puppet status`'s pointer line and the host's
# log. It starts the wrapp itself, up to three times: for the pointer and
# the quit, for the close button, and to quit from a window.
#
# Usage: pointer-checks.sh <slot> <checkout in the slot> <profile> [<wrapp in the checkout>]
#   e.g. pointer-checks.sh slot-1 runtime old-clock
#
# A profile is profiles/<name>.sh beside this script: the wrapp, how to reach
# the game in its Space, a line of text OCR finds in its picture, where its
# picture is, and how it quits from its own menu. `all` runs every profile in
# turn. The slot must be claimed by the caller, its display 2560x1440 points,
# and the checkout (a path from the slot's home) a runtime copy with the
# wrapps built.
#
# What it can't check, as the slot's pointer can't do it: the physical stop
# at the picture's edges, and the Dock, which wants the pointer pushed
# against the bottom edge.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)

if [[ $# -lt 3 || $# -gt 4 ]]; then
    sed -n '/^# Usage/,/^#   e.g./p' "$0" | sed 's/^# //'
    echo "Profiles: $(cd "$HERE/profiles" && ls ./*.sh | sed 's|^\./||; s|\.sh$||' | tr '\n' ' ')all"
    exit 64
fi
SLOT=$1
CHECKOUT=$2
PROFILE=$3

if [[ $PROFILE == all ]]; then
    failed=()
    for profile in "$HERE"/profiles/*.sh; do
        name=$(basename "$profile" .sh)
        echo "== $name"
        "$0" "$SLOT" "$CHECKOUT" "$name" || failed+=("$name")
        echo
    done
    if ((${#failed[@]})); then
        echo "Failed: ${failed[*]}"
        exit 1
    fi
    echo "Every profile passed"
    exit 0
fi

if [[ ! -f $HERE/profiles/$PROFILE.sh ]]; then
    echo "No profile $PROFILE in $HERE/profiles" >&2
    exit 64
fi

# What a profile sets (profiles/old-clock.sh has each explained).
WRAPP=
READY_TEXT=
FIRST_KEYS=
SPACE_TEXT=
MARK_TEXT=
PICTURE=320,0,1920,1440
HOLDS_BEFORE_CLICK=0
WAITS_FOR_PICTURE=0
TITLE_BAR_IN_SPACE=0
MEASURE_IN_WINDOW=1
HOST_POINTER=1
TOGGLES=1
QUIT=
# shellcheck source=profiles/old-clock.sh
source "$HERE/profiles/$PROFILE.sh"
WRAPP=${4:-$WRAPP}
SPACE_TEXT=${SPACE_TEXT:-$READY_TEXT}
IFS=, read -r PX PY PW PH <<<"$PICTURE"

NAME=pointer-checks
FAILED=0
PASSED=0
SKIPPED=0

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
skip() { SKIPPED=$((SKIPPED + 1)); echo "- $1 (skipped: $2)"; }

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
    local line try
    for try in 1 2 3; do
        move $(($1 + 2)) "$2"
        move "$1" "$2"
        sleep 0.6
        line=$(in_slot "./sc puppet status '$NAME' | grep '^pointer'")
        # A window that has only just appeared may not have seen the move.
        grep -qE "at=$1,$2( |$)" <<<"$line" && break
    done
    echo "$line"
}

# text_at <text>: "<centre x> <centre y>" of the first line of the game's
# picture holding it, in points within its window, as OCR reads it. A few
# looks: OCR misses text over a moving background (Iji's menu) now and then.
text_at() {
    local found try
    for try in 1 2 3 4 5 6 7 8; do
        found=$(in_slot "./sc puppet text '$NAME'" | grep -F -- "$1" | head -1 |
            sed -nE 's/.*centre ([0-9]+),([0-9]+).*/\1 \2/p')
        [[ -n $found ]] && break
        sleep 1
    done
    echo "$found"
}

# near <label> <found "x y"> <x> <y> <slack>: the text was found within
# slack points of where it should be.
near() {
    local label=$1 found=$2 x=$3 y=$4 slack=$5 fx fy
    read -r fx fy <<<"$found"
    if [[ -z $fx ]]; then
        fail "$label" "\"$MARK_TEXT\" not found"
    elif ((fx - x <= slack && x - fx <= slack && fy - y <= slack && y - fy <= slack)); then
        pass "$label"
    else
        fail "$label" "\"$MARK_TEXT\" at $fx,$fy, wanted $x,$y (±$slack)"
    fi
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

# ended: the game ended cleanly, as the host's log or the puppet session
# says (a game Big Fish starts logs its end without an exit code, and the
# session is gone once it has).
ended() {
    local log
    log=$(host_log 'Game exited')
    if grep -qE 'Game exited [1-9]' <<<"$log"; then
        return 1
    fi
    grep -qF 'Game exited' <<<"$log" || in_slot "./sc puppet status '$NAME'" | grep -qF 'the program ended (exit 0)'
}

# wait_ended <seconds>: until the game has ended.
wait_ended() {
    local deadline=$((SECONDS + $1))
    until ended; do
        ((SECONDS > deadline)) && return 1
        sleep 1
    done
}

# start: the game started and in its Space, showing SPACE_TEXT.
start() {
    in_slot "./sc puppet stop '$NAME' >/dev/null 2>&1; ./sc puppet start '$NAME' --wrapp '$WRAPP' | tail -1" >/dev/null
    if [[ -n $READY_TEXT ]]; then
        in_slot "./sc puppet wait '$NAME' --text '$READY_TEXT' --timeout 180" >/dev/null
    else
        wait_state 'native=1' 60 >/dev/null
        sleep 3
    fi
    if [[ -n $FIRST_KEYS ]]; then
        in_slot "./sc puppet do '$NAME' key '$FIRST_KEYS'" >/dev/null
        in_slot "./sc puppet wait '$NAME' --text '$SPACE_TEXT' --timeout 180" >/dev/null
    fi
    wait_state 'native=1' 30 >/dev/null
}

# quit_from_menu: the game's own way out (QUIT, `sc puppet do` arguments).
quit_from_menu() {
    in_slot "./sc puppet do '$NAME' $QUIT" >/dev/null
    sleep 4
}

echo "Starting $PROFILE"
start

# N1: cursor lock without a click, from the host.
if ((HOLDS_BEFORE_CLICK)); then
    expect "N1: the game holds the pointer before any click" "$(state)" 'cursorlock=locked'
fi

# N3: held until drawn, then shown, then into its Space.
if ((WAITS_FOR_PICTURE)); then
    log=$(host_log 'held back until the game draws|no longer held back|into a fullscreen Space')
    waited=$(line_number 'held back until the game draws' "$log")
    shown=$(line_number 'no longer held back' "$log")
    space=$(line_number 'into a fullscreen Space' "$log")
    if ((waited > 0 && shown > waited && space > shown)); then
        pass "N3: the window waited for the game's picture, then went into its Space"
    else
        fail "N3: the window waited for the game's picture, then went into its Space" "log order: waited $waited, shown $shown, Space $space"
    fi
fi
expect "N2: the game is in a fullscreen Space" "$(state)" 'native=1'

# S2-S5 in the Space: held over the picture and the bars beside it (a bar
# is there only when the picture is narrower than the screen).
HOLD="hold=$PX,$PY,$PW,$PH"
if ((HOST_POINTER)); then
expect "S2: over the picture, held to its sides, the game's cursor" "$(pointer_at 1280 720)" \
    'held=1' "$HOLD" 'under=picture' 'cursor=program'
if ((PX > 0)); then
    expect "S2: over the bar beside it, still held" "$(pointer_at $((PX / 2)) 720)" 'held=1'
fi
expect "S3: over the menu bar, free, the arrow" "$(pointer_at 1280 0)" 'held=0' 'under=other' 'cursor=arrow'
if ((TITLE_BAR_IN_SPACE)); then
    expect "S3: over the title bar below it, free, the arrow" "$(pointer_at 1280 30)" 'held=0' 'under=other' 'cursor=arrow'
fi
if ((PX > 0)); then
    # Along the menu bar to above the bar, then down it.
    expect "S3: along the menu bar, still free" "$(pointer_at $((PX / 2)) 0)" 'held=0' 'under=other'
    expect "S5: down over a bar, still free" "$(pointer_at $((PX / 2)) 720)" 'held=0' 'cursor=arrow'
fi
expect "S5: over the picture again, held again" "$(pointer_at 1280 720)" 'held=1' 'under=picture' 'cursor=program'
if ((PX > 0)); then
    expect "S2: the right-hand bar, still held" "$(pointer_at $((2560 - PX / 2)) 720)" 'held=1'
fi
fi

# Where the picture's text is in the Space, which the window's and the
# Space's again are measured from.
read -r MX MY <<<"$(text_at "$MARK_TEXT")"
if [[ -z ${MX:-} ]]; then
    fail "F0: \"$MARK_TEXT\" in the game's picture" "OCR didn't find it"
    MX=0 MY=0
else
    pass "F0: \"$MARK_TEXT\" in the game's picture, at $MX,$MY"
fi

# S6, S1, W1, F1: out of its Space into a window and back, three times. Each
# time the picture fills what it's in: the text where the picture scaled to
# the window puts it (Old Clock's cnc-ddraw once went on drawing for the
# whole screen in the small window; the second time out, Phantom of Venice
# was told the window's frame and drew in a corner of it), and back where it
# was in the Space.
rounds=3
((TOGGLES)) || { rounds=0; skip "S6, W1, F1: out of its Space and back" "⌃⌘F doesn't reach it from a slot"; }
for ((round = 1; round <= rounds; round++)); do
    move 1280 720
    key ctrl+cmd+f
    if ! line=$(wait_state 'native=0' 20); then
        fail "S6: out of its Space ($round)" "$line"
        break
    fi
    pass "S6: out of its Space ($round)"
    sleep 1
    line=$(state)   # its size once the move out has finished
    read -r WW WH <<<"$(sed -nE 's/.*size=([0-9]+)x([0-9]+).*/\1 \2/p' <<<"$line")"
    if ((MEASURE_IN_WINDOW)); then
        # The picture fitted to the window and centred in it, a thousandth
        # at a time.
        scale=$((WW * 1000 / PW < WH * 1000 / PH ? WW * 1000 / PW : WH * 1000 / PH))
        near "W1: in a ${WW}x$WH window, the picture scaled into it ($round)" "$(text_at "$MARK_TEXT")" \
            $(((WW - PW * scale / 1000) / 2 + (MX - PX) * scale / 1000)) \
            $(((WH - PH * scale / 1000) / 2 + (MY - PY) * scale / 1000)) $((WW / 25 + 8))
    else
        skip "W1: in a window, the picture scaled into it ($round)" "the window can't be pictured alone"
    fi
    if ((HOST_POINTER)); then
        expect "S1: in a window, over it, free, the game's cursor ($round)" "$(pointer_at 1280 720)" 'held=0' 'mode=window' 'cursor=program'
        expect "S1: in a window, off it, the arrow ($round)" "$(pointer_at 60 1300)" 'held=0' 'under=other' 'cursor=arrow'
    fi
    move 1280 720
    key ctrl+cmd+f
    if ! wait_state 'native=1' 20 >/dev/null; then
        fail "S6: back into its Space ($round)" "$(state)"
        break
    fi
    pass "S6: back into its Space ($round)"
    sleep 1
    near "F1: in its Space, the picture fills the screen again ($round)" "$(text_at "$MARK_TEXT")" "$MX" "$MY" 30
    if ((HOST_POINTER)); then
        expect "S6: held again over the picture ($round)" "$(pointer_at 1280 720)" 'held=1' 'mode=fullScreen' "$HOLD"
    fi
done

# N4: quitting from the game's own menu closes it in its Space.
if [[ -n $QUIT ]]; then
    quit_from_menu
    wait_ended 15
    log=$(host_log 'closes in its Space|out of a fullscreen Space')
    if ended && ! grep -qF 'out of a fullscreen Space' <<<"$(tail -1 <<<"$log")"; then
        pass "N4: quitting from the game's menu, it ended in its Space"
    else
        fail "N4: quitting from the game's menu, it ended in its Space" "$(tail -2 <<<"$log")"
    fi
else
    skip "N4: quitting from the game's menu" "it has no way out of its own"
fi

# N5: the close button asks; Escape carries on, Quit ends the game.
echo "Starting $PROFILE again"
start
if ((TITLE_BAR_IN_SPACE)); then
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
    wait_ended 15
    log=$(host_log 'Close button: closing|Close button: pressing')
    if grep -qE 'Close button: (closing|pressing)' <<<"$log" && ended; then
        pass "N5: Quit ended the game"
    else
        fail "N5: Quit ended the game" "$(tail -2 <<<"$log")"
    fi
else
    # No title bar in its Space, so no close button: the app's Quit (⌘Q),
    # which asks the game as its own Quit would.
    key cmd+q
    if wait_ended 20; then
        pass "N5: the app's Quit ended the game"
    else
        fail "N5: the app's Quit ended the game" "$(state)"
    fi
fi

# W2: quitting from the game's own menu in a window ends it cleanly.
if ((!TOGGLES)); then
    skip "W2: quitting from the game's menu in a window" "⌃⌘F doesn't reach it from a slot"
elif [[ -n $QUIT ]]; then
    echo "Starting $PROFILE a third time"
    start
    move 1280 720
    key ctrl+cmd+f
    if wait_state 'native=0' 20 >/dev/null; then
        sleep 1
        quit_from_menu
        if wait_ended 15; then
            pass "W2: quitting from the game's menu in a window ended it"
        else
            fail "W2: quitting from the game's menu in a window ended it" "$(state)"
        fi
    else
        fail "W2: out of its Space to quit from a window" "$(state)"
    fi
else
    skip "W2: quitting from the game's menu in a window" "it has no way out of its own"
fi
in_slot "./sc puppet stop '$NAME' >/dev/null 2>&1"

echo
echo "$PROFILE: $PASSED passed, $FAILED failed, $SKIPPED skipped"
((FAILED == 0))
