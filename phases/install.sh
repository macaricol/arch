#!/usr/bin/env bash
# The install phase, on the USB, as root. Its bigger parts are in
# phases/install: the drive, the base system, the ending.

for _part in drive base ending; do
  source "$SETUP_DIR/phases/install/$_part.sh"
done
unset _part

install_archman() {
  read_keys_from_terminal
  detect_location
  show_first_screen
  prepare_progress_bar

  ask_questions
  install_new_system

  choose_look
  apply_look
  close_new_system
  say_goodbye "$INSTALL_SECONDS"
  restart_now
}

# Started by curl | bash, the script itself is on standard input, not the
# keyboard.
read_keys_from_terminal() { exec < /dev/tty; }

# Where this computer is, for the timezone, the date formats, the keyboard
# and the download servers. The USB's splash is still on screen meanwhile.
detect_location() {
  geolocate
  resolve_timezone
  resolve_time_locale
}

# The splash stays up at least 4 seconds in all (since SPLASH_SINCE). Only
# then the console's font and colours, as they redraw the screen.
show_first_screen() {
  local shown=$(( EPOCHSECONDS - ${SPLASH_SINCE:-$EPOCHSECONDS} ))
  (( shown >= 4 )) || sleep $(( 4 - shown ))
  setup_console
}

# The bar covers every step below and in the desktop phase, by their
# weights (step_weights reads them off the "step" lines, as they're
# written); the AUR step's depends on what this USB brought prebuilt.
prepare_progress_bar() {
  PROGRESS_TOTAL=$(( $(step_weights "$SETUP_DIR/phases/install.sh") + $(step_weights "$SETUP_DIR/phases/desktop.sh")
                     + $(aur_weight "$ISO_PACKAGES") ))
}

# ── The questions ──

# Asked until the review ends in a yes; the drive isn't touched before.
# There's no way out but answering or turning the computer off. Answers
# already given come back, to keep or change.
ask_questions() {
  read_keyboard_choice || choose_keyboard   # (the Wi-Fi screen may have asked)
  while :; do
    ask_account
    select_drive || continue                # Esc: back to the account
    review_answers
    if (( CONFIRMED )); then return 0; fi
    choose_keyboard                         # Go back: from the start
  done
}

ask_account() {
  header "Set up your account"
  input HOST_NAME "Hostname" valid_hostname
  input USER_NAME "Username" valid_username
  password PASSWORD "Password"              # for both the user and root
}

# review_answers — sets CONFIRMED to 1 or 0. "Go back" is the button picked
# to start with, as the other erases the drive.
review_answers() {
  header "Review & confirm"
  centred_details Hostname: "$HOST_NAME" Username: "$USER_NAME" Drive: "$DRIVE_LABEL" \
    Timezone: "$TIMEZONE" Keyboard: "$KEYBOARD_LABEL"
  echo
  warn "Everything on $DRIVE_LABEL will be erased. This can't be undone."
  buttons '' 0 \
    "Go back" "Edit your answers. Your drive hasn't been touched yet." \
    "Yes, install" "Erase $DRIVE_LABEL and install ARCHMAN on it."
  CONFIRMED=$(( PICKED == 1 ))
}

# ── The install ──

# Sets INSTALL_SECONDS, the time it took. (Bash's own clock, which keeps
# running through the chroot and desktop phases.)
install_new_system() {
  local started=$SECONDS

  step "Preparing the drive" 6
  partition_and_mount

  step "Installing Arch Linux" 58
  install_base

  step "Setting up your system" 13
  configure_new_system

  INSTALL_SECONDS=$(( SECONDS - started ))
}
