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
# turn. The slot must be claimed by the caller (any display size: positions
# are worked out from its main display's points),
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
PICTURE=4:3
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

# The slot's main display, in points (SW x SH), its middle (CX, CY), and the
# picture in the Space (PX PY PW PH): a shape, centred at the screen's full
# height, or x,y,width,height.
read -r SW SH <<<"$(screen-slots displays "$SLOT" --json 2>/dev/null | python3 -c '
import json, sys
main = next((d for d in json.load(sys.stdin) if d.get("isMain")), None)
if main: print(main["points"]["width"], main["points"]["height"])')"
if [[ -z ${SH:-} ]]; then
    echo "Couldn't read $SLOT's display size" >&2
    exit 1
fi
CX=$((SW / 2)) CY=$((SH / 2))
if [[ $PICTURE == *:* ]]; then
    IFS=: read -r aw ah <<<"$PICTURE"
    PH=$SH PW=$((SH * aw / ah)) PY=0
    PX=$(((SW - PW) / 2))
else
    IFS=, read -r PX PY PW PH <<<"$PICTURE"
fi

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

# pointer_until <regex> <seconds>: the host's pointer line once it matches,
# or the last one: for what the host decides once something else has
# happened (the menu bar showing or going), not on the move itself.
pointer_until() {
    local deadline=$((SECONDS + $2)) line
    while ((SECONDS < deadline)); do
        line=$(in_slot "./sc puppet status '$NAME' | grep '^pointer'")
        grep -qE -- "$1" <<<"$line" && break
        sleep 0.5
    done
    echo "$line"
}

# text_at <text>: "<centre x> <centre y>" of the first line of the game's
# picture holding it, in any case (OCR reads Webmaster's "medium" as
# "Medium"), in points within its window, as OCR reads it. A few
# looks: OCR misses text over a moving background (Iji's menu) now and then.
text_at() {
    local found try
    for try in 1 2 3 4 5 6 7 8; do
        found=$(in_slot "./sc puppet text '$NAME'" | grep -iF -- "$1" | head -1 |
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

# launch_log <regex>: the lines matching it in the newest launch's log
# file, which has the host's debug lines that `sc puppet log` leaves out.
launch_log() {
    in_slot "grep -E '$1' \"\$(ls -t ~/Library/Logs/SecondChance/*/launch-*.log | head -1)\""
}

# launch_count <regex>: how many lines match it in that log.
launch_count() {
    in_slot "grep -cE '$1' \"\$(ls -t ~/Library/Logs/SecondChance/*/launch-*.log | head -1)\"" | tr -dc '0-9'
}

# game_window: "x y width height" of the game's window (its biggest), in the
# slot's points, title bar and all. The window list is in the pixels of a
# screenshot of the display, as wide as the widest window at its left edge
# (the desktop's, in the list of every window).
game_window() {
    local shot
    shot=$(screen-slots windows "$SLOT" --all --json 2>/dev/null | python3 -c '
import json, sys
print(max((w["width"] for w in json.load(sys.stdin).get("windows", []) if w["x"] == 0), default=0))')
    screen-slots windows "$SLOT" --json 2>/dev/null | python3 -c '
import json, sys
scale = int(sys.argv[1]) / int(sys.argv[2]) if int(sys.argv[2] or 0) else 2
windows = json.load(sys.stdin).get("windows", [])
if windows:
    w = max(windows, key=lambda w: w["width"] * w["height"])
    print(*(round(w[k] * scale) for k in ("x", "y", "width", "height")))' "$SW" "${shot:-0}"
}

# no_free_warps <label> <x y>...: the pointer moved through the points, a
# little at a time, and the program's warps of it weren't carried out while
# it was free (cnc-ddraw warps it to its game's cursor on nearly every
# move, and its game's cursor stops short of the picture's right and bottom
# edges: Old Clock's pointer was put back into its window, and onto its
# picture from the menu bar).
no_free_warps() {
    local label=$1 before after
    shift
    before=$(launch_count 'program warps the pointer .* free')
    while (($# >= 2)); do
        move "$1" "$2"
        sleep 0.15
        shift 2
    done
    sleep 0.5
    after=$(launch_count 'program warps the pointer .* free')
    if ((${after:-0} == ${before:-0})); then
        pass "$label"
    else
        fail "$label" "$((after - before)) warps carried out while the pointer was free"
    fi
}

# fitted_in_space_changes <label> <lines>: every picture logged during a
# Space change was fitted to its content and centred in it.
fitted_in_space_changes() {
    local label=$1 lines=$2 bad
    if [[ -z $lines ]]; then
        # A window that already covers the screen isn't resized going in.
        pass "$label (no resize to log)"
        return
    fi
    bad=$(sed -nE 's/.*content ([0-9]+)x([0-9]+), shown at (-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+).*/\1 \2 \3 \4 \5 \6/p' <<<"$lines" |
        awk '{ cw=$1; ch=$2; x=$3; y=$4; w=$5; h=$6
               centred = (x - (cw - x - w)) ^ 2 <= 16 && (y - (ch - y - h)) ^ 2 <= 16
               fitted = (w - cw) ^ 2 <= 16 || (h - ch) ^ 2 <= 16
               if (!centred || !fitted) print }' | head -1)
    if [[ -z $bad ]]; then
        pass "$label"
    else
        fail "$label" "content, then shown at: $bad"
    fi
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

# Frame checks (X1, X2): the slot's screen recorded at 60 frames a second
# through a Space change (frames.swift, run in the slot), every frame the
# window shows compared with its settled picture scaled to the window's size
# there. They need ImageMagick and swiftc here, and put a backdrop
# (backdrop.swift) under every window in the slot, as the slot's desktop is
# black and so are the bars they look for.
FRAMES=0
FRAMES_DIR=
if command -v magick >/dev/null && command -v swiftc >/dev/null; then
    FRAMES_DIR=$(mktemp -d)
    if swiftc -O "$HERE/backdrop.swift" -o "$FRAMES_DIR/pointer-checks-backdrop" >/dev/null 2>&1 &&
        swiftc -O "$HERE/frames.swift" -o "$FRAMES_DIR/pointer-checks-frames" >/dev/null 2>&1 &&
        screen-slots put "$SLOT" "$FRAMES_DIR/pointer-checks-backdrop" "$FRAMES_DIR/pointer-checks-frames" >/dev/null 2>&1; then
        in_slot "pkill -x pointer-checks-backdrop; chmod +x ~/pointer-checks-backdrop ~/pointer-checks-frames" >/dev/null
        screen-slots run "$SLOT" --no-project --detach -- sh -c 'exec ~/pointer-checks-backdrop' >/dev/null 2>&1
        FRAMES=1
    fi
fi
frames_end() {
    ((FRAMES)) && in_slot "pkill -x pointer-checks-backdrop; rm -rf ~/pointer-checks-backdrop ~/pointer-checks-frames ~/pointer-checks-frames.d ~/pointer-checks-frames.tar" >/dev/null
    # POINTER_CHECKS_KEEP_FRAMES=1 keeps the last capture's frames, to look at.
    if [[ -n $FRAMES_DIR && -z ${POINTER_CHECKS_KEEP_FRAMES:-} ]]; then rm -rf "$FRAMES_DIR"; fi
    [[ -n ${POINTER_CHECKS_KEEP_FRAMES:-} ]] && echo "frames kept in $FRAMES_DIR"
}
trap frames_end EXIT

# frames_start <seconds>: the slot's screen recorded from now, in the
# background; back once its first frame is in (the recorder's `started`
# file), which took 1.3 s on a quiet Mac and longer under load.
frames_start() {
    ((FRAMES)) || return 0
    in_slot "rm -rf ~/pointer-checks-frames.d ~/pointer-checks-frames.tar" >/dev/null
    screen-slots run "$SLOT" --no-project --detach -- sh -c "exec ~/pointer-checks-frames $1 ~/pointer-checks-frames.d" >/dev/null 2>&1
    local deadline=$((SECONDS + 30))
    until in_slot "test -f ~/pointer-checks-frames.d/started && echo started" | grep -q started; do
        ((SECONDS > deadline)) && break
        sleep 0.2
    done
}

# frames_check <label> <first|last> <limit>: once the capture has ended, every
# frame where the window is on the desktop (not touching the screen's edges,
# as the Space's own slide does) is within <limit> RMSE of the settled
# picture, the capture's first or last frame's window, scaled to its size: a
# picture shown smaller than the window with black around it (Old Clock out of
# its Space) measured 0.18, a grey surface with the picture small in its corner
# 0.72; fitted, 0.11 at most. Into a Space, AppKit cross-fades its snapshot of
# the Space's window (bars at its sides) over the growing one: 0.12.
frames_check() {
    local label=$1 settled=$2 limit=$3 frames="$FRAMES_DIR/frames" worst=0 worst_frame= bad=0 n=0
    if ((!FRAMES)); then
        skip "$label" "no ImageMagick or swiftc here"
        return
    fi
    local deadline=$((SECONDS + 30))
    until in_slot "pgrep -U \$(id -u) -x pointer-checks-frames >/dev/null || echo done" | grep -q done; do
        ((SECONDS > deadline)) && break
        sleep 0.5
    done
    rm -rf "$frames" "$FRAMES_DIR/pointer-checks-frames.tar"
    mkdir -p "$frames"
    in_slot "rm -f ~/pointer-checks-frames.d/started; tar -cf ~/pointer-checks-frames.tar -C ~/pointer-checks-frames.d ." >/dev/null
    if ! screen-slots get "$SLOT" pointer-checks-frames.tar --to "$FRAMES_DIR" >/dev/null 2>&1 ||
        ! tar -xf "$FRAMES_DIR/pointer-checks-frames.tar" -C "$frames" || ! ls "$frames"/f*.png >/dev/null 2>&1; then
        fail "$label" "no capture"
        return
    fi
    # Below the menu bar, above the Dock, left of the desktop's icons; the
    # backdrop's green is what isn't a window.
    local crop=580x300+0+16 green="srgb(140,217,140)" title=8 ref="$FRAMES_DIR/settled.png" f w h x y W H X Y
    box() { magick "$1" -crop "$crop" +repage -alpha set -fuzz 12% -transparent "$green" -format "%@" info: 2>/dev/null | tr 'x+' '  '; }
    if [[ $settled == first ]]; then f=$(ls "$frames"/f*.png | head -1); else f=$(ls "$frames"/f*.png | tail -1); fi
    read -r W H X Y <<<"$(box "$f")"
    if [[ -z ${Y:-} ]] || ((X <= 0 || Y <= 0 || X + W >= 580 || Y + H >= 300)); then
        fail "$label" "the window isn't on the desktop in the capture's $settled frame"
        return
    fi
    # The settled content, below a title bar.
    magick "$f" -crop "$crop" +repage -crop "${W}x$((H - title))+$X+$((Y + title))" +repage "$ref"
    for f in "$frames"/f*.png; do
        read -r w h x y <<<"$(box "$f")"
        [[ -n ${y:-} ]] || continue
        ((w >= 8 && h >= 8 && x > 0 && y > 0 && x + w < 580 && y + h < 300)) || continue
        local t=$((title * h / H)) err
        err=$(magick "$f" -crop "$crop" +repage -crop "${w}x$((h - t))+$x+$((y + t))" +repage \
            \( "$ref" -resize "${w}x$((h - t))!" \) -metric RMSE -compare -format "%[distortion]" info: 2>/dev/null | awk '{ printf "%d", $1 * 1000 }')
        n=$((n + 1))
        if ((${err:-1000} > $(awk -v l="$limit" 'BEGIN { printf "%d", l * 1000 }'))); then
            bad=$((bad + 1))
            if ((err > worst)); then worst=$err worst_frame=$(basename "$f"); fi
        fi
    done
    if ((n == 0)); then
        fail "$label" "no frame showed the window on the desktop"
    elif ((bad == 0)); then
        pass "$label"
    else
        fail "$label" "$bad of $n frames off the settled picture, the worst $worst_frame by $(awk -v e="$worst" 'BEGIN { printf "%.3f", e / 1000 }')"
    fi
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

# N6: the window that went into its Space showed first covering the screen,
# not where the program put it on its way there: White Wolf's showed at the
# emulated mode's 800x600 in the screen's corner, a black rectangle, before
# it grew to cover the screen.
spaced=$(launch_log 'asks for fullscreen: window [0-9]+ into' | sed -nE 's/.*window ([0-9]+) into.*/\1/p' | head -1)
if ((!HOST_POINTER)); then
    skip "N6: its window showed first covering the screen" "its windows are its own, not the host's"
elif [[ -z $spaced ]]; then
    fail "N6: its window showed first covering the screen" "no window went into a Space in the log"
else
    first=$(launch_log "window $spaced shown at " | head -1)
    if grep -qF 'title bar true' <<<"$first"; then
        # A window the game plays in first (cnc-ddraw's), into its Space as asked.
        skip "N6: its window showed first covering the screen" "it showed in a window first"
    elif grep -qF 'covering the screen true' <<<"$first"; then
        pass "N6: its window showed first covering the screen"
    else
        fail "N6: its window showed first covering the screen" "${first##*WineHost] }"
    fi
fi

# K1: left at its menu, key stays where it is: Iji's runner and the host
# passed key between its 1×1 owner window and its game window 130 times a
# second, the title bar and the cursor flickering.
before=$(launch_count 'key (to|from) ')
sleep 10
after=$(launch_count 'key (to|from) ')
if ((${after:-0} - ${before:-0} <= 4)); then
    pass "K1: at its menu, key stays put"
else
    fail "K1: at its menu, key stays put" "$((after - before)) key changes in 10 s"
fi

# S2-S5 in the Space: held over the picture and the bars beside it (a bar
# is there only when the picture is narrower than the screen).
HOLD="hold=$PX,$PY,$PW,$PH"
if ((HOST_POINTER)); then
expect "S2: over the picture, held to its sides, the game's cursor" "$(pointer_at $CX $CY)" \
    'held=1' "$HOLD" 'under=picture' 'cursor=program'
if ((PX > 0)); then
    expect "S2: over the bar beside it, still held" "$(pointer_at $((PX / 2)) $CY)" 'held=1'
fi
# S3: at the top edge free, the game's cursor still showing until the menu
# bar and title bar show, then over them the arrow.
shown=$(launch_count 'menu bar and title bar shown|cursor shown: arrow')
expect "S3: at the top edge, free" "$(pointer_at $CX 0)" 'held=0' 'under=(edge|other)'
expect "S3: once the menu bar shows, over it, the arrow" "$(pointer_until 'under=other' 5)" \
    'held=0' 'under=other' 'cursor=arrow'
first=$(launch_log 'menu bar and title bar shown|cursor shown: arrow' | tail -n +$((${shown:-0} + 1)) | head -1)
expect "S3: the arrow only once the menu bar shows" "$first" 'menu bar and title bar shown'
if ((TITLE_BAR_IN_SPACE)); then
    expect "S3: over the title bar below it, free, the arrow" "$(pointer_at $CX 30)" 'held=0' 'under=other' 'cursor=arrow'
fi
if ((PX > 0)); then
    # Along the menu bar to above the bar, then down it.
    expect "S3: along the menu bar, still free" "$(pointer_at $((PX / 2)) 0)" 'held=0' 'under=other'
    expect "S5: down over a bar, still free" "$(pointer_at $((PX / 2)) $CY)" 'held=0' 'cursor=arrow'
fi
# Held again once the menu bar and title bar have gone.
pointer_at $CX $CY >/dev/null
expect "S5: over the picture again, held again" "$(pointer_until 'held=1' 5)" 'held=1' 'under=picture' 'cursor=program'
# S4: at the bottom edge, the way to the Dock: free, the game's cursor.
expect "S4: at the bottom edge, free, the game's cursor" "$(pointer_at $CX $((SH - 1)))" 'held=0' 'under=edge' 'cursor=program'
pointer_at $CX $CY >/dev/null
if ((PX > 0)); then
    expect "S2: the right-hand bar, still held" "$(pointer_at $((SW - PX / 2)) $CY)" 'held=1'
fi
# P1: the hold is set against the window's frame once it's in its Space.
expect "P1: the hold set against the Space's frame" "$(launch_log 'confinement set' | tail -1)" \
    "at 0,0 ${SW}x$SH" 'in Space true' 'changing false'
# P2: along the menu bar and the bars beside the picture, free, the
# program's warps aren't carried out.
# Up there and still while the menu bar and title bar come down, then
# about in them.
pointer_at $CX 0 >/dev/null
sleep 1
no_free_warps "P2: along the menu bar, the program doesn't move the pointer" \
    $CX 4 $((CX - 30)) 10 $((CX - 80)) 16 1100 24 1000 30 900 36 800 44 600 50 $((PX / 2 + 10)) 12 $((PX / 2)) 6 $((PX / 2)) 2
fi

# P3: going into its Space, the picture stayed fitted to the window and
# centred in it as the window grew.
fitted_in_space_changes "P3: into its Space, the picture fitted all the way" "$(launch_log 'picture during a Space change')"
SPACE_CHANGES=$(launch_count 'picture during a Space change')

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
    move $CX $CY
    ((round == 1)) && frames_start 6
    key ctrl+cmd+f
    if ! line=$(wait_state 'native=0' 20); then
        fail "S6: out of its Space ($round)" "$line"
        break
    fi
    pass "S6: out of its Space ($round)"
    sleep 1
    # X1: out of its Space, the picture fitted to the window in every frame:
    # Old Clock's showed small with black around it as the window shrank,
    # then small in the corner of a grey surface till its first new frame.
    ((round == 1)) && frames_check "X1: out of its Space, every frame the picture fitted to the window" last 0.15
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
        expect "S1: in a window, over it, free, the game's cursor ($round)" "$(pointer_at $CX $CY)" 'held=0' 'mode=window' 'cursor=program'
        expect "S1: in a window, off it, the arrow ($round)" "$(pointer_at 60 $((SH * 9 / 10)))" 'held=0' 'under=other' 'cursor=arrow'
    fi
    if ((round == 1)); then
        read -r GX GY GW GH <<<"$(game_window)"
        if [[ -z ${GH:-} ]]; then
            fail "P4: the game's window in the window list" "none"
        else
            # P4: out of the window by its bottom and right edges, the
            # pointer is let go: the program's warps aren't carried out.
            cx=$((GX + GW / 2)) cy=$((GY + GH / 2)) right=$((GX + GW)) bottom=$((GY + GH))
            if ((HOST_POINTER)); then
                # S1: the title bar is the window's, not the program's: the
                # arrow, from off the window as from the picture (Iji's
                # cursor was hidden there coming back down from above it).
                pointer_at 60 $((SH * 9 / 10)) >/dev/null
                expect "S1: in a window, its title bar from off it, the arrow" "$(pointer_at "$cx" $((GY + 12)))" \
                    'held=0' 'under=other' 'cursor=arrow'
                pointer_at "$cx" "$cy" >/dev/null
                expect "S1: in a window, its title bar from the picture, the arrow" "$(pointer_at "$cx" $((GY + 12)))" \
                    'held=0' 'under=other' 'cursor=arrow'
                pointer_at "$cx" "$cy" >/dev/null
                no_free_warps "P4: out by the bottom edge, the program doesn't move the pointer" \
                    "$cx" $((bottom - 30)) "$cx" $((bottom - 12)) "$cx" $((bottom - 3)) "$cx" $((bottom + 3)) \
                    "$cx" $((bottom + 12)) "$cx" $((bottom + 30)) "$cx" $((bottom + 60))
                pointer_at "$cx" "$cy" >/dev/null
                no_free_warps "P4: out by the right edge, the program doesn't move the pointer" \
                    $((right - 30)) "$cy" $((right - 12)) "$cy" $((right - 3)) "$cy" $((right + 3)) "$cy" \
                    $((right + 12)) "$cy" $((right + 30)) "$cy" $((right + 60)) "$cy"
            fi
            # P5: dragged by the corner, much smaller then bigger, the window
            # keeps the size it's let go at, and the game stays in it.
            # Below the program's minimum it must stop at the minimum, not
            # go below it and snap back once it's let go (Old Clock), and a
            # program shown scaled mustn't be told the window's frame
            # (Phantom of Venice, told it, minimised itself).
            corner_x=$((right - 2)) corner_y=$((bottom - 2))
            uncovered=$(launch_count 'No window covers the screen now|no longer covers the screen')
            # Small twice: the first time, a program that keeps its minimum
            # only in WM_SIZING (cnc-ddraw) still snaps back, as the driver
            # doesn't send it; the host keeps the size it snapped back to as
            # the minimum, so the second time the window stops there.
            for target in "$((GX + 200)) $((GY + 160))" "$((GX + 200)) $((GY + 160))" \
                "$((GX + GW + 300)) $((GY + GH + 200))" "$((GX + GW)) $((GY + GH))"; do
                read -r tx ty <<<"$target"
                screen-slots act --points --screenshot none "$SLOT" left-mouse-down "$corner_x" "$corner_y" >/dev/null 2>&1
                move $(((corner_x + tx) / 2)) $(((corner_y + ty) / 2))
                move "$tx" "$ty"
                sleep 0.5
                screen-slots act --points --screenshot none "$SLOT" left-mouse-up "$tx" "$ty" >/dev/null 2>&1
                sleep 2.5
                # The window's size as it was let go, which the window list
                # doesn't show till the drag is over.
                read -r let_go_w let_go_h <<<"$(launch_log 'resized by hand to' | tail -1 | sed -nE 's/.*\(frame ([0-9]+)x([0-9]+)\).*/\1 \2/p')"
                read -r ax ay aw ah <<<"$(game_window)"
                label="P5: resized by its corner to ${let_go_w:-?}x${let_go_h:-?}, it stays so"
                if [[ -z ${let_go_h:-} ]]; then
                    fail "$label" "no hand resize logged"
                elif [[ -z ${ah:-} ]]; then
                    fail "$label" "the window is gone: $(state)"
                    break
                elif (((aw - let_go_w) ** 2 > 4 || (ah - let_go_h) ** 2 > 4)); then
                    fail "$label" "it became ${aw}x$ah"
                elif (($(launch_count 'No window covers the screen now|no longer covers the screen') > ${uncovered:-0})); then
                    fail "$label" "the game was told the window's frame and stopped covering the screen"
                else
                    pass "$label"
                fi
                corner_x=$((ax + aw - 2)) corner_y=$((ay + ah - 2))
            done
            if ((MEASURE_IN_WINDOW)) && [[ -n ${ah:-} ]]; then
                sleep 1
                line=$(state)
                read -r WW WH <<<"$(sed -nE 's/.*size=([0-9]+)x([0-9]+).*/\1 \2/p' <<<"$line")"
                scale=$((WW * 1000 / PW < WH * 1000 / PH ? WW * 1000 / PW : WH * 1000 / PH))
                near "P5: resized to ${WW}x$WH, the picture scaled into it" "$(text_at "$MARK_TEXT")" \
                    $(((WW - PW * scale / 1000) / 2 + (MX - PX) * scale / 1000)) \
                    $(((WH - PH * scale / 1000) / 2 + (MY - PY) * scale / 1000)) $((WW / 25 + 8))
            fi
        fi
    fi
    move $CX $CY
    ((round == 1)) && frames_start 6
    key ctrl+cmd+f
    if ! wait_state 'native=1' 20 >/dev/null; then
        fail "S6: back into its Space ($round)" "$(state)"
        break
    fi
    pass "S6: back into its Space ($round)"
    sleep 1
    # X2: into its Space, the same while the window grows from where it was.
    ((round == 1)) && frames_check "X2: into its Space, every frame the picture fitted to the window" first 0.25
    fitted_in_space_changes "P3: out and back into its Space, the picture fitted all the way ($round)" \
        "$(launch_log 'picture during a Space change' | tail -n +$((SPACE_CHANGES + 1)))"
    SPACE_CHANGES=$(launch_count 'picture during a Space change')
    near "F1: in its Space, the picture fills the screen again ($round)" "$(text_at "$MARK_TEXT")" "$MX" "$MY" 30
    if ((HOST_POINTER)); then
        expect "S6: held again over the picture ($round)" "$(pointer_at $CX $CY)" 'held=1' 'mode=fullScreen' "$HOLD"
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
    move $CX 0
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
    move $CX 0
    sleep 1
    screen-slots act --points --screenshot none "$SLOT" left-click 16 46 >/dev/null 2>&1
    sleep 1
    # The sheet's Quit button: the line that's the word alone, as its title
    # says Quit too.
    read -r qx qy <<<"$(screen-slots text "$SLOT" --points --contains Quit --json 2>/dev/null | python3 -c '
import json, sys
for line in json.load(sys.stdin).get("lines", []):
    if line["text"].strip() == "Quit":
        print(*line["centre"])
        break')"
    screen-slots act --points --screenshot none "$SLOT" left-click "${qx:-$CX}" "${qy:-0}" >/dev/null 2>&1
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
    move $CX $CY
    key ctrl+cmd+f
    if wait_state 'native=0' 20 >/dev/null; then
        sleep 1
        # C1: in a window, the close button asks, and Escape carries on in
        # the window as it was (White Wolf's window was minimised instead).
        read -r GX GY GW GH <<<"$(game_window)"
        asked=$(host_log 'the player carried on' | grep -c 'carried on')
        screen-slots act --points --screenshot none "$SLOT" left-click $((GX + 18)) $((GY + 16)) >/dev/null 2>&1
        sleep 1
        key Escape
        sleep 2
        read -r _ _ CW CH <<<"$(game_window)"
        if (($(host_log 'the player carried on' | grep -c 'carried on') <= asked)); then
            fail "C1: in a window, the close button asked, and Escape carried on" "$(host_log 'close button|Close button' | tail -2)"
        elif [[ "${CW:-0}x${CH:-0}" != "${GW}x$GH" ]] || ! grep -qE 'native=0' <<<"$(state)"; then
            fail "C1: in a window, the close button asked, and Escape carried on" "the window is now ${CW:-gone}x${CH:-}: $(state)"
        else
            pass "C1: in a window, the close button asked, and Escape carried on"
        fi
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
