# Installed packages

Grouped as they appear in `config.sh`, which is the source of truth — this
is a description of those lists, not a second copy of them.

## `BASE_PACKAGES` — pacstrapped onto the new root

| Package | Purpose |
|---|---|
| `base` | Core meta-package for a minimal Arch system (glibc, pacman, systemd) |
| `linux` | The main Linux kernel |
| `linux-firmware` | Firmware blobs for hardware devices (Wi-Fi, GPU, etc.) |
| `btrfs-progs` | Btrfs filesystem tools, needed for the `@`/`@home` subvolumes |
| `grub` | Bootloader |
| `efibootmgr` | UEFI boot manager, required by GRUB in UEFI mode |
| `nano` | Simple text editor, so the installed system is usable before a desktop exists |
| `networkmanager` | Network management daemon (Wi-Fi, Ethernet, VPN) |
| `sudo` | Lets the created user run commands as root |
| `plymouth` | Boot splash (the `archman` theme) instead of scrolling boot messages |
| `pciutils` | `lspci`, for the GPU check that decides on Steam (the desktop phase runs in the chroot, on the new system's tools) |

CPU microcode (`intel-ucode` / `amd-ucode`) is added here too, picked from the
detected vendor — see the [design notes](design-notes.md) on why it goes in at this stage.

## GPU drivers — `GPU_PACKAGES_*`, by detected vendor, pacstrapped too

| Vendor | Packages | Purpose |
|---|---|---|
| Intel | `mesa`, `lib32-mesa`, `vulkan-intel`, `lib32-vulkan-intel`, `intel-media-driver` | Graphics drivers (64- and 32-bit), Vulkan, and hardware video decode/encode |
| AMD | `mesa`, `lib32-mesa`, `vulkan-radeon`, `lib32-vulkan-radeon`, `radeontop` | The same, plus a GPU usage monitor |
| NVIDIA | `nvidia-open`, `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-settings`, `opencl-nvidia` | Open kernel modules plus the userspace driver (64- and 32-bit), config GUI, OpenCL. `nvidia-open` drives Turing (RTX 20xx) and newer only; older cards fall back to nouveau, since the proprietary package no longer exists in the repos |
| Fallback (VMs, unrecognised hardware) | `mesa`, `lib32-mesa` | Only these. Deliberately no software Vulkan: see the [design notes](design-notes.md) |

Hybrid setups get every matching vendor. The 32-bit halves are what Steam
needs, and installing them first is what stops pacman pulling the NVIDIA
userspace onto an AMD or Intel machine.

## `KDE_PACKAGES` — the desktop

| Package | Purpose |
|---|---|
| `plasma-desktop` | Plasma shell, panels, widgets, workspace |
| `sddm` | Login screen (display manager) |
| `sddm-kcm` | KDE settings module for configuring SDDM |
| `kscreen` | Display configuration and multi-monitor support |
| `plasma-pa` | Audio volume control in the tray |
| `plasma-nm` | Network management in the tray |
| `plasma-systemmonitor` | System resource monitor (pinned in the centre panel) |
| `bluedevil` | Bluetooth support and tray applet |
| `kdeconnect` | Phone integration (notifications, file sharing, remote control) |
| `kdenetwork-filesharing` | The "Share" tab in Dolphin, for Samba shares |
| `kwalletmanager` | Password and credential manager (KWallet) |
| `konsole` | Terminal emulator |
| `dolphin` | File manager |
| `ark` | Archive manager (zip, 7z, rar, …) |
| `featherpad` | Lightweight text editor |
| `kio-admin` | Lets Dolphin edit root-owned files behind a polkit prompt, instead of running a whole file manager as root |
| `spectacle` | Screenshots (the Print Screen key) |
| `kde-gtk-config` | GTK apps follow KDE's settings: the window buttons (minimize and maximize in Zen's own title bar), fonts, cursor and theme |
| `kdegraphics-thumbnailers` | Thumbnails for images and PDFs |
| `ffmpegthumbs` | Video thumbnails in Dolphin |
| `pipewire-jack` | JACK audio support via PipeWire |

## `EXTRA_PACKAGES` — applications and fonts

| Package | Purpose |
|---|---|
| `fastfetch` | System information display |
| `mpv` | Lightweight, scriptable video player |
| `krdc` | Remote desktop client, VNC/RDP (pinned in the centre panel) |
| `krdp` | Remote desktop server (RDP) |
| `git` | Version control |
| `code` | The open-source build of Visual Studio Code |
| `ttf-liberation` | Metric-compatible Arial / Times New Roman / Courier New |
| `noto-fonts-cjk` | Chinese, Japanese and Korean coverage |
| `ntfs-3g`, `exfatprogs`, `dosfstools` | Format and repair NTFS, exFAT and FAT32. Only formatting and repair need these; mounting works without them |
| `matugen` | Works out the desktop's colours from the wallpaper, for skwd-wall |

## `GAMING_PACKAGES`, `base-devel` and `AUR_PACKAGES`

| Package | From | Purpose |
|---|---|---|
| `steam` | Official (multilib) | Installed only when a real GPU was detected, and after the 32-bit drivers, for the reason in the [design notes](design-notes.md). The install phase enables multilib |
| `base-devel` | Official | Build tools, required to compile anything from the AUR (built with `MAKEFLAGS=-j$(nproc)`: makepkg.conf leaves it to one core) |
| `paru` | AUR, prebuilt on the USB | The AUR helper: installs the AUR packages after it, and keeps them (itself included) up to date with `paru -Syu`, or from Apdatifier in the panel. Installed first |
| `zen-browser-bin` | AUR | Firefox-based, privacy-focused browser |
| `qview` | AUR, prebuilt on the USB | Lightweight, fast image viewer |
| `skwd-paper-bin` | AUR (recipe `skwd-suite-bin`), prebuilt on the USB | The wallpaper renderers: still images, video and Wallpaper Engine scenes |
| `skwd-deck-bin` | AUR (recipe `skwd-suite-bin`), prebuilt on the USB | The suite's control daemon and tools (`skwd-walld`, `skwd-helm`) |
| `skwd-wall-v2-bin` | AUR (recipe `skwd-suite-bin`), prebuilt on the USB | skwd-wall, the wallpaper picker (Alt+W) |
| `skwd-paper-plasma` | AUR, prebuilt on the USB | Plasma's wallpaper plugin for it, which draws the desktop's wallpaper |

The skwd-wall packages are a beta; the three `-bin` ones are listed in
`AUR_PREBUILT_BIN` so the USB carries them too (a `-bin` package is
otherwise only a download, left to installs).
