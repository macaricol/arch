#!/usr/bin/env bash
# Terminal output, in parts (lib/ui): sourcing this one brings them all.
# Needs SETUP_DIR and config.sh's values.

LOG_FILE=${LOG_FILE:-$SETUP_DIR/setup.log}

for _part in console text art progress steps facts run; do
  source "${BASH_SOURCE[0]%/*}/ui/$_part.sh"
done
unset _part
