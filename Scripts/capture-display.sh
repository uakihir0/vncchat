#!/bin/sh
# Serves screenshot requests from ScreenshotTests for multi-display simulators.
#   Scripts/capture-display.sh <simulator-udid> <display> <directory>
UDID="$1"; DISPLAY_ID="$2"; DIR="$3"
mkdir -p "$DIR"
while true; do
  for request in "$DIR"/*.request; do
    [ -e "$request" ] || continue
    image="${request%.request}.png"
    sleep 0.6
    xcrun simctl io "$UDID" screenshot --display="$DISPLAY_ID" "$image" >/dev/null 2>&1
    rm -f "$request"
  done
  sleep 0.2
done
