#!/usr/bin/env bash
# Running commands: logged, with Pac-Man chomping meanwhile.

# pause SECONDS — sleep, without starting a process each time: reading, for
# that long, from a pipe nothing is ever written to.
exec {PAUSE_FD}<> <(:)
pause() { read -rt "$1" -u "$PAUSE_FD" || true; }

# The spinner: Pac-Man chomping a row of pellets, closed with the pellets
# a step away, then open with each moved one step closer, the first at his
# mouth; 7 columns wide.
SPIN_FRAMES=("${C_PAC}⬤${C_RESET}${C_TEXT} · · ·${C_RESET}"
             "${C_PAC}ᗧ${C_RESET}${C_TEXT}· · · ${C_RESET}")
# spin_spot — the cursor to where the spinner goes on a step's screen, or
# a title and a wait's: the line under the title, centred.
spin_spot() { printf '\e[%d;%dH' $(( BAR_ROW + SPIN_ROW_OFFSET )) $(( ${#MARGIN} + (LAYOUT_WIDTH - 7) / 2 + 1 )); }

# SPIN_CENTRED=1 — a screen that's only a title and a wait (set after its
# header, which clears it): run's spinner where a step's goes, centred
# under the title. clear_spinner takes it away, the wait over.
SPIN_CENTRED=0
clear_spinner() { printf '\e7\e[%d;1H\e[2K\e8' $(( BAR_ROW + SPIN_ROW_OFFSET )); }

# with_spinner COMMAND... — COMMAND run in this shell, unlike run's (so the
# variables it sets stay set), with the pellets chomping centred under the
# title meanwhile, from a process of their own. For a command that draws
# nothing; its status is returned.
with_spinner() {
  local spot pid status=0
  spot=$(spin_spot)
  (
    local tick=0
    while :; do
      printf '\e7%s%s\e8' "$spot" "${SPIN_FRAMES[tick % 2]}"
      tick=$(( tick + 1 ))
      pause 0.2
    done
  ) &
  pid=$!
  "$@" || status=$?
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true   # (143, as it was killed: set -e would end the script)
  return "$status"
}

# animate_run PID OUTPUT SPIN CENTRED — until process PID ends: frames at 20
# a second, for the bar's animation; every 4th, Pac-Man chomps (SPIN_FRAMES,
# after SPIN, which puts the cursor there; CENTRED, it's put back) and the
# bar creeps on; every 20th, the progress is measured from OUTPUT.
animate_run() {
  local pid=$1 out=$2 spin=$3 centred=$4 tick=0 measure
  while kill -0 "$pid" 2>/dev/null; do
    if (( tick % 4 == 0 )); then
      printf '%s%s' "$spin" "${SPIN_FRAMES[tick / 4 % 2]}"
      (( centred )) && printf '\e8'
      measure=''
      (( tick > 0 && tick % 20 == 0 )) && measure=$out
      update_progress "$measure"
      facts_tick
    fi
    animate_progress
    tick=$(( tick + 1 ))
    pause 0.05
  done
}

# Runs a command. Its output always goes to LOG_FILE; the terminal shows a
# spinner. On failure the log marks it ([failed N]), the output is also
# echoed to stderr except on a step's screen (see below), and the real exit
# code is returned, so set -e trips.
run() {
  printf '\n$ %s\n' "$*" >> "$LOG_FILE"
  local out; out=$(mktemp)
  # What kind of progress it reports, if any (measured_progress).
  case " $* " in
    *" pacman "*|*" pacstrap "*) RUN_KIND=pacman RUN_CACHE_START=$(cache_bytes) ;;
    *" git clone "*)             RUN_KIND=git ;;
    *)                           RUN_KIND='' ;;
  esac
  "$@" &>"$out" &
  local pid=$! status=0
  # On a step's screen (FACTS_ON), or one that asks for it (SPIN_CENTRED),
  # centred on the line under the title, and left there between commands;
  # elsewhere, where the cursor is.
  local spin=$'\r'"$MARGIN" centred=$(( FACTS_ON || SPIN_CENTRED ))
  (( centred )) && spin=$'\e7'"$(spin_spot)"
  # Without a terminal (the first-login tweaks, in the background), none:
  # its frames would only fill a log.
  if [[ -t 1 ]]; then
    printf '\e[?25l'   # no cursor blinking after the pellets
    animate_run "$pid" "$out" "$spin" "$centred"
    (( centred )) || printf '\r\e[K'
    on_console || printf '\e[?25h'   # see cursor()
  fi
  wait "$pid" || status=$?
  cat "$out" >> "$LOG_FILE"
  # On the installer's own screens (a step's, or a title and a wait),
  # nothing of it: a command's own words mean nothing to whoever is
  # installing. The caller says what happened plainly (retry's "trying
  # again", a screen of its own, or the error it stops with), and the log
  # has it all. Elsewhere it's shown.
  if (( status != 0 )); then
    printf '[failed %s] %s\n' "$status" "$*" >> "$LOG_FILE"
    if (( ! centred )); then
      printf '%sFailed (%s): %s%s\n' "$C_ERROR" "$status" "$*" "$C_RESET" >&2
      cat "$out" >&2
    fi
  fi
  rm -f "$out"
  return "$status"
}
