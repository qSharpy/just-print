#!/usr/bin/env bash
# Installs the release APK on a running emulator and checks that it really works there.
# Usage: android_smoke.sh update|start|open-pdf|print|report|wifi|romanian   (run from the repository's folder)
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
  # Its screens slide in and can miss a tap, so look at what is there and answer that.
  for _ in $(seq 40); do
    sleep 3
    now=$(adb shell dumpsys package $APP | grep -m1 versionName | tr -d '\r ' || true)
    if [ -n "$now" ] && [ "$now" != "versionName=0.0.1" ]; then break; fi
    seen=$(screen)
    if grep -q 'text="Allow from this source"' <<<"$seen"; then
      allowed=$(adb shell appops get $APP REQUEST_INSTALL_PACKAGES | tr -d '\r')
      echo "Android's switch: $allowed"
      if grep -q ": allow" <<<"$allowed"; then adb shell input keyevent KEYCODE_BACK; else tap 'text="Allow from this source"'; fi
    elif grep -q 'text="Settings"' <<<"$seen"; then echo "tapping Settings"; tap 'text="Settings"' || true
    elif grep -q 'text="Update"' <<<"$seen"; then echo "tapping Update"; tap 'text="Update"' || true
    elif grep -q 'content-desc="Install"' <<<"$seen"; then echo "tapping Install"; tap 'content-desc="Install"' || true
    else grep -oE '(text|content-desc)="[^"]+"' <<<"$seen" | head -4 | tr '\n' ' ' || true; echo
    fi
  done
  echo "now: $now"
  if [ "$now" = "versionName=0.0.1" ]; then
    adb shell dumpsys window | grep mCurrentFocus || true
    adb logcat -d | grep -iE "flutter|JustPrint|PackageInstaller|InstallStart" | tail -40 || true
    exit 1
  fi
  sleep 3
  screen | grep -oE '(text|content-desc)="[^"]+"' || true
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
  # The phone must not lock itself while it prints, and may again afterwards.
  awake() { adb shell dumpsys window windows | grep -q KEEP_SCREEN_ON; }
  for _ in $(seq 40); do if awake; then KEPT=1; break; fi; done
  wait_for "Collect it from"
  if [ -z "${KEPT:-}" ]; then echo "the screen was not kept on"; exit 1; fi
  sleep 1
  if awake; then echo "the screen is still kept on"; exit 1; fi
  ;;
report)
  # After "print", so the simulated printer is chosen and has printed.
  adb shell am force-stop $APP
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Ready"
  tap "Ready"
  wait_for "Send printer report"
  sleep 2
  tap "Send printer report"
  wait_for "Pages look right"
  sleep 2
  tap "Pages look right"
  sleep 1
  tap "Open on GitHub"
  for _ in $(seq 15); do
    sleep 2
    focus=$(adb shell dumpsys window | grep -m1 mCurrentFocus || true)
    if ! grep -q "$APP" <<<"$focus" && grep -q "/" <<<"$focus"; then break; fi
  done
  echo "in front now: $focus"
  if grep -q "$APP" <<<"$focus"; then exit 1; fi
  # Chrome covers the page with its welcome screen, so look at what Android was asked to open.
  adb logcat -d > phone.log
  if ! grep "START u0.*dat=https://github.com" phone.log; then
    grep -E "START u0|JustPrint" phone.log | tail -20 || true
    exit 1
  fi
  adb shell input keyevent KEYCODE_HOME
  ;;
wifi)
  # After "print", so the simulated printer is chosen. It goes away, as it does on another Wi-Fi.
  pkill -x ippeveprinter
  adb shell am force-stop $APP
  adb shell am start -W -n $APP/.MainActivity
  wait_for "Not answering"
  tap "Not answering"
  wait_for "Change Wi-Fi"
  sleep 2
  tap 'content-desc="Change Wi-Fi"'
  wait_for "AndroidWifi" # The emulator's own Wi-Fi, in the phone's list.
  adb shell dumpsys window | grep mCurrentFocus
  adb exec-out screencap -p > wifi-list.png
  adb shell input keyevent KEYCODE_BACK
  nohup ippeveprinter -r off -n localhost -p 8631 -d "$PWD/spool" -k -a tool/xerox3025.conf "Simulated Xerox" >> printer.log 2>&1 &
  wait_for "is ready" || wait_for "Ready"
  if screen | grep -q "Enter address"; then echo "the list of printers did not close"; exit 1; fi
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
