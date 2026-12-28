#!/usr/bin/env bash
# The screens: a header, a step's, a phase's last one; and what's on screen
# handed on to the next phase (screen_env).

# header "Title" [colour] — clears the screen and draws logo, progress bar
# and title: a new screen. The facts are a step's (step turns them back
# on), the centred spinner a wait's (SPIN_CENTRED): any other screen shows
# its info lines, and run's spinner where the cursor is.
header() {
  FACTS_ON=0 SPIN_CENTRED=0
  clear
  update_margin
  draw_logo
  # The bar's row: two blank lines, the logo, a blank, the tagline, a blank.
  BAR_ROW=$(( ${#LOGO_LINES[@]} ? ${#LOGO_LINES[@]} + 6 : 0 ))
  draw_progress
  echo
  center_text "$C_BOLD${2:-$C_TEXT}" "$1"
  echo; echo
}

# step "Title" WEIGHT — the previous step is done; this one starts, worth
# WEIGHT (roughly its seconds) of the bar.
step() {
  log_step_time
  PROGRESS_DONE=$(( PROGRESS_DONE + PROGRESS_STEP ))
  PROGRESS_STEP=${2:-1} PROGRESS_PERMILLE=0
  PROGRESS_TITLE=$1 PROGRESS_STARTED=${EPOCHREALTIME//[!0-9]/}
  share 0 1000
  # From one step's screen to the next, only what changes: the title, and
  # the last step's warnings gone. Redrawing it all (header) blanks the
  # screen for a frame or two. Unless the terminal has changed size since
  # (another margin), when it's all drawn again.
  local margin=${#MARGIN}
  update_margin
  if (( FACTS_ON && ${#MARGIN} == margin )); then
    retitle "$1"
  else
    header "$1"
    facts_start
  fi
}

# retitle "Title" — on a step's screen, the title replaced and everything
# under the fact cleared (the last step's warnings), the cursor there for
# this one's.
retitle() {
  printf '\e[%d;1H\e[2K' $(( BAR_ROW + TITLE_ROW_OFFSET ))
  center_text "$C_BOLD$C_TEXT" "$1"
  printf '\e[%d;1H\e[J' $(( BAR_ROW + WARN_ROW_OFFSET ))
}

# finish "Title" — the closing screen of a phase: full bar, title in green.
finish() {
  log_step_time
  progress_full
  header "$1" "$C_DONE"
}

# screen_env — the screen's state as NAME=value words in SCREEN_ENV, for
# env: a phase started from this one carries on the same bar, the same
# Linux fact, in the same font (PATCHED_FONT).
screen_env() {
  local var
  SCREEN_ENV=()
  for var in PROGRESS_DONE PROGRESS_STEP PROGRESS_TOTAL PROGRESS_PERMILLE PROGRESS_SHOWN \
             PROGRESS_FROM PROGRESS_TO PROGRESS_SINCE PROGRESS_TICK PROGRESS_CREEP \
             PROGRESS_TITLE PROGRESS_STARTED BAR_ROW FACTS_ON FACT_INDEX FACT_STRIDE FACT_SINCE; do
    SCREEN_ENV+=("$var=${!var}")
  done
  SCREEN_ENV+=("PATCHED_FONT=${PATCHED_FONT:-0}")
}
