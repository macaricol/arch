#!/usr/bin/env bash
# What the tests share: the installer's files sourced as setup.sh does, with
# its settings, and the checks. Sourced, from the repo's top directory.
set -euo pipefail

SETUP_DIR=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
LOG_FILE=$work/setup.log
export TERM=${TERM:-linux}
source config.sh
for part in ui prompt system location keyboard; do source "lib/$part.sh"; done

failures=0
# is WHAT ACTUAL EXPECTED
is() {
  if [[ $2 == "$3" ]]; then echo "ok    $1"; return 0; fi
  printf 'FAIL  %s\n        got:      %q\n        expected: %q\n' "$1" "$2" "$3"
  failures=$(( failures + 1 ))
}
# passes / fails COMMAND... — its status, in a subshell, as it may exit.
passes() { if ( "$@" ) &>/dev/null; then is "$*" 0 0; else is "$*" failed passes; fi; }
fails()  { if ( "$@" ) &>/dev/null; then is "$*" passed fails; else is "not: $*" 0 0; fi; }
finished() { (( failures == 0 )) || { echo "$failures failed" >&2; exit 1; }; }
