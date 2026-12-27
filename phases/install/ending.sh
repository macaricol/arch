#!/usr/bin/env bash
# The install phase's last screens: the look, the goodbye, the restart.

# choose_look — asks which look the desktop gets, into LOOK: plain (KDE as
# it comes) or archman (the installer's theming, the default).
choose_look() {
  buttons "Choose your desktop's look" 1 \
    VANILLA "KDE Plasma as it comes: KDE's own Breeze theme, login screen and wallpaper." \
    ARCHMAN "Dark theme, the ARCHMAN login screen, a cyberpunk wallpaper, monochrome icons, top panels and a clock widget."
  if (( PICKED == 0 )); then LOOK=plain; else LOOK=archman; fi
}

# say_goodbye SECONDS — the last screen: how long it took, how to restart
# (unplugging the USB, or Enter), Tux; then waits for that.
say_goodbye() {
  finish "All done!"
  info "ARCHMAN installed in $(plural $(( $1 / 60 )) minute) and $(plural $(( $1 % 60 )) second)"
  local usb=''
  usb=$(live_usb_disk) || true
  restart_hint "$usb"
  show_tux
  wait_for_usb_removal "$usb"
}

# Tux on his splat (lib/ui/art.sh's tux_lines) and his line, on the last
# screen, under the time it took and the restart line: a Linux system now,
# with its penguin. Left out on a screen too short for him and what's left
# to show under him (his line, the goodbye), which would scroll the logo
# away.
show_tux() {
  tux_lines
  (( TUX_WIDTH )) || return 0
  # From the row after the time line (the header's title and blanks under
  # the bar, then that line and its blank): the restart line and its blank,
  # Tux, a blank, his line, a blank, the goodbye (whose own blank, with the
  # restart a moment away, may scroll). 1920x1080's 49 rows fit.
  (( BAR_ROW > 0 && BAR_ROW + TITLE_ROW_OFFSET + 5 + ${#TUX_LINES[@]} + 6 <= ROWS )) || return 0
  local line
  for line in "${TUX_LINES[@]}"; do center "$line" "$TUX_WIDTH"; done
  echo
  centred_message "$C_SOFT" "Tux says hi. He lives here now."
  echo
}

# Left plugged in, the USB can win the boot order and start the installer
# all over again. So the restart waits for the stick (USB, live_usb_disk's)
# to be pulled out, or for Enter: for ISOs booted from a VM's virtual CD, or
# with copytoram, where there's no USB to watch (USB empty), only Enter.
# restart_hint USB says which; wait_for_usb_removal USB waits. Not a typing
# prompt: a plain message, and no cursor while it waits (the key pressed
# isn't echoed).
restart_hint() {
  if [[ -n $1 ]]; then info "Unplug the USB stick to restart."; else info "Press Enter to restart."; fi
}
wait_for_usb_removal() {
  local usb=$1 key
  cursor off
  while :; do
    [[ -n $usb && ! -b $usb ]] && { info "See you on the other side!"; return; }
    read -rs -t 1 key && return
  done
}

# restart_now — the new system is unmounted and synced, and the live ISO's
# own files are in RAM, so nothing needs a shutdown: --force twice reboots
# at once, without stopping services ("Stopped ..." screens) or waiting on
# processes (iwd ignores SIGTERM, which held a single --force for 90 s).
# No kernel message on the screen after it, not even the reboot's own
# "reboot: Restarting system", an emergency one that dmesg -n 1 (its
# lowest) still lets through: the console's level at 0, so none at all.
# systemctl's own "Rebooting." goes nowhere.
restart_now() {
  info "Restarting..."
  sync
  { echo 0 > /proc/sys/kernel/printk || dmesg -n 1; } 2>/dev/null || true
  systemctl reboot --force --force &>/dev/null || echo b > /proc/sysrq-trigger
}
