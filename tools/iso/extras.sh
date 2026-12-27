#!/usr/bin/env bash
# What the first Plasma session needs, fetched for the USB by
# tools/build-autoinstall-iso.sh. Uses its work directory, and
# lib/system.sh's repo_name.

# What the first Plasma session (phases/plasma-tweaks.sh) would download:
# the icon theme (ICON_THEME from ICON_THEME_REPO) and the widgets
# (PLASMOID_REPOS', as package/ directories), fetched now and carried on
# the USB, so the new system has them even with no internet at its first
# login.
# Only what's used is kept, without git's history. Any that can't be
# fetched are left out; that first session then downloads them as before.
carry_plasma_extras() {
  local dest=$1 tmp repo name
  echo "==> Fetching the first login's icon theme and widgets..."
  tmp=$work/extras   # (removed with it, should this stop halfway)
  mkdir "$tmp"
  # (The icon theme's repo is the theme itself: as ICON_THEME, without git's files.)
  if git clone -q --depth 1 "$ICON_THEME_REPO" "$tmp/icons" && [[ -f $tmp/icons/index.theme ]]; then
    rm -rf "$tmp/icons/.git"
    mkdir -p "$dest/icons"
    cp -r "$tmp/icons" "$dest/icons/$ICON_THEME"
    echo "    icons: $ICON_THEME"
  else
    echo "    icons: couldn't fetch $ICON_THEME; the first login will"
  fi
  for repo in "${PLASMOID_REPOS[@]}"; do
    name=$(repo_name "$repo")
    # The widget: the repo's package/, or the repo itself when its
    # metadata.json is at the top (only what Plasma needs of it).
    if git clone -q --depth 1 "$repo" "$tmp/$name" && [[ -d $tmp/$name/package ]]; then
      mkdir -p "$dest/plasmoids/$name"
      cp -r "$tmp/$name/package" "$dest/plasmoids/$name/"
      echo "    widget: $name"
    elif [[ -f $tmp/$name/metadata.json && -d $tmp/$name/contents ]]; then
      mkdir -p "$dest/plasmoids/$name/package"
      cp -r "$tmp/$name"/{metadata.json,contents} "$dest/plasmoids/$name/package/"
      echo "    widget: $name"
    else
      echo "    widget: couldn't fetch $name; the first login will"
    fi
  done
  rm -rf "$tmp"
}
