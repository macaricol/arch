#!/usr/bin/env bash
# The look phase: the look chosen at the end of the install (LOOK, archman
# or plain) switched on, as root inside the new system. Both looks' files
# are there by now. Here, the login screen and the default wallpaper; the
# rest waits for the first login (phases/plasma-tweaks.sh).

SDDM_CONF=/etc/sddm.conf.d/kde_settings.conf

switch_on_look() {
  mkdir -p "${SDDM_CONF%/*}"
  case ${LOOK:-} in
    archman)
      use_login_screen "$SDDM_THEME"
      use_archman_wallpaper ;;
    plain)
      use_login_screen breeze ;;   # KDE's own; SDDM's default isn't it
    *) die "LOOK must be archman or plain" ;;
  esac
  remember_look
}

use_login_screen() { kwriteconfig6 --file "$SDDM_CONF" --group Theme --key Current "$1"; }

# As the system-wide default, so the first session starts with it.
use_archman_wallpaper() {
  local xml=/usr/share/plasma/wallpapers/org.kde.image/contents/config/main.xml
  sed -i "/<entry name=\"Image\" type=\"String\">/,/<\/entry>/ s|<default>.*</default>|<default>file://$WALLPAPER</default>|" "$xml"
}

# For the plasma-tweaks phase, which runs as the user.
remember_look() {
  echo "$LOOK" > "$SETUP_DIR/look"
  chown --reference="$SETUP_DIR" "$SETUP_DIR/look"
}
