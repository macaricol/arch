#!/usr/bin/env bash
# The AUR packages tools/build-autoinstall-iso.sh builds into the USB, so
# installs don't have to: how and why is in the README's design notes ("The
# AUR packages are built with the USB"). Uses its run and BUILD_USER, and
# lib/system.sh's prebuilt_package.

AUR_CHROOT=/var/lib/archman-build   # the clean system they're built in, kept between runs

# prebuild_aur_packages DIR — builds them into DIR. One that fails is left
# out; installs then build it themselves.
prebuild_aur_packages() {
  local dest=$1 user='' stage pkg recipe needs
  local -a wanted=()
  choose_packages_to_prebuild
  (( ${#wanted[@]} )) || return 0
  echo "==> Prebuilding AUR packages: ${wanted[*]}..."
  prepare_builder
  [[ -n $user ]] || return 0

  mkdir -p "$dest"
  stage=$(sudo -u "$user" mktemp -d)
  sudo -u "$user" mkdir "$stage/out"   # every package built lands here
  local -A built=()                    # by recipe: ok or failed
  # (The list comes in on fd 3, as the builds would swallow it from stdin.)
  while read -r -u 3 pkg recipe needs; do
    [[ -n ${built[$recipe]:-} ]] || build_recipe "$recipe" "$needs"
    keep_package "$pkg" "$recipe"
  done 3< <(aur_recipes "${wanted[@]}")
  rm -rf "$stage"
}

# Into wanted: those that compile from source, and the -bin ones in
# AUR_PREBUILT_BIN (the other -bin ones are only a download).
choose_packages_to_prebuild() {
  local pkg
  for pkg in "${AUR_PACKAGES[@]}"; do
    if [[ $pkg != *-bin ]] || [[ " ${AUR_PREBUILT_BIN[*]} " == *" $pkg "* ]]; then wanted+=("$pkg"); fi
  done
}

# Into user: who builds them, as makepkg won't as root. --build-user's, on
# this system; or you, in a clean one, made the first time. Empty when
# neither can.
prepare_builder() {
  if [[ -n $BUILD_USER ]]; then user=$BUILD_USER; return 0; fi
  if [[ -z ${SUDO_USER:-} || $SUDO_USER == root ]]; then
    echo "    skipped: run this through sudo as a regular user (makepkg won't build as root)"
    return 0
  fi
  if [[ ! -d $AUR_CHROOT/root ]]; then
    echo "    creating the clean build chroot in $AUR_CHROOT (once)..."
    mkdir -p "$AUR_CHROOT"
    run mkarchroot "$AUR_CHROOT/root" base-devel || { echo "    skipped: couldn't create the chroot"; return 0; }
  fi
  user=$SUDO_USER
}

# build_recipe RECIPE NEEDS — once each, as one can make several packages.
build_recipe() {
  local recipe=$1 dir=$stage/$1
  local -a deps=()
  built[$recipe]=failed
  find_built_dependencies "$2"
  if sudo -u "$user" git clone -q --depth 1 "https://aur.archlinux.org/$recipe.git" "$dir" \
     && build_aur_package "$user" "$dir" "$stage/out" "$recipe" "${deps[@]}"; then
    built[$recipe]=ok
  fi
}

# find_built_dependencies NEEDS — into build_recipe's deps: the packages
# built so far that it needs, by name or by what they provide.
find_built_dependencies() {
  local file
  for file in "$stage/out"/*.pkg.tar.zst; do
    [[ -f $file ]] || continue
    if bsdtar -xOf "$file" .PKGINFO | sed -nE 's/^(pkgname|provides) = ([^<>=]*).*/\2/p' \
         | grep -qxF -f <(tr ',' '\n' <<< "$1"); then
      deps+=("$file")
    fi
  done
}

# keep_package PACKAGE RECIPE — PACKAGE, of those RECIPE made, onto the USB.
keep_package() {
  local file
  if [[ ${built[$2]} == ok ]] && file=$(prebuilt_package "$stage/out" "$1"); then
    install -m644 -t "$dest" "$file"
    echo "    $1: ${file##*/}"
  else
    echo "    $1: build failed, skipped; installs will compile it"
  fi
}

# aur_recipes PACKAGE... — for each, a line: the package, the AUR recipe it
# comes from (the git repo to clone), and what that recipe depends on (its
# depends and makedepends, without versions, comma-separated; - for none).
aur_recipes() {
  python3 - "$@" <<'PY'
import json, re, sys, urllib.parse, urllib.request
query = "&".join("arg[]=" + urllib.parse.quote(n) for n in sys.argv[1:])
try:
    with urllib.request.urlopen("https://aur.archlinux.org/rpc/v5/info?" + query, timeout=30) as reply:
        info = {r["Name"]: r for r in json.load(reply)["results"]}
except Exception:
    info = {}
for name in sys.argv[1:]:
    r = info.get(name, {})
    deps = [re.split(r"[<>=]", d)[0] for d in r.get("Depends", []) + r.get("MakeDepends", [])]
    print(name, r.get("PackageBase", name), ",".join(deps) or "-")
PY
}

# build_aur_package USER RECIPE_DIR OUT_DIR RECIPE [PACKAGE_FILE...] — one
# recipe, on every core, with the package files given installed first (its
# dependencies from the AUR); a -bin one without checking dependencies.
build_aur_package() {
  local user=$1 dir=$2 out=$3 recipe=$4 file; shift 4
  local -a check=(--syncdeps) preinstall=()
  [[ $recipe == *-bin ]] && check=(--nodeps)
  if [[ -n $BUILD_USER ]]; then
    (( $# == 0 )) || run pacman -U --noconfirm --needed "$@"
    run sudo -u "$user" env -C "$dir" PKGDEST="$out" MAKEFLAGS="-j$(nproc)" makepkg "${check[@]}" --noconfirm
  else
    for file; do preinstall+=(-I "$file"); done
    (cd "$dir" && PKGDEST="$out" MAKEFLAGS="-j$(nproc)" run makechrootpkg -c -u -r "$AUR_CHROOT" "${preinstall[@]}" -- "${check[@]}")
  fi
}
