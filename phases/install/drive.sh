#!/usr/bin/env bash
# The install phase's drive: the menu to pick it, partitioning, and
# unmounting the new system at the end.

# Prints the disk the live ISO booted from (/dev/sdX), if it's still mounted.
# The disk under what's mounted, by walking down from it (lsblk -s): a USB
# written with the ISO is mounted whole (/dev/sdb, its filesystem starts at
# the stick's first byte), where a partition's parent (PKNAME) is nothing;
# others mount a partition, or a device-mapper one over it (Ventoy). A VM's
# virtual CD is a rom, not a disk: nothing, as there's nothing to unplug.
live_usb_disk() {
  local source name type
  source=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null) || return 1
  while read -r name type; do
    [[ $type == disk ]] && { echo "/dev/$name"; return 0; }
  done < <(lsblk -nrso NAME,TYPE "$source" 2>/dev/null)
  return 1
}

# Arrow-key menu over the machine's disks, minus the live USB we booted from,
# each shown by name and size, "CT1000P310SSD8 (931.5G)": its model, or its
# device name when it reports none, and the device name too when two drives
# would read the same. Sets DRIVE (/dev/...) and DRIVE_LABEL.
select_drive() {
  local live_disk=''
  live_disk=$(live_usb_disk) || true

  local -a paths labels
  local path size type model i j
  while read -r path size type model; do
    [[ $type == disk && $path != "$live_disk" ]] || continue
    model=${model%%+([[:space:]])}
    paths+=("$path") labels+=("${model:-${path#/dev/}} ($size)")
  done < <(lsblk -dpno PATH,SIZE,TYPE,MODEL)
  (( ${#paths[@]} )) || die "No drive found to install ARCHMAN on. Check it's connected."
  local -a plain=("${labels[@]}")
  for i in "${!plain[@]}"; do
    for j in "${!plain[@]}"; do
      if (( i != j )) && [[ ${plain[i]} == "${plain[j]}" ]]; then
        labels[i]="${plain[i]%)}, ${paths[i]#/dev/})"
        break
      fi
    done
  done

  # The review screen that follows is the drive's second look. Esc returns
  # 1: back to the account questions. Asked again, on the drive picked
  # before.
  MENU_BACK=1 MENU_START=${DRIVE_LABEL:-} menu "Choose the installation drive" "${labels[@]}" || return 1
  for i in "${!labels[@]}"; do
    if [[ ${labels[i]} == "$MENU_CHOICE" ]]; then DRIVE=${paths[i]} DRIVE_LABEL=${labels[i]}; fi
  done
  [[ -b $DRIVE ]] || die "$DRIVE_LABEL isn't there any more. Check it's connected."
}

partition_and_mount() {
  local efi swap root
  efi=$(partition_path "$DRIVE" 1)
  swap=$(partition_path "$DRIVE" 2)
  root=$(partition_path "$DRIVE" 3)

  # Undo a half-finished previous attempt so a re-run doesn't hit "busy".
  swapoff "$swap" 2>/dev/null || true
  umount -R /mnt 2>/dev/null || true

  local ram_mib
  ram_mib=$(( $(awk '/MemTotal/{print $2}' /proc/meminfo) / 1024 ))
  note "Creating space for the system, hibernation and your files"
  printf 'Layout: %s EFI, %sM swap (= RAM, for hibernation), rest Btrfs\n' "$EFI_SIZE" "$ram_mib" >> "$LOG_FILE"

  run wipefs -af "$DRIVE"
  run sgdisk -Z \
    -n1:0:+"$EFI_SIZE"    -t1:ef00 -c1:EFI \
    -n2:0:+"${ram_mib}M"  -t2:8200 -c2:Swap \
    -n3:0:0               -t3:8300 -c3:Root "$DRIVE"
  partprobe "$DRIVE" 2>/dev/null || true
  # partprobe only makes the kernel re-read the table; udev still has to
  # create the device nodes before the check below can pass.
  udevadm settle
  [[ -b $efi && -b $swap && -b $root ]] || die "Couldn't prepare $DRIVE_LABEL for the installation."

  note "Setting up the file system..."
  run mkfs.fat -F32 -n BOOT "$efi"
  run mkswap -L SWAP "$swap"
  run mkfs.btrfs -f -L ROOT "$root"

  run mount "$root" /mnt
  run btrfs subvolume create /mnt/@ /mnt/@home
  run umount /mnt
  run mount -o "$BTRFS_MOUNT_OPTS,subvol=@" "$root" /mnt
  mkdir -p /mnt/{boot,home}
  run mount -o "$BTRFS_MOUNT_OPTS,subvol=@home" "$root" /mnt/home
  run mount "$efi" /mnt/boot
  run swapon "$swap"
  # For hibernation (the chroot phase): this partition, not one found by its
  # label, which another disk's older install may carry too.
  SWAP_PART=$swap
}

# Unmounts the new system. Whatever the install left running with files
# open in it would keep it busy ("target is busy"): gpg's agents for
# pacman's keyring (started by pacstrap from here, and by pacman inside),
# anything else started inside arch-chroot. So they're stopped first; and
# if it's still busy, a lazy unmount, which finishes once they're gone.
# umount's own complaints go to the log, not the screen.
unmount_new_system() {
  gpgconf --homedir /mnt/etc/pacman.d/gnupg --kill all &>/dev/null || true
  # Only real mount points: fuser -m takes the whole filesystem a path is
  # on, which for an unmounted /mnt would be the live system, this
  # installer included.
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

# close_new_system — the new system unmounted first, so nothing on it is
# lost if the stick is pulled; and the live ISO may be running from that
# stick, so `reboot` gets loaded into memory now while it can still be
# read. If it can't be run anyway, sysrq reboots directly — safe, as the
# target is unmounted.
close_new_system() {
  swapoff -a 2>/dev/null || true
  unmount_new_system || warn "Couldn't finish closing the new system. Leave the USB stick in until your device restarts."
  systemctl --version > /dev/null
}
