#!/usr/bin/env bash
# The install phase's drive: the menu to pick it, partitioning, and
# unmounting the new system at the end.

# ── Picking the drive ──

# select_drive — a menu of this computer's drives, less the USB it started
# from. Sets DRIVE (/dev/...) and DRIVE_LABEL ("CT1000P310SSD8 (931.5G)").
# Returns 1 on Esc. Asked again, it starts on the drive picked before.
select_drive() {
  local -a paths=() labels=()
  list_drives
  (( ${#paths[@]} )) || die "No drive found to install ARCHMAN on. Check it's connected."
  tell_same_names_apart

  MENU_BACK=1 MENU_START=${DRIVE_LABEL:-} menu "Choose the installation drive" "${labels[@]}" || return 1

  local i
  for i in "${!labels[@]}"; do
    if [[ ${labels[i]} == "$MENU_CHOICE" ]]; then DRIVE=${paths[i]} DRIVE_LABEL=${labels[i]}; fi
  done
  [[ -b $DRIVE ]] || die "$DRIVE_LABEL isn't there any more. Check it's connected."
}

# Fills select_drive's paths and labels: each drive by its model (or its
# device name, when it reports none) and size.
list_drives() {
  local live_disk='' path size type model
  live_disk=$(live_usb_disk) || true
  while read -r path size type model; do
    [[ $type == disk && $path != "$live_disk" ]] || continue
    model=${model%%+([[:space:]])}
    paths+=("$path") labels+=("${model:-${path#/dev/}} ($size)")
  done < <(lsblk -dpno PATH,SIZE,TYPE,MODEL)
}

# Two drives that would read the same get their device name in the label too.
tell_same_names_apart() {
  local i j
  local -a plain=("${labels[@]}")
  for i in "${!plain[@]}"; do
    for j in "${!plain[@]}"; do
      if (( i != j )) && [[ ${plain[i]} == "${plain[j]}" ]]; then
        labels[i]="${plain[i]%)}, ${paths[i]#/dev/})"
        break
      fi
    done
  done
}

# live_usb_disk — prints the disk the USB started from (/dev/sdX), if it's
# still mounted. Found by walking down from what's mounted (lsblk -s), as
# that can be the whole stick, a partition, or a mapped one (Ventoy). A VM's
# virtual CD isn't a disk: nothing, as there's nothing to unplug.
live_usb_disk() {
  local source name type
  source=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null) || return 1
  while read -r name type; do
    [[ $type == disk ]] && { echo "/dev/$name"; return 0; }
  done < <(lsblk -nrso NAME,TYPE "$source" 2>/dev/null)
  return 1
}

# ── Partitioning ──

# partition_and_mount — DRIVE erased, partitioned, formatted, and mounted
# on /mnt. Sets EFI_PART, SWAP_PART and ROOT_PART.
partition_and_mount() {
  EFI_PART=$(partition_path "$DRIVE" 1) SWAP_PART=$(partition_path "$DRIVE" 2) ROOT_PART=$(partition_path "$DRIVE" 3)
  local ram_mib
  ram_mib=$(ram_mib)

  release_last_attempt
  note "Creating space for the system, hibernation and your files"
  partition_drive "$ram_mib"
  wait_for_partitions
  note "Setting up the file system..."
  format_partitions
  mount_partitions
}

ram_mib() { echo $(( $(awk '/MemTotal/{print $2}' /proc/meminfo) / 1024 )); }

# What an install that stopped halfway left in use would make this one fail
# ("busy").
release_last_attempt() {
  swapoff "$SWAP_PART" 2>/dev/null || true
  umount -R /mnt 2>/dev/null || true
}

# partition_drive SWAP_MIB — the swap as big as the memory, for hibernation.
partition_drive() {
  printf 'Layout: %s EFI, %sM swap (= RAM, for hibernation), rest Btrfs\n' "$EFI_SIZE" "$1" >> "$LOG_FILE"
  run wipefs -af "$DRIVE"
  run sgdisk -Z \
    -n1:0:+"$EFI_SIZE"    -t1:ef00 -c1:EFI \
    -n2:0:+"${1}M"        -t2:8200 -c2:Swap \
    -n3:0:0               -t3:8300 -c3:Root "$DRIVE"
}

# partprobe has the kernel read the new table; udev then makes the devices.
wait_for_partitions() {
  partprobe "$DRIVE" 2>/dev/null || true
  udevadm settle
  [[ -b $EFI_PART && -b $SWAP_PART && -b $ROOT_PART ]] || die "Couldn't prepare $DRIVE_LABEL for the installation."
}

format_partitions() {
  run mkfs.fat -F32 -n BOOT "$EFI_PART"
  run mkswap -L SWAP "$SWAP_PART"
  run mkfs.btrfs -f -L ROOT "$ROOT_PART"
}

mount_partitions() {
  run mount "$ROOT_PART" /mnt
  run btrfs subvolume create /mnt/@ /mnt/@home
  run umount /mnt
  run mount -o "$BTRFS_MOUNT_OPTS,subvol=@" "$ROOT_PART" /mnt
  mkdir -p /mnt/{boot,home}
  run mount -o "$BTRFS_MOUNT_OPTS,subvol=@home" "$ROOT_PART" /mnt/home
  run mount "$EFI_PART" /mnt/boot
  run swapon "$SWAP_PART"
}

# ── Unmounting, at the end ──

# Unmounted before the last screen, so nothing is lost if the USB stick is
# pulled out. That stick may also hold the running system: systemctl is run
# once here, to have it in memory for the restart.
close_new_system() {
  swapoff -a 2>/dev/null || true
  unmount_new_system || warn "Couldn't finish closing the new system. Leave the USB stick in until your device restarts."
  systemctl --version > /dev/null
}

# What the install left running in there (gpg's agents, for pacman's
# keyring) would keep it busy, so that's stopped first. If it's busy even
# so, a lazy unmount. Its complaints go to the log.
unmount_new_system() {
  gpgconf --homedir /mnt/etc/pacman.d/gnupg --kill all &>/dev/null || true
  # Only real mount points: fuser -m on a /mnt that isn't one takes the
  # whole live system, this installer included.
  local mounts=() m users
  for m in /mnt /mnt/boot; do mountpoint -q "$m" && mounts+=("$m"); done
  (( ${#mounts[@]} )) || return 0
  users=$(fuser -m "${mounts[@]}" 2>/dev/null | tr -s ' ') || true
  if [[ -n ${users// } ]]; then
    printf 'Still using the new system, stopped:%s\n' "$users" >> "$LOG_FILE"
    fuser -km "${mounts[@]}" &>/dev/null || true
    sleep 1
  fi
  umount -R /mnt 2>>"$LOG_FILE" || umount -R -l /mnt 2>>"$LOG_FILE"
}
