#!/usr/bin/env bash
# The Wi-Fi phase, on the USB, as root: pick a network, type its password,
# connected. usb/on-boot/archauto.sh starts it when there's no cable, from the
# copy of this installer the USB carries, as nothing can be downloaded yet.
#
# The USB's Wi-Fi is iwd: asked over D-Bus (busctl) for the networks, and
# through iwctl to connect. Every call has a time limit, so should iwd stop
# answering, the screen moves on instead of waiting forever.
#
# Functions only: archauto.sh sources this file too, for online and
# wait_online.

# connect_to_wifi — returns once the internet is reachable.
connect_to_wifi() {
  setup_console
  choose_keyboard          # first, as the Wi-Fi password is typed with it
  save_keyboard_choice     # (the installer keeps it)
  find_wifi_adapter

  local -a names=() kinds=() bars=()       # the networks found (wifi_scan)
  local network='' network_kind=''         # the one picked (choose_network)
  local connected=0
  until (( connected )); do
    if cable_connected; then return 0; fi
    look_for_networks
    choose_network
    [[ -z $network ]] || join_network
  done
}

# Sets WIFI_STATION (iwd's name for the adapter) and WIFI_DEVICE (wlan0...).
find_wifi_adapter() {
  rfkill unblock wifi 2>/dev/null || true
  read -r WIFI_STATION WIFI_DEVICE < <(wifi_station) || true
  [[ -n ${WIFI_STATION:-} ]] || die "No Wi-Fi adapter found. Plug in a network cable, then restart."
}

# Online already, by a cable plugged in meanwhile. (On a USB built
# --wifi-test a cable is there all along, and doesn't count.)
cable_connected() { (( ! ${WIFI_TEST:-0} )) && online; }

look_for_networks() {
  header "Looking for Wi-Fi networks"
  with_spinner wifi_scan "$WIFI_STATION"
}

# ── Choosing a network ──

# choose_network — into network and network_kind; network stays empty when
# none was picked, to look again.
choose_network() {
  network=''
  if (( ${#names[@]} == 0 )); then
    buttons "No Wi-Fi networks found" 0 \
      "Look again" "Move closer to your router, or check it's switched on, then look again."
    return 0
  fi

  local scan_again='── scan again ──' i
  local -a items=()
  for i in "${!names[@]}"; do items+=("$(wifi_item "${names[i]}" "${bars[i]}" "${kinds[i]}")"); done
  menu "Choose your Wi-Fi network" "${items[@]}" "$scan_again"
  for i in "${!items[@]}"; do
    if [[ ${items[i]} == "$MENU_CHOICE" ]]; then network=${names[i]} network_kind=${kinds[i]}; fi
  done
  [[ -n $network ]] || return 0   # scan again

  if [[ $network_kind != psk && $network_kind != open ]]; then
    buttons "$network can't be used here" 0 \
      "Other network" "It needs a company login (802.1X), which this installer doesn't support."
    network=''
  fi
}

# wifi_item NAME BARS KIND — a line of the list: the name, the signal as
# four dots (the console fonts have no signal bars), the security.
wifi_item() {
  local LC_ALL=C.UTF-8 name=$1 meter security   # ${#} counts characters, not bytes
  (( ${#name} <= 44 )) || name="${name:0:41}..."   # (no … in the console fonts)
  printf -v meter '%*s' "$2" ''; meter=${meter// /•}
  while (( ${#meter} < 4 )); do meter+='·'; done
  case $3 in psk) security=secured ;; open) security=open ;; *) security=enterprise ;; esac
  printf '%s%*s  %s  %s' "$name" $(( 44 - ${#name} )) '' "$meter" "$security"   # (printf pads by bytes)
}

# ── Connecting ──

# join_network — asks for the password and connects, as many times as it
# takes; sets connected. Returns without it to pick another network.
join_network() {
  while :; do
    ask_network_password || return 0   # Esc: back to the list
    header "Connecting to $network"
    SPIN_CENTRED=1
    if ! run wifi_connect "$WIFI_DEVICE" "$network"; then
      say_connecting_failed
    elif ! run wait_online; then
      say_no_internet
    else
      say_connected
      connected=1
      return 0
    fi
    (( PICKED == 0 )) || return 0      # Other network
  done
}

# Into WIFI_PASSWORD; empty for an open network. Returns 1 on Esc.
ask_network_password() {
  WIFI_PASSWORD=''
  [[ $network_kind == psk ]] || return 0
  header "Connect to $network"
  wifi_password WIFI_PASSWORD
}

say_connecting_failed() {
  local why="The network didn't answer. Try connecting again."
  [[ -z $WIFI_PASSWORD ]] || why="The password may be wrong. Type it again."
  buttons "Couldn't connect to $network" 0 \
    "Try again" "$why" \
    "Other network" "Go back to the list of Wi-Fi networks."
}

say_no_internet() {
  buttons "$network doesn't reach the internet" 1 \
    "Try again" "It connected, but the internet didn't answer. Try connecting again." \
    "Other network" "Go back to the list of Wi-Fi networks."
}

# Stays on screen until the installer's first one replaces it.
say_connected() {
  clear_spinner
  info "Connected. Getting the installer ready..."
}

# wifi_password VAR — the password field, into VAR, what's typed shown while
# Tab is held. Wi-Fi passwords are 8 to 63 characters: another length is
# refused at once, to be fixed. Returns 1 on Esc.
wifi_password() {
  local LC_ALL=C.UTF-8 __var=$1 __pw=''   # ${#} in characters
  while :; do
    FIELD_BACK=1 field __pw "Password" reveal "Hold Tab to see the password · Esc goes back to the list" "$__pw" || return 1
    (( ${#__pw} >= 8 && ${#__pw} <= 63 )) && break
    FIELD_NOTE="Wi-Fi passwords are 8 to 63 characters; this one has ${#__pw}."
  done
  printf -v "$__var" '%s' "$__pw"
}

# ── Asking iwd ──

# wifi_station — prints the first Wi-Fi adapter's D-Bus path and device name
# (wlan0...); nothing without one.
wifi_station() {
  busctl --timeout=5 --json=short call net.connman.iwd / org.freedesktop.DBus.ObjectManager GetManagedObjects 2>/dev/null \
    | python3 -c '
import json, sys
for path, ifaces in json.load(sys.stdin)["data"][0].items():
    if "net.connman.iwd.Station" in ifaces:
        print(path, ifaces["net.connman.iwd.Device"]["Name"]["data"])
        break'
}

# wifi_scan STATION — scans, then fills names, kinds (psk, open, 8021x...)
# and bars (signal, 1 to 4), strongest first. Some 15 s at most.
wifi_scan() {
  local name kind bar
  busctl --timeout=3 call net.connman.iwd "$1" net.connman.iwd.Station Scan &>/dev/null || true
  local until=$(( SECONDS + 6 ))
  while (( SECONDS < until )); do
    [[ $(busctl --timeout=1 get-property net.connman.iwd "$1" net.connman.iwd.Station Scanning 2>/dev/null) == 'b false' ]] && break
    sleep 0.2
  done
  names=() kinds=() bars=()
  while IFS=$'\t' read -r bar kind name; do
    names+=("$name") kinds+=("$kind") bars+=("$bar")
  done < <(wifi_networks "$1")
}

# wifi_networks STATION — prints a line for each network of the last scan:
# its bars, kind and name, tabs between.
wifi_networks() {
  python3 - "$1" <<'PY'
import json, subprocess, sys
def busctl(*args):
    out = subprocess.run(["busctl", "--timeout=3", "--json=short", "call", "net.connman.iwd", *args],
                         capture_output=True, text=True, check=True, timeout=5).stdout
    return json.loads(out)["data"][0]
try:
    objects = busctl("/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects")
    ordered = busctl(sys.argv[1], "net.connman.iwd.Station", "GetOrderedNetworks")
except Exception:      # iwd not answering, or no networks yet: an empty list
    sys.exit(0)
for path, signal in ordered:              # strongest first; signal in 100 * dBm
    net = objects.get(path, {}).get("net.connman.iwd.Network")
    if not net:
        continue
    dbm = signal / 100
    bars = 4 if dbm >= -60 else 3 if dbm >= -67 else 2 if dbm >= -75 else 1
    name = net["Name"]["data"].replace("\t", " ").replace("\n", " ")
    print(f'{bars}\t{net["Type"]["data"]}\t{name}')
PY
}

# wifi_connect DEVICE NAME — with the password in WIFI_PASSWORD: a variable,
# as run writes its command line into the log. Fails on a wrong password.
wifi_connect() {
  local -a args=()
  [[ -z $WIFI_PASSWORD ]] || args=(--passphrase "$WIFI_PASSWORD")
  timeout 45 iwctl "${args[@]}" station "$1" connect "$2" < /dev/null
}

# ── Online? ── (archauto.sh's too)

# Whether GitHub answers, where the installer comes from. Another site could
# answer sooner, over IPv6, which GitHub doesn't have.
online() { curl -sfI --max-time 3 -o /dev/null https://github.com; }

# wait_online [SECONDS] — waits up to SECONDS (20) for it.
wait_online() {
  local until=$(( SECONDS + ${1:-20} ))
  until online; do
    (( SECONDS < until )) || return 1
    sleep 1
  done
}
