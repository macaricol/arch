#!/usr/bin/env bash
# The functions that only work something out, and the tables they use:
# checked as they are, without a screen.
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit
source test/lib.sh
source phases/install.sh
source phases/wifi.sh

# ── Names, paths ──
is "partition of sda" "$(partition_path /dev/sda 1)" /dev/sda1
is "partition of nvme0n1" "$(partition_path /dev/nvme0n1 3)" /dev/nvme0n1p3
is "repo_name with .git" "$(repo_name https://x.org/a/kvitals.git)" kvitals
is "repo_name without" "$(repo_name https://x.org/a/kvitals)" kvitals
passes valid_hostname my-pc1; fails valid_hostname My-PC; fails valid_hostname pc-; fails valid_hostname ''
passes valid_username _joe; fails valid_username 1joe; fails valid_username 'jo e'

# ── Prebuilt packages: the debug one never taken, nor a longer name's ──
mkdir "$work/packages"
touch "$work/packages/"{paru-debug-2-1-x86_64,paru-2-1-x86_64,skwd-paper-bin-1-1-x86_64}.pkg.tar.zst
is "prebuilt_package" "$(prebuilt_package "$work/packages" paru)" "$work/packages/paru-2-1-x86_64.pkg.tar.zst"
fails prebuilt_package "$work/packages" skwd-paper
is "aur_weight, prebuilt" "$(aur_weight "$work/packages" paru)" 3
is "aur_weight, download" "$(aur_weight "$work/packages" zen-browser-bin)" 15

# ── The steps' weights: every step line has one step_weights can read, but
# for the AUR step, whose weight is worked out ──
for file in phases/install.sh phases/desktop.sh; do
  is "$file's weights add up" "$(step_weights $file)" \
    "$(grep -oE '^ +step "[^"]*" +[0-9]+' $file | awk '{ sum += $NF } END { print sum }')"
done

# ── What a location leads to ──
place() { GEO_COUNTRY=$1 GEO_TIMEZONE=$2 TIMEZONE=auto TIME_LOCALE=auto; resolve_timezone; }
place PT Europe/Lisbon; is "timezone found" "$TIMEZONE" Europe/Lisbon
place PT Europe/Nowhere; is "timezone unknown" "$TIMEZONE" UTC
place '' ''; resolve_time_locale; is "dates without a country" "$TIME_LOCALE" "$LOCALE"
if [[ -r /usr/share/i18n/SUPPORTED ]]; then
  for pair in PT:pt_PT BR:pt_BR IN:en_IN CH:de_CH GB:en_GB; do
    place "${pair%:*}" ''; resolve_time_locale; is "dates in ${pair%:*}" "${TIME_LOCALE%.UTF-8}" "${pair#*:}"
  done
fi

# ── Keyboards: every country's layout is in the list, and each has a keymap ──
labels=$(printf '%s\n' "${KEYBOARD_LAYOUTS[@]%%|*}")
for country in "${!COUNTRY_KEYBOARD[@]}"; do
  grep -qxF "${COUNTRY_KEYBOARD[$country]}" <<< "$labels" || is "keyboard of $country" "${COUNTRY_KEYBOARD[$country]}" "one in the list"
done
for entry in "${KEYBOARD_LAYOUTS[@]}"; do
  [[ $entry =~ ^[^\|]+\|[^\|]+\|[^\|]+\|[^\|]*$ ]] || is "keyboard line" "$entry" "label|keymap|layout|variant"
done

# ── Wrapping: no line over the width, no word lost ──
load_facts
(( ${#FACTS[@]} > 10 )) || is "facts" "${#FACTS[@]}" "more than 10"
for fact in "${FACTS[@]}"; do
  balanced_wrap "$fact" $(( LAYOUT_WIDTH - 10 ))
  [[ ${WRAPPED[*]} == "$fact" ]] || is "wrap keeps the words" "${WRAPPED[*]}" "$fact"
  (( ${#WRAPPED[@]} <= FACT_LINES )) || is "fact's lines" "${#WRAPPED[@]}: $fact" "at most $FACT_LINES"
done

# ── The bar's measure, from pacman's and git's output ──
RUN_KIND=pacman RUN_CACHE_START=0
cache_bytes() { echo $(( 5 * 1048576 )); }
printf 'Packages (4) a b c d\n\nTotal Download Size:   10.00 MiB\n' > "$work/out"
measured_progress "$work/out"; is "half downloaded" "$MEASURED" 275
echo 'checking keyring...' >> "$work/out"; measured_progress "$work/out"; is "checking" "$MEASURED" 575
printf 'installing a...\ninstalling b...\n' >> "$work/out"; measured_progress "$work/out"; is "half installed" "$MEASURED" 825
RUN_KIND=git; printf 'Receiving objects:  10%%\rReceiving objects:  50%% (1/2)' > "$work/out"
measured_progress "$work/out"; is "half cloned" "$MEASURED" 475

# ── Wi-Fi networks for NetworkManager ──
iwd=$work/iwd; mkdir "$iwd"
printf '[Security]\nPreSharedKey=abc\nPassphrase=pass word\\\\1\n' > "$iwd/Home Net.psk"
nm_connection "$iwd/Home Net.psk"
is "plain name" "$(grep -E '^(id|ssid|psk|key-mgmt)=' <<< "$NM_CONNECTION")" \
  $'id=Home Net\nssid=Home Net\nkey-mgmt=wpa-psk\npsk=pass word\\\\1'
: > "$iwd/=436166c3a9.open"   # Café
nm_connection "$iwd/=436166c3a9.open"
is "name in hex" "$NM_NAME" Café
is "its bytes" "$(grep ^ssid= <<< "$NM_CONNECTION")" 'ssid=67;97;102;195;169;'
is "open: no security" "$(grep -c wifi-security <<< "$NM_CONNECTION")" 0
: > "$iwd/=610a5b785d.open"   # a, a line break, [x]
nm_connection "$iwd/=610a5b785d.open"
is "a line break in a name adds no line" "$(grep -c '^\[x\]' <<< "$NM_CONNECTION")" 0
: > "$iwd/nokey.psk"; fails nm_connection "$iwd/nokey.psk"
: > "$iwd/=4g.open"; fails nm_connection "$iwd/=4g.open"

# ── The files the settings name ──
passes test -f "assets/wallpapers/${WALLPAPER##*/}"
passes test -f "assets/icons/$ICON_THEME_APPLIED/index.theme"
passes test -f "assets/sddm/$SDDM_THEME/Main.qml"
is "colours in the palette" "${#CONSOLE_PALETTE[@]}" 16

finished
