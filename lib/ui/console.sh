#!/usr/bin/env bash
# The console: colours, size and margin, palette, fonts, cursor.

# Colours by what they're for. On the console they're CONSOLE_PALETTE's
# slots (config.sh, where the roles are listed too); elsewhere a terminal
# emulator's own colours of the same number.
C_RESET=$'\e[0m' C_BOLD=$'\e[1m'
C_TEXT=$'\e[97m'        # 15 text
C_SOFT=$'\e[37m'        # 7  the facts, the review's labels
C_HINT=$'\e[90m'        # 8  hints under lists and buttons
C_ACCENT=$'\e[96m'      # 14 the progress bar
C_EMPTY=$'\e[34m'       # 4  the bar's empty part, the text box's edges
C_TAGLINE=$'\e[95m'     # 13 the tagline under the logo
C_DONE=$'\e[92m'        # 10 the last screen's title
C_WARN=$'\e[93m'        # 11 warnings
C_ERROR=$'\e[91m'       # 9  errors
# Highlighted things: black on the accent (the selected button, the list's
# current item), white on the empty bar's navy (the other buttons, the box).
C_SELECTED=$'\e[30;46m' C_UNSELECTED=$'\e[97;44m'
# ᗧ and ⬤ are Pac-Man, open and closed, chomping in run's spinner. On the
# console they come from the fonts in assets/consolefonts
# (artwork/make-console-fonts.py); in a terminal emulator, from its own font.
# In his yellow: palette slot 3 on the console (not bold, which there turns
# it into slot 11), elsewhere as RGB, since a terminal emulator doesn't use
# CONSOLE_PALETTE.
if [[ $TERM == linux ]]; then C_PAC=$'\e[33m'
else C_PAC=$'\e[38;2;255;196;0m'; fi

# ── Console look ───────────────────────────────────────────────────────
# Everything is laid out in one centred column, LAYOUT_WIDTH wide (the width
# of the logo); MARGIN is the indent that centres it on the current terminal.
LAYOUT_WIDTH=79

# The terminal to act on: standard input when it's a virtual console
# (/dev/ttyN), which is how the installer runs, else the controlling
# terminal (/dev/tty, as stdin may be the curl pipe). Named explicitly
# because setfont, left to find a console itself, can settle on another one
# (or none) in a service.
console_dev() {
  local dev
  dev=$(tty 2>/dev/null) || dev=
  if [[ $dev == /dev/tty[0-9]* ]]; then echo "$dev"; else echo /dev/tty; fi
}
# term_size — the terminal's size, in ROWS and COLS.
term_size() {
  local size
  size=$(stty -F "$(console_dev)" size 2>/dev/null) || size="${LINES:-24} ${COLUMNS:-80}"
  ROWS=${size% *} COLS=${size#* }
}
update_margin() {
  term_size
  local pad=$(( (COLS - LAYOUT_WIDTH) / 2 ))
  (( pad < 0 )) && pad=0
  printf -v MARGIN '%*s' "$pad" ''
}
update_margin

# True on a real Linux virtual console (the ISO, the first-login tty), not in
# a terminal emulator, which has its own font and colours.
on_console() { [[ $TERM == linux ]]; }
# True when that console has one of the patched fonts loaded
# (scale_console_font), with the installer's extra glyphs: the sharper logo
# and Tux, the bar's eighths, the text box's quarters, the password dot.
patched_font() { on_console && [[ ${PATCHED_FONT:-0} == 1 ]]; }

# The kernel's default console colours are harsh VGA ones; swap all 16 for
# CONSOLE_PALETTE (config.sh). Only cells drawn afterwards pick up the new
# background, hence the clear.
set_console_palette() {
  on_console || return 0
  local i
  for i in "${!CONSOLE_PALETTE[@]}"; do
    printf '\e]P%X%s' "$i" "${CONSOLE_PALETTE[i]#\#}"
  done
  printf '%s' "$C_RESET"
  clear
}

# palette_codes — each of the 16 palette slots' colour codes, foreground
# and background, in PALETTE_FG and PALETTE_BG (what goes in \e[...m): on
# the console the slot itself (30-37, then 90-97 for the bright eight;
# 40-47, 100-107), elsewhere its CONSOLE_PALETTE colour as 24-bit RGB,
# since a terminal emulator has its own palette.
palette_codes() {
  local slot hex rgb
  PALETTE_FG=() PALETTE_BG=()
  for slot in {0..15}; do
    if on_console; then
      PALETTE_FG[slot]=$(( slot < 8 ? 30 + slot : 82 + slot ))
      PALETTE_BG[slot]=$(( slot < 8 ? 40 + slot : 92 + slot ))
    else
      hex=${CONSOLE_PALETTE[slot]}
      rgb="$((16#${hex:0:2}));$((16#${hex:2:2}));$((16#${hex:4:2}))"
      PALETTE_FG[slot]="38;2;$rgb" PALETTE_BG[slot]="48;2;$rgb"
    fi
  done
}

# The console font: the one the USB's start-up picked and loaded
# (usb/on-boot/archauto.sh: the patched copy nearest ~48 rows, at least 80
# columns), passed down as CONSOLE_FONT. Not chosen again here: each font
# tried redraws the whole screen, the splash's logo wiped and its text
# re-laid in that font's grid, a flash with the text out of place. Only
# what it means for what's drawn: a patched font (PATCHED_FONT), with the
# glyphs the sharper logo, the bar's edge and the text box need; the later
# phases are passed it in turn.
scale_console_font() {
  [[ -n ${CONSOLE_FONT:-} && -f $CONSOLE_FONT ]] && PATCHED_FONT=1
  update_margin
}

# sharpest FILE.txt — FILE-hd.txt, at double the resolution, when it's
# there and one of the patched fonts is loaded (PATCHED_FONT: see
# scale_console_font), as it's drawn with glyphs only they have; else
# FILE.txt. For the logo and Tux.
sharpest() {
  local hd=${1%.txt}-hd.txt
  if patched_font && [[ -f $hd ]]; then echo "$hd"; else echo "$1"; fi
}

# cursor on|off — on the console, the cursor is hidden except while
# something is being typed (lib/prompt.sh turns it on for that), so it never
# blinks at the left edge between steps. Left alone in a terminal emulator,
# where it would stay hidden after the script ends.
cursor() {
  on_console || return 0
  if [[ $1 == on ]]; then printf '\e[?25h'; else printf '\e[?25l'; fi
}

# Called first thing by each interactive phase.
setup_console() {
  scale_console_font
  set_console_palette
  cursor off
}
