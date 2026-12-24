#!/usr/bin/env bash
# Installs the release APK on a running emulator and checks that it really works there.
# Usage: android_smoke.sh update|start|open-pdf|print|romanian   (run from the repository's folder)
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
  adb logcat -d | grep -E "flutter|FATAL|JustPrint|SecurityException" | tail -40 || true
  return 1
}
tap() { # Taps the middle of the first element with this text
  local b
  b=$(screen | tr '>' '\n' | grep -i -- "$1" | grep -oE '\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]' | head -1 | tr -c '0-9\n' ' ')
  read -r x1 y1 x2 y2 <<<"$b"
  adb shell input tap $(((x1 + x2) / 2)) $(((y1 + y2) / 2))
}

case $1 in
update)
  # OldJustPrint.apk calls itself 0.0.1, so it finds the newest real release on GitHub and installs it.
  adb install -r OldJustPrint.apk
  adb shell dumpsys package $APP | grep -m1 versionName
  adb logcat -c
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Choose your printer"
  wait_for 'content-desc="Update"'
  tap 'content-desc="Update"'
  wait_for "is out"
  wait_for "Later"
  # The sheet covers the first Update button, so the last one is the one to tap.
  b=$(screen | tr '>' '\n' | grep 'content-desc="Update"' | tail -1 | grep -oE '\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]' | tr -c '0-9\n' ' ')
  read -r x1 y1 x2 y2 <<<"$b"
  adb shell input tap $(((x1 + x2) / 2)) $(((y1 + y2) / 2))
  # Android first wants this app to be allowed to install others, then asks about the update itself.
  wait_for 'text="Settings"'
  tap 'text="Settings"'
  wait_for "Allow from this source"
  tap "Allow from this source"
  sleep 2
  adb shell input keyevent KEYCODE_BACK
  wait_for 'text="Update"'
  tap 'text="Update"'
  for _ in $(seq 30); do
    now=$(adb shell dumpsys package $APP | grep -m1 versionName | tr -d '\r ')
    if [ "$now" != "versionName=0.0.1" ] && [ -n "$now" ]; then echo "updated: $now"; break; fi
    sleep 2
  done
  [ "$now" != "versionName=0.0.1" ]
  adb exec-out screencap -p > after-update.png
  adb uninstall $APP
  ;;
start)
  adb install -r JustPrint.apk
  adb logcat -c
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Choose your printer"
  ;;
open-pdf)
  # From the phone's own file manager, which hands over the file the way real apps do.
  adb push test/fixtures/document.pdf /sdcard/Download/document.pdf
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/document.pdf >/dev/null
  adb shell am start -W -a android.intent.action.VIEW_DOWNLOADS
  wait_for "document.pdf"
  tap 'text="document.pdf"'
  sleep 4
  # Android's "Open with" sheet comes in two shapes and ignores taps while it slides in.
  for _ in 1 2 3 4; do
    screen | grep -q "Just once" || break
    tap 'text="[^"]*Just Print"'; sleep 2
    if screen | grep -q "Just once"; then tap "Just once"; sleep 3; fi
  done
  wait_for "Page 1 of 3"
  adb shell input keyevent KEYCODE_BACK
  sleep 2
  ;;
print)
  # Leave nothing of the last step behind: its file manager looks just like the app's file chooser.
  adb shell am force-stop $(adb shell pm list packages documentsui | head -1 | tr -d '\r' | cut -d: -f2)
  adb shell am force-stop $APP
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Choose your printer"
  tap "Choose your printer"
  wait_for "Enter address"
  tap "Enter address"
  sleep 3
  # The emulator reaches the computer it runs on at 10.0.2.2.
  adb shell input text "10.0.2.2:8631"
  adb shell input keyevent KEYCODE_ENTER
  wait_for "Ready"
  tap '"Files"'
  sleep 5
  adb shell dumpsys activity activities | grep -E "topResumedActivity|ACTION|act=" | head -5
  wait_for "document.pdf"
  tap 'text="document.pdf"'
  sleep 2
  if screen | grep -qE 'text="(Select|Open|SELECT|OPEN)"'; then tap 'text="\(Select\|Open\)"'; fi
  wait_for "Print 3 pages"
  tap "Print 3 pages"
  wait_for "Collect it from"
  ;;
romanian)
  # The language Android's settings give to this app alone.
  adb shell cmd locale set-app-locales $APP --user 0 --locales ro-RO
  adb shell am force-stop $APP
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Fișiere"
  ;;
esac
if adb logcat -d | grep -q "FATAL EXCEPTION"; then adb logcat -d | grep -A25 "FATAL EXCEPTION"; exit 1; fi
