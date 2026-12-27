#!/usr/bin/env bash
# Text in the installer's centred column (wrapping, centring, summaries), and
# the messages: on screen (info, warn, die) and in the log (note).

# ── Messages ───────────────────────────────────────────────────────────
# wrap TEXT WIDTH — word-wraps TEXT into the WRAPPED array, lines at most
# WIDTH characters (a single longer word gets a line of its own).
wrap() {
  # ${#} counts bytes, not characters, unless the locale is UTF-8.
  local LC_ALL=C.UTF-8 width=$2 word line=''
  local -a words
  read -ra words <<< "$1"
  WRAPPED=()
  for word in "${words[@]}"; do
    if [[ -z $line ]]; then
      line=$word
    elif (( ${#line} + 1 + ${#word} <= width )); then
      line+=" $word"
    else
      WRAPPED+=("$line")
      line=$word
    fi
  done
  WRAPPED+=("$line")
}

# balanced_wrap TEXT WIDTH — wrap's lines, but as even as they can be: as
# few lines as at WIDTH, at the narrowest width that still needs no more, so
# centred they start and end at roughly the same columns, rather than a full
# line over a short one.
balanced_wrap() {
  local lines width=$2
  wrap "$1" "$width"
  lines=${#WRAPPED[@]}
  (( lines > 1 )) || return 0
  while (( width > 1 )); do
    wrap "$1" $(( width - 1 ))
    (( ${#WRAPPED[@]} == lines )) || break
    width=$(( width - 1 ))
  done
  wrap "$1" "$width"
}

# plural N WORD — "1 minute", "3 minutes".
plural() { (( $1 == 1 )) && echo "$1 $2" || echo "$1 ${2}s"; }

# centred_message COLOUR TEXT — TEXT centred in the layout column, in
# COLOUR, wrapped into even lines.
centred_message() {
  local LC_ALL=C.UTF-8 line
  balanced_wrap "$2" $(( LAYOUT_WIDTH - 10 ))
  for line in "${WRAPPED[@]}"; do center_text "$1" "$line"; done
}

# centred_details LABEL VALUE [LABEL VALUE...] — a summary: each label, in
# the facts' grey, and its value, in white, the values in a column; the
# block centred.
centred_details() {
  local LC_ALL=C.UTF-8 i label=0 width=0 line
  for (( i = 1; i <= $#; i += 2 )); do
    line=${!i}; (( ${#line} > label )) && label=${#line}
  done
  label=$(( label + 2 ))   # two spaces before the values
  for (( i = 2; i <= $#; i += 2 )); do
    line=${!i}; (( label + ${#line} > width )) && width=$(( label + ${#line} ))
  done
  while (( $# )); do
    printf '%s%*s%s%-*s%s%s%s\n' "$MARGIN" $(( (LAYOUT_WIDTH - width) / 2 )) '' "$C_SOFT" "$label" "$1" "$C_TEXT" "$2" "$C_RESET"
    shift 2
  done
}

# info, for the screens outside the steps (on a step's, the screen shows a
# fact instead, and info only goes to the log, as note does). Warnings and
# errors also go to the log: the next step header, or the USB's failure
# screen, clears the screen.
info() {
  if (( FACTS_ON )); then log_line info "$*"; return 0; fi
  centred_message "$C_TEXT" "$*"
  echo
}
# note "Text" — only in the log: something the installer worked around by
# itself, which tells whoever is installing nothing they can act on.
note() { log_line note "$*"; }
# log_line TAG TEXT — "[TAG] TEXT" in the log; never fails (no log yet is fine).
log_line() { printf '[%s] %s\n' "$1" "$2" >> "$LOG_FILE" 2>/dev/null || true; }

# Centred, as info is, without a tag, their lines as even as they can be.
# The words to say: what happened, plainly, and what to check when there's
# something; a die's is followed by the USB's "The installation stopped".
warn() {
  centred_message "$C_WARN$C_BOLD" "$*" >&2
  echo >&2
  log_line warn "$*"
}
die() {
  centred_message "$C_ERROR$C_BOLD" "$*" >&2
  log_line error "$*"
  exit 1
}

# repeat CHAR COUNT — multibyte-safe (tr is not)
repeat() { local s; printf -v s '%*s' "$2" ''; printf '%s' "${s// /$1}"; }

# center TEXT [VISIBLE_LENGTH] — prints TEXT centred in the layout column.
# Pass the length when TEXT contains colour codes.
center() {
  local len=${2:-${#1}}
  local pad=$(( (LAYOUT_WIDTH - len) / 2 ))
  (( pad < 0 )) && pad=0
  printf '%s%*s%s\n' "$MARGIN" "$pad" '' "$1"
}
# center_text COLOUR TEXT — TEXT centred, in COLOUR: center, its length
# counted without the colour codes, in characters.
center_text() {
  local LC_ALL=C.UTF-8
  center "$1$2$C_RESET" "${#2}"
}
