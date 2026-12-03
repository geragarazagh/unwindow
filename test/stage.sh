#!/bin/zsh
# Stages a busy screen inside a test machine: windows of several apps, Finder windows, two full-screen windows.
# stage.sh setup   first time: opens the apps and windows
# stage.sh again   after a press: unhides apps, unminimizes Finder, puts the two windows back into full screen
cd "${0:A:h}"
# macOS 13 machines have no coreutils timeout
whence timeout >/dev/null || timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }
fs() {   # $1 = app name: its first window into full screen (probe fs, Accessibility of the caller), then back
  # to the desktop Space by activating Calculator there (AX sees only the current Space's windows)
  timeout 10 ./probe fs "$1" >/dev/null
  sleep 2.2; open -a Calculator; sleep 1.5
}
if [ "$1" = setup ]; then
  for d in ~/Documents ~/Downloads /Applications ~; do open "$d"; sleep 0.4; done
  open -a TextEdit; sleep 1
  osascript -e 'tell application "TextEdit" to repeat 3 times' -e 'make new document' -e 'end repeat' >/dev/null
  open -a Calculator; open -a Safari; open -a "System Settings"; open -a "Script Editor"
  sleep 4
  sleep 1
  fs TextEdit; fs Safari
else
  ./probe unhide
  osascript -e 'tell application "Finder" to set collapsed of every window to false' >/dev/null 2>&1
  sleep 1.2
  fs TextEdit; fs Safari
fi
./probe count
