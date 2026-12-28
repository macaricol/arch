<p align="center">
  <img src="assets/logo/banner.png" alt="ARCHMAN" width="664">
</p>

# Arch Linux + KDE Plasma installer

An installer on a USB stick, the ARCHMAN USB, for a UEFI machine: Btrfs root with `@`/`@home`
subvolumes, RAM-sized swap with working hibernation, GRUB, a minimal KDE
Plasma desktop, GPU drivers (64- and 32-bit), Steam, and a handful of AUR
packages. In English (US), with the timezone, date formats and keyboard of
where it's installed (the keyboard is asked, that one first) — see `config.sh`.

## Quick start

The ARCHMAN USB is the only way to install. On an Arch machine, build it
from the official Arch ISO (fetched for you), write it to a stick and boot
the computer from it:

    sudo pacman -S --needed libisoburn squashfs-tools devtools git curl
    sudo usb/build.sh
    sudo dd if=out/archlinux-autoinstall.iso of=/dev/sdX bs=4M status=progress oflag=sync

It boots straight into the installer. Pick your keyboard layout (the one
of where you are comes first); without a cable, that comes on the Wi-Fi
screen, followed by the networks in range to pick from. Then answer three
prompts (hostname, username, and one password, typed twice, used for both
your user and root), pick the drive from an arrow-key menu, choose "Yes,
install" on the review screen, and walk away. The
installer sets up everything, desktop included, then asks one last thing:
the ARCHMAN look (dark theme, its own login screen, wallpaper, icons, three
top panels and a clock widget) or plain KDE Plasma, as it comes. Then it asks
you to remove the USB and reboots as soon as you unplug it (or press
Enter): straight into SDDM, where the first Plasma session applies the
desktop tweaks. One reboot, and no prompts between the first screens and
that last question.

The installer itself is fetched from this repo at boot, from the `REPO`
and `BRANCH` in `config.sh` baked into the USB. For a USB that installs
from another branch: `sudo BRANCH=clauding usb/build.sh`.

**This erases the selected drive.** Test in a VM first.

### Monthly builds

GitHub builds the image every month (`.github/workflows/iso.yml`): on the
2nd, from the official ISO Arch publishes on the 1st, and publishes it as a
release, `archman-YYYY.MM.DD`, with the image to download. The last three are
kept. "Run workflow" in the Actions tab builds one at any time, from the
branch picked there, which is also the branch that image installs from. The
build runs `usb/build-monthly.sh` in a fresh `archlinux` container
(privileged, to loop-mount the EFI image), which prebuilds the AUR packages
with plain makepkg (`--build-user`) rather than in a devtools chroot, as
that runs a container of its own. GitHub pauses scheduled workflows in a
repository without commits for 60 days; the Actions tab turns it back on.

### The USB

`usb/build.sh` turns the official Arch ISO into the
ARCHMAN USB. It has no boot menu (on UEFI): it boots
straight in, quietly — no kernel or systemd messages and no login text —
and shows the ARCHMAN logo across two thirds of the screen
(`usb/on-boot/fb-logo.py`, drawn on the framebuffer), with "Checking if this
device is ready..." under it 2 seconds in. The logo stays up while the
network comes up and through the installer's location lookup (ipinfo.io),
which draws nothing over it, for at least 4 seconds in all;
the first thing after it is the keyboard layout list (or, after the Wi-Fi
screen, the account screen).

With no cable plugged in, on a machine with Wi-Fi, it asks for the keyboard
layout and shows the networks in range instead, strongest first, each with
its signal and whether it's secured: pick one with the arrow keys, type its
password, and once connected it goes straight on to the installer (networks
with a company login, 802.1X, aren't supported). The new system gets the same network (as a NetworkManager
connection), so it's online from its first boot. If there's no Wi-Fi
either, it waits up to 30 seconds for a cable. Whatever goes wrong, it says
so in plain words, what to do about it, and restarts on Enter: no shell or
commands on screen. (To dig in: Alt+F2 for another console, root, no
password.)

    sudo pacman -S --needed libisoburn squashfs-tools devtools git curl
    sudo usb/build.sh

The AUR packages that compile from source (`AUR_PACKAGES` without the
`-bin` ones: paru, qview and skwd-paper-plasma), and the `-bin` ones in
`AUR_PREBUILT_BIN`, are built into the USB, in a clean chroot with
devtools' `makechrootpkg` (created once in `/var/lib/archman-build`, about
200 MB, and updated on every run), so installs from it don't spend minutes
compiling them. An install uses the USB's even when the AUR has a newer
version by then: paru, installed first, brings them up to date with the rest
(`paru -Syu`). It builds a package itself only if the prebuilt one won't
install.

The USB also carries what the first Plasma session would otherwise
download: the icon theme and the widgets (`ICON_THEME`, `PLASMOID_REPOS`),
fetched when it's built. So the ARCHMAN look comes
out whole even if the new system has no internet at its first login; from
an older USB without them, that session downloads them as before.

Run with no arguments it asks whether to fetch the current official ISO or
use one you already have. `--download` skips the question for scripted use,
and an explicit path still works as before:

    sudo usb/build.sh --download my-autoinstall.iso
    sudo usb/build.sh archlinux-x86_64.iso archlinux-autoinstall.iso

The image goes in `out/`, unless you give it a path. Downloads land there
too, under their dated release name; they're checked against the mirror's
`sha256sums.txt` and GPG-verified against the pacman keyring, and reused
instead of re-fetched on later runs. The mirror is `ISO_MIRROR` in
`config.sh`.

## How it fits together

To read the code, start at `main.sh`: it lists the phases an install goes
through. Each phase is a file in `phases/` whose first function lists its
steps in order, each step a function further down that does it, or lists
smaller ones. `usb/build.sh` and `usb/on-boot/archauto.sh` (the
USB, built and started) read the same way, from `main`.

    main.sh install          → install_archman, in phases/install.sh
      ask_questions            → ask_account, select_drive, review_answers
      install_new_system       → partition_and_mount, install_base, configure_new_system
        main.sh chroot           → set_up_new_system, in phases/chroot.sh
          main.sh desktop          → set_up_desktop, in phases/desktop.sh
      choose_look, apply_look
        main.sh look             → switch_on_look, in phases/look.sh
      close_new_system, say_goodbye, restart_now
    main.sh plasma-tweaks    → tweak_first_session, in phases/plasma-tweaks.sh (at the first login)

The files:

    main.sh <phase>          start reading here: the phases, in order; loads config + lib, runs one of them
    config.sh                every tunable value: locale, disk, package lists, theme
    assets/logo/             the logo drawn above every step (artwork/make-logo.py): logo.txt,
                             logo-hd.txt at double resolution for the console, their .colors,
                             and banner.png for this README (artwork/make-sddm-theme.py)
    assets/tux/              Tux on his splat, for the last screen (artwork/make-tux.py)
    assets/linux-facts.txt   the facts shown while the steps run
    assets/plymouth/         the boot splash theme: script, logo, spinner
    assets/sddm/archman/     the login screen: an Omarchy-style unlock screen, as an SDDM theme (artwork/make-sddm-theme.py)
    assets/consolefonts/     the console fonts, with Pac-Man, the logo's and Tux's cells, arrows and the bar's eighths added (artwork/make-console-fonts.py)
    assets/plasma/           the first login's panel layout (layout.js, a Plasma script) and KVitals' readings (kvitals.json)
    assets/wallpapers/       the wallpapers, installed system-wide and into ~/Pictures/Wallpapers
    assets/icons/YAMIS-Grey/ the icon theme the ARCHMAN look applies, over YAMIS (artwork/make-yamis-grey.py)
    assets/skwd-wall/        skwd-wall's settings (config.json)
    lib/ui.sh                everything on screen, in parts (lib/ui/): console.sh (font, palette, colours), text.sh (centring,
                             messages), art.sh (logo, Tux), progress.sh (the bar), steps.sh (step screens), facts.sh,
                             run.sh (run(): spinner + setup.log)
    lib/prompt.sh            validated input, passwords, arrow-key menu, buttons
    lib/system.sh            CPU/GPU detection, pacman/AUR/service helpers, write_file, the installer's paths
    lib/location.sh          the ipinfo.io lookup and what follows from it: timezone, date formats, mirror countries
    lib/keyboard.sh          the keyboard layouts and their question (Wi-Fi screen or install phase)
    phases/install.sh        live ISO: the questions, partition, format, mirrors, pacstrap (+ CPU/GPU drivers),
                             Wi-Fi carried over, hand off to chroot; then the look question and the restart;
                             in parts (phases/install/): drive.sh, base.sh, ending.sh
    phases/chroot.sh         locale, accounts, sudo, boot splash, hibernation, GRUB, then runs desktop.sh as the user
    phases/desktop.sh        the desktop, as the user in the chroot: Plasma, theming, Samba, Steam, AUR
    phases/look.sh           the chosen look, system-wide: login screen, default wallpaper
    phases/wifi.sh           live ISO: the Wi-Fi network list, run by the USB before the installer
    phases/plasma-tweaks.sh  first Plasma session: kwin, Dolphin, brightness, theme, widgets (Apdatifier in the panel),
                             panels, wallpaper picker, icons
    usb/                     building the USB, and what runs on it:
      build.sh                 the official ISO, patched into the ARCHMAN USB
      build/                   its parts: fetch.sh, the official ISO; aur.sh, the prebuilt packages; extras.sh, icons and widgets
      build-monthly.sh         what the monthly build runs, in a clean Arch container
      on-boot/                 what runs when the USB starts:
        archauto.sh              the splash and the network, then bootstrap.sh from GitHub
        fb-logo.py               the splash's logo
        bootstrap.sh             the repo's tarball to /tmp (any branch, / in its name too), then main.sh install
    artwork/                 the scripts that draw what's in assets/ (make-*.py; cells.py, shared): only for changing the drawings
    .github/workflows/       iso.yml, the monthly build; check.yml, test/check.sh on every push
    test/                    for testing only, never part of an install:
      check.sh                 every check that needs no VM, in seconds: run it before pushing
      unit.sh, lib.sh          the functions that only work something out, and what the tests share
      screens.py               the Wi-Fi screen, the questions and the steps, in a terminal, with stand-ins for iwd and the rest
      test-plasma-layout.sh    the first login's panel layout, dry run, without touching a desktop
      vm/                      trying it all in a VirtualBox VM:
        start-test-run.sh        a fresh test round: the USB rebuilt (or --reuse'd), a new VM booted from it (--record: a video)
        build-test-vm.sh         the VM itself
        wifi-test.sh             simulated Wi-Fi networks, on a USB built --wifi-test only
    out/                     the images built and downloaded, and the test VM's video (made when needed, not in git)
    docs/                    design-notes.md, why things are as they are; packages.md, what gets installed;
                             manual-install.txt, the bare commands, for installing by hand if the installer fails

The installer directory travels with the install: `/tmp/arch-setup` on the
ISO → `/root/arch-setup` in the chroot → `~/.arch-setup` for the desktop
phase (still in the chroot) and the Plasma first-login step, which then
deletes it, leaving only `~/arch-setup.log`. Its log, `setup.log`, moves
with it.

Every command that goes through `run()` is logged there with its full
output. On the installer's own screens nothing of it is shown, even on
failure: the installer says what went wrong in plain words.

## Configuration

Everything lives in `config.sh`: the repo and branch the USB installs from
(`REPO`, `BRANCH`), the official ISO's mirror (`ISO_MIRROR`), the installer's tagline and console
palette (`TAGLINE`, `CONSOLE_PALETTE`), timezone and date formats (both detected by default), language (`LOCALE`), mirror
countries, pacman's parallel downloads (`PARALLEL_DOWNLOADS`), EFI size,
Btrfs mount options, the package lists (`BASE_`,
`KDE_`, `EXTRA_`, `GAMING_`, `AUR_PACKAGES`, per-vendor `GPU_PACKAGES_*`,
and `AUR_PREBUILT_BIN`, the `-bin` ones the USB carries),
the surround-upmix settings (`UPMIX_*`), the screens' brightness
(`BRIGHTNESS`), the SDDM theme, the wallpapers (`WALLPAPERS_DIR`) and the
one applied (`WALLPAPER`), the icon theme and the one applied over it
(`ICON_THEME`, `ICON_THEME_APPLIED`), Plasma widgets, and the Samba workgroup.

## Testing

    test/check.sh

runs in a few seconds, with no VM and no root: syntax, shellcheck, the
functions, and the installer's own screens in a terminal, keys typed and
all. It installs nothing. GitHub runs it on every push. shellcheck and
qt6-declarative are optional; what they check is skipped without them.

What it can't reach is the USB itself and an actual install. For that,
`test/vm/start-test-run.sh` builds the USB image and boots a VirtualBox VM from
it. Run it as your user; it installs from the branch checked out, as pushed
to GitHub. The last round's VM and image are only deleted once the new
image is built.

## More

- [Design notes](docs/design-notes.md): the things that look odd but are
  deliberate, and why.
- [Installed packages](docs/packages.md): what each one is for.
- [Installing by hand](docs/manual-install.txt): the bare commands, for when
  the installer fails. Written for one machine: check its first lines.
