#!/usr/bin/env bash
# The AUR packages tools/build-autoinstall-iso.sh builds into the USB. Uses
# its run and BUILD_USER, and lib/system.sh's prebuilt_package.

# The AUR packages carried prebuilt, built here and put in the live system
# for the installer (lib/system.sh's aur_install): those that compile from
# source (all but -bin), and the -bin ones in AUR_PREBUILT_BIN (a -bin one
# is only a download, otherwise left to installs). Built as a regular user
# (makepkg won't build as root): SUDO_USER, in a clean chroot (devtools'
# makechrootpkg), kept between runs and updated each time; or, with
# --build-user, that user with plain makepkg, on this system,
# which is then the clean one (a fresh container: makechrootpkg runs its own
# container, which doesn't work inside Docker). A build that fails is
# skipped; installs then build it themselves.
#
# By recipe, as the AUR has them: one can make several packages (skwd-wall's
# all come from skwd-suite-bin), so each recipe is built once, and of what it
# makes, the packages asked for are kept. A recipe that needs a package
# built before it (skwd-paper-plasma needs skwd-paper, from that suite) gets
# it in its build first, as the official repos can't provide it. A -bin
# recipe is packaged without checking dependencies: it compiles nothing, and
# the suite's packages not asked for (skwd-lens-bin) need AUR ones.
AUR_CHROOT=/var/lib/archman-build
prebuild_aur_packages() {
  local dest=$1 user pkg recipe needs stage dir file
  local -a wanted=() deps=()
  local -A built=()
  for pkg in "${AUR_PACKAGES[@]}"; do
    if [[ $pkg != *-bin ]] || [[ " ${AUR_PREBUILT_BIN[*]} " == *" $pkg "* ]]; then wanted+=("$pkg"); fi
  done
  (( ${#wanted[@]} )) || return 0
  echo "==> Prebuilding AUR packages: ${wanted[*]}..."
  if [[ -n $BUILD_USER ]]; then
    user=$BUILD_USER
  else
    if [[ -z ${SUDO_USER:-} || $SUDO_USER == root ]]; then
      echo "    skipped: run this through sudo as a regular user (makepkg won't build as root)"
      return 0
    fi
    user=$SUDO_USER
    if [[ ! -d $AUR_CHROOT/root ]]; then
      echo "    creating the clean build chroot in $AUR_CHROOT (once)..."
      mkdir -p "$AUR_CHROOT"
      run mkarchroot "$AUR_CHROOT/root" base-devel || { echo "    skipped: couldn't create the chroot"; return 0; }
    fi
  fi
  mkdir -p "$dest"
  # Every package built lands in stage/out, the next recipes' dependencies.
  # The list comes in on fd 3: the builds have stdin (makechrootpkg's
  # systemd-nspawn passes it into the container, and would swallow the rest).
  stage=$(sudo -u "$user" mktemp -d)
  sudo -u "$user" mkdir "$stage/out"
  while read -r -u 3 pkg recipe needs; do
    if [[ -z ${built[$recipe]:-} ]]; then
      built[$recipe]=failed
      dir=$stage/$recipe
      # What it needs that a recipe before it made (by name, or provided).
      deps=()
      for file in "$stage/out"/*.pkg.tar.zst; do
        [[ -f $file ]] || continue
        if bsdtar -xOf "$file" .PKGINFO | sed -nE 's/^(pkgname|provides) = ([^<>=]*).*/\2/p' \
             | grep -qxF -f <(tr ',' '\n' <<< "$needs"); then
          deps+=("$file")
        fi
      done
      if sudo -u "$user" git clone -q --depth 1 "https://aur.archlinux.org/$recipe.git" "$dir" \
         && build_aur_package "$user" "$dir" "$stage/out" "$recipe" "${deps[@]}"; then
        built[$recipe]=ok
      fi
    fi
    if [[ ${built[$recipe]} == ok ]] && file=$(prebuilt_package "$stage/out" "$pkg"); then
      install -m644 -t "$dest" "$file"
      echo "    $pkg: ${file##*/}"
    else
      echo "    $pkg: build failed, skipped; installs will compile it"
    fi
  done 3< <(aur_recipes "${wanted[@]}")
  rm -rf "$stage"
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
