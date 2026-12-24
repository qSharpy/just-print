#!/usr/bin/env bash
# Installs the release APK on a running emulator and checks that it really works there.
# Usage: android_smoke.sh start|open-pdf|print   (run from the repository's folder)
set -euo pipefail
APP=io.github.qsharpy.just_print

screen() { # Everything readable on the screen
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/ui.xml 2>/dev/null || true
}
wait_for() {
  for _ in $(seq 30); do
    if screen | grep -qi -- "$1"; then echo "found: $1"; return 0; fi
    sleep 2
  done
  echo "not on screen: $1"; screen | grep -oE '(text|content-desc)="[^"]+"' || true
  adb logcat -d -t 300 | grep -E "flutter|AndroidRuntime|FATAL" || true
  return 1
}
tap() { # Taps the middle of the first element with this text
  local b
  b=$(screen | tr '>' '\n' | grep -i -- "$1" | grep -oE '\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]' | head -1 | tr -c '0-9\n' ' ')
  read -r x1 y1 x2 y2 <<<"$b"
  adb shell input tap $(((x1 + x2) / 2)) $(((y1 + y2) / 2))
}

case $1 in
start)
  adb install -r JustPrint.apk
  adb logcat -c
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Choose your printer"
  ;;
open-pdf)
  adb push test/fixtures/document.pdf /sdcard/Download/document.pdf
  adb shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null
  id=$(adb shell content query --uri content://media/external/file --projection _id --where "\"_display_name='document.pdf'\"" | grep -oE '_id=[0-9]+' | head -1 | cut -d= -f2)
  adb shell am start -W -a android.intent.action.VIEW -t application/pdf -d "content://media/external/file/$id" \
    --grant-read-uri-permission -n $APP/.MainActivity
  wait_for "Page 1 of 3"
  adb shell input keyevent KEYCODE_BACK
  wait_for "Choose your printer"
  ;;
print)
  # The emulator reaches the computer it runs on at 10.0.2.2.
  tap "Choose your printer"
  wait_for "Enter address"
  tap "Enter address"
  sleep 3
  adb shell input text "10.0.2.2:8631"
  adb shell input keyevent KEYCODE_ENTER
  wait_for "Ready"
  "$0" open-pdf-only
  wait_for "Print 3 pages"
  tap "Print 3 pages"
  wait_for "Printed"
  ;;
open-pdf-only)
  id=$(adb shell content query --uri content://media/external/file --projection _id --where "\"_display_name='document.pdf'\"" | grep -oE '_id=[0-9]+' | head -1 | cut -d= -f2)
  adb shell am start -W -a android.intent.action.VIEW -t application/pdf -d "content://media/external/file/$id" \
    --grant-read-uri-permission -n $APP/.MainActivity
  ;;
esac
if adb logcat -d | grep -q "FATAL EXCEPTION"; then adb logcat -d | grep -A25 "FATAL EXCEPTION"; exit 1; fi
