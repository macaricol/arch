#!/usr/bin/env bash
# The desktop phase: the desktop and the apps, as the new user, inside the
# new system. Started by the chroot phase, on the installer's screen and
# progress bar.

set_up_desktop() {
  # A step's number is its weight in the progress bar: roughly its seconds.
  step "Installing the desktop and apps" 80
  note "Installing KDE Plasma, the desktop you'll log into, and your apps. This is the big download."
  install_desktop_packages

  # (Weighed by which packages the USB brought prebuilt.)
  step "Installing extras from the Arch community" "$(aur_weight "$SETUP_DIR/packages")"
  install_aur_packages

  step "Setting up your desktop" 11
  note "The login screen, wallpapers, keyboard, sound, video player, file sharing and Bluetooth..."
  configure_desktop

  log_step_time   # the install phase shows the last screen, and restarts
}

# One step for all of these, as each takes a second or so. share splits the
# step's part of the bar between them.
configure_desktop() {
  share 0 500
  install_look_files
  configure_login_screen
  configure_keyboard
  share 500 700
  configure_mpv
  configure_audio
  configure_samba
  share 700 1000
  schedule_plasma_tweaks
  configure_shortcuts
  enable_service bluetooth sddm
}

# ── Packages ──

# Everything from the official repos, in one go. If the servers don't have
# a version any more, again with fresh package lists: -Syu, as the system
# then has to be up to date with them.
install_desktop_packages() {
  local -a packages=("${KDE_PACKAGES[@]}" "${EXTRA_PACKAGES[@]}" base-devel)
  if [[ -n $(gpu_vendors) ]]; then
    packages+=("${GAMING_PACKAGES[@]}")
  else
    # Without a real graphics driver, Steam would bring in software Vulkan
    # or NVIDIA's (see the README's design notes).
    warn "Skipping Steam: no gaming graphics card found"
  fi
  run sudo pacman -S --needed --noconfirm "${packages[@]}" && return 0
  warn "Some downloads weren't available, getting the latest package lists..."
  retry 10 run sudo pacman -Syu --needed --noconfirm "${packages[@]}" \
    || die "Couldn't download the desktop. Check your internet connection."
}

# Each package has a share of the step's bar, by its weight.
install_aur_packages() {
  note "Adding a few extras from the Arch community..."
  local pkg parts used=0 part
  parts=$(aur_weight "$SETUP_DIR/packages")
  (( parts )) || return 0   # (AUR_PACKAGES empty)
  for pkg in "${AUR_PACKAGES[@]}"; do
    part=$(aur_weight "$SETUP_DIR/packages" "$pkg")
    share $(( 1000 * used / parts )) $(( 1000 * (used + part) / parts ))
    aur_install "$pkg"
    used=$(( used + part ))
  done
}

# ── Apps and sound ──

configure_mpv() {
  write_file /etc/mpv/input.conf <<'EOF'
WHEEL_UP      seek 10
WHEEL_DOWN    seek -10
WHEEL_LEFT    add volume -2
WHEEL_RIGHT   add volume 2
EOF
}

# Stereo sound on every speaker of a surround set. The same file for the two
# ways apps reach PipeWire: with only one, half of them stay stereo. Nothing
# for mpv, on purpose. (See the README's design notes.)
configure_audio() {
  (( UPMIX_SURROUND )) || return 0

  local dir
  for dir in client pipewire-pulse; do
    write_file "/etc/pipewire/$dir.conf.d/20-upmix.conf" <<EOF
# Managed by arch-setup. Upmix stereo onto all surround speakers.
stream.properties = {
    channelmix.upmix        = true
    channelmix.upmix-method = $UPMIX_METHOD
    channelmix.lfe-cutoff   = $UPMIX_LFE_CUTOFF
    channelmix.fc-cutoff    = $UPMIX_FC_CUTOFF
    channelmix.rear-delay   = $UPMIX_REAR_DELAY
}
EOF
  done
}

# ── The look and the login screen ──

# The files of both looks, whichever is chosen at the end: phases/look.sh
# switches one on, and the other stays available in System Settings.
install_look_files() {
  share 0 700   # (the download is most of it)
  download_astronaut_login_screen
  share 700 1000
  install_astronaut_fonts
  install_archman_login_screen
  install_wallpapers
}

ASTRONAUT_DIR=/usr/share/sddm/themes/$ASTRONAUT_THEME
download_astronaut_login_screen() { git_clone "$ASTRONAUT_REPO" "$ASTRONAUT_DIR" as_root; }
install_astronaut_fonts() {
  sudo cp -r "$ASTRONAUT_DIR"/Fonts/* /usr/share/fonts/
  run sudo fc-cache -f
}

install_archman_login_screen() {
  local theme_dir=/usr/share/sddm/themes/$SDDM_THEME
  sudo rm -rf "$theme_dir"
  sudo install -Dm644 -t "$theme_dir" "$SETUP_DIR/assets/sddm/archman"/*
}

# System-wide, for the desktop and the lock screen, and in the user's
# Pictures, where the wallpaper picker finds them.
install_wallpapers() {
  sudo install -Dm644 -t "$WALLPAPERS_DIR" "$SETUP_DIR/assets/wallpapers"/*
  mkdir -p "$HOME/Pictures/Wallpapers"
  cp "$SETUP_DIR/assets/wallpapers"/* "$HOME/Pictures/Wallpapers/"
}

# The settings both looks share; the theme comes with the look.
configure_login_screen() {
  local conf=(--file /etc/sddm.conf.d/kde_settings.conf)
  sudo mkdir -p /etc/sddm.conf.d
  sudo kwriteconfig6 "${conf[@]}" --group General --key HaltCommand   "/usr/bin/systemctl poweroff"
  sudo kwriteconfig6 "${conf[@]}" --group General --key RebootCommand "/usr/bin/systemctl reboot"
  sudo kwriteconfig6 "${conf[@]}" --group Users   --key MinimumUid 1000
  sudo kwriteconfig6 "${conf[@]}" --group Users   --key MaximumUid 60513
}

# The layout chosen in the install phase (X11_LAYOUT, X11_VARIANT,
# X11_OPTIONS). The login screen ignores Plasma's setting, so it's set for
# each: or the first password would be typed on a US layout.
configure_keyboard() {
  configure_login_screen_keyboard
  configure_plasma_keyboard
}
configure_login_screen_keyboard() {
  {
    printf 'Section "InputClass"\n    Identifier "system-keyboard"\n    MatchIsKeyboard "on"\n'
    printf '    Option "XkbLayout" "%s"\n' "$X11_LAYOUT"
    [[ -z $X11_VARIANT ]] || printf '    Option "XkbVariant" "%s"\n' "$X11_VARIANT"
    [[ -z $X11_OPTIONS ]] || printf '    Option "XkbOptions" "%s"\n' "$X11_OPTIONS"
    printf 'EndSection\n'
  } | write_file /etc/X11/xorg.conf.d/00-keyboard.conf
}
configure_plasma_keyboard() {
  local layout=(--file kxkbrc --group Layout)
  kwriteconfig6 "${layout[@]}" --key LayoutList "$X11_LAYOUT"
  kwriteconfig6 "${layout[@]}" --key VariantList "$X11_VARIANT"
  if [[ -n $X11_OPTIONS ]]; then
    kwriteconfig6 "${layout[@]}" --key Options "$X11_OPTIONS"
    kwriteconfig6 "${layout[@]}" --key ResetOldOptions true
  fi
  kwriteconfig6 "${layout[@]}" --key Use true
}

# Folders shared from Dolphin, on the local network.
configure_samba() {
  sudo mkdir -p /var/lib/samba/usershares
  sudo groupadd -r sambashare 2>/dev/null || true
  sudo chown root:sambashare /var/lib/samba/usershares
  sudo chmod 1770 /var/lib/samba/usershares
  sudo usermod -aG sambashare "$USER"

  write_file /etc/samba/smb.conf <<EOF
[global]
   workgroup = $SAMBA_WORKGROUP
   server string = Samba Server %v
   netbios name = %h
   security = user
   map to guest = Bad User
   dns proxy = no

   usershare path = /var/lib/samba/usershares
   usershare max shares = 100
   usershare allow guests = yes
   usershare owner only = yes
EOF
  enable_service smb nmb
}

# ── For the first login ──

# Alt+W opens skwd-wall, the wallpaper picker. Set before the first login,
# as Plasma reads the shortcuts when it starts.
configure_shortcuts() {
  kwriteconfig6 --file kglobalshortcutsrc --group services --group skwd-wall-v2.desktop --key _launch "Alt+W"
}

# The plasma-tweaks phase starts by itself in the first session: Plasma
# writes the files it changes as it starts, so it can't run from here.
schedule_plasma_tweaks() {
  local entry=$HOME/$PLASMA_TWEAKS_AUTOSTART
  mkdir -p "${entry%/*}"
  cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Name=Arch setup: Plasma first-login tweaks
Exec=bash '$SETUP_DIR/main.sh' plasma-tweaks
X-KDE-autostart-phase=2
EOF
}
