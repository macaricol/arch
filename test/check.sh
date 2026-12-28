#!/usr/bin/env bash
# Every check that needs no VM and no root, in a few seconds: run it before
# pushing. GitHub runs it on every push (.github/workflows/check.yml).
#
#   test/check.sh
#
# The scripts' syntax, shellcheck (if it's installed), the functions
# (test/unit.sh), the screens (test/screens.py), and the first login's
# panels (test/test-plasma-layout.sh, if Qt's qml tool is). What's left for
# a VM: the USB itself, and an install.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit

status=0
part() {
  local name=$1 out; shift
  if out=$("$@" 2>&1); then echo "ok    $name"; return; fi
  printf 'FAIL  %s\n%s\n' "$name" "$(grep -v '^ok ' <<< "$out")"
  status=1
}

mapfile -t scripts < <(git ls-files --cached --others --exclude-standard '*.sh')
syntax() { local f bad=0; for f in "${scripts[@]}"; do [[ ! -f $f ]] || bash -n "$f" || bad=1; done; return "$bad"; }
# Left out: what comes from sourced files (1090, 1091, 2034, 2154).
lint() { shellcheck -s bash -S warning -e SC1090,SC1091,SC2034,SC2154 "${scripts[@]}"; }
layout() {
  local out; out=$(test/test-plasma-layout.sh) || return 1
  echo "$out"
  [[ $out != *ERROR* && $(grep -c '^panel ' <<< "$out") == 3 ]]
}

part "syntax" syntax
if command -v shellcheck &>/dev/null; then part "shellcheck" lint; else echo "skip  shellcheck (sudo pacman -S shellcheck)"; fi
part "functions" test/unit.sh
part "screens" test/screens.py
if [[ -x /usr/lib/qt6/bin/qml ]]; then part "first login's panels" layout; else echo "skip  first login's panels (qt6-declarative)"; fi
exit "$status"
