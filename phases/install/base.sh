#!/usr/bin/env bash
# The install phase's base system: mirrors, pacstrap, and handing over to the
# chroot phase.

# Ranks the mirrors pacstrap downloads from: the fastest in our country;
# worldwide when it isn't known or has no HTTPS mirrors reflector can find
# (it then leaves no Server lines). Only mirrors that run at most 4 hours
# behind Arch (--delay; --age isn't enough, a mirror can sync often from a
# stale source): pacman takes the package lists from the first mirror alone,
# and a fast but stale one (glua.ua.pt, days behind) lists versions every
# current mirror has since deleted, so every download 404s.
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
  # Last resort, for a file the mirrors above haven't synced yet: pacman
  # tries the servers in order for each package. Arch's own servers, among
  # the first to sync. It goes into the new system's mirrorlist too; the
  # mirrors are logged, for when a download fails.
  echo 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' >> "$mirrorlist"
  { echo 'Mirrors:'; grep '^Server' "$mirrorlist"; } >> "$LOG_FILE"
}

install_base() {
  share 0 50    # reflector, timing the mirrors: a few seconds
  rank_mirrors

  # Microcode and GPU drivers go in with the base system, so the initramfs
  # the chroot phase builds already includes them: NVIDIA machines boot on
  # nvidia-open from the very first boot instead of nouveau.
  local -a packages=("${BASE_PACKAGES[@]}") gpu vendors
  case $(cpu_vendor) in
    intel) packages+=(intel-ucode) ;;
    amd)   packages+=(amd-ucode) ;;
    *)     note "Unknown CPU vendor, skipping microcode" ;;
  esac
  mapfile -t vendors < <(gpu_vendors)
  if (( ${#vendors[@]} )); then
    local names='' vendor
    for vendor in "${vendors[@]}"; do
      case $vendor in intel) vendor=Intel ;; amd) vendor=AMD ;; nvidia) vendor=NVIDIA ;; esac
      names+=${names:+ and }$vendor
    done
    note "Found $names graphics, adding the drivers"
  else
    warn "No Intel, AMD or NVIDIA graphics found, using basic graphics drivers"
  fi
  mapfile -t gpu < <(gpu_packages)
  packages+=("${gpu[@]}")

  # pacstrap reads the ISO's pacman.conf, and -P copies it into the new
  # system, so changes here cover both. The drivers' 32-bit halves (for
  # Steam) live in multilib. And PARALLEL_DOWNLOADS files at once (config.sh)
  # rather than pacman's 5: hundreds of small packages, each with a round
  # trip to the mirror before its bytes.
  sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf
  sed -i -E "s/^#?ParallelDownloads.*/ParallelDownloads = $PARALLEL_DOWNLOADS/" /etc/pacman.conf

  share 50 1000
  note "Downloading and installing the core system. This takes a few minutes."
  # pacstrap downloads into the new system's cache (see lib/ui/progress.sh's
  # measured_progress).
  local PACMAN_CACHE=/mnt/var/cache/pacman/pkg
  printf 'Packages: %s\n' "${packages[*]}" >> "$LOG_FILE"
  retry 10 run pacstrap -K -P /mnt "${packages[@]}" || die "Couldn't download Arch Linux. Check your internet connection."
  genfstab -U /mnt >> /mnt/etc/fstab
  cp /etc/pacman.d/mirrorlist /mnt/etc/pacman.d/mirrorlist
}

# Copies this installer into the new root and re-invokes it there. The
# copies through run, for its spinner: the icon theme is thousands of files,
# read off the USB's compressed system, seconds with nothing moving.
configure_new_system() {
  carry_wifi_networks
  local stage=/mnt$CHROOT_SETUP_DIR
  rm -rf "$stage"
  run cp -r "$SETUP_DIR" "$stage"
  # The AUR packages this USB brought prebuilt, for the desktop phase.
  if compgen -G "$ISO_PACKAGES/*.pkg.tar.zst" > /dev/null; then
    mkdir -p "$stage/packages"
    run cp "$ISO_PACKAGES"/*.pkg.tar.zst "$stage/packages/"
  fi
  # And the icon theme and widgets it brought, for the first Plasma session.
  [[ ! -d $ISO_EXTRAS ]] || run cp -r "$ISO_EXTRAS" "$stage/extras"

  # Passwords travel in a root-only file, never in argv or the environment.
  # The chroot phase deletes it as its first act; the trap covers the case
  # where arch-chroot never gets that far.
  trap 'rm -f '"$stage/creds" EXIT
  install -m 600 /dev/null "$stage/creds"
  printf '%s\n' "$PASSWORD" > "$stage/creds"

  # The bar carries on in the chroot phase, and from there in the desktop phase.
  screen_env
  arch-chroot /mnt env HOST_NAME="$HOST_NAME" USER_NAME="$USER_NAME" TIMEZONE="$TIMEZONE" TIME_LOCALE="$TIME_LOCALE" \
    KEYMAP="$KEYMAP" X11_LAYOUT="$X11_LAYOUT" X11_VARIANT="$X11_VARIANT" X11_OPTIONS="$X11_OPTIONS" \
    SWAP_PART="$SWAP_PART" "${SCREEN_ENV[@]}" \
    bash "$CHROOT_SETUP_DIR/setup.sh" chroot
  # The desktop phase has done every step, and logged the last one's time: the
  # screens that follow show the bar full.
  progress_full
}

# The Wi-Fi networks the live ISO connected to (its iwd remembers them, in
# /var/lib/iwd: phases/wifi.sh's) as NetworkManager
# connections on the new system, so it's online from its first boot: the
# first Plasma session downloads its widgets and icons. Root-only files, as
# they hold the passwords.
carry_wifi_networks() {
  local file dir=/mnt/etc/NetworkManager/system-connections
  for file in /var/lib/iwd/*.psk /var/lib/iwd/*.open; do
    [[ -f $file ]] && nm_connection "$file" || continue
    write_file "$dir/${NM_NAME//\//_}.nmconnection" 600 <<< "$NM_CONNECTION"
    printf 'Wi-Fi carried over: %s\n' "$NM_NAME" >> "$LOG_FILE"
  done
}

# nm_connection FILE — iwd's FILE for a network as a NetworkManager
# connection, in NM_CONNECTION, and the network's name in NM_NAME; fails
# for one it can't make sense of. iwd names a file by the network's name, or
# "=" and the name in hex when it has other characters than letters,
# digits, spaces, - and _; NetworkManager then gets the name as its bytes.
nm_connection() {
  local file=$1 base ssid secret='' security='' hex i escapes=''
  base=${file##*/} base=${base%.*}
  if [[ $base == =* ]]; then
    # Hex, two digits a byte: the name as text (for its id and file), and
    # the SSID as NetworkManager takes raw bytes, "104;105;" for "hi".
    hex=${base#=} ssid=''
    [[ $hex =~ ^([0-9a-fA-F]{2})+$ ]] || return 1
    for (( i = 0; i < ${#hex}; i += 2 )); do
      escapes+="\\x${hex:i:2}" ssid+="$(( 16#${hex:i:2} ));"
    done
    printf -v NM_NAME '%b' "$escapes"
  else
    NM_NAME=$base ssid=$(keyfile_value "$base")
  fi
  if [[ $file == *.psk ]]; then
    # As iwd wrote it: both files escape values the same way.
    secret=$(sed -n '/^Passphrase=/{ s///p; q }' "$file")
    [[ -n $secret ]] || secret=$(sed -n '/^PreSharedKey=/{ s///p; q }' "$file")
    [[ -n $secret ]] || return 1
    security=$'[wifi-security]\nkey-mgmt=wpa-psk\npsk='$secret$'\n\n'
  fi
  printf -v NM_CONNECTION '[connection]\nid=%s\ntype=wifi\n\n[wifi]\nmode=infrastructure\nssid=%s\n\n%s[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto' \
    "$(keyfile_value "$NM_NAME")" "$ssid" "$security"
}

# keyfile_value TEXT — TEXT as a key file's value: a network can be called
# anything, line breaks included, which would otherwise add lines of its own.
keyfile_value() {
  local text=${1//\\/\\\\}
  text=${text//$'\n'/\\n} text=${text//$'\r'/\\r} text=${text//$'\t'/\\t}
  [[ $text != ' '* ]] || text="\\s${text# }"
  printf '%s' "$text"
}
