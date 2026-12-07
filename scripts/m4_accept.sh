#!/usr/bin/env bash
# M4 acceptance: N consecutive launches walk the menus with mouse and
# keyboard (tests/m4/native_path.txt: main menu, a new profile, Single
# Player, Custom Game with the DotA map selected, Options/Video, focus loss
# and return, minimize and restore) and quit from the menu.
#
#   scripts/m4_accept.sh [launches] [seconds]     # defaults: 3, 110
#
# Each launch starts from a fresh per-user tree (XDG_DATA_HOME: registry,
# drive C, the install overlay where profiles go) on an APFS/reflink clone of
# the source install with one DotA map in Maps\Download (made once, as
# game/attempts/m4-accept-install; on macOS the map comes from the oracle
# install). Overrides:
#   REFROZEN_M4_INSTALL   install to clone          (default game/native-install)
#   REFROZEN_M4_MAP_DIR   directory holding the map (default game/wine-oracle/Maps/Download)
#   REFROZEN_M4_MAP       map file name             (default DotA v6.85oz LoD.w3x)
#   REFROZEN_M4_TIME_SCALE  stretch the path's time axis by this factor and the
#                         deadline with it (default 1). The scripted times are
#                         wall-clock seconds, while the game's menu transitions
#                         advance with presented frames: on a host far below the
#                         Mac's frame rate (software Vulkan, ~16 fps against
#                         ~178), a key sent 3 s after the previous one arrives
#                         while the screen is still switching and the game drops
#                         it. Set this to roughly the frame-rate ratio.
# Shots: game/attempts/m4-accept-<n>-<time>/shots/<name>.bmp, one per
# "shot" line. A launch passes iff every shot was saved, the log has no
# FATAL and no watchdog report, and the process ended by itself (the Quit
# button) with status 0 before the deadline. Exit 0 iff every launch passes.
# The comparison with the Wine oracle is scripts/m4_compare.sh.
set -uo pipefail
. "$(dirname "$0")/platform.sh"
ROOT="$RF_ROOT"
N="${1:-3}" SECS="${2:-110}"
SCRIPT="$ROOT/tests/m4/native_path.txt"
INSTALL="$ROOT/game/attempts/m4-accept-install"
SRC_INSTALL="${REFROZEN_M4_INSTALL:-$ROOT/game/native-install}"
MAP_DIR="${REFROZEN_M4_MAP_DIR:-$ROOT/game/wine-oracle/Maps/Download}"
MAP="${REFROZEN_M4_MAP:-DotA v6.85oz LoD.w3x}"

# n < 1 leaves the script untouched, so the Mac path is exactly as before.
SCALE="${REFROZEN_M4_TIME_SCALE:-1}"
if awk -v s="$SCALE" 'BEGIN { exit !(s > 1) }'; then
  scaled="$ROOT/game/attempts/m4-native-path-x$SCALE.txt"
  mkdir -p "$ROOT/game/attempts"
  # Multiply the leading time field, keep the rest of the line byte-identical.
  awk -v s="$SCALE" '
    /^[ \t]*$/ || /^[ \t]*#/ { print; next }
    {
      line = $0
      if (match(line, /^[ \t]*\+?[0-9][0-9.]*/)) {
        head = substr(line, 1, RLENGTH)
        rest = substr(line, RLENGTH + 1)
        lead = head; gsub(/[^ \t]/, "", lead)
        tok = substr(head, length(lead) + 1)
        plus = (substr(tok, 1, 1) == "+") ? "+" : ""
        num = substr(tok, 1 + length(plus))
        printf "%s%s%.2f%s\n", lead, plus, num * s, rest
        next
      }
      print line
    }' "$SCRIPT" > "$scaled" || exit 1
  echo "m4: time axis scaled x$SCALE -> $scaled"
  SCRIPT="$scaled"
  SECS=$(awk -v s="$SCALE" -v t="$SECS" 'BEGIN { printf "%d", t * s + 10 }')
fi

if [ ! -d "$INSTALL" ]; then
  rf_clone_dir "$SRC_INSTALL" "$INSTALL" || exit 1
  mkdir -p "$INSTALL/Maps/Download"
  rf_clone_file "$MAP_DIR/$MAP" "$INSTALL/Maps/Download/" || exit 1
fi
shots_wanted=$(awk '$2 == "shot" {print $3}' "$SCRIPT")
fail=0
for ((i = 1; i <= N; i++)); do
  run="$ROOT/game/attempts/m4-accept-$i-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$run/xdg" "$run/shots"
  name="$(basename "$run")"
  line=$(REFROZEN_GAME_DIR="$INSTALL" XDG_DATA_HOME="$run/xdg" REFROZEN_TEST_FOCUS=follow \
    REFROZEN_TEST_INPUT="$SCRIPT" REFROZEN_SHOT_DIR="$run/shots" \
    "$ROOT/scripts/run_attempt.sh" "$name" "$SECS" | head -1)
  log="$ROOT/game/attempts/$name.log"
  fatal=$(grep -c FATAL "$log")
  watchdog=$(grep -c watchdog "$log")
  missing=""
  for s in $shots_wanted; do [ -f "$run/shots/$s.bmp" ] || missing="$missing $s"; done
  quit=no
  [[ "$line" == *": exit 0;"* ]] && quit=yes
  ok=PASS
  if [ "$fatal" != 0 ] || [ "$watchdog" != 0 ] || [ "$quit" != yes ] || [ -n "$missing" ]; then
    ok=FAIL
    fail=1
  fi
  echo "launch $i: $ok  fatal=$fatal watchdog=$watchdog quit_exit0=$quit shots_missing=[${missing# }] run=$name"
done
exit $fail
