#!/usr/bin/env bash
# Creates a VirtualBox VM to try the ARCHMAN USB in: 4096 MB of memory, 8
# CPUs, a 20.5 GB disk, EFI (the USB boots in UEFI mode only), booting the
# ISO that usb/build.sh made. It starts it, too.
#
#   test/vm/build-test-vm.sh [--record] [ISO] [NAME]
#
# ISO defaults to out/archlinux-autoinstall.iso, NAME to archman-test. It never
# replaces a VM: with one of that name already there, it says how to delete
# it and stops.
#
# --record records the VM's screen from its first boot, to NAME-screen0.webm
# in out/ (VirtualBox's own recording, no sound). The video is complete once
# the VM powers off, or after: VBoxManage controlvm NAME recording off. A
# previous round's video is deleted either way.
#
# The disk is tried first, then the ISO: the empty disk can't boot, so the
# first start installs; afterwards the installed system starts, with the
# ISO still in the drive but no longer in the way.
set -euo pipefail

out=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/out
record=0
if [[ ${1:-} == --record ]]; then record=1; shift; fi
iso=${1:-$out/archlinux-autoinstall.iso}
name=${2:-archman-test}

command -v VBoxManage &>/dev/null || { echo "VirtualBox isn't installed (sudo pacman -S virtualbox)" >&2; exit 1; }
[[ -f $iso ]] || { echo "No such ISO: $iso (build it with: sudo usb/build.sh)" >&2; exit 1; }
iso=$(realpath "$iso")
if VBoxManage showvminfo "$name" &>/dev/null; then
  echo "A VM called $name already exists. Delete it first (this deletes its disk too):" >&2
  echo "  VBoxManage unregistervm $name --delete" >&2
  exit 1
fi

folder=$(VBoxManage list systemproperties | sed -n 's/^Default machine folder: *//p')
disk="$folder/$name/$name.vdi"
video=$out/$name.webm

# The last round's video. VirtualBox adds -screen0 to the name it's given.
rm -f "$video" "${video%.webm}"-screen*.webm

echo "==> Creating $name"
VBoxManage createvm --name "$name" --ostype ArchLinux_64 --register > /dev/null
# vmsvga: the graphics with an EFI framebuffer, which the USB's splash
# draws on. The clock in UTC, as Linux keeps it. Names looked up the way
# this machine does (natdnshostresolver): otherwise VirtualBox copies its
# nameservers, and garbles an IPv6 one into a bogus IPv4 address that
# half the VM's lookups then go to, so the USB finds no internet.
VBoxManage modifyvm "$name" --memory 4096 --cpus 8 --firmware efi \
  --graphicscontroller vmsvga --vram 128 --rtc-use-utc on \
  --nic1 nat --natdnshostresolver1 on --boot1 disk --boot2 dvd --boot3 none --boot4 none
VBoxManage createmedium disk --filename "$disk" --size 21002 --format VDI > /dev/null   # 20.51 GB
VBoxManage storagectl "$name" --name SATA --add sata --controller IntelAhci --portcount 2 --bootable on
VBoxManage storageattach "$name" --storagectl SATA --port 0 --device 0 --type hdd --medium "$disk"
VBoxManage storageattach "$name" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "$iso"
if (( record )); then
  mkdir -p "$out"
  VBoxManage modifyvm "$name" --recording=on --recording-file="$video" \
    --recording-video-fps=25 --recording-opts=ac_enabled=false
  echo "==> Recording its screen to ${video%.webm}-screen0.webm"
fi

echo "==> Starting $name (from $iso)"
VBoxManage startvm "$name" > /dev/null
