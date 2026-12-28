#!/usr/bin/env bash
# The install phase's last screens: the look, the goodbye, the restart.

# choose_look — sets LOOK: plain (KDE as it comes) or archman (the
# installer's theming, the default).
choose_look() {
  buttons "Choose your desktop's look" 1 \
    VANILLA "KDE Plasma as it comes: KDE's own Breeze theme, login screen and wallpaper." \
    ARCHMAN "Dark theme, the ARCHMAN login screen, a cyberpunk wallpaper, monochrome icons, top panels and a clock widget."
  if (( PICKED == 0 )); then LOOK=plain; else LOOK=archman; fi
}

apply_look() {
  header "Applying the look"
  SPIN_CENTRED=1
  run arch-chroot /mnt env LOOK="$LOOK" bash "/home/$USER_NAME/$USER_SETUP_DIR/main.sh" look
}

# say_goodbye SECONDS — the last screen: how long it took, how to restart,
# Tux; then it waits for that.
say_goodbye() {
  finish "All done!"
  info "ARCHMAN installed in $(plural $(( $1 / 60 )) minute) and $(plural $(( $1 % 60 )) second)"
  local usb=''
  usb=$(live_usb_disk) || true
  restart_hint "$usb"
  show_tux
  wait_for_usb_removal "$usb"
}

# Tux and his line, left out when the screen is too short: he'd scroll the
# logo away.
show_tux() {
  tux_lines
  (( TUX_WIDTH )) || return 0
  # Above him, 5 rows from the title (its blanks, the time, the restart
  # line); below, 6 (his line, the goodbye, their blanks).
  (( BAR_ROW > 0 && BAR_ROW + TITLE_ROW_OFFSET + 5 + ${#TUX_LINES[@]} + 6 <= ROWS )) || return 0
  local line
  for line in "${TUX_LINES[@]}"; do center "$line" "$TUX_WIDTH"; done
  echo
  centred_message "$C_SOFT" "Tux says hi. He lives here now."
  echo
}

# The restart waits for the USB stick to be pulled out: left in, it could
# start the installer all over again. Enter restarts too, and is the only
# way when there's no stick to watch (a VM's CD): USB is then empty.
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

# At once (--force twice), with nothing left to shut down: the new system is
# unmounted. The console's level at 0 keeps the kernel's "reboot:
# Restarting system" off the screen.
restart_now() {
  info "Restarting..."
  sync
  { echo 0 > /proc/sys/kernel/printk || dmesg -n 1; } 2>/dev/null || true
  systemctl reboot --force --force &>/dev/null || echo b > /proc/sysrq-trigger
}
