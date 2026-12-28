#!/usr/bin/env bash
# The ARCHMAN installer: start reading here.
#
# An install goes through these phases, in this order. Each runs in another
# place or as another user, so each is this script started again:
#
#   main.sh wifi            on the USB, only when there's no cable
#   main.sh install         on the USB: the questions, then the whole install
#     main.sh chroot          inside the new system, as root (started by install)
#       main.sh desktop         the same, as the new user (started by chroot)
#     main.sh look            inside the new system, as root (started by install)
#   main.sh plasma-tweaks   at the first login, as the user
#
# The USB (usb/on-boot/archauto.sh) starts the first two; install through
# usb/on-boot/bootstrap.sh, which downloads this. Each phase is a file in
# phases/, and its first function lists what it does, in order.
set -euo pipefail

SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SETUP_DIR

# (Not inside a function: the tables they declare would be local to it.)
source "$SETUP_DIR/config.sh"
source "$SETUP_DIR/lib/ui.sh"
source "$SETUP_DIR/lib/prompt.sh"
source "$SETUP_DIR/lib/system.sh"
source "$SETUP_DIR/lib/location.sh"
source "$SETUP_DIR/lib/keyboard.sh"

main() {
  case ${1:-} in
    wifi)          source "$SETUP_DIR/phases/wifi.sh";          connect_to_wifi ;;
    install)       source "$SETUP_DIR/phases/install.sh";       install_archman ;;
    chroot)        source "$SETUP_DIR/phases/chroot.sh";        set_up_new_system ;;
    desktop)       source "$SETUP_DIR/phases/desktop.sh";       set_up_desktop ;;
    look)          source "$SETUP_DIR/phases/look.sh";          switch_on_look ;;
    plasma-tweaks) source "$SETUP_DIR/phases/plasma-tweaks.sh"; tweak_first_session ;;
    *) echo "Usage: $0 <wifi|install|chroot|desktop|look|plasma-tweaks>" >&2; exit 1 ;;
  esac
}

main "$@"
