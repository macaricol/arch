#!/usr/bin/env bash
# The chroot phase, as root inside the new system ("/" is its drive):
# language, account, startup; then the desktop phase, as the new user.

set_up_new_system() {
  take_the_password
  note "Setting up your language, account and startup..."
  configure_locale
  configure_accounts
  configure_boot_splash
  configure_hibernation
  run mkinitcpio -P   # the initramfs again, with what the two above added
  install_bootloader
  hand_over_to_user
  run_desktop_phase
}

# From the file the install phase left (leave_password_in), deleted at once.
# One password, for both the user and root.
take_the_password() {
  : "${HOST_NAME:?}" "${USER_NAME:?}"
  IFS= read -r PASSWORD < "$SETUP_DIR/creds"
  rm -f "$SETUP_DIR/creds"
}

# ── Language and account ──

configure_locale() {
  set_clock
  set_language
  echo "KEYMAP=$KEYMAP" > /etc/vconsole.conf
}

# The timezone was found by the install phase; UTC when it's missing here.
set_clock() {
  [[ $TIMEZONE != auto && -f /usr/share/zoneinfo/$TIMEZONE ]] || TIMEZONE=UTC
  ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
  run hwclock --systohc   # (through run: it can wait a second or two for the clock)
}

# Everything in LOCALE; dates and times the country's way (TIME_LOCALE),
# when this system has that locale.
set_language() {
  [[ $TIME_LOCALE != auto ]] && grep -q "^#\?$TIME_LOCALE UTF-8 *\$" /etc/locale.gen || TIME_LOCALE=$LOCALE
  local name
  for name in "$LOCALE" "$TIME_LOCALE"; do
    # The exact line, as others start the same; they end in spaces.
    sed -i "s/^#\($name UTF-8 *\)\$/\1/" /etc/locale.gen
  done
  run locale-gen
  printf 'LANG=%s\n' "$LOCALE" > /etc/locale.conf
  [[ $TIME_LOCALE == "$LOCALE" ]] || printf 'LC_TIME=%s\n' "$TIME_LOCALE" >> /etc/locale.conf
}

configure_accounts() {
  echo "$HOST_NAME" > /etc/hostname
  printf '127.0.0.1 localhost\n::1       localhost\n127.0.1.1 %s\n' "$HOST_NAME" > /etc/hosts

  useradd -m -G wheel -s /bin/bash "$USER_NAME"
  # chpasswd reads stdin, so the passwords never appear in argv or env.
  printf 'root:%s\n%s:%s\n' "$PASSWORD" "$USER_NAME" "$PASSWORD" | chpasswd

  write_sudoers /etc/sudoers.d/10-wheel '%wheel ALL=(ALL:ALL) ALL'

  enable_service NetworkManager
}

# ── Startup ──

# A splash (Plymouth) instead of scrolling boot messages; Esc still shows
# them.
configure_boot_splash() {
  add_splash_to_initramfs
  load_nvidia_early
  choose_splash_theme
  keep_boot_quiet
}

# Right after the systemd (or udev) hook, to start as early as it can.
add_splash_to_initramfs() {
  grep -q '^HOOKS=.*plymouth' /etc/mkinitcpio.conf \
    || sed -i -E 's/^(HOOKS=\(.*\b(systemd|udev))\b/\1 plymouth/' /etc/mkinitcpio.conf
  grep -q '^HOOKS=.*plymouth' /etc/mkinitcpio.conf || warn "Couldn't add the boot screen, startup will show text instead"
}

# NVIDIA's driver has to be in the initramfs, or the splash comes late or
# as text. (Intel's and AMD's are, by the stock kms hook.)
load_nvidia_early() {
  if pacman -Q nvidia-open &>/dev/null && ! grep -q '^MODULES=.*nvidia' /etc/mkinitcpio.conf; then
    sed -i -E -e 's/^MODULES=\((.*)\)/MODULES=(\1 nvidia nvidia_modeset nvidia_uvm nvidia_drm)/' \
      -e 's/^MODULES=\( /MODULES=(/' /etc/mkinitcpio.conf
  fi
}

choose_splash_theme() {
  if install_splash_theme; then
    run plymouth-set-default-theme archman
  else
    note "The custom boot screen is missing from the installer, using the standard one"
    run plymouth-set-default-theme bgrt
  fi
}

# The archman theme (assets/plymouth): Arch's logo and a spinner, sized to
# the screen by archman.script.
install_splash_theme() {
  local src=$SETUP_DIR/assets/plymouth dir=/usr/share/plymouth/themes/archman f
  for f in archman.plymouth archman.script logo.png spinner.png; do
    [[ -f $src/$f ]] || return 1
  done
  rm -rf "$dir"
  install -Dm644 -t "$dir" "$src"/{archman.plymouth,archman.script,logo.png,spinner.png}
}

# No messages and no blinking cursor on the text console, which shows for a
# moment around the splash. loglevel only covers the boot; the sysctl keeps
# kernel warnings off it after that too, for the shutdown.
keep_boot_quiet() {
  local opt
  for opt in quiet splash vt.global_cursor_default=0; do
    add_kernel_option "$opt"
  done
  echo 'kernel.printk = 3 3 3 3' > /etc/sysctl.d/20-quiet-printk.conf
}

# A RAM-sized swap partition alone doesn't enable hibernation: the initramfs
# needs the resume hook and the kernel needs to be told where the image is.
configure_hibernation() {
  # (By the partition, not its label: another drive's older install may
  # have the same one.)
  local swap_uuid=''
  [[ -z ${SWAP_PART:-} ]] || swap_uuid=$(blkid -o value -s UUID "$SWAP_PART") || true
  [[ -n $swap_uuid ]] || { warn "No swap space found, hibernation won't be available"; return; }

  # The systemd initramfs hook resumes on its own; the udev-based default
  # needs the resume hook, ordered before filesystems.
  if ! grep -q '^HOOKS=.*systemd' /etc/mkinitcpio.conf; then
    grep -q '^HOOKS=.*resume' /etc/mkinitcpio.conf \
      || sed -i 's/^\(HOOKS=(.*\)filesystems/\1resume filesystems/' /etc/mkinitcpio.conf
  fi
  add_kernel_option "resume=UUID=$swap_uuid"
}

# add_kernel_option OPTION — into /etc/default/grub, unless it's there;
# install_bootloader writes it into grub.cfg.
add_kernel_option() {
  grep -qE "^GRUB_CMDLINE_LINUX_DEFAULT=\".*\b$1\b" /etc/default/grub \
    || sed -i "s|^\(GRUB_CMDLINE_LINUX_DEFAULT=\".*\)\"|\1 $1\"|" /etc/default/grub
}

# GRUB as the firmware's boot entry, and a copy at the drive's fallback path
# (--removable), as some firmware ignores a new drive's entries.
install_bootloader() {
  sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=0/; s/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE=hidden/' /etc/default/grub
  run grub-install --target=x86_64-efi --efi-directory=/boot --bootloader-id=GRUB
  run grub-install --target=x86_64-efi --efi-directory=/boot --removable
  regenerate_grub
}

# ── Handing over to the desktop phase ──

# This installer moves into the new user's home, for the desktop phase and
# the first login; its log with it.
hand_over_to_user() {
  local dest=/home/$USER_NAME/$USER_SETUP_DIR
  rm -rf "$dest"
  mv "$SETUP_DIR" "$dest"
  chown -R "$USER_NAME:$USER_NAME" "$dest"
  LOG_FILE=$dest/setup.log
}

# Run as the new user, in here rather than on a first boot: the computer
# then restarts once, straight into the login screen. sudo asks for no
# password meanwhile (rule); the progress bar carries on (screen_env).
run_desktop_phase() {
  local rule=/etc/sudoers.d/90-arch-setup-install
  write_sudoers "$rule" "$USER_NAME ALL=(ALL:ALL) NOPASSWD: ALL"
  trap 'rm -f '"$rule" EXIT
  screen_env
  runuser -u "$USER_NAME" -- env TERM="$TERM" \
    X11_LAYOUT="$X11_LAYOUT" X11_VARIANT="$X11_VARIANT" X11_OPTIONS="$X11_OPTIONS" "${SCREEN_ENV[@]}" \
    bash "/home/$USER_NAME/$USER_SETUP_DIR/main.sh" desktop
  rm -f "$rule"
}
