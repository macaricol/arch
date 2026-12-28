#!/usr/bin/env bash
# The logo and Tux, from their .txt and .colors files (assets/logo, assets/tux).

# logo_lines — the logo (assets/logo, sharpest) as printable lines in LOGO_LINES, its
# width in columns in LOGO_WIDTH. Its .colors file gives each cell a hex
# digit, fg * 4 + bg, of the colours 0 background, 1 letters, 2 extrusion,
# 3 Pac-Man: on the console the palette's slots 0, 6, 2 and 3 (slots 0-7,
# as 512-glyph fonts have no others), elsewhere the same colours as 24-bit
# RGB, since a terminal emulator doesn't use CONSOLE_PALETTE.
# Built once, and kept while the logo file is the same (LOGO_BUILT): every
# screen draws it.
LOGO_BUILT=''
logo_lines() {
  local file colours LC_ALL=C.UTF-8   # ${#} and ${:i:1} count characters, not bytes
  file=$(sharpest "$SETUP_DIR/assets/logo/logo.txt") colours=${file%.txt}.colors
  [[ $file != "$LOGO_BUILT" ]] || return 0
  LOGO_BUILT=$file LOGO_LINES=() LOGO_WIDTH=0
  [[ -r $file && -r $colours ]] || return 0
  local -a lines attrs fg bg
  mapfile -t lines < "$file"
  mapfile -t attrs < "$colours"
  LOGO_WIDTH=${#lines[0]}
  local i
  local -a slots=(0 6 2 3)   # the logo's four colours, by palette slot (as usb/on-boot/archauto.sh's, make-sddm-theme.py's)
  palette_codes
  for i in 0 1 2 3; do fg[i]=${PALETTE_FG[slots[i]]} bg[i]=${PALETTE_BG[slots[i]]}; done
  bg[0]=49   # the dark: whatever the background is (slot 0 on the console)
  local row col char attr sgr prev out
  for row in "${!lines[@]}"; do
    out='' prev=''
    for (( col = 0; col < ${#lines[row]}; col++ )); do
      char=${lines[row]:col:1} attr=${attrs[row]:col:1}
      attr=$(( 16#$attr ))   # one hex digit: the letter's colour * 4 + its background's
      if [[ $char == ' ' ]]; then sgr=0; else sgr="0;${fg[attr / 4]};${bg[attr % 4]}"; fi
      [[ $sgr != "$prev" ]] && out+=$'\e['"${sgr}m" prev=$sgr
      out+=$char
    done
    LOGO_LINES+=("$out$C_RESET")
  done
}

# tux_lines — Tux on his splat (assets/tux, artwork/make-tux.py) as printable
# lines in TUX_LINES, its width in TUX_WIDTH: tux-hd, at the logo's
# resolution, when the patched font with its cells is loaded (sharpest),
# else tux, in half blocks. Its .colors file gives each
# cell two characters, its character's palette slot and its background's
# (hex), "." for none, coloured as palette_codes says. Each digit's code
# looked up once, not a cell at a time: there are a few thousand cells.
tux_lines() {
  local LC_ALL=C.UTF-8 file   # ${#} and ${:i:1} count characters
  file=$(sharpest "$SETUP_DIR/assets/tux/tux.txt")
  TUX_LINES=() TUX_WIDTH=0
  [[ -r $file && -r ${file%.txt}.colors ]] || return 0
  local -A fg=([.]=39) bg=([.]=49)   # by hex digit; ".": the terminal's own
  local slot digit
  palette_codes
  for slot in {0..15}; do
    printf -v digit '%x' "$slot"
    fg[$digit]=${PALETTE_FG[slot]} bg[$digit]=${PALETTE_BG[slot]}
  done
  local -a lines attrs
  mapfile -t lines < "$file"
  mapfile -t attrs < "${file%.txt}.colors"
  local row col sgr prev out
  for row in "${!lines[@]}"; do
    out='' prev=''
    (( ${#lines[row]} > TUX_WIDTH )) && TUX_WIDTH=${#lines[row]}
    for (( col = 0; col < ${#lines[row]}; col++ )); do
      # The cell's two digits in the .colors line: its colour, its background.
      sgr="0;${fg[${attrs[row]:col*2:1}]};${bg[${attrs[row]:col*2+1:1}]}"
      [[ $sgr != "$prev" ]] && out+=$'\e['"${sgr}m" prev=$sgr
      out+=${lines[row]:col:1}
    done
    TUX_LINES+=("$out$C_RESET")
  done
}

# The logo, then TAGLINE (config.sh) underneath.
draw_logo() {
  logo_lines
  (( LOGO_WIDTH )) || return 0
  printf '\n\n'
  local line
  for line in "${LOGO_LINES[@]}"; do
    center "$line" "$LOGO_WIDTH"
  done
  echo
  center_text "$C_TAGLINE" "$TAGLINE"
  echo
}
