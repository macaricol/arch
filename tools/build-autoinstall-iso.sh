#!/usr/bin/env bash
# Patches an official Arch Linux ISO into an automated installer: it boots
# straight into bootstrap.sh, no menu, no typing — and no archiso rebuild.
#
# How it works:
#   - The UEFI boot menu is replaced by one entry, booted at once: the same
#     kernel/initramfs with "archauto" and quiet-boot options appended.
#   - archauto.service, added to the live system, runs only when "archauto"
#     is on the kernel command line. It takes tty1 before the root autologin
#     does, shows the ARCHMAN logo across two thirds of the screen, with
#     "Checking if this device is ready..." under it 2 seconds in, while
#     the network comes up, then runs bootstrap.sh. The installer keeps the
#     logo up through its own checks (at least 4 seconds in all).
#
# Requires root (to loop-mount the EFI image), through sudo, and these
# packages (it checks first, and prints the command for any missing):
#   sudo pacman -S --needed libisoburn squashfs-tools devtools git curl
# devtools builds the AUR packages that compile from source (AUR_PACKAGES in
# config.sh, all but the -bin ones) into the ISO, so installs from it don't
# compile them.
#
# This only produces a new ISO file; it never touches a block device. Test it
# in a VM, then write it yourself:
#   sudo dd if=OUTPUT.iso of=/dev/sdX bs=4M status=progress oflag=sync
#
# Usage: sudo ./build-autoinstall-iso.sh [input-arch.iso] [output.iso]
#        sudo ./build-autoinstall-iso.sh --download [output.iso]
# With no input ISO it asks whether to fetch the latest official one or use a
# local file; --download skips the question, for unattended use.
# The repo/branch baked into the ISO come from ../config.sh (REPO, BRANCH),
# both overridable from the environment, as is the ISO mirror (ISO_MIRROR).
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/config.sh"
source "$repo_dir/lib/system.sh"   # where the USB keeps things (ISO_*), and its small helpers
for part in fetch aur extras; do source "$repo_dir/tools/iso/$part.sh"; done
BOOTSTRAP_URL="https://raw.githubusercontent.com/$REPO/$BRANCH/bootstrap.sh"
CMDLINE_FLAG=archauto
QUIET_OPTIONS='quiet loglevel=3 rd.udev.log_level=3 systemd.show_status=false vt.global_cursor_default=0'

usage() {
  cat <<USAGE
Usage: sudo $0 [input-arch.iso] [output.iso]
       sudo $0 --download [output.iso]

  input-arch.iso   an official Arch ISO to patch; omit it to be asked
  output.iso       defaults to archlinux-autoinstall.iso
  -d, --download   fetch the latest official ISO instead of asking
  --build-user=NAME  prebuild the AUR packages with plain makepkg as NAME
                   (who can run sudo pacman without a password), not in a
                   devtools clean chroot: for a throwaway clean Arch container,
                   such as the monthly GitHub build (tools/ci-build-iso.sh)
  --wifi-test      for testing in a VM: simulated Wi-Fi networks, and the
                   Wi-Fi screen shown even with a cable
  -h, --help       this message
USAGE
}

DOWNLOAD=0
WIFI_TEST=0
BUILD_USER=''
declare -a positional=()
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
# With --download there is no input ISO, so the lone positional is the output.
if (( DOWNLOAD )); then
  (( ${#positional[@]} <= 1 )) \
    || { echo "With --download, only an output path may be given." >&2; exit 1; }
  IN_ISO=
  OUT_ISO=${positional[0]:-archlinux-autoinstall.iso}
else
  IN_ISO=${positional[0]:-}
  OUT_ISO=${positional[1]:-archlinux-autoinstall.iso}
fi

# Every command this needs from outside a base install, and its package.
# All checked up front, before anything is done: a run that stops halfway,
# minutes in, for want of one of them helps nobody.
declare -A DEPENDENCIES=(
  [xorriso]=libisoburn                # reads and writes the ISO
  [mksquashfs]=squashfs-tools         # repacks the live system
  [unsquashfs]=squashfs-tools
  [makechrootpkg]=devtools            # prebuilds the AUR packages, in a clean chroot
  [mkarchroot]=devtools               # (not with --build-user: makepkg instead)
  [git]=git                           # fetches their build recipes
  [curl]=curl                         # downloads the official ISO
)
if [[ -n $BUILD_USER ]]; then unset 'DEPENDENCIES[makechrootpkg]' 'DEPENDENCIES[mkarchroot]'; fi
missing_commands=() missing_packages=()
for bin in "${!DEPENDENCIES[@]}"; do
  command -v "$bin" &>/dev/null && continue
  missing_commands+=("$bin")
  [[ " ${missing_packages[*]} " == *" ${DEPENDENCIES[$bin]} "* ]] || missing_packages+=("${DEPENDENCIES[$bin]}")
done
if (( ${#missing_commands[@]} )); then
  {
    echo "Building the ISO needs commands this machine doesn't have: ${missing_commands[*]}"
    echo "Install them with this, then run it again:"
    echo
    echo "  sudo pacman -S --needed ${missing_packages[*]}"
  } >&2
  exit 1
fi
(( EUID == 0 )) || { echo "Must be run as root (needed to loop-mount the EFI image): sudo $0 $*" >&2; exit 1; }
# Mounting the EFI image, near the end, takes the loop driver; after a kernel
# update, the running kernel's modules are gone from disk, loop's included.
# Opening its control device loads it, if it can be; /proc/devices then lists
# it. (Not losetup -f: as root it succeeds without the driver. And the
# directory too, as in a container it's never there, but loop works.)
{ true < /dev/loop-control; } 2>/dev/null || true
if ! grep -q ' loop$' /proc/devices && [[ ! -d /usr/lib/modules/$(uname -r) ]]; then
  echo "The kernel was updated, reboot before proceeding." >&2
  exit 1
fi

# On disk (/var/tmp), not in /tmp: that's usually RAM (tmpfs), and the live
# system unpacked is some 3.5 GB, then repacked beside itself.
work=$(mktemp -d -p /var/tmp archman-build.XXXXXX)
efi_mnt=$work/efi_mnt   # where the EFI image is loop-mounted, near the end
# On any exit: the EFI image unmounted first (should a step fail while it's
# mounted), so rm never reaches into it and no loop mount is left behind.
trap 'mountpoint -q "$efi_mnt" && umount "$efi_mnt"; rm -rf "$work"' EXIT

if (( DOWNLOAD )); then
  download_iso
elif [[ -z $IN_ISO ]]; then
  [[ -t 0 ]] || { echo "No input ISO given. Pass one, or --download." >&2; usage >&2; exit 1; }
  ask_for_iso
fi
[[ -f $IN_ISO ]] || { echo "No such file: $IN_ISO" >&2; exit 1; }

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

echo "==> Locating airootfs squashfs and EFI boot image..."
find_log=$work/find.log
xorriso -indev "$IN_ISO" -find / -name '*.sfs' >"$find_log" 2>&1 \
  || { echo "xorriso failed while searching for the squashfs:" >&2; cat "$find_log" >&2; exit 1; }
sfs_path=$(awk -F"'" '/airootfs/{print $2; exit}' "$find_log")
[[ -n $sfs_path ]] || { echo "Couldn't find airootfs*.sfs in the ISO" >&2; exit 1; }
read -r efi_lba efi_blocks < <(locate_efi_image "$IN_ISO")
echo "    squashfs: $sfs_path"
echo "    efiboot:  LBA $efi_lba, $efi_blocks blocks"

echo "==> Extracting airootfs squashfs..."
run xorriso -osirrox on -indev "$IN_ISO" -extract "$sfs_path" "$work/airootfs.sfs"
echo "==> Extracting EFI boot image..."
dd if="$IN_ISO" of="$work/efiboot.img" bs=2048 skip="$efi_lba" count="$efi_blocks" status=none

echo "==> Adding the automated-install hook..."
run unsquashfs -d "$work/airootfs" "$work/airootfs.sfs"
# The install runs from its own service on tty1, not from the root autologin:
# with getty@tty1 never starting, no login line, /etc/issue or motd is
# printed. ConditionKernelCommandLine keeps the stock boot entries (and the
# stock .automated_script.sh, which handles script=) exactly as they were.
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

# The script it runs: tools/archauto.sh, the splash, the network, then the
# installer. Copied alongside, in share: the patched console fonts the text
# logo needs (assets/consolefonts), the logo files and fb-logo.py, and its
# settings.
share=$work/airootfs/usr/local/share/archauto
install -Dm644 -t "$share" "$repo_dir"/assets/consolefonts/*.psfu.gz \
  "$repo_dir"/assets/logo/logo-hd.{txt,colors} "$repo_dir"/tools/fb-logo.py
# The Wi-Fi screen (phases/wifi.sh) has to work before the installer can be
# downloaded: so the USB carries what it needs of this installer, its
# screens and prompts.
installer=$share/installer
install -Dm644 -t "$installer" "$repo_dir"/{setup.sh,config.sh}
install -Dm644 -t "$installer/lib" "$repo_dir"/lib/*.sh
install -Dm644 -t "$installer/lib/ui" "$repo_dir"/lib/ui/*.sh
install -Dm644 -t "$installer/phases" "$repo_dir"/phases/wifi.sh
install -Dm644 -t "$installer/assets/logo" "$repo_dir"/assets/logo/*.{txt,colors}
install -Dm644 -t "$installer/assets/consolefonts" "$repo_dir"/assets/consolefonts/*.psfu.gz
# Its settings, baked in at build time: config.sh's values and the logo as
# lib/ui/art.sh draws it on the console (coloured lines).
{
  echo '# Generated by tools/build-autoinstall-iso.sh: tools/archauto.sh reads it.'
  declare -p REPO BRANCH BOOTSTRAP_URL TAGLINE CONSOLE_PALETTE WIFI_TEST
  logo=$(SETUP_DIR=$repo_dir TERM=linux PATCHED_FONT=1 bash -c \
    'source "$SETUP_DIR/config.sh"; source "$SETUP_DIR/lib/ui.sh"; logo_lines; printf "%s\n" "$LOGO_WIDTH" "${LOGO_LINES[@]}"')
  printf 'LOGO_WIDTH=%q\nLOGO=%q\n' "${logo%%$'\n'*}" "${logo#*$'\n'}"
} > "$share/archauto.conf"
install -Dm755 "$repo_dir/tools/archauto.sh" "$work/airootfs/usr/local/bin/archauto"
# --wifi-test's simulated networks, for that build only.
(( ! WIFI_TEST )) || install -Dm644 -t "$share" "$repo_dir/test/wifi-test.sh"

prebuild_aur_packages "$work/airootfs$ISO_PACKAGES"
carry_plasma_extras "$work/airootfs$ISO_EXTRAS"

echo "==> Repacking squashfs (this takes a while)..."
rm -f "$work/airootfs.sfs"
# The official ISO's own settings (archiso's releng profiledef.sh): xz in
# 1 MB blocks packs it some 110 MB smaller than zstd did, keeping the image
# well under GitHub's 2 GB for release files. Slower to pack, a few minutes;
# the live system unpacking more slowly costs an install a few seconds.
run mksquashfs "$work/airootfs" "$work/airootfs.sfs" -comp xz -Xbcj x86,arm64 -b 1M -Xdict-size 1M

echo "==> Adding a boot entry to the EFI image..."
mkdir -p "$efi_mnt"
mount -o loop "$work/efiboot.img" "$efi_mnt"
# Pick the plain install entry by content, not directory order: it has a
# `linux` line (memtest doesn't) and no accessibility=on (the speech one does).
default_entry=""
for f in "$efi_mnt"/loader/entries/*.conf; do
  grep -q '^linux[[:space:]]' "$f" || continue
  grep -q 'accessibility=on' "$f" && continue
  default_entry=$f
  break
done
[[ -n $default_entry ]] || { echo "No suitable Arch boot entry found in efiboot.img" >&2; exit 1; }   # (the trap unmounts)
new_entry="$efi_mnt/loader/entries/archauto.conf"
sed "s|^title .*|title   Automated Install ($REPO)|" "$default_entry" > "$new_entry"
# Quiet boot: no kernel, initramfs or systemd messages and no cursor, so
# the firmware logo stays up until the graphics driver takes over, and the
# next thing on screen is archauto's logo.
sed -i "s/^options \(.*\)/options \1 $CMDLINE_FLAG $QUIET_OPTIONS/" "$new_entry"
# No menu: this is the only entry, booted at once. (The ISO's own entries are
# removed; the BIOS boot menu, syslinux, is untouched, but the installer
# needs UEFI anyway.)
find "$efi_mnt/loader/entries" -name '*.conf' ! -name archauto.conf -delete
printf 'default archauto.conf\ntimeout 0\neditor no\n' > "$efi_mnt/loader/loader.conf"
umount "$efi_mnt"

# Only the squashfs needs xorriso's remastering (it changed size). The EFI
# image kept its size, so it's overwritten in place afterwards — at the
# offset re-queried from the *output* ISO, since remastering can move it.
echo "==> Assembling patched ISO..."
run xorriso -indev "$IN_ISO" -outdev "$OUT_ISO" \
  -boot_image any replay \
  -map "$work/airootfs.sfs" "$sfs_path" \
  -changes_pending yes

echo "==> Patching EFI boot image into place..."
read -r new_efi_lba new_efi_blocks < <(locate_efi_image "$OUT_ISO")
if (( new_efi_blocks != efi_blocks )); then
  echo "EFI image size changed after remastering ($efi_blocks -> $new_efi_blocks blocks); aborting." >&2
  exit 1
fi
dd if="$work/efiboot.img" of="$OUT_ISO" bs=2048 seek="$new_efi_lba" conv=notrunc status=none

echo "==> Done: $OUT_ISO"
echo "Test it first, e.g.: qemu-system-x86_64 -m 2048 -cdrom '$OUT_ISO' -boot d"
