#!/usr/bin/env bash
# The Linux facts shown while the steps run.

# ── Linux facts ────────────────────────────────────────────────────────
# While the steps run, the screen under the title shows Pac-Man chomping
# (run's spinner, on the line right under it) and, under that, a Linux fact
# (assets/linux-facts.txt), not the steps' info lines; their warnings and
# errors still show, below the fact, and go with their step's screen. The
# facts keep their own time: each stays up for as long as it takes to read
# (4 s, and about 15 characters a second), whatever the steps do, carrying
# on across their screens and into the later phases (screen_env). The
# file's first, Linux's birth, always comes first; then the others in a
# random order, without repeats until all have been shown: from a random
# one, every FACT_STRIDE'th, a stride with no factor in common with how
# many there are.
FACTS_ON=${FACTS_ON:-0}         # the current screen is a step's, with the facts
FACT_INDEX=${FACT_INDEX:--1}    # the one shown; -1: none yet
FACT_STRIDE=${FACT_STRIDE:-1}
FACT_SINCE=${FACT_SINCE:-0}     # µs, when it went up
FACT_LINES=4                    # the most a fact takes, wrapped
FACTS=()
# The rows under the bar (BAR_ROW): a blank, the title, the spinner, a
# blank, the fact, a blank, then the warnings.
TITLE_ROW_OFFSET=2 SPIN_ROW_OFFSET=3 FACT_ROW_OFFSET=5
WARN_ROW_OFFSET=$(( FACT_ROW_OFFSET + FACT_LINES + 1 ))

# facts_start — a step's screen has been drawn: the fact on it (the same one
# as before, unless its time is up), and the cursor under it, for the
# step's warnings. Not on a screen too short for it all, nor without the
# logo's layout (BAR_ROW), nor without the facts file.
facts_start() {
  (( BAR_ROW > 0 && BAR_ROW + WARN_ROW_OFFSET + 3 <= ROWS )) || return 0
  load_facts
  (( ${#FACTS[@]} )) || return 0
  FACTS_ON=1
  facts_tick draw
  printf '\e[%d;1H' $(( BAR_ROW + WARN_ROW_OFFSET ))
}

load_facts() {
  (( ${#FACTS[@]} )) || mapfile -t FACTS < <(grep -v '^[[:space:]]*\(#\|$\)' "$SETUP_DIR/assets/linux-facts.txt" 2>/dev/null)
}

# facts_tick [draw] — the next fact, once the one shown has had its time
# (run's spinner asks 5 times a second), or the same one again with draw.
facts_tick() {
  (( FACTS_ON )) || return 0
  load_facts   # in a later phase, carrying on the facts of the one that started it
  local LC_ALL=C.UTF-8 n=${#FACTS[@]} now=${EPOCHREALTIME//[!0-9]/} draw=${1:-}
  (( n )) || return 0
  # The others: m of them, from 1.
  local m=$(( n - 1 ))
  if (( FACT_INDEX < 0 || FACT_INDEX >= n )); then
    FACT_INDEX=0 FACT_STRIDE=1 FACT_SINCE=$now draw=1
    # The strides that visit all m before repeating: those sharing no factor
    # with m (their greatest common divisor, by Euclid, is 1).
    local -a strides=() ; local s a b t
    for (( s = 1; s < m; s++ )); do
      a=$s b=$m; while (( b )); do t=$(( a % b )) a=$b b=$t; done
      (( a == 1 )) && strides+=("$s")
    done
    (( ${#strides[@]} )) && FACT_STRIDE=${strides[RANDOM % ${#strides[@]}]}
  elif (( m > 0 && now - FACT_SINCE >= 4000000 + 1000000 * ${#FACTS[FACT_INDEX]} / 15 )); then
    if (( FACT_INDEX == 0 )); then
      FACT_INDEX=$(( 1 + RANDOM % m ))
    else
      FACT_INDEX=$(( 1 + (FACT_INDEX - 1 + FACT_STRIDE) % m ))
    fi
    FACT_SINCE=$now draw=1
  fi
  [[ -n $draw ]] || return 0
  balanced_wrap "${FACTS[FACT_INDEX]}" $(( LAYOUT_WIDTH - 10 ))
  local out=$'\e7' row=$(( BAR_ROW + FACT_ROW_OFFSET )) i line
  for (( i = 0; i < FACT_LINES; i++ )); do
    out+=$'\e['"$(( row + i ))"$';1H\e[2K'
    (( i < ${#WRAPPED[@]} )) || continue
    line=${WRAPPED[i]}
    printf -v line '%s%*s%s%s%s' "$MARGIN" $(( (LAYOUT_WIDTH - ${#line}) / 2 )) '' "$C_SOFT" "$line" "$C_RESET"
    out+=$line
  done
  printf '%s\e8' "$out"
}
