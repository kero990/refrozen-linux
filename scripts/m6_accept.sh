#!/usr/bin/env bash
# M6 acceptance: N consecutive full DotA matches decided by the map's computer
# players, each a session of 60+ minutes in the match.
#
#   REFROZEN_M6_MAP=<map.w3x> scripts/m6_accept.sh [launches] [minutes]   # defaults: 3, 65
#
# The map lives outside the repository (default: "DotA v6.83dAI PMV 1.42
# EN.w3x" beside it, in ../DOTA); it is copied (APFS clone) into
# Maps\Download of an install clone holding only that map. Each launch: a
# fresh profile, M4's menus to the map, the nine other lobby slots set to
# Computer (Normal) with the slot menus, Start Game, any key, "-ar" (every
# player gets a random hero). The bots of both teams decide the match, no
# cheat. The player's own hero stays at the fountain and is never ordered.
# Observation only, with camera controls: one plain minimap click puts the
# camera on the map's centre (the mid lane's river), and
# scripts/m6_observe.py keeps the view (collapses DotA's scoreboard only
# when it detects it expanded, recentres the camera only if it detects it
# moved; see there). After <minutes> in the match: F10 > End Game > Quit Mission, the
# score screen. Frame pacing (REFROZEN_FPS_REPORT=60) and the process's
# resident memory (ps, every 60 s) are logged for the whole session.
#
# Periodic shots (every 15 s in the match) are read with macOS's Vision OCR
# (scripts/ocr_text.swift) by scripts/m6_observe.py as they are saved, kept
# as small JPEGs and their BMPs removed (disk); named shots stay BMPs.
# Evidence: game/attempts/m6-accept-<n>-<time>/{shots,ocr.txt,rss.txt,observe.log}.
#
# A launch passes iff:
#   - the log has no FATAL and every shot was saved;
#   - no watchdog report, except one map-loading frame of at most 10 s between
#     Start Game and the first frame of the match (scripts/m6_watchdog.py; the
#     runtime's watchdog stays at 5 s);
#   - a periodic shot shows the victory announcement ("has won"), i.e. the
#     match ended by a destroyed throne before Quit Mission;
#   - the score screen's Overview lists all 10 players (rows counted by their
#     entries in its Unit Score column, read on a cropped, enlarged image), and
#     its elapsed time is recorded;
#   - pacing, over the match after its first 5 minutes: every report's median
#     frame interval at most 20 ms (50 fps), and the median of the last 10
#     reports at most 15 % above that of minutes 5-15 (no drift);
#   - memory: the largest RSS of the last 15 minutes at most 20 % above the
#     RSS at minute 15 of the match (no unbounded growth);
#   - Replay\LastReplay.w3g written with a Warcraft III replay header.
# Exit 0 iff every launch passes.
set -uo pipefail
. "$(dirname "$0")/platform.sh"
ROOT="$RF_ROOT"
N="${1:-3}" MIN="${2:-65}"
MAP="${REFROZEN_M6_MAP:-$ROOT/../DOTA/DotA v6.83dAI PMV 1.42 EN.w3x}"
INSTALL="$ROOT/game/attempts/m6-install"
OCR="${OCR_BINARY:-$ROOT/build/oracle_keys/ocr_text}"
PY="$RF_PYTHON"
[ -f "$MAP" ] || { echo "map not found: $MAP (set REFROZEN_M6_MAP)" >&2; exit 2; }
if [ ! -d "$INSTALL" ]; then
  rf_clone_dir "$ROOT/game/native-install" "$INSTALL"
  mkdir -p "$INSTALL/Maps/Download"
  rf_clone_file "$MAP" "$INSTALL/Maps/Download/"
fi
if [ ! -x "$OCR" ] || [ "$ROOT/scripts/ocr_text.swift" -nt "$OCR" ]; then
  if [ "$RF_PLATFORM" != macos ]; then
    echo "SKIP m6_accept.sh: Vision OCR is macOS-only; set OCR_BINARY to a Linux OCR wrapper" >&2
    exit 0
  fi
  mkdir -p "$(dirname "$OCR")"
  swiftc -O -o "$OCR" "$ROOT/scripts/ocr_text.swift" || exit 2
fi

# The match script: M5's menus (tests/m5/match_path.txt) up to the map, the
# slots, then the timed part (match start M0 = 112 s since the first event
# pump; the loading screen waits for a key from about 100 s).
M0=112
END=$((M0 + MIN * 60))
script() {
  sed -n '/^12 shot main/,/^45 shot dota/p' "$ROOT/tests/m5/match_path.txt"
  "$PY" -I - "$M0" "$END" <<'EOF'
import sys
m0, end = int(sys.argv[1]), int(sys.argv[2])
# Lobby slots 2-5 (Sentinel) and 6-10 (Scourge): each slot's menu at
# (128, y), "Computer (Normal)" 70 points below it.
t = 47.0
for y in (236, 261, 286, 311, 350, 375, 400, 425, 450):
    print(f"{t:.1f} goto 128 {y}\n{t + 0.6:.1f} click\n{t + 1.4:.1f} goto 128 {y + 70}\n{t + 2.0:.1f} click")
    t += 3
print(f"{t:.1f} shot slots")
print(f"{t + 1:.1f} goto 688 492\n{t + 2.5:.1f} click")       # Start Game
print(f"{t + 2.5:.1f} shot start")  # the frame after it: the map load begins (m6_watchdog.py)
print("100 shot loaded\n105 key Space")
t = 106.0
for k in ("Return", "-", "A", "R", "Return"):
    print(f"{t:.1f} key {k}")
    t += 0.3
print(f"{m0} shot match_start")
# The camera on the map's centre: the cursor homed once to the minimap's
# centre (m6_observe.CENTRE; the homing's edge scroll is undone by the
# click), then a plain click there sets the camera.
print(f"{m0 + 2} goto 80 524\n{m0 + 3.5} click\n{m0 + 6} shot camera")
for i, s in enumerate(range(m0 + 15, end, 15)):
    print(f"{s} shot m{i:04d}")
print(f"{end} shot match_end\n{end + 2} key F10\n{end + 5} shot menu\n{end + 6} key E")
print(f"{end + 9} shot endgame\n{end + 10} key Q\n{end + 25} shot score\n{end + 40} shot score2")
EOF
}

fail=0
for ((i = 1; i <= N; i++)); do
  run="$ROOT/game/attempts/${REFROZEN_M6_NAME:-m6-accept}-$i-$(date +%Y%m%d-%H%M%S)"
  name="$(basename "$run")"
  mkdir -p "$run/xdg" "$run/shots"
  script > "$run/match.txt"
  # Development probes only (never an acceptance run): REFROZEN_M6_EXTRA_INPUT
  # appends timed input lines (TEST_INPUT format) to the match script, and
  # REFROZEN_M6_NAME names the runs (default m6-accept).
  [ -n "${REFROZEN_M6_EXTRA_INPUT:-}" ] && cat "$REFROZEN_M6_EXTRA_INPUT" >> "$run/match.txt"
  shots_wanted=$(awk '$2 == "shot" {print $3}' "$run/match.txt")
  : > "$run/ocr.txt"
  : > "$run/rss.txt"
  : > "$run/follow.txt"
  REFROZEN_GAME_DIR="$INSTALL" XDG_DATA_HOME="$run/xdg" REFROZEN_TEST_FOCUS=follow \
    REFROZEN_TEST_INPUT="$run/match.txt" REFROZEN_TEST_INPUT_FOLLOW="$run/follow.txt" \
    REFROZEN_SHOT_DIR="$run/shots" REFROZEN_FPS_REPORT=60 \
    "$ROOT/scripts/run_attempt.sh" "$name" $((END + 60)) > /dev/null &
  runner=$!
  t0=$SECONDS
  pid=""
  while [ -z "$pid" ] && kill -0 "$runner" 2>/dev/null; do
    pid=$(pgrep -n -f "$ROOT/build/main/refrozen" || true)
    sleep 0.5
  done
  observer=""
  if [ -n "$pid" ]; then
    "$PY" -I "$ROOT/scripts/m6_observe.py" "$run" "$run/follow.txt" "$pid" &
    observer=$!
  fi
  next_rss=0
  # While it runs: memory every 60 s (the observer reads the shots).
  while kill -0 "$runner" 2>/dev/null; do
    if [ $((SECONDS - t0)) -ge "$next_rss" ]; then
      [ -n "$pid" ] && echo "$((SECONDS - t0)) $(ps -o rss= -p "$pid" | tr -d ' ')" >> "$run/rss.txt"
      next_rss=$((next_rss + 60))
    fi
    sleep 2
  done
  wait "$runner"
  [ -n "$observer" ] && wait "$observer"
  for s in score score2; do
    [ -f "$run/shots/$s.bmp" ] && "$OCR" "$run/shots/$s.bmp" | sed "s|^|$s: |" >> "$run/ocr.txt"
  done
  # The Overview's Unit Score column, cropped and enlarged: one entry per
  # player row (a bot's name can read "..." and is not a reliable row count).
  if [ -f "$run/shots/score.bmp" ]; then
    ffmpeg -loglevel error -y -i "$run/shots/score.bmp" -vf "crop=150:340:170:100,scale=450:1020:flags=lanczos" \
      "$run/score_units.png" && "$OCR" "$run/score_units.png" | sed "s|^|scoreunits: |" >> "$run/ocr.txt"
  fi

  log="$ROOT/game/attempts/$name.log"
  fatal=$(grep -c FATAL "$log")
  watchdog=$(grep -c watchdog "$log")
  wd=$("$PY" -I "$ROOT/scripts/m6_watchdog.py" "$log")
  missing=""
  for s in $shots_wanted; do
    [ -f "$run/shots/$s.bmp" ] || [ -f "$run/shots/$s.jpg" ] || missing="$missing $s"
  done
  replay="$run/xdg/refrozen/install/Replay/LastReplay.w3g"
  replay_ok=no
  if [ -f "$replay" ] && [ "$(head -c 26 "$replay")" = "Warcraft III recorded game" ]; then
    replay_ok="yes($(wc -c < "$replay" | tr -d ' ') B)"
  fi
  verdict=$("$PY" -I - "$log" "$run/ocr.txt" "$run/rss.txt" "$M0" "$END" <<'EOF'
import re, sys
log, ocr, rss, m0, end = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
bad = []
lines = open(ocr, errors="replace").read().splitlines()
won = [l for l in lines if re.match(r"m\d{4}: ", l) and "has won" in l]
if not won:
    bad.append("no victory announcement")
first_won = won[0].split(":")[0] if won else "-"
team = next((t for t in ("Sentinel", "Scourge") for l in won if t in l), "?")
score = [l.split(": ", 1)[1] for l in lines if l.startswith("score: ")]
# One Unit Score entry per player row (the names column is not reliable:
# a bot's name can read "...").
players = [l.split(": ", 1)[1] for l in lines if l.startswith("scoreunits: ") and l.split(": ", 1)[1].strip()]
# Recorded only (not a criterion); OCR may misread the label ("Elapsed Tms").
elapsed = next((m.group(1) for s in score for m in [re.search(r"Elapsed\s*T\w*\s*:?\s*(\d+:\d{2}:\d{2})", s)] if m), "?")
if len(players) < 10:
    bad.append(f"score screen lists {len(players)} players")
# fps reports: t is seconds since the first frame, close to the input clock.
reps = [(float(t), float(med)) for t, med in
        re.findall(r"fps: [\d.]+ at t=([\d.]+) s \(interval ms: min [\d.]+ p1 [\d.]+ median ([\d.]+)", open(log, errors="replace").read())]
match = [(t, m) for t, m in reps if m0 + 300 <= t <= end]
slow = [f"{m:.1f}@{t:.0f}" for t, m in match if m > 20.0]
if len(match) < 10:
    bad.append(f"{len(match)} pacing reports in the match")
if slow:
    bad.append("median over 20 ms: " + ",".join(slow[:5]))
early = [m for t, m in match if t <= m0 + 900]
late = [m for t, m in match][-10:]
med = lambda xs: sorted(xs)[len(xs) // 2] if xs else 0
drift = med(late) / med(early) if early and late else 0
if drift > 1.15:
    bad.append(f"pacing drift x{drift:.2f}")
mem = [tuple(map(int, l.split())) for l in open(rss) if len(l.split()) == 2]
at15 = next((r for t, r in mem if t >= m0 + 900), 0)
last = [r for t, r in mem if t >= end - 900]
growth = max(last) / at15 if at15 and last else 0
if not at15 or growth > 1.2:
    bad.append(f"memory growth x{growth:.2f}")
print(f"{'PASS' if not bad else 'FAIL'}|won={first_won}({team}) players={len(players)} elapsed={elapsed} "
      f"pacing_median={med([m for _, m in match]):.2f}ms drift=x{drift:.2f} "
      f"rss15={at15 // 1024}MB growth=x{growth:.2f}|{'; '.join(bad)}")
EOF
)
  ok="${verdict%%|*}"
  rest="${verdict#*|}"
  if [ "$fatal" != 0 ] || [ "${wd%%|*}" != ok ] || [ -n "$missing" ] || [ "$replay_ok" = no ] || [ "$ok" != PASS ]; then
    ok=FAIL
    fail=1
  fi
  echo "launch $i: $ok  fatal=$fatal watchdog=$watchdog(${wd#*|}) shots_missing=[$(echo $missing | cut -c1-80)] replay=$replay_ok ${rest%%|*} run=$name"
  [ -n "${rest#*|}" ] && echo "  failed: ${rest#*|}"
done
exit $fail
