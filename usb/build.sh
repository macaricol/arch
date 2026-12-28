#!/usr/bin/env bash
# Patches an official Arch Linux ISO into an automated installer: it boots
# straight into on-boot/bootstrap.sh, no menu, no typing — and no archiso rebuild.
#
# How it works: main, below, is the list of steps. What's special about the
# image, and why, is in docs/design-notes.md ("The USB is the official
# ISO, patched").
#
# Requires root (to loop-mount the EFI image), through sudo, and these
# packages (it checks first, and prints the command for any missing):
#   sudo pacman -S --needed libisoburn squashfs-tools devtools git curl
# devtools builds the AUR packages that compile from source (AUR_PACKAGES in
# config.sh, all but the -bin ones) into the ISO, so installs from it don't
# compile them.
#
# This only produces a new ISO file, in out/ unless told otherwise; it never
# touches a block device. Test it in a VM, then write it yourself:
#   sudo dd if=OUTPUT.iso of=/dev/sdX bs=4M status=progress oflag=sync
#
# Usage: sudo usb/build.sh [input-arch.iso] [output.iso]
#        sudo usb/build.sh --download [output.iso]
# With no input ISO it asks whether to fetch the latest official one or use a
# local file; --download skips the question, for unattended use.
# The repo/branch baked into the ISO come from ../config.sh (REPO, BRANCH),
# both overridable from the environment, as is the ISO mirror (ISO_MIRROR).
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/config.sh"
source "$repo_dir/lib/system.sh"   # where the USB keeps things (ISO_*), and its small helpers
for part in fetch aur extras; do source "$repo_dir/usb/build/$part.sh"; done
BOOTSTRAP_URL="https://raw.githubusercontent.com/$REPO/$BRANCH/usb/on-boot/bootstrap.sh"
OUT_DIR=$repo_dir/out   # where images go: the ones made, and the official ones downloaded
CMDLINE_FLAG=archauto   # on the kernel's command line: archauto.service then runs
QUIET_OPTIONS='quiet loglevel=3 rd.udev.log_level=3 systemd.show_status=false vt.global_cursor_default=0'

main() {
  read_arguments "$@"
  check_requirements "$@"
  make_out_folder
  make_work_folder
  get_official_iso

  locate_parts
  extract_live_system
  add_installer
  repack_live_system
  add_boot_entry
  assemble_iso

  echo "==> Done: $OUT_ISO"
  echo "Test it first, e.g.: qemu-system-x86_64 -m 2048 -cdrom '$OUT_ISO' -boot d"
}

# ── Getting ready ──

usage() {
  cat <<USAGE
Usage: sudo $0 [input-arch.iso] [output.iso]
       sudo $0 --download [output.iso]

  input-arch.iso   an official Arch ISO to patch; omit it to be asked
  output.iso       defaults to archlinux-autoinstall.iso in $OUT_DIR
  -d, --download   fetch the latest official ISO instead of asking
  --build-user=NAME  prebuild the AUR packages with plain makepkg as NAME
                   (who can run sudo pacman without a password), not in a
                   devtools clean chroot: for a throwaway clean Arch container,
                   such as the monthly GitHub build (usb/build-monthly.sh)
  --wifi-test      for testing in a VM: simulated Wi-Fi networks, and the
                   Wi-Fi screen shown even with a cable
  -h, --help       this message
USAGE
}

# Sets DOWNLOAD, WIFI_TEST, BUILD_USER, IN_ISO (empty: to be asked, or
# downloaded) and OUT_ISO.
read_arguments() {
  DOWNLOAD=0 WIFI_TEST=0 BUILD_USER=''
  local arg
  local -a positional=()
  for arg in "$@"; do
    case $arg in
      -d|--download) DOWNLOAD=1 ;;
      --wifi-test)   WIFI_TEST=1 ;;
      --build-user=*) BUILD_USER=${arg#*=} ;;
      -h|--help)     usage; exit 0 ;;
      -*)            echo "Unknown option: $arg" >&2; usage >&2; exit 1 ;;
      *)             positional+=("$arg") ;;
    esac
  done
  if (( DOWNLOAD )); then   # no input ISO: the one path is the output
    (( ${#positional[@]} <= 1 )) \
      || { echo "With --download, only an output path may be given." >&2; exit 1; }
    IN_ISO=
    OUT_ISO=${positional[0]:-$OUT_DIR/archlinux-autoinstall.iso}
  else
    IN_ISO=${positional[0]:-}
    OUT_ISO=${positional[1]:-$OUT_DIR/archlinux-autoinstall.iso}
  fi
}

# All of it checked before anything is done, not minutes in.
check_requirements() {
  check_commands
  (( EUID == 0 )) || { echo "Must be run as root (needed to loop-mount the EFI image): sudo $0 $*" >&2; exit 1; }
  check_kernel
}

# Every command this needs from outside a base install, and its package.
check_commands() {
  local bin
  local -a missing_commands=() missing_packages=()
  local -A dependencies=(
    [xorriso]=libisoburn                # reads and writes the ISO
    [mksquashfs]=squashfs-tools         # repacks the live system
    [unsquashfs]=squashfs-tools
    [makechrootpkg]=devtools            # prebuilds the AUR packages, in a clean chroot
    [mkarchroot]=devtools               # (not with --build-user: makepkg instead)
    [git]=git                           # fetches their build recipes
    [curl]=curl                         # downloads the official ISO
  )
  if [[ -n $BUILD_USER ]]; then unset 'dependencies[makechrootpkg]' 'dependencies[mkarchroot]'; fi
  for bin in "${!dependencies[@]}"; do
    command -v "$bin" &>/dev/null && continue
    missing_commands+=("$bin")
    [[ " ${missing_packages[*]} " == *" ${dependencies[$bin]} "* ]] || missing_packages+=("${dependencies[$bin]}")
  done
  (( ${#missing_commands[@]} )) || return 0
  {
    echo "Building the ISO needs commands this machine doesn't have: ${missing_commands[*]}"
    echo "Install them with this, then run it again:"
    echo
    echo "  sudo pacman -S --needed ${missing_packages[*]}"
  } >&2
  exit 1
}

# After a kernel update, the running kernel's modules are gone from disk,
# and mounting the EFI image needs the loop one. Opening its control device
# loads it, if it can be. (losetup -f wouldn't tell: as root it succeeds
# without it. The modules' folder too, as a container never has it.)
check_kernel() {
  { true < /dev/loop-control; } 2>/dev/null || true
  if ! grep -q ' loop$' /proc/devices && [[ ! -d /usr/lib/modules/$(uname -r) ]]; then
    echo "The kernel was updated, reboot before proceeding." >&2
    exit 1
  fi
}

# Yours, not root's.
make_out_folder() {
  [[ ! -d $OUT_DIR ]] || return 0
  mkdir "$OUT_DIR"
  give_to_user "$OUT_DIR"
}

# This runs as root: without it, you couldn't delete what it leaves without
# sudo.
give_to_user() {
  if [[ -n ${SUDO_UID:-} ]]; then chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$1"; fi
}

# On disk, not in /tmp, which is usually in memory: it takes some 8 GB. On
# any exit the EFI image is unmounted before the folder is removed.
make_work_folder() {
  work=$(mktemp -d -p /var/tmp archman-build.XXXXXX)
  efi_mnt=$work/efi_mnt
  trap 'mountpoint -q "$efi_mnt" && umount "$efi_mnt"; rm -rf "$work"' EXIT
}

# IN_ISO: the one given, the latest downloaded, or as answered.
get_official_iso() {
  if (( DOWNLOAD )); then
    download_iso
  elif [[ -z $IN_ISO ]]; then
    [[ -t 0 ]] || { echo "No input ISO given. Pass one, or --download." >&2; usage >&2; exit 1; }
    ask_for_iso
  fi
  [[ -f $IN_ISO ]] || { echo "No such file: $IN_ISO" >&2; exit 1; }
}

# Quiet on success, full output on failure.
run() {
  local out; out=$(mktemp)
  if "$@" >"$out" 2>&1; then
    rm -f "$out"
  else
    local status=$?
    echo "Failed: $*" >&2
    cat "$out" >&2
    rm -f "$out"
    return "$status"
  fi
}

# ── Taking the official ISO apart ──

# Where its two parts to change are: the live system (sfs_path) and the EFI
# boot image (efi_lba, efi_blocks).
locate_parts() {
  echo "==> Locating airootfs squashfs and EFI boot image..."
  local find_log=$work/find.log
  xorriso -indev "$IN_ISO" -find / -name '*.sfs' >"$find_log" 2>&1 \
    || { echo "xorriso failed while searching for the squashfs:" >&2; cat "$find_log" >&2; exit 1; }
  sfs_path=$(awk -F"'" '/airootfs/{print $2; exit}' "$find_log")
  [[ -n $sfs_path ]] || { echo "Couldn't find airootfs*.sfs in the ISO" >&2; exit 1; }
  read -r efi_lba efi_blocks < <(locate_efi_image "$IN_ISO")
  echo "    squashfs: $sfs_path"
  echo "    efiboot:  LBA $efi_lba, $efi_blocks blocks"
}

# Prints "<lba> <blocks>" (2048-byte blocks) of the UEFI El Torito boot image.
# On current archiso releases it isn't a regular file in the ISO tree but a
# hidden boot-catalog entry, only addressable by sector range.
locate_efi_image() {
  local report; report=$(xorriso -indev "$1" -report_el_torito plain 2>&1) \
    || { echo "xorriso failed to report El Torito boot images:" >&2; echo "$report" >&2; exit 1; }
  local n lba blocks
  n=$(awk '/^El Torito boot img :/ && /UEFI/{print $6}' <<<"$report")
  lba=$(awk '/^El Torito boot img :/ && /UEFI/{print $NF}' <<<"$report")
  blocks=$(awk -v n="$n" '/^El Torito img blks :/ && $6==n{print $NF}' <<<"$report")
  [[ -n $lba && -n $blocks ]] || { echo "Couldn't find a UEFI El Torito boot image in $1" >&2; exit 1; }
  echo "$lba $blocks"
}

extract_live_system() {
  echo "==> Extracting airootfs squashfs..."
  run xorriso -osirrox on -indev "$IN_ISO" -extract "$sfs_path" "$work/airootfs.sfs"
  echo "==> Extracting EFI boot image..."
  dd if="$IN_ISO" of="$work/efiboot.img" bs=2048 skip="$efi_lba" count="$efi_blocks" status=none
  echo "==> Adding the automated-install hook..."
  run unsquashfs -d "$work/airootfs" "$work/airootfs.sfs"
}

# ── Adding the installer ──

add_installer() {
  share=$work/airootfs/usr/local/share/archauto   # where archauto.sh finds its files
  add_startup_service
  add_startup_script
  add_wifi_screen
  write_startup_settings
  # --wifi-test's simulated networks, for that build only.
  (( ! WIFI_TEST )) || install -Dm644 -t "$share" "$repo_dir/test/vm/wifi-test.sh"
  prebuild_aur_packages "$work/airootfs$ISO_PACKAGES"
  carry_plasma_extras "$work/airootfs$ISO_EXTRAS"
}

# archauto.service: the installer in place of the login on the first
# console, only when CMDLINE_FLAG is on the kernel's command line.
add_startup_service() {
  cat > "$work/airootfs/etc/systemd/system/archauto.service" <<EOF
[Unit]
Description=Automated install
ConditionKernelCommandLine=$CMDLINE_FLAG
After=systemd-user-sessions.service
Before=getty@tty1.service
Conflicts=getty@tty1.service

[Service]
Type=simple
ExecStart=/usr/local/bin/archauto
Environment=TERM=linux HOME=/root
WorkingDirectory=/root
StandardInput=tty
StandardOutput=tty
StandardError=tty
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
TTYVTDisallocate=yes

[Install]
WantedBy=multi-user.target
EOF
  ln -sf ../archauto.service "$work/airootfs/etc/systemd/system/multi-user.target.wants/archauto.service"
}

# The script it runs, with the fonts and the logo for its splash.
add_startup_script() {
  install -Dm755 "$repo_dir/usb/on-boot/archauto.sh" "$work/airootfs/usr/local/bin/archauto"
  install -Dm644 -t "$share" "$repo_dir"/assets/consolefonts/*.psfu.gz \
    "$repo_dir"/assets/logo/logo-hd.{txt,colors} "$repo_dir"/usb/on-boot/fb-logo.py
}

# The Wi-Fi screen (phases/wifi.sh) runs before anything can be downloaded:
# so the USB carries the parts of this installer it needs.
add_wifi_screen() {
  local installer=$share/installer
  install -Dm644 -t "$installer" "$repo_dir"/{main.sh,config.sh}
  install -Dm644 -t "$installer/lib" "$repo_dir"/lib/*.sh
  install -Dm644 -t "$installer/lib/ui" "$repo_dir"/lib/ui/*.sh
  install -Dm644 -t "$installer/phases" "$repo_dir"/phases/wifi.sh
  install -Dm644 -t "$installer/assets/logo" "$repo_dir"/assets/logo/*.{txt,colors}
  install -Dm644 -t "$installer/assets/consolefonts" "$repo_dir"/assets/consolefonts/*.psfu.gz
}

# archauto.conf: config.sh's values, and the logo's lines as lib/ui/art.sh
# colours them.
write_startup_settings() {
  local logo
  logo=$(SETUP_DIR=$repo_dir TERM=linux PATCHED_FONT=1 bash -c \
    'source "$SETUP_DIR/config.sh"; source "$SETUP_DIR/lib/ui.sh"; logo_lines; printf "%s\n" "$LOGO_WIDTH" "${LOGO_LINES[@]}"')
  {
    echo '# Generated by usb/build.sh: usb/on-boot/archauto.sh reads it.'
    declare -p REPO BRANCH BOOTSTRAP_URL TAGLINE CONSOLE_PALETTE WIFI_TEST
    printf 'LOGO_WIDTH=%q\nLOGO=%q\n' "${logo%%$'\n'*}" "${logo#*$'\n'}"
  } > "$share/archauto.conf"
}

# ── Putting it back together ──

# Packed as Arch does it (xz, 1 MB blocks): slower than zstd, but some
# 110 MB smaller, well under GitHub's 2 GB for a release's file.
repack_live_system() {
  echo "==> Repacking squashfs (this takes a while)..."
  rm -f "$work/airootfs.sfs"
  run mksquashfs "$work/airootfs" "$work/airootfs.sfs" -comp xz -Xbcj x86,arm64 -b 1M -Xdict-size 1M
}

# The boot menu's only entry, started at once: the official one with
# CMDLINE_FLAG and no messages (QUIET_OPTIONS), so nothing shows between
# the firmware's logo and ours. (Not the BIOS boot menu: the installer
# needs UEFI.)
add_boot_entry() {
  echo "==> Adding a boot entry to the EFI image..."
  mkdir -p "$efi_mnt"
  mount -o loop "$work/efiboot.img" "$efi_mnt"
  local official_entry new_entry=$efi_mnt/loader/entries/archauto.conf
  official_entry=$(find_install_entry)
  [[ -n $official_entry ]] || { echo "No suitable Arch boot entry found in efiboot.img" >&2; exit 1; }   # (the trap unmounts)
  sed "s|^title .*|title   Automated Install ($REPO)|" "$official_entry" > "$new_entry"
  sed -i "s/^options \(.*\)/options \1 $CMDLINE_FLAG $QUIET_OPTIONS/" "$new_entry"
  find "$efi_mnt/loader/entries" -name '*.conf' ! -name archauto.conf -delete
  printf 'default archauto.conf\ntimeout 0\neditor no\n' > "$efi_mnt/loader/loader.conf"
  umount "$efi_mnt"
}

# Prints the plain install entry's file, told by its content: it has a
# `linux` line (memtest's doesn't) and no accessibility=on (speech's does).
find_install_entry() {
  local f
  for f in "$efi_mnt"/loader/entries/*.conf; do
    grep -q '^linux[[:space:]]' "$f" || continue
    grep -q 'accessibility=on' "$f" && continue
    echo "$f"
    return 0
  done
}

# xorriso swaps in the new live system, which changed size. The EFI image
# kept its size, so it's then written over the old one, wherever that is in
# the new ISO.
assemble_iso() {
  echo "==> Assembling patched ISO..."
  run xorriso -indev "$IN_ISO" -outdev "$OUT_ISO" \
    -boot_image any replay \
    -map "$work/airootfs.sfs" "$sfs_path" \
    -changes_pending yes

  echo "==> Patching EFI boot image into place..."
  local new_efi_lba new_efi_blocks
  read -r new_efi_lba new_efi_blocks < <(locate_efi_image "$OUT_ISO")
  if (( new_efi_blocks != efi_blocks )); then
    echo "EFI image size changed after remastering ($efi_blocks -> $new_efi_blocks blocks); aborting." >&2
    exit 1
  fi
  dd if="$work/efiboot.img" of="$OUT_ISO" bs=2048 seek="$new_efi_lba" conv=notrunc status=none
}

main "$@"
