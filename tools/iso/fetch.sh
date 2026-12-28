#!/usr/bin/env bash
# The official Arch ISO for tools/build-autoinstall-iso.sh: downloaded and
# verified, or one already here. download_iso and ask_for_iso set IN_ISO.

# Prints "<filename> <sha256>" for the current release. sha256sums.txt lists
# the image twice — under its dated name and under the undated alias — so take
# the dated one: the file left on disk then says which release it is.
latest_iso_info() {
  local sums
  sums=$(curl -fsSL --max-time 60 "$ISO_MIRROR/sha256sums.txt") \
    || { echo "Couldn't fetch $ISO_MIRROR/sha256sums.txt" >&2; exit 1; }
  awk '$2 ~ /^archlinux-[0-9].*x86_64\.iso$/ {print $2, $1; exit}' <<<"$sums"
}

sha_ok() { [[ $(sha256sum "$1" | awk '{print $1}') == "$2" ]]; }

# The ISO is signed by an Arch release engineer whose key ships in the pacman
# keyring, so this works out of the box on Arch. It matters: the checksum file
# comes from the same mirror as the image, so on its own it only proves the
# download wasn't corrupted, not that the mirror was honest. A bad signature is
# fatal; a missing key or tool is only a warning, so the script still runs on
# non-Arch hosts.
verify_signature() {
  local iso=$1 out
  command -v pacman-key &>/dev/null \
    || { echo "    !! pacman-key not available — cannot verify authenticity" >&2; return; }
  curl -fsL --max-time 60 -o "$work/iso.sig" "$ISO_MIRROR/$iso.sig" \
    || { echo "    !! no detached signature published — cannot verify authenticity" >&2; return; }
  echo "==> Verifying GPG signature..."
  if out=$(pacman-key --verify "$work/iso.sig" "$iso" 2>&1); then
    echo "    $(awk -F'"' '/Good signature from/{print "good signature: " $2; exit}' <<<"$out")"
  elif grep -q 'No public key' <<<"$out"; then
    echo "    !! signing key missing from the pacman keyring — cannot verify" >&2
    echo "       fix with: pacman -Sy archlinux-keyring" >&2
  else
    echo "GPG verification FAILED for $iso:" >&2; echo "$out" >&2; exit 1
  fi
}

# Downloads $1 from the mirror, discarding whatever was there before.
refetch() {
  rm -f "$1"
  curl -fL --progress-bar -o "$1" "$ISO_MIRROR/$1" \
    || { echo "Download failed" >&2; exit 1; }
}

# Sets IN_ISO to a verified copy of the latest official ISO, downloading it
# into the current directory unless a good one is already sitting there.
download_iso() {
  echo "==> Looking up the latest official ISO..."
  local name sum
  read -r name sum < <(latest_iso_info) || true
  [[ -n ${name:-} && -n ${sum:-} ]] \
    || { echo "Couldn't parse an ISO name out of sha256sums.txt" >&2; exit 1; }
  echo "    latest release: $name"

  if [[ -f $name ]] && sha_ok "$name" "$sum"; then
    echo "    already here and verified — not downloading it again"
  else
    [[ -e $name ]] && echo "    local copy is stale or incomplete — resuming" || true
    echo "==> Downloading $name..."
    # -C - continues an interrupted earlier run. Not every mirror serves byte
    # ranges, though, so fall back to a clean fetch rather than leaving the
    # stale stub in place to fail again on every future run.
    curl -fL --progress-bar -C - -o "$name" "$ISO_MIRROR/$name" \
      || { echo "    resume failed — starting over"; refetch "$name"; }
    echo "==> Verifying SHA-256..."
    if ! sha_ok "$name" "$sum"; then
      # A leftover file of the right size but the wrong content makes -C - a
      # no-op, so resuming can never repair it. Throw it away and start clean,
      # otherwise every future run repeats this same failure.
      echo "    checksum mismatch — discarding and downloading afresh"
      refetch "$name"
      sha_ok "$name" "$sum" \
        || { echo "SHA-256 mismatch on $name — refusing to use it" >&2; exit 1; }
    fi
  fi
  verify_signature "$name"
  # We run as root, so without this the user is left with a root-owned 1.6G
  # file they can't delete without sudo.
  if [[ -n ${SUDO_UID:-} ]]; then chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$name"; fi
  IN_ISO=$name
}

ask_for_iso() {
  local reply path home
  echo "No input ISO given."
  echo
  echo "  1) Download the latest official Arch ISO"
  echo "  2) Use an ISO already on this machine"
  echo
  while :; do
    read -rp "Choice [1]: " reply
    case ${reply:-1} in
      1) download_iso; return ;;
      2)
        # -e for tab completion. Under sudo, ~ is root's home, which is not
        # where the user's downloads are — expand it against their account.
        read -rep "Path to the ISO: " path
        home=${SUDO_USER:+$(getent passwd "$SUDO_USER" | cut -d: -f6)}
        path=${path/#\~/${home:-$HOME}}
        [[ -f $path ]] || { echo "No such file: $path" >&2; continue; }
        IN_ISO=$path; return ;;
      *) echo "Enter 1 or 2." ;;
    esac
  done
}
