#!/bin/bash
# Convenience wrapper for DinoBanner config commands.
#
# Works whether or not you've installed the .app bundle. It looks for a binary
# in this order: installed app -> built release/debug binary -> `swift run`.
set -e

cd "$(dirname "$0")"

INSTALLED="$HOME/Applications/DinoBanner.app/Contents/MacOS/DinoBanner"
RELEASE="./.build/release/DinoBanner"
DEBUG="./.build/debug/DinoBanner"

# dino <args...> -- invoke the app binary however it's available.
dino() {
  if [ -x "$INSTALLED" ]; then
    "$INSTALLED" "$@"
  elif [ -x "$RELEASE" ]; then
    "$RELEASE" "$@"
  elif [ -x "$DEBUG" ]; then
    "$DEBUG" "$@"
  else
    # Nothing built yet -- build + run from source.
    swift run DinoBanner "$@"
  fi
}

case "${1:-help}" in
  list-screens)    dino --list-screens ;;
  identify)        dino --identify-screens ;;
  pick-position)   dino --pick-position ;;
  pick-bubble)     dino --pick-bubble ;;
  test)            dino --test ;;
  set-screen)      shift; dino --set-screen "$@" ;;
  logs)            log show --predicate 'process == "DinoBanner"' --last 10m ;;
  *)
    cat <<EOF
DinoBanner config helper.

Usage: $(basename "$0") <command>

Commands:
  list-screens        List all displays with indices/names
  identify            Flash a label on every screen for 8s
  pick-position       Drag the dino to where you want it; double-click to save
  pick-bubble         Adjust speech-bubble text rectangle; double-click to save
  set-screen <i|name> Persist screen choice (mostly informational; pick-position wins)
  test                Trigger the popup once with sample text
  logs                Show DinoBanner's log output from the last 10 minutes

Uses the installed app if present, otherwise a built ./.build binary, otherwise
\`swift run DinoBanner\`. After --pick-position the saved x/y is what's used; the
screen index is just metadata.
EOF
    ;;
esac
