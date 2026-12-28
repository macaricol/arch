#!/bin/bash
# The ARCHMAN USB's start-up: the splash, the network, then the installer,
# downloaded from GitHub. archauto.service runs it on the first console
# (both put on the USB by tools/build-autoinstall-iso.sh).

# Its files on the USB: its settings (REPO, BRANCH, BOOTSTRAP_URL, TAGLINE,
# CONSOLE_PALETTE, WIFI_TEST, LOGO, LOGO_WIDTH), the fonts, the logo, and a
# copy of the installer, for its Wi-Fi screen.
share=/usr/local/share/archauto
source "$share/archauto.conf"
source "$share/installer/phases/wifi.sh"   # for online and wait_online

main() {
  set_console_font
  set_console_colours
  show_splash
  say_its_checking
  if (( WIFI_TEST )); then set_up_simulated_wifi; fi
  get_online
  run_installer
}

# ── The console ──

# Of the patched fonts, the nearest to 48 rows with at least 80 columns.
# Picked here once: the Wi-Fi screen and the installer keep it
# (CONSOLE_FONT), as trying them all again would flash the screen.
set_console_font() {
  wait_for_console
  local font rows cols diff best='' best_diff=99999
  for font in default8x16 sun12x22 latarcyrheb-sun32; do
    font=$share/$font.psfu.gz
    setfont -C /dev/tty1 "$font" 2>/dev/null || continue
    read -r rows cols < <(stty size < /dev/tty)
    (( cols >= 80 )) || continue
    diff=$(( rows > 48 ? rows - 48 : 48 - rows ))
    (( diff < best_diff )) && { best=$font; best_diff=$diff; }
  done
  setfont -C /dev/tty1 "${best:-default8x16}" 2>/dev/null
  [[ -z $best ]] || export CONSOLE_FONT=$best
}

# No font can be loaded until something visible has been printed: a dot,
# erased (a space or an escape code doesn't count). Then a moment more.
wait_for_console() {
  printf '\e[H.\r\e[K'
  for _ in {1..20}; do
    setfont -C /dev/tty1 default8x16 2>/dev/null && break
    sleep 0.5
  done
}

set_console_colours() {
  local i
  for i in "${!CONSOLE_PALETTE[@]}"; do printf '\e]P%X%s' "$i" "${CONSOLE_PALETTE[i]}"; done
  printf '\e[0m\e[?25l'
}

# ── The splash ──

# show_splash — the big logo, two thirds of the screen wide, or the text
# splash when it can't be drawn. fb-logo.py says where the logo ends
# (LOGO_BOTTOM, SCREEN_HEIGHT). It stays up until the installer's first
# question, at least 4 seconds since SPLASH_SINCE.
show_splash() {
  local geometry
  printf '\e[2J\e[H'
  LOGO_BOTTOM=0 SCREEN_HEIGHT=0
  # The logo's four colours by palette slot, as lib/ui/art.sh's logo_lines has them.
  if geometry=$(python3 "$share/fb-logo.py" "$share/logo-hd.txt" "$share/logo-hd.colors" \
                  "${CONSOLE_PALETTE[0]}" "${CONSOLE_PALETTE[6]}" "${CONSOLE_PALETTE[2]}" "${CONSOLE_PALETTE[3]}" \
                  2>/dev/null); then
    read -r LOGO_BOTTOM SCREEN_HEIGHT <<< "$geometry"
  else
    splash ""
  fi
  SPLASH_SINCE=$EPOCHSECONDS
}

# After 2 seconds, in the background, so the network is tried meanwhile.
say_its_checking() {
  ( sleep 2; under_logo "Checking if this device is ready..." ) &
  checking=$!
}
stop_checking() { kill "$checking" 2>/dev/null; wait "$checking" 2>/dev/null; }

# under_logo "Text" — a line just under the big logo (or the text splash's
# own). Without a newline, as scrolling would smear the logo.
under_logo() {
  local LC_ALL=C.UTF-8 rows cols row
  (( LOGO_BOTTOM )) || { splash "$1"; return; }
  read -r rows cols < <(stty size < /dev/tty)
  row=$(( LOGO_BOTTOM * rows / SCREEN_HEIGHT + 4 ))
  printf '\e[%d;1H\e[2K\e[%d;%dH\e[1;97m%s\e[0m' "$row" "$row" $(( (cols - ${#1}) / 2 + 1 )) "$1"
}

# splash "Status" — the text splash: the logo, tagline and status where the
# installer puts its logo, tagline and title.
splash() {
  local line
  printf '\e[2J\e[H\n\n'
  while IFS= read -r line; do center "$line" '' "$LOGO_WIDTH"; done <<< "$LOGO"
  echo; center "$TAGLINE" 95; echo; echo; echo
  center "$1" '1;97'
}

# center TEXT COLOUR [WIDTH] — a line, centred. For text with colours of its
# own, COLOUR is empty and WIDTH its width without them.
center() {
  local LC_ALL=C.UTF-8 pad=$(( ($(stty size < /dev/tty | cut -d' ' -f2) - ${3:-${#1}}) / 2 ))
  (( pad < 0 )) && pad=0
  printf '%*s\e[%sm%s\e[0m\n' "$pad" '' "${2:-0}" "$1"
}

# ── The network ──

# A cable is usually up within a few seconds. Without one, the Wi-Fi screen;
# without Wi-Fi either, a cable has up to 30 s.
get_online() {
  local started=$SECONDS
  if (( WIFI_TEST )); then
    wait_for_simulated_wifi   # and then its screen, cable or not
  elif wait_online 8; then
    return
  fi
  if has_wifi; then
    use_wifi_screen
  else
    wait_online $(( 30 - (SECONDS - started) )) || give_up_offline
  fi
}

has_wifi() { compgen -G '/sys/class/net/*/wireless' > /dev/null; }

# phases/wifi.sh's, which only returns once online. It stays on screen until
# the installer's first one: the splash again would only be a blink.
use_wifi_screen() {
  stop_checking
  bash "$share/installer/main.sh" wifi || give_up_offline
}

give_up_offline() {
  give_up "No internet connection" \
    "Plug in a network cable, or make sure you're near a Wi-Fi network," \
    "then restart your device."
}

# ── The installer ──

# It ends by restarting the computer. If it comes back here at all, it
# stopped early: say so, never a black screen.
run_installer() {
  curl -fsL --retry 5 --retry-delay 2 --retry-all-errors "$BOOTSTRAP_URL" \
    | SPLASH_SINCE=$SPLASH_SINCE REPO=$REPO BRANCH=$BRANCH bash
  give_up --keep "The installation stopped" "Restart to try again."
}

# give_up [--keep] "Title" "Line"... — what went wrong, in plain words, and
# a restart on Enter. --keep: below what's on screen, which has the
# installer's own error. (To dig in: Alt+F2 for a console, root, no
# password.)
give_up() {
  stop_checking
  if [[ $1 == --keep ]]; then shift; printf '\e[0m\n'; center "$1" '1;97'; else splash "$1"; fi
  shift
  echo
  local line
  for line; do center "$line" 97; done
  echo; center "Press Enter to restart" 90
  printf '\e[?25l'
  read -r _ || true
  systemctl reboot
}

# ── Testing in a VM (a USB built with --wifi-test) ──

# Simulated networks (test/wifi-test.sh, on the USB only then).
set_up_simulated_wifi() {
  export WIFI_TEST
  source "$share/wifi-test.sh"
  wifi_test_setup
}

# Without them, say so: going on by the cable, the test would seem to pass.
wait_for_simulated_wifi() {
  wifi_test_wait_station || give_up "The simulated Wi-Fi didn't start" \
    "This USB was built with --wifi-test. What went wrong is in" \
    "/run/wifi-test.log (Alt+F2 for a console: root, no password)."
}

main
