#!/bin/sh
# Serves window screenshot requests from the Mac app's debug screenshot tour.
# No input is simulated: the app navigates itself and this only runs `screencapture -l`.
#   Scripts/capture-mac-windows.sh <prefix>   (then launch the app with -ScreenshotTour YES -ScreenshotPrefix <prefix>)
# Requests and images live in the sandboxed app's temporary directory.
PREFIX="$1"
DIR="$HOME/Library/Containers/io.github.uakihir0.vncchat/Data/tmp/ScreenshotTour"
mkdir -p "$DIR"
# A marker left by an earlier tour would end this run immediately.
rm -f "${DIR:?}/${PREFIX:?}.done"
while [ ! -e "$DIR/$PREFIX.done" ]; do
  for request in "$DIR"/"$PREFIX"-*.request; do
    [ -e "$request" ] || continue
    window=$(cat "$request")
    sleep 0.4
    screencapture -x -o -l"$window" "${request%.request}.png"
    rm -f "$request"
  done
  sleep 0.2
done
