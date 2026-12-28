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
    sudo tools/build-autoinstall-iso.sh
    sudo dd if=archlinux-autoinstall.iso of=/dev/sdX bs=4M status=progress oflag=sync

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
from another branch: `sudo BRANCH=clauding tools/build-autoinstall-iso.sh`.

**This erases the selected drive.** Test in a VM first.

### Monthly builds

GitHub builds the image every month (`.github/workflows/iso.yml`): on the
2nd, from the official ISO Arch publishes on the 1st, and publishes it as a
release, `archman-YYYY.MM.DD`, with the image to download. The last three are
kept. "Run workflow" in the Actions tab builds one at any time, from the
branch picked there, which is also the branch that image installs from. The
build runs `tools/ci-build-iso.sh` in a fresh `archlinux` container
(privileged, to loop-mount the EFI image), which prebuilds the AUR packages
with plain makepkg (`--build-user`) rather than in a devtools chroot, as
that runs a container of its own. GitHub pauses scheduled workflows in a
repository without commits for 60 days; the Actions tab turns it back on.

### The USB

`tools/build-autoinstall-iso.sh` turns the official Arch ISO into the
ARCHMAN USB. It has no boot menu (on UEFI): it boots
straight in, quietly — no kernel or systemd messages and no login text —
and shows the ARCHMAN logo across two thirds of the screen
(`tools/fb-logo.py`, drawn on the framebuffer), with "Checking if this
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
    sudo tools/build-autoinstall-iso.sh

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

    sudo tools/build-autoinstall-iso.sh --download my-autoinstall.iso
    sudo tools/build-autoinstall-iso.sh archlinux-x86_64.iso archlinux-autoinstall.iso

Downloads land in the current directory under their dated release name, are
checked against the mirror's `sha256sums.txt` and GPG-verified against the
pacman keyring, and are reused instead of re-fetched on later runs. The
mirror is `ISO_MIRROR` in `config.sh`.

## How it fits together

To read the code, start at `main.sh`: it lists the phases an install goes
through. Each phase is a file in `phases/` whose first function lists its
steps in order, each step a function further down that does it, or lists
smaller ones. `tools/build-autoinstall-iso.sh` and `tools/archauto.sh` (the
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

    bootstrap.sh             fetched by the USB at boot: the repo tarball to /tmp (any branch, / in its name too), then main.sh install
    main.sh <phase>          start reading here: the phases, in order; loads config + lib, runs one of them
    config.sh                every tunable value: locale, disk, package lists, theme
    assets/logo/             the logo drawn above every step (tools/make-logo.py): logo.txt,
                             logo-hd.txt at double resolution for the console, their .colors,
                             and banner.png for this README (tools/make-sddm-theme.py)
    assets/tux/              Tux on his splat, for the last screen (tools/make-tux.py)
    assets/linux-facts.txt   the facts shown while the steps run
    assets/plymouth/         the boot splash theme: script, logo, spinner
    assets/sddm/archman/     the login screen: an Omarchy-style unlock screen, as an SDDM theme (tools/make-sddm-theme.py)
    assets/consolefonts/     the console fonts, with Pac-Man, the logo's and Tux's cells, arrows and the bar's eighths added (tools/make-console-fonts.py)
    assets/plasma/           the first login's panel layout (layout.js, a Plasma script) and KVitals' readings (kvitals.json)
    assets/wallpapers/       the wallpapers, installed system-wide and into ~/Pictures/Wallpapers
    assets/icons/YAMIS-Grey/ the icon theme the ARCHMAN look applies, over YAMIS (tools/make-yamis-grey.py)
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
    tools/                   building the USB (build-autoinstall-iso.sh, with iso/: fetch.sh, the official ISO; aur.sh, the
                             prebuilt packages; extras.sh, icons and widgets; archauto.sh, its start-up; fb-logo.py, its
                             splash; ci-build-iso.sh, the monthly build's) and the assets (make-*.py; cells.py, shared)
    .github/workflows/       iso.yml, the monthly build; check.yml, test/check.sh on every push
    test/                    for testing only, never part of an install:
      check.sh                 every check that needs no VM, in seconds: run it before pushing
      unit.sh, lib.sh          the functions that only work something out, and what the tests share
      screens.py               the Wi-Fi screen, the questions and the steps, in a terminal, with stand-ins for iwd and the rest
      start-test-run.sh        a fresh test round: the USB rebuilt (or --reuse'd), a new VM booted from it (--record: a video)
      build-test-vm.sh         the VirtualBox VM itself
      test-plasma-layout.sh    the first login's panel layout, dry run, without touching a desktop
      wifi-test.sh             simulated Wi-Fi networks, on a USB built --wifi-test only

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
`test/start-test-run.sh` builds the USB image and boots a VirtualBox VM from
it. Run it as your user; it installs from the branch checked out, as pushed
to GitHub. The last round's VM and image are only deleted once the new
image is built.

## Design notes

Things that look odd but are deliberate:

- **Passwords** are written to a root-only `creds` file inside the staged
  installer for the chroot phase (deleted first thing there, and by a trap
  if the chroot never starts), then fed to `chpasswd` on stdin — they never
  appear in argv, the environment, or the log.
- **32-bit GPU drivers are installed before Steam.** `steam` depends on the
  virtual `lib32-vulkan-driver`, and `pacman --noconfirm` picks the first
  provider — `lib32-nvidia-utils`, which pulls the whole NVIDIA userspace
  even on AMD/Intel. Having the right provider installed first avoids that.
  With no Intel/AMD/NVIDIA GPU detected (VMs), only `mesa` and `lib32-mesa` are installed
  and Steam is skipped: software Vulkan (`vulkan-swrast`) would satisfy the
  dependency, but a 64-bit Vulkan device makes the SDDM theme's video
  background render blank under VirtualBox. The drivers come with the base
  system (pacstrap), so they're in place before the desktop phase's
  transaction that brings Steam.
- **The desktop phase installs from the official repos in one pacman
  transaction**: `KDE_PACKAGES`, `EXTRA_PACKAGES`, `GAMING_PACKAGES` (when
  there's a GPU), plus base-devel. The lists stay separate in
  `config.sh`; one transaction means pacman's checks and post-install hooks
  (font, icon and desktop caches) run once instead of once per list. From
  the installer it's `pacman -S`: pacstrap synced the package lists moments
  before, so there's nothing to update; unless a mirror has already deleted
  a version the lists name, when it fetches fresh lists and installs with
  `-Syu`. The installer also has pacman download `PARALLEL_DOWNLOADS` files at once
  (10; pacman's default is 5), set in the USB's `pacman.conf`, which
  pacstrap copies into the new system.
- **Surround upmixing is written twice**, to
  `/etc/pipewire/client.conf.d/` and `/etc/pipewire/pipewire-pulse.conf.d/`.
  PipeWire mixes channels in the client library, so the native path (mpv,
  Zen) and the PulseAudio path each need their own copy — configure one and
  half your applications silently stay stereo. Upmixing is off in stock
  PipeWire: without this, a stereo stream on a 5.1/7.1 card only ever
  reaches front L/R. `lfe-cutoff`/`fc-cutoff` have to be set explicitly too;
  left at their defaults the subwoofer and centre stay silent even with
  `channelmix.upmix = true`. Nothing is set for mpv on purpose — forcing
  `audio-channels=7.1` makes mpv pad the extra channels itself, so PipeWire
  sees 8 channels and skips the upmix.
- **The timezone is where the machine is, never asked.** With
  `TIMEZONE='auto'` (the default), the install phase looks the machine's
  public IP up at ipinfo.io once, under the splash, and takes the timezone
  it gives (the country from the same answer ranks the mirrors, below). A
  lookup that fails, or a zone the system doesn't know, gives UTC; it can be
  changed later in System Settings. A VPN shows its own location. A fixed
  zone in `config.sh`, e.g. `'Europe/Lisbon'`, is used as it is.
- **The keyboard layout is asked, the local one first.** The list is
  Omarchy's (its shared setup form), less its Lao and Azerbaijani entries,
  whose keymaps there belong to other layouts. The layout of the country
  from the location lookup (`COUNTRY_KEYBOARD`) leads, then English (US),
  then the rest alphabetically; English (US) leads where there's no match.
  It's loaded on the console at once, so the password that follows is typed
  with it. Each layout carries its console keymap and its X11 layout and
  variant (from systemd's `kbd-model-map`), for Plasma and the login screen;
  layouts without Latin letters come with US as a second one (both Shift
  keys switch), so a Latin password still works at the login screen.
  Without a cable, the question comes first on the USB's Wi-Fi screen
  instead, so the Wi-Fi password is typed with the right layout: with no
  network there's no location yet, so English (US) leads, then the rest
  alphabetically. The installer keeps that choice (`/run/archman-keyboard`)
  and asks again only on starting over. The Wi-Fi password field shows what
  is typed while Tab is held, and refuses a password that isn't 8 to 63 characters.
- **English everywhere, dates the local way.** The language is English (US)
  throughout (`LOCALE`: `LANG=en_US.UTF-8`), never asked. Dates and times
  alone (`LC_TIME`, `TIME_LOCALE='auto'`) follow the country from the same
  lookup: its locale in its main language if glibc has one (`pt_PT`,
  `es_ES`), else its English one (`en_GB`, `en_IN`), else the first glibc
  lists, with a short table (`MAIN_LANGUAGE`) for countries where that
  first isn't the main language (Brazil, China, Ukraine...). So day/month
  order, 24-hour time and the first day of the week are local; written-out
  month and day names come in that locale's language. Unknown country, or a
  locale the new system lacks: US formats.
- **Mirrors are picked by location.** With `MIRROR_COUNTRIES='auto'` (the
  default), the install phase takes the country of the machine's public IP
  from the same ipinfo.io lookup as the timezone and has reflector rank that
  country's HTTPS mirrors; if the lookup fails or the country has none, it
  ranks mirrors worldwide. A list such as `'PT,ES'` pins the countries.
  Only mirrors at most 4 hours behind Arch are used (`--delay 4`): pacman
  reads the package lists from the first mirror alone, and a fast but stale
  one lists versions the others have already deleted, so every download
  404s. `--age` doesn't catch that, as a mirror can sync often from a stale
  source. Arch's own CDN (`geo.mirror.pkgbuild.com`) always comes last, for
  a file the mirrors above haven't synced yet.
- **Microcode and GPU drivers go in with `pacstrap`**, so the first
  initramfs and `grub.cfg` already include them and nothing needs
  regenerating later; an NVIDIA machine runs `nvidia-open` from its very
  first boot rather than nouveau. That needs multilib (for the 32-bit
  drivers) enabled before `pacstrap`: the install phase turns it on in the
  live ISO's `pacman.conf`, which `pacstrap` reads, and `pacstrap -P` copies
  that config into the new system.
- **The desktop phase runs inside the chroot, not on a first boot.** Nothing
  it does needs the new system running: packages install from the live
  system's network, services are enabled without being started (the
  first boot starts them), and AUR builds run as the user (`runuser`), on
  disk rather than in the chroot's RAM-backed `/tmp`. A temporary
  `NOPASSWD` sudo rule (`/etc/sudoers.d/90-arch-setup-install`, removed
  afterwards) stands in for the password, also for makepkg's own sudo
  calls, and the progress bar carries on from the install phase's.
- **The live ISO reboots with `systemctl reboot --force --force`**, after
  the new system is unmounted and synced: nothing on the ISO needs a clean
  shutdown, and one was screens of status lines and a 90 s wait for the
  Wi-Fi daemon, which ignores SIGTERM. The double force reboots at once.
- **The login screen is an Omarchy-style unlock screen, in the installer's
  look.** `assets/sddm/archman` is an SDDM theme in QML: the logo, padlock
  and password dots are images rendered with the patched console
  font (`tools/make-sddm-theme.py`), shown at a whole-number scale with
  smoothing off, and colours and tagline come from `config.sh`. Rerun the
  tool after changing the logo, fonts, palette or tagline. It logs in the
  last user, or on the first login the only one, into the default session.
  The astronaut theme is still installed, with its fonts, and it can be
  picked in System Settings. SDDM's greeter runs on X11 and
  ignores Plasma's keyboard setting, so the chosen layout is also written to
  `/etc/X11/xorg.conf.d/00-keyboard.conf`, or the password would be typed
  on a US layout.
- **The Wi-Fi screen runs from the USB, not from GitHub**: without a
  network the installer can't be downloaded, so the USB carries a copy of
  what the screen needs (`main.sh`, `config.sh`, `lib/`,
  `phases/wifi.sh`, the logo and fonts). The networks come from
  iwd over D-Bus (`busctl`, read with python3), which gives each one's
  name, kind and signal as data rather than `iwctl`'s coloured table;
  connecting goes through `iwctl`, with the password passed in a variable,
  not on `run`'s logged command line. The install phase turns every
  network iwd remembers (`/var/lib/iwd`) into a root-only NetworkManager connection on the new system.
  "Online" means GitHub answers an HTTPS request, as the installer comes
  from there: it's on IPv4 only, and IPv6 often comes up seconds sooner, so
  a check of a site on both passed and the download then failed.
- **The look is chosen at the very end**, after everything is installed,
  so the install itself stays unattended, and its time doesn't count the
  wait for an answer. Both looks' files are installed either way (they stay
  available in System Settings); the choice only decides what's switched
  on: the login screen and default wallpaper right away (`phases/look.sh`,
  as root through arch-chroot), the dark theme, lock screen, widgets,
  panels, wallpaper picker and icons in the first Plasma session
  (plasma-tweaks reads the choice from `look` in the installer's
  directory). Hot corners (bottom left shows the desktop, bottom right
  minimizes all), Dolphin's previews, the screens' brightness
  (`BRIGHTNESS`, a laptop's panel or a monitor through DDC/CI), the
  keyboard layout and the boot splash are the same with both.
- **The ARCHMAN look's wallpaper is drawn by skwd-wall** (Alt+W picks
  another), whose colours, from the wallpaper by matugen, can become
  Plasma's colour scheme (`SkwdManaged`). That's switched on once by hand,
  in its settings (App themes, KDE Plasma: On): it has no command for it,
  and refuses a state file it didn't write itself. The log says whether
  it's on. The icons are YAMIS-Grey: YAMIS, folders greyed.
- **plasma-tweaks is autostarted, not run from desktop.sh**, because Plasma writes
  several of the config files it edits during its own startup. The panels
  and widgets are set by a script (`assets/plasma/layout.js`) run through
  Plasma's scripting interface, which finds them itself rather than relying
  on fixed containment IDs. Each tweak runs on its own: one that fails is logged and skipped,
  and the rest still apply.
- **The installer restyles the console** while it runs (on a real tty only,
  `TERM=linux`): the USB's start-up picks, of three patched kbd fonts, the
  one nearest 48 rows with at least 80 columns, so text isn't tiny on
  high-resolution screens, and the installer keeps it (`CONSOLE_FONT`); the
  16 VGA colours become `CONSOLE_PALETTE`. The fonts are copies from
  `assets/consolefonts` with glyphs the installer never prints redrawn: the
  logo's and Tux's cells, arrows, the bar's eighths, and Pac-Man, `ᗧ` and
  `⬤`, open and closed, which the spinner alternates while eating a row of
  pellets. No stock console font has these; `tools/make-console-fonts.py`
  rebuilds the copies. The same tool draws the login screen's padlock,
  Omarchy's lock shape as a block of 5×3 tiles, 80% as tall as the password
  box beside it, for `tools/make-sddm-theme.py`; it isn't kept in the fonts.
- **Fonts are loaded only after printing a visible character.** Arch's
  kernel defers the framebuffer console's takeover until something is
  printed (`CONFIG_FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER`, for flicker-free
  boots). After a quiet boot nothing has been, so the console is still the
  placeholder `dummycon`, and every `setfont` fails with kbd's misleading
  "Unable to load such font with such kernel version" (`ENOSYS`).
  Escape sequences and spaces don't count: `dummycon` ignores both. So the
  USB's start-up prints a `.`, erases it, and retries `setfont` until the
  takeover (asynchronous) has happened.
- **The console gets a double-resolution logo.** Plain console characters
  go no finer than half blocks, two pixels per cell, which is `logo.txt`.
  The style is the classic arcade title: pink letters over a blue copy of
  themselves shifted up and left (the extrusion), each inside a thin dark
  outline that separates it from the extrusions, set edge to edge. H is
  pixel art and M and N solid blocks with a notch cut from the top (the
  M's V, the N's diagonal); the R is the original's outline (a round
  bowl, a waist, the leg out to the corner) with a dot inside. All are drawn as a thick outline with a
  dark inside; the C is
  a solid Pac-Man with his eye cut out; the A's are the Arch Linux logo's
  mark, kept solid, rasterised from the copy in `/usr/share/pixmaps`
  (thickened a pixel, with its two slivers cut back in). A console cell
  has only two colours, its character's and its background's: the
  `.colors` file gives each cell its pair (pink on blue where a letter
  meets its extrusion), from palette slots 0–7 only, which 512-glyph fonts
  keep; in a terminal emulator the same colours go out as 24-bit RGB. The
  plain `logo.txt` is the same design with solid letters: at half the
  resolution there's no room for outlines.
  Doubling the console logo's resolution again would take about 150 cell
  glyphs, more than a 256-character console font has room for.
  `tools/make-logo.py` draws the logo at 158×28 pixels instead, 2×4 per
  cell, and writes `logo-hd.txt`: each cell that isn't empty, full or a
  half block is a private-use character (U+E100 + its pixel pattern), and
  `tools/make-console-fonts.py` draws those patterns into the fonts. It's
  shown only once a patched font is loaded (by the USB's start-up; the
  install phase passes it on to the chroot and desktop phases through
  `PATCHED_FONT`), and `logo.txt` everywhere else, such as in a terminal
  emulator. Each step's screen shows the logo, a progress bar and the step
  title in one centred column; the next step only replaces the title and
  clears the last one's warnings. Earlier output stays in the log, which is
  why `warn` writes there too. None of this persists after a reboot.
- **Linux facts, and Tux.** Under each step's spinner a fact about Linux
  (`assets/linux-facts.txt`) stays up for as long as it takes to read,
  Linux's birth first, then the rest in a random order, carrying on across
  the phases. The last screen says how long the install took, and shows
  Tux on his splat (`assets/tux`), unless the screen is too short for him.
- **The progress bar is weighted and keeps moving.** Each step carries a
  weight, roughly its seconds (`step "Installing the desktop and apps" 80`), so long
  steps take their share of the bar. The weights are one full run's times on
  a fast connection; a slower one stretches the download steps, but pacman's
  measured progress keeps those moving. A step running several long commands
  splits into shares, one per command (`share 50 1000`), so the first to
  finish can't fill the step and leave the bar standing through the rest.
  Within a share, the bar never stands still: it creeps towards 95% of the
  share from wherever it is, slowing as it gets closer (three quarters of
  the way at the share's expected time, still moving long after), and goes
  further whenever the running command reports real progress. pacman's is
  read from its output: the download, as the growth of its package cache
  against the `Total Download Size` it announces (so the bar keeps your
  connection's pace); then its integrity, conflict and disk-space checks;
  then its `installing <name>...` lines against the `Packages (N)` it
  announces (written to a file, pacman prints no `(n/N)` counts). `git
  clone` reports its own percentage. makepkg reports nothing usable (its
  pacman output is only the dependencies), so a build creeps. The chroot and
  desktop phases carry on the bar exactly where the install phase left it
  (`screen_env`); nothing that moves it runs in a subshell, where its
  progress would be lost and the bar would jump back. The bar doesn't jump
  to a new estimate but glides there, 20 frames a second, covering a tenth
  of the remaining distance each frame (`animate_progress`). It moves an
  eighth of a cell at a time, its edge one of `▏▎▍▌▋▊▉`: a pixel at a time
  in the 8-pixel-wide console font. The patched fonts add those characters;
  with a stock console font the bar moves a whole cell at a time. Only the
  bar's line is redrawn. Adding a step means giving it a weight; the totals
  add themselves up (`step_weights`). Each step's real duration goes into
  the log next to its weight, and a split step's shares too, for tuning:
  `grep '\[time\]' ~/arch-setup.log`.
- **The prompts are the installer's own** (`lib/prompt.sh`): lists, text
  fields and buttons, drawn with nothing but the terminal, in its look.
  Erasing the drive takes a "Yes, install" on the review screen, with "Go
  back" picked to start with.
- **Boot is quiet, behind a Plymouth splash.** The chroot phase adds the
  `plymouth` hook right after `systemd`/`udev`, `quiet splash` to the kernel
  options, and its own `archman` theme (`assets/plymouth`): Arch's logo
  where firmware logos sit and a spinner, on black. It's a Plymouth script
  theme, so `archman.script` can size both from the screen height: the logo
  is 24.5% of it (196 px at 1280×800, the size of VirtualBox's firmware
  logo), and the images are rendered large enough for 4K and only scaled
  down. Press Esc during boot to see the
  messages. On NVIDIA the driver modules go into the initramfs too, so the
  splash has a display that early.
  The same splash covers reboot and power-off (Plymouth's own shutdown
  units). Around it, the text console shows for a moment, so it's kept
  blank: `vt.global_cursor_default=0` hides its cursor, and
  `/etc/sysctl.d/20-quiet-printk.conf` keeps kernel warnings off it for the
  whole session (`loglevel=3` only lasts through boot). GRUB's menu is
  hidden (timeout 0) and its "Loading Linux..." lines commented out; besides
  its own boot entry, a copy goes to the drive's fallback path
  (`EFI/BOOT/BOOTX64.EFI`, `--removable`), for firmware that ignores a new
  drive's entries.
- **The USB is the official ISO, patched**, not a build of our own
  (`tools/build-autoinstall-iso.sh`). Its live system gets
  `archauto.service`, which takes the first console before the root login
  does, so no login line shows; it runs only with `archauto` on the kernel's
  command line. The UEFI boot menu gets a single entry with that option and
  a quiet boot; the BIOS one is left as it is, as the installer needs UEFI.
  The live system changes size, so xorriso puts it in the new ISO; the EFI
  boot image keeps its size and is written over the old one in place, at
  the position asked of the new ISO, as xorriso can move it.
- **The AUR packages are built with the USB**, so installs don't compile
  them: those built from source, and the `-bin` ones in `AUR_PREBUILT_BIN`.
  As a regular user, since makepkg refuses root: you, in a clean chroot
  (devtools' `makechrootpkg`), or with `--build-user` that user, with plain
  makepkg, on a system that's already clean, as `makechrootpkg` doesn't work
  inside Docker. They're built by recipe, as one can make several packages
  (skwd-wall's all come from `skwd-suite-bin`), and a recipe that needs one
  built before it gets it installed first (`skwd-paper-plasma` needs
  `skwd-paper`). `-bin` recipes skip the dependency check: they compile
  nothing, and some of the suite's packages need AUR ones. One that fails is
  left out, and installs build it themselves.
- The live USB is filtered out of the drive menu, and `udevadm settle`
  runs after partitioning so the new device nodes exist before they're used.

## Annex: installed packages

Grouped as they appear in `config.sh`, which is the source of truth — this
table is a description of those lists, not a second copy of them.

### `BASE_PACKAGES` — pacstrapped onto the new root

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
detected vendor — see the design note on why it goes in at this stage.

### GPU drivers — `GPU_PACKAGES_*`, by detected vendor, pacstrapped too

| Vendor | Packages | Purpose |
|---|---|---|
| Intel | `mesa`, `lib32-mesa`, `vulkan-intel`, `lib32-vulkan-intel`, `intel-media-driver` | Graphics drivers (64- and 32-bit), Vulkan, and hardware video decode/encode |
| AMD | `mesa`, `lib32-mesa`, `vulkan-radeon`, `lib32-vulkan-radeon`, `radeontop` | The same, plus a GPU usage monitor |
| NVIDIA | `nvidia-open`, `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-settings`, `opencl-nvidia` | Open kernel modules plus the userspace driver (64- and 32-bit), config GUI, OpenCL. `nvidia-open` drives Turing (RTX 20xx) and newer only; older cards fall back to nouveau, since the proprietary package no longer exists in the repos |
| Fallback (VMs, unrecognised hardware) | `mesa`, `lib32-mesa` | Only these. Deliberately no software Vulkan: see the design note above |

Hybrid setups get every matching vendor. The 32-bit halves are what Steam
needs, and installing them first is what stops pacman pulling the NVIDIA
userspace onto an AMD or Intel machine.

### `KDE_PACKAGES` — the desktop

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

### `EXTRA_PACKAGES` — applications and fonts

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

### `GAMING_PACKAGES`, `base-devel` and `AUR_PACKAGES`

| Package | From | Purpose |
|---|---|---|
| `steam` | Official (multilib) | Installed only when a real GPU was detected, and after the 32-bit drivers, for the reason in the design notes. The install phase enables multilib |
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
