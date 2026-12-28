#!/usr/bin/env bash
# Phase 1 — runs on the live ISO as root.
# Its parts are in phases/install: the drive, the base system, the ending.

for _part in drive base ending; do
  source "$SETUP_DIR/phases/install/$_part.sh"
done
unset _part

phase_install() {
  # Piped in via curl | bash, fd 0 is the script itself, not the keyboard.
  exec < /dev/tty

  # The USB's splash is on screen (tools/archauto.sh): the big logo, and
  # under it "Checking if this device is ready..."; or, after its Wi-Fi
  # screen, that screen's "Connected" line. The USB has checked the
  # network; it booted in UEFI mode, as root.

  # Where this machine is, while the splash is still up: its country, for
  # the mirrors, the keyboard and the date formats, and its timezone.
  geolocate
  resolve_timezone
  resolve_time_locale

  # The splash stays up at least 4 seconds in all (since SPLASH_SINCE);
  # only then the console's font and colours, which redraw the screen, and
  # the first question.
  local shown=$(( EPOCHSECONDS - ${SPLASH_SINCE:-$EPOCHSECONDS} ))
  (( shown >= 4 )) || sleep $(( 4 - shown ))
  setup_console
  # The progress bar covers the installing, not the questions before it: the
  # steps below from partitioning on, then the desktop phase's, which the chroot
  # phase runs and which carries the bar on. Weights: see lib/ui/steps.sh's step
  # (step_weights reads them off the step lines here, as they're written).
  # The desktop phase's AUR step weighs by what this USB brought prebuilt.
  PROGRESS_TOTAL=$(( $(step_weights "$SETUP_DIR/phases/install.sh") + $(step_weights "$SETUP_DIR/phases/desktop.sh")
                     + $(aur_weight "$ISO_PACKAGES") ))

  ask_questions
  # Bash's own clock; it keeps running through arch-chroot and the desktop
  # phase.
  local started=$SECONDS

  step "Preparing the drive" 6
  partition_and_mount

  step "Installing Arch Linux" 58
  install_base

  step "Setting up your system" 13
  configure_new_system
  # The time it took, before the question below waits on you.
  local took=$(( SECONDS - started ))

  choose_look
  header "Applying the look"
  SPIN_CENTRED=1
  run arch-chroot /mnt env LOOK="$LOOK" bash "/home/$USER_NAME/$USER_SETUP_DIR/setup.sh" look

  close_new_system
  say_goodbye "$took"
  restart_now
}

# ask_questions — the questions, until they end in a yes: nothing is touched
# before. There's no way out of them but answering, or turning the device
# off: leaving would end the USB's start-up and leave the screen black. The
# keyboard first, unless the USB's Wi-Fi screen asked already; going back
# from the review starts again at the keyboard, on the layout picked; Esc
# on the drive list, at the account questions. Every answer given comes
# back to keep or change.
ask_questions() {
  local ask_keyboard=0
  read_keyboard_choice || choose_keyboard
  while :; do
    (( ! ask_keyboard )) || choose_keyboard
    ask_keyboard=1
    header "Set up your account"
    input HOST_NAME "Hostname" valid_hostname
    input USER_NAME "Username" valid_username
    # One password for both the user and root.
    password PASSWORD "Password"

    select_drive || { ask_keyboard=0; continue; }   # Esc: back to the account

    header "Review & confirm"
    centred_details Hostname: "$HOST_NAME" Username: "$USER_NAME" Drive: "$DRIVE_LABEL" \
      Timezone: "$TIMEZONE" Keyboard: "$KEYBOARD_LABEL"
    echo
    warn "Everything on $DRIVE_LABEL will be erased. This can't be undone."
    # Going back is the one picked to start with: the other erases the drive.
    buttons '' 0 \
      "Go back" "Edit your answers. Your drive hasn't been touched yet." \
      "Yes, install" "Erase $DRIVE_LABEL and install ARCHMAN on it."
    (( PICKED == 1 )) && return 0
  done
}
