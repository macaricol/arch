#!/usr/bin/env bash
# The install phase's base system: Arch itself, then handing over to the
# chroot phase inside it.

# ── Installing Arch ──

install_base() {
  share 0 50
  rank_mirrors
  local -a packages=()
  choose_base_packages
  configure_pacman
  share 50 1000
  install_base_packages
}

# The download servers: the fastest ones in this country, or worldwide when
# it isn't known or has none. Only those up to date with Arch (--delay): see
# docs/design-notes.md's "Mirrors are picked by location".
rank_mirrors() {
  local countries mirrorlist=/etc/pacman.d/mirrorlist
  countries=$(mirror_countries)
  if [[ -n $countries ]]; then
    note "Finding the fastest download servers near you ($countries)..."
    run reflector --country "$countries" --delay 4 --latest 8 --protocol https \
      --sort rate --number 6 --save "$mirrorlist" || true
  fi
  if [[ -z $countries ]] || ! grep -q '^Server' "$mirrorlist"; then
    note "Finding the fastest download servers worldwide..."
    run reflector --delay 4 --latest 20 --protocol https --sort rate --number 6 --save "$mirrorlist" \
      || note "Couldn't rank download servers, using the default ones"
  fi
  # Arch's own servers last, for a file the others don't have yet.
  echo 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' >> "$mirrorlist"
  { echo 'Mirrors:'; grep '^Server' "$mirrorlist"; } >> "$LOG_FILE"
}

# Fills install_base's packages: the base system, and this computer's
# microcode and graphics drivers, so they're there from the first boot.
choose_base_packages() {
  packages=("${BASE_PACKAGES[@]}")
  case $(cpu_vendor) in
    intel) packages+=(intel-ucode) ;;
    amd)   packages+=(amd-ucode) ;;
    *)     note "Unknown CPU vendor, skipping microcode" ;;
  esac
  announce_graphics
  local -a gpu
  mapfile -t gpu < <(gpu_packages)
  packages+=("${gpu[@]}")
}

announce_graphics() {
  local -a vendors
  mapfile -t vendors < <(gpu_vendors)
  if (( ! ${#vendors[@]} )); then
    warn "No Intel, AMD or NVIDIA graphics found, using basic graphics drivers"
    return 0
  fi
  local names='' vendor
  for vendor in "${vendors[@]}"; do
    case $vendor in intel) vendor=Intel ;; amd) vendor=AMD ;; nvidia) vendor=NVIDIA ;; esac
    names+=${names:+ and }$vendor
  done
  note "Found $names graphics, adding the drivers"
}

# The USB's pacman.conf, which pacstrap also copies into the new system
# (-P): the multilib repo, for the 32-bit drivers Steam needs, and more
# downloads at once.
configure_pacman() {
  sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf
  sed -i -E "s/^#?ParallelDownloads.*/ParallelDownloads = $PARALLEL_DOWNLOADS/" /etc/pacman.conf
}

install_base_packages() {
  note "Downloading and installing the core system. This takes a few minutes."
  local PACMAN_CACHE=/mnt/var/cache/pacman/pkg   # where the bar measures the download
  printf 'Packages: %s\n' "${packages[*]}" >> "$LOG_FILE"
  retry 10 run pacstrap -K -P /mnt "${packages[@]}" || die "Couldn't download Arch Linux. Check your internet connection."
  genfstab -U /mnt >> /mnt/etc/fstab
  cp /etc/pacman.d/mirrorlist /mnt/etc/pacman.d/mirrorlist
}

# ── Handing over to the chroot phase ──

configure_new_system() {
  local stage=/mnt$CHROOT_SETUP_DIR
  carry_wifi_networks
  copy_installer_to "$stage"
  leave_password_in "$stage"
  run_chroot_phase
  progress_full   # (the desktop phase, run from there, has done every step)
}

# copy_installer_to DIR — this installer, with the packages, icons and
# widgets the USB brought. Through run, for its spinner: it takes seconds.
copy_installer_to() {
  rm -rf "$1"
  run cp -r "$SETUP_DIR" "$1"
  if compgen -G "$ISO_PACKAGES/*.pkg.tar.zst" > /dev/null; then
    mkdir -p "$1/packages"
    run cp "$ISO_PACKAGES"/*.pkg.tar.zst "$1/packages/"
  fi
  [[ ! -d $ISO_EXTRAS ]] || run cp -r "$ISO_EXTRAS" "$1/extras"
}

# leave_password_in DIR — in a file only root can read, never in a command
# line or the environment. The chroot phase deletes it first thing; the trap
# does if that never starts.
leave_password_in() {
  trap 'rm -f '"$1/creds" EXIT
  install -m 600 /dev/null "$1/creds"
  printf '%s\n' "$PASSWORD" > "$1/creds"
}

run_chroot_phase() {
  screen_env   # the progress bar carries on in there
  arch-chroot /mnt env HOST_NAME="$HOST_NAME" USER_NAME="$USER_NAME" TIMEZONE="$TIMEZONE" TIME_LOCALE="$TIME_LOCALE" \
    KEYMAP="$KEYMAP" X11_LAYOUT="$X11_LAYOUT" X11_VARIANT="$X11_VARIANT" X11_OPTIONS="$X11_OPTIONS" \
    SWAP_PART="$SWAP_PART" "${SCREEN_ENV[@]}" \
    bash "$CHROOT_SETUP_DIR/main.sh" chroot
}

# ── Wi-Fi, for the new system ──

# The networks the USB connected to (iwd keeps them in /var/lib/iwd), as
# NetworkManager's, so the new system is online from its first boot. In
# files only root can read, as they hold the passwords.
carry_wifi_networks() {
  local file dir=/mnt/etc/NetworkManager/system-connections
  for file in /var/lib/iwd/*.psk /var/lib/iwd/*.open; do
    [[ -f $file ]] && nm_connection "$file" || continue
    write_file "$dir/${NM_NAME//\//_}.nmconnection" 600 <<< "$NM_CONNECTION"
    printf 'Wi-Fi carried over: %s\n' "$NM_NAME" >> "$LOG_FILE"
  done
}

# nm_connection FILE — iwd's FILE for a network as a NetworkManager
# connection: NM_CONNECTION, and the network's name in NM_NAME. Fails for a
# file it can't make sense of.
nm_connection() {
  local file=$1 ssid secret='' security=''
  read_network_name "$file" || return 1
  if [[ $file == *.psk ]]; then
    # As iwd wrote it: both kinds of file escape values the same way.
    secret=$(sed -n '/^Passphrase=/{ s///p; q }' "$file")
    [[ -n $secret ]] || secret=$(sed -n '/^PreSharedKey=/{ s///p; q }' "$file")
    [[ -n $secret ]] || return 1
    security=$'[wifi-security]\nkey-mgmt=wpa-psk\npsk='$secret$'\n\n'
  fi
  printf -v NM_CONNECTION '[connection]\nid=%s\ntype=wifi\n\n[wifi]\nmode=infrastructure\nssid=%s\n\n%s[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto' \
    "$(keyfile_value "$NM_NAME")" "$ssid" "$security"
}

# read_network_name FILE — from the file's name, into NM_NAME, and into
# nm_connection's ssid as NetworkManager wants it. iwd names the file by the
# network, or, when that has characters other than letters, digits, spaces,
# - and _, by "=" and the name in hex: ssid is then its bytes ("104;105;").
read_network_name() {
  local base hex i escapes=''
  base=${1##*/} base=${base%.*}
  if [[ $base != =* ]]; then
    NM_NAME=$base ssid=$(keyfile_value "$base")
    return 0
  fi
  hex=${base#=} ssid=''
  [[ $hex =~ ^([0-9a-fA-F]{2})+$ ]] || return 1
  for (( i = 0; i < ${#hex}; i += 2 )); do
    escapes+="\\x${hex:i:2}" ssid+="$(( 16#${hex:i:2} ));"
  done
  printf -v NM_NAME '%b' "$escapes"
}

# keyfile_value TEXT — TEXT as a key file's value: a network can be called
# anything, line breaks included, which would otherwise add lines of its own.
keyfile_value() {
  local text=${1//\\/\\\\}
  text=${text//$'\n'/\\n} text=${text//$'\r'/\\r} text=${text//$'\t'/\\t}
  [[ $text != ' '* ]] || text="\\s${text# }"
  printf '%s' "$text"
}
