#!/bin/zsh
# Stages a busy screen inside a test machine: windows of several apps, Finder windows, two full-screen windows.
# stage.sh setup   first time: opens the apps and windows
# stage.sh again   after a press: unhides apps, unminimizes Finder, puts the two windows back into full screen
cd "${0:A:h}"
fs() {   # $1 = process name: its front window into full screen (System Events, Accessibility of the caller), then back
  # to the desktop Space by activating Calculator there (AX sees only the current Space's windows)
  timeout 10 osascript -e "tell application \"System Events\" to tell process \"$1\" to set value of attribute \"AXFullScreen\" of window 1 to true" >/dev/null 2>&1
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
