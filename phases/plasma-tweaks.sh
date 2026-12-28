#!/usr/bin/env bash
# The plasma-tweaks phase: at the first login, as the user, started by
# itself (desktop.sh's schedule_plasma_tweaks), once. The settings that need
# a running Plasma; then the installer deletes itself.

tweak_first_session() {
  trap cleanup EXIT   # even if something fails, or it'd run at every login
  wait_for_plasma
  apply_tweaks configure_kwin configure_dolphin set_brightness
  if [[ $(chosen_look) == archman ]]; then
    apply_tweaks apply_dark_theme set_lock_screen_wallpaper install_plasmoids \
      configure_desktop_layout set_up_wallpaper_picker install_icon_theme
  fi
  systemctl --user restart plasma-plasmashell.service
}

# As phases/look.sh left it.
chosen_look() { cat "$SETUP_DIR/look" 2>/dev/null || echo archman; }

# apply_tweaks FUNCTION... — each on its own: when one fails, the rest still
# run. (In a subshell with set -e of its own: after an `if` or `||`, bash
# ignores it, and a failed command would go unnoticed.)
apply_tweaks() {
  local tweak status
  for tweak; do
    set +e
    ( set -e; "$tweak" )
    status=$?
    set -e
    (( status == 0 )) || warn "Skipped $tweak, it failed (status $status)"
  done
}

# Plasma saves its settings a moment after it starts, over any changed
# before. So this waits for its shell to be there, and for its layout file
# to be left alone for 3 s. Up to a minute; then on anyway.
wait_for_plasma() {
  local file=$HOME/.config/plasma-org.kde.plasma.desktop-appletsrc until=$(( SECONDS + 60 )) mtime last='' still=0
  while (( SECONDS < until )); do
    if busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
         NameHasOwner s org.kde.plasmashell 2>/dev/null | grep -q true && [[ -f $file ]]; then
      mtime=$(stat -c %Y "$file")
      if [[ $mtime == "$last" ]]; then
        (( ++still < 3 )) || { note "Plasma ready after $(( 60 - until + SECONDS )) s"; return 0; }
      else
        last=$mtime still=0
      fi
    fi
    sleep 1
  done
  note "Plasma not settled after a minute, tweaking anyway"
}

# ── The tweaks, with either look ──

# Every screen Plasma can dim (a laptop's, or a monitor through DDC/CI), to
# BRIGHTNESS percent. It finds them a few seconds into the session: up to
# 15 s for them (a VM has none).
set_brightness() {
  local service=org.kde.ScreenBrightness iface=org.kde.ScreenBrightness.Display display max
  local -a displays=()
  for _ in {1..15}; do
    mapfile -t displays < <(busctl --user tree --list "$service" 2>/dev/null | grep '/display[0-9]*$')
    (( ${#displays[@]} )) && break
    sleep 1
  done
  (( ${#displays[@]} )) || { note "No screen whose brightness can be set"; return 0; }
  for display in "${displays[@]}"; do
    max=$(busctl --user get-property "$service" "$display" "$iface" MaxBrightness | awk '{ print $2 }')
    busctl --user call "$service" "$display" "$iface" SetBrightness iu $(( max * BRIGHTNESS / 100 )) 1   # (1: no popup)
    note "Brightness of $display: $BRIGHTNESS%"
  done
}

# The screen's bottom corners: left shows the desktop, right minimizes every
# window (KWin's Minimize All script; 3 is its number for that corner).
configure_kwin() {
  kwriteconfig6 --file kwinrc --group ElectricBorders --key BottomLeft ShowDesktop
  kwriteconfig6 --file kwinrc --group Plugins --key minimizeallEnabled true
  kwriteconfig6 --file kwinrc --group Script-minimizeall --key BorderActivate 3
  kwriteconfig6 --file kwinrc --group TabBox --key BorderAlternativeActivate 6
  kwriteconfig6 --file kwinrc --group ScreenEdges --key RemainActiveOnFullscreen true
}

configure_dolphin() {
  kwriteconfig6 --file dolphinrc  --group IconsMode       --key PreviewSize 96
  kwriteconfig6 --file kdeglobals --group PreviewSettings --key EnableRemoteFolderThumbnail false
  kwriteconfig6 --file kdeglobals --group PreviewSettings --key MaximumRemoteSize 10000000000
}

# ── The tweaks of the ARCHMAN look ──

apply_dark_theme() {
  plasma-apply-colorscheme BreezeDark
  plasma-apply-desktoptheme breeze-dark
  plasma-apply-lookandfeel -a org.kde.breezedark.desktop
  kwriteconfig6 --file kdeglobals --group General --key accentColorFromWallpaper true
}

# The desktop's wallpaper comes from the system-wide default (phases/look.sh).
set_lock_screen_wallpaper() {
  kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper \
    --group org.kde.image --group General --key Image "file://$WALLPAPER"
}

# Each widget from the USB's copy, or downloaded when it isn't there.
install_plasmoids() {
  local repo package
  for repo in "${PLASMOID_REPOS[@]}"; do
    package=$SETUP_DIR/extras/plasmoids/$(repo_name "$repo")/package
    if [[ -d $package ]]; then
      install_plasmoid "$package"
    else
      download_plasmoid "$repo"
    fi
  done
}
install_plasmoid() {
  run kpackagetool6 --type Plasma/Applet --install "$1" \
    || run kpackagetool6 --type Plasma/Applet --upgrade "$1"
}
# The widget is the repo's package/, or the repo itself.
download_plasmoid() {
  local tmp
  tmp=$(mktemp -d)
  git_clone "$1" "$tmp"
  if [[ -d $tmp/package ]]; then install_plasmoid "$tmp/package"; else install_plasmoid "$tmp"; fi
  rm -rf "$tmp"
}

# plasma_script JAVASCRIPT — runs it inside Plasma, through its scripting
# interface, and prints what the script print()s; fails if it throws.
plasma_script() {
  local reply
  reply=$(busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$1") || return 1
  reply=${reply#s \"} reply=${reply%\"}
  printf '%b' "$reply"
}

# The clock on the desktop, and three panels at the top: KVitals on the
# left, the pinned apps in the centre, the main one on the right. Set by
# assets/plasma/layout.js, run inside Plasma.
configure_desktop_layout() {
  draw_app_menu_icon
  local script panels
  script=$(layout_script)
  panels=$(plasma_script "$script") || return 1
  save_panel_settings "$panels"
}

# The app menu button's icon: the Arch logo in white, with a small margin.
draw_app_menu_icon() {
  local logo=$HOME/.local/share/icons/hicolor/scalable/apps/archlinux-logo-white.svg
  mkdir -p "${logo%/*}"
  sed 's|fill="#1793d1"|fill="#ffffff"|; s|viewBox="0 0 256 256"|viewBox="-5.33 -5.33 266.67 266.67"|' \
    /usr/share/pixmaps/archlinux-logo.svg > "$logo"
}

# Prints layout.js with the values it needs in front: Panel Colorizer's
# Translucent preset and KVitals' readings ("null" when missing), and the
# pinned apps.
layout_script() {
  local preset=$HOME/.local/share/plasma/plasmoids/luisbocanegra.panel.colorizer/contents/ui/presets/Translucent/settings.json
  local readings=$SETUP_DIR/assets/plasma/kvitals.json translucent=null vitals=null
  [[ ! -f $preset ]] || translucent=$(< "$preset")
  [[ ! -f $readings ]] || vitals=$(< "$readings")
  printf 'var translucent = %s;\nvar launchers = [%s];\nvar vitals = %s;\n%s' \
    "$translucent" "$(pinned_apps)" "$vitals" "$(< "$SETUP_DIR/assets/plasma/layout.js")"
}

# The browser, the file manager, then those of these that are installed.
pinned_apps() {
  local app
  printf '"preferred://browser", "preferred://filemanager"'
  for app in code-oss steam org.kde.krdc org.kde.plasma-systemmonitor systemsettings; do
    [[ ! -f /usr/share/applications/$app.desktop ]] || printf ', "applications:%s.desktop"' "$app"
  done
}

# save_panel_settings PANELS — the panels' settings once more, in Plasma's
# own file, for a Plasma whose scripting interface lacks one. PANELS is
# what layout.js printed: a line each, "NUMBER settings".
save_panel_settings() {
  local -a panels names=(Main Second Centre) alignments=(2 1 132)   # right, left, centre
  local i
  mapfile -t panels <<< "$1"
  for i in 0 1 2; do
    [[ ${panels[i]:-} =~ ^[0-9]+\  ]] || { note "Plasma's script gave no panels: $1"; return 1; }
  done
  for i in 0 1 2; do note "${names[i]} panel: containment ${panels[i]}"; done
  for i in 0 1 2; do panel_view "${panels[i]%% *}" "${alignments[i]}"; done
}

# panel_view PANEL ALIGNMENT — in plasmashellrc, for panel number PANEL:
# fit content, dodge windows, translucent, floating, height 30.
panel_view() {
  local view=(--file plasmashellrc --group PlasmaViews --group "Panel $1")
  kwriteconfig6 "${view[@]}" --key alignment "$2"
  kwriteconfig6 "${view[@]}" --key panelLengthMode 1
  kwriteconfig6 "${view[@]}" --key panelVisibility 2
  kwriteconfig6 "${view[@]}" --key panelOpacity 2
  kwriteconfig6 "${view[@]}" --key floating 1
  kwriteconfig6 "${view[@]}" --key floatingApplets 0
  kwriteconfig6 "${view[@]}" --group Defaults --key thickness 30
}

# skwd-wall, the wallpaper picker: its settings, its service, and the
# desktop's wallpaper drawn by it. Without it (its build failed), Plasma's
# own wallpaper stays.
set_up_wallpaper_picker() {
  command -v skwd-helm &>/dev/null && [[ -d /usr/share/plasma/wallpapers/org.skwd.wall.plasma ]] \
    || { note "No skwd-wall, the desktop keeps Plasma's wallpaper"; return 0; }
  local config=$HOME/.config/skwd-wall-v2/config.json
  if [[ ! -f $config ]]; then
    mkdir -p "${config%/*}"
    cp "$SETUP_DIR/assets/skwd-wall/config.json" "$config"
  fi
  systemctl --user enable --now skwd-walld.service
  plasma_script 'desktops().forEach(function (d) { d.wallpaperPlugin = "org.skwd.wall.plasma"; });' > /dev/null
  if apply_default_wallpaper; then
    connect_skwd_colours
  else
    note "skwd-wall didn't take the default wallpaper"
  fi
}

# The service takes a moment to answer: a few tries.
apply_default_wallpaper() {
  for _ in {1..10}; do
    skwd-helm apply "$HOME/Pictures/Wallpapers/${WALLPAPER##*/}" &>/dev/null && return 0
    sleep 1
  done
  return 1
}

# Plasma's colours from the wallpaper, which skwd-wall works out. They can
# only be connected in its own settings (see the README's design notes), so
# this regenerates them, and logs whether they are.
connect_skwd_colours() {
  command -v matugen &>/dev/null || { note "No matugen, Plasma keeps its own colours"; return 0; }
  skwd-helm retheme &>/dev/null || true
  sleep 2
  if [[ $(kreadconfig6 --file kdeglobals --group General --key ColorScheme) == SkwdManaged* ]]; then
    note "skwd-wall's colours: connected by itself"
  else
    note "skwd-wall's colours: not connected; turn them on in its settings (App themes, KDE Plasma)"
  fi
}

# YAMIS, from the USB's copy or downloaded, and the one applied over it,
# YAMIS Grey, from the installer's assets.
install_icon_theme() {
  local icons=$HOME/.local/share/icons
  mkdir -p "$icons"
  if [[ -d $SETUP_DIR/extras/icons/$ICON_THEME ]]; then
    cp -r "$SETUP_DIR/extras/icons/$ICON_THEME" "$icons/"
  else
    git_clone "$ICON_THEME_REPO" "$icons/$ICON_THEME"
    rm -rf "$icons/$ICON_THEME/.git"
  fi
  cp -r "$SETUP_DIR/assets/icons/$ICON_THEME_APPLIED" "$icons/"
  kwriteconfig6 --file kdeglobals --group Icons --key Theme "$ICON_THEME_APPLIED"
}

# ── The end ──

# The installer deletes itself, and keeps only the log. Only ever the copy
# the install left in the user's home.
cleanup() {
  rm -f "$HOME/$PLASMA_TWEAKS_AUTOSTART"
  if [[ $SETUP_DIR == "$HOME/$USER_SETUP_DIR" ]]; then
    mv -f "$LOG_FILE" "$HOME/arch-setup.log" 2>/dev/null || true
    rm -rf "$SETUP_DIR"
  fi
}
