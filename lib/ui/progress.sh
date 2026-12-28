#!/usr/bin/env bash
# The progress bar: its state, drawing and animation, how far the running
# command is, and the log's [time] lines. lib/ui/steps.sh moves it from step
# to step; run (lib/ui/run.sh) keeps it moving within one.

# ── Step header and progress ───────────────────────────────────────────
# Each step has a weight, roughly the seconds it takes (step "Title" 53), so
# a long step moves the bar further than a quick one. PROGRESS_DONE is the
# weight of the steps finished, PROGRESS_STEP the current one's, and
# PROGRESS_TOTAL them all (step_weights). A step with several long commands
# splits into shares, one per command (see share). Within a step the bar
# keeps moving, and glides rather than jumps: see update_progress and
# animate_progress. All of this state comes from the environment when set:
# the chroot and desktop phases carry on the install phase's bar where it is
# (screen_env), on screen and in time.
PROGRESS_DONE=${PROGRESS_DONE:-0}
PROGRESS_STEP=${PROGRESS_STEP:-0}
PROGRESS_TOTAL=${PROGRESS_TOTAL:-0}
PROGRESS_PERMILLE=${PROGRESS_PERMILLE:-0}   # of the current step
PROGRESS_SHOWN=${PROGRESS_SHOWN:--1}        # eighths drawn (see animate_progress); -1: none yet
PROGRESS_FROM=${PROGRESS_FROM:-0}           # the current share of the step, in permille
PROGRESS_TO=${PROGRESS_TO:-1000}
PROGRESS_SINCE=${PROGRESS_SINCE:-0}         # µs, when the share started (for the log)
PROGRESS_TICK=${PROGRESS_TICK:-0}           # µs, update_progress's last time
PROGRESS_CREEP=${PROGRESS_CREEP:-0}         # its leftover, in thousandths of a permille
PROGRESS_TITLE=${PROGRESS_TITLE:-}          # the current step's, and when it started (µs),
PROGRESS_STARTED=${PROGRESS_STARTED:-0}     # for the log
BAR_ROW=${BAR_ROW:-0}                       # the bar's screen row, once a header has drawn it
PROGRESS_TARGET=0
PROGRESS_WIDTH=40

# step_weights FILE — the sum of the weights of FILE's step lines.
step_weights() {
  awk '/^  step "[^"]*" [0-9]+/ { sum += $NF } END { print sum + 0 }' "$1"
}

# The bar's filled and empty parts are the same █ in two colours, as not
# every console font has the shade characters (░▒▓). It moves an eighth of a
# cell at a time: the cell at its edge is one of ▏▎▍▌▋▊▉, filled colour on
# the empty colour, a pixel column each in the 8-wide console font. The
# stock console fonts lack those, so without a patched one (PATCHED_FONT)
# it moves a whole cell at a time.
EIGHTHS=('' ▏ ▎ ▍ ▌ ▋ ▊ ▉)
draw_progress() {
  # Before the first step (the questions), a blank line in its place, so
  # the title doesn't move when the bar appears.
  (( PROGRESS_TOTAL > 0 && PROGRESS_DONE + PROGRESS_STEP > 0 )) || { echo; return 0; }
  # Drawn where the animation has got to; a process that hasn't drawn it
  # yet (the desktop phase, carrying on the installer's bar) starts where it
  # should be.
  progress_eighths
  (( PROGRESS_SHOWN >= 0 && PROGRESS_SHOWN <= PROGRESS_TARGET )) || PROGRESS_SHOWN=$PROGRESS_TARGET
  progress_line
  printf '%s\n' "$PROGRESS_LINE"
}

# progress_line — the bar at PROGRESS_SHOWN as a whole line, margin and all,
# in PROGRESS_LINE. Built without a fork ($(...)), so a frame of the
# animation is quick to make, and it's written in one go over the last.
progress_line() {
  local full=$(( PROGRESS_SHOWN / 8 )) part=$(( PROGRESS_SHOWN % 8 )) filled empty edge=''
  if on_console && ! patched_font; then part=0; fi   # no eighths: whole cells
  printf -v filled '%*s' "$full" ''
  printf -v empty '%*s' $(( PROGRESS_WIDTH - full - (part > 0) )) ''
  (( part )) && edge=$'\e[44m'"${C_ACCENT}${EIGHTHS[part]}${C_RESET}"   # (on the empty part's navy)
  printf -v PROGRESS_LINE '%s%*s%s%s%s%s%s%s%s' "$MARGIN" $(( (LAYOUT_WIDTH - PROGRESS_WIDTH) / 2 )) '' \
    "$C_ACCENT" "${filled// /█}" "$C_RESET" "$edge" "$C_EMPTY" "${empty// /█}" "$C_RESET"
}

# Where the bar should be, in PROGRESS_TARGET, in eighths of a cell: the
# steps done, plus the current one's permille. (A variable, not output: the
# animation asks 20 times a second, and $(...) would fork each time.)
progress_eighths() {
  local max=$(( PROGRESS_WIDTH * 8 ))
  PROGRESS_TARGET=$(( max * (PROGRESS_DONE * 1000 + PROGRESS_STEP * PROGRESS_PERMILLE) / (PROGRESS_TOTAL * 1000) ))
  (( PROGRESS_TARGET <= max )) || PROGRESS_TARGET=$max
}

# update_progress [OUTPUT] — how far into the current step we are, in
# PROGRESS_PERMILLE; run()'s spinner asks 5 times a second, with the
# command's OUTPUT once a second, as reading it starts processes. It never stands
# still: each time it creeps on towards 95% of the current share (the rest
# is the next share's or step's to give), by a part of the distance left
# that shrinks as that distance does, so it slows down but keeps moving, at
# a pace set by the share's expected seconds (its part of the step's
# weight). Creeping from wherever the bar is, not along a fixed curve, it
# carries on after a measured jump too, where a curve would have fallen
# behind and left the bar standing. And when the running command reports
# its real progress (measured_progress), the bar goes at least that far.
# animate_progress moves the bar there.
update_progress() {
  (( BAR_ROW > 0 && PROGRESS_STEP > 0 )) || return 0
  local now=${EPOCHREALTIME//[!0-9]/}
  local dt=$(( (now - PROGRESS_TICK) / 1000 ))   # ms since the last time; at most 1 s,
  PROGRESS_TICK=$now                             # as nothing creeps between commands
  (( dt >= 0 && dt <= 1000 )) || dt=200
  local span=$(( PROGRESS_TO - PROGRESS_FROM ))
  local ceiling=$(( PROGRESS_FROM + span * 950 / 1000 ))
  local gap=$(( ceiling - PROGRESS_PERMILLE ))
  if (( gap > 0 && span > 0 )); then
    # The distance left shrinks as 1 / (1 + t / tau), tau a third of the
    # expected time (PROGRESS_STEP s * span / 1000, in ms): three quarters
    # of the way when the share should be done, still moving well after.
    # In thousandths of a permille, kept between calls.
    local tau=$(( PROGRESS_STEP * span / 3 + 1 ))
    PROGRESS_CREEP=$(( PROGRESS_CREEP + gap * gap * dt * 1000 / (span * 950 / 1000 * tau) ))
    PROGRESS_PERMILLE=$(( PROGRESS_PERMILLE + PROGRESS_CREEP / 1000 ))
    PROGRESS_CREEP=$(( PROGRESS_CREEP % 1000 ))
    (( PROGRESS_PERMILLE <= ceiling )) || PROGRESS_PERMILLE=$ceiling
  fi
  if [[ -n ${1:-} && -n $RUN_KIND ]]; then
    measured_progress "$1"
    local permille=$(( PROGRESS_FROM + span * MEASURED / 1000 ))
    (( permille > PROGRESS_PERMILLE )) && PROGRESS_PERMILLE=$permille
  fi
  return 0
}

# animate_progress — one frame of the bar easing towards where it should
# be: a tenth of the way each frame, at least an eighth of a cell, so a
# jump in the estimate (a step ending early, a big package landing) plays
# out over a second or two instead of at once. run()'s spinner calls it 20
# times a second. Only the bar is redrawn, and only when it moves.
animate_progress() {
  (( BAR_ROW > 0 && PROGRESS_TOTAL > 0 && PROGRESS_SHOWN >= 0 )) || return 0
  progress_eighths
  (( PROGRESS_SHOWN < PROGRESS_TARGET )) || return 0
  local gap=$(( PROGRESS_TARGET - PROGRESS_SHOWN ))
  PROGRESS_SHOWN=$(( PROGRESS_SHOWN + (gap > 10 ? gap / 10 : 1) ))
  # One write, over the bar as it was: no erasing first (it's always the
  # same width), so there's never a moment with the line blank — which,
  # 20 times a second, was a flicker.
  progress_line
  printf '\e7\e[%d;1H%s\e8' "$BAR_ROW" "$PROGRESS_LINE"
}

# Where pacman saves what it downloads. The install phase's pacstrap fills
# the new system's cache instead, and sets this for its run.
PACMAN_CACHE=/var/cache/pacman/pkg
# As root: pacman downloads into a directory in it that only its own user
# can read, and moves the files out once they're all there. Through sudo in
# the desktop phase, which needs no password for it then; setsid, so that
# sudo leaves the terminal, shared with the running command's, alone.
cache_bytes() {
  local size
  local -a as_root=()
  (( EUID == 0 )) || as_root=(setsid -w sudo -n)
  size=$("${as_root[@]}" du -sb "$PACMAN_CACHE" 2>/dev/null) || true
  size=${size%%[[:space:]]*}
  echo "${size:-0}"
}
RUN_KIND='' RUN_CACHE_START=0 MEASURED=0

# measured_progress OUTPUT — the running command's own progress, from its
# OUTPUT, in MEASURED, in permille of its share, up to 950 (as the creep);
# run() sets RUN_KIND for the commands that report any:
#   pacman (and pacstrap): first the download, up to 550, as the cache's
#     growth since the run started (RUN_CACHE_START) against the "Total
#     Download Size" it announced, so the bar keeps the network's real pace;
#     then its checks (keyring, integrity, file conflicts, disk space), each
#     a milestone up to 700; then installing, up to 950, as the "installing
#     <name>..." lines so far against the "Packages (N)" it announced.
#     (Writing to a file, not a terminal, pacman prints no "(n/N)" counts.)
#   git (git clone --progress): its "Receiving objects: n%".
# Not makepkg: its pacman output is only the dependencies, before the build.
measured_progress() {
  local received total packages installed stage downloaded
  if [[ $RUN_KIND == git ]]; then
    received=$(tail -c 2000 "$1" 2>/dev/null | grep -aoE 'Receiving objects: +[0-9]+%' | tail -1) || true
    [[ $received =~ ([0-9]+)% ]] && MEASURED=$(( 950 * BASH_REMATCH[1] / 100 )) || MEASURED=0
    return 0
  fi
  read -r total packages installed stage < <(awk '
    /^Total Download Size:/ && !total {
      m = $5 == "KiB" ? 1024 : $5 == "MiB" ? 1048576 : $5 == "GiB" ? 1073741824 : 1
      total = $4 * m }
    /^Packages \([0-9]+\)/ && !packages { packages = substr($2, 2) + 0 }
    /^(installing|upgrading|reinstalling|downgrading) / { installed++ }
    /^checking keyring/               { stage = 1 }
    /^checking package integrity/     { stage = 2 }
    /^loading package files/          { stage = 3 }
    /^checking for file conflicts/    { stage = 4 }
    /^checking available disk space/  { stage = 5 }
    /^:: Processing package changes/  { stage = 6 }
    END { printf "%d %d %d %d\n", total, packages, installed, stage }' "$1" 2>/dev/null) || true
  if (( ${installed:-0} > 0 && ${packages:-0} > 0 )); then
    MEASURED=$(( 700 + 250 * (installed < packages ? installed : packages) / packages ))
  elif (( ${stage:-0} > 0 )); then
    MEASURED=$(( 550 + 25 * stage ))
  elif (( ${total:-0} > 0 )); then
    downloaded=$(( 1000 * ($(cache_bytes) - RUN_CACHE_START) / total ))
    (( downloaded <= 1000 )) || downloaded=1000
    MEASURED=$(( 550 * downloaded / 1000 ))
  else
    MEASURED=0
  fi
}

# share FROM TO — the commands that follow make up this share of the
# current step, in permille, the ones before it being done. For a step with
# several long commands: each one's progress, timed or measured, then moves
# the bar through its own share instead of the whole step, where the first
# to finish would fill it and leave it standing through the rest.
share() {
  # Splitting the current share (from its start, as aur_install does) ends
  # nothing: only the parts get logged.
  (( $1 == PROGRESS_FROM && $2 <= PROGRESS_TO )) || log_share_time
  PROGRESS_FROM=$1 PROGRESS_TO=$2 PROGRESS_SINCE=${EPOCHREALTIME//[!0-9]/} PROGRESS_CREEP=0
  if (( PROGRESS_PERMILLE < $1 )); then PROGRESS_PERMILLE=$1; fi
}

# Logs how long the step that just ended took against its weight, for
# tuning the weights: grep '\[time\]' setup.log. A step split into shares
# logs each share's time first, for tuning those (the share's own end: the
# next share, or the step's).
log_step_time() {
  [[ -n $PROGRESS_TITLE ]] || return 0
  log_share_time
  printf '[time] %s: %ds (weight %d)\n' "$PROGRESS_TITLE" \
    $(( (${EPOCHREALTIME//[!0-9]/} - PROGRESS_STARTED) / 1000000 )) "$PROGRESS_STEP" >> "$LOG_FILE" 2>/dev/null || true
}
log_share_time() {
  [[ -n $PROGRESS_TITLE ]] && (( PROGRESS_FROM > 0 || PROGRESS_TO < 1000 )) || return 0
  printf '[time]   share %d-%d: %ds\n' "$PROGRESS_FROM" "$PROGRESS_TO" \
    $(( (${EPOCHREALTIME//[!0-9]/} - PROGRESS_SINCE) / 1000000 )) >> "$LOG_FILE" 2>/dev/null || true
  PROGRESS_FROM=0 PROGRESS_TO=1000   # logged once
}

# progress_full — every step done: the bar drawn full by the next header,
# at once, as nothing runs after it to animate it there.
progress_full() { PROGRESS_DONE=$PROGRESS_TOTAL PROGRESS_STEP=0 PROGRESS_SHOWN=-1 PROGRESS_TITLE=''; }
