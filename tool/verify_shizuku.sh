#!/usr/bin/env bash
# End-to-end check on an emulator: start Shizuku, bind our service, prove privileged writes.
set -uo pipefail
APP=app.bangbang; SZ=moe.shizuku.privileged.api; mkdir -p shots
echo "Android $(adb shell getprop ro.build.version.release), API $(adb shell getprop ro.build.version.sdk)"
adb install -r shizuku.apk && adb install -r out/test-x86_64.apk || exit 1
adb shell pm grant $APP moe.shizuku.manager.permission.API_V23
adb shell appops set $APP MANAGE_EXTERNAL_STORAGE allow
adb shell am start -W -n $APP/.MainActivity; sleep 12
adb exec-out screencap -p > shots/1-no-shizuku.png
adb logcat -d -s BangBangShizuku:* | tail -3
lib=$(adb shell pm path $SZ | head -1 | sed 's/package://;s#/base.apk##' | tr -d '\r')
adb shell "$lib/lib/x86_64/libshizuku.so" | tail -5
ok=""; for _ in $(seq 20); do
  sleep 2; adb logcat -d -s BangBangShizuku:* | grep -q 'verified uid=2000 probe=true' && { ok=1; break; }
done
# Shizuku shows its own permission dialog when the grant above is not honoured.
if [ -z "$ok" ]; then adb exec-out screencap -p > shots/2-waiting.png; fi
adb logcat -d -s BangBangShizuku:* ShizukuService:* ShizukuUserService:* UserServiceManager:* AndroidRuntime:E > shots/shizuku.log
tail -25 shots/shizuku.log
adb shell ps -A -o USER,PID,NAME | grep -E 'bangbang|shizuku'

# Install flow: a stub package stands in for the game, then the app installs and restores a real package.
BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1); JAR=$(ls -d "$ANDROID_HOME"/platforms/android-* | sort -V | tail -1)/android.jar
GAME=com.mobile.legends; ASSETS=/sdcard/Android/data/$GAME/files/dragon2017/assets; mkdir -p stub
echo "<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\" package=\"$GAME\"><uses-sdk android:minSdkVersion=\"24\" android:targetSdkVersion=\"36\"/><application android:hasCode=\"false\" android:label=\"stub\"/></manifest>" > stub/AndroidManifest.xml
"$BT/aapt2" link -o stub/u.apk -I "$JAR" --manifest stub/AndroidManifest.xml
keytool -genkeypair -keystore stub/k -storepass stubstub -alias a -dname CN=stub -keyalg RSA -validity 9 2>/dev/null
"$BT/zipalign" -f 4 stub/u.apk stub/a.apk && "$BT/apksigner" sign --ks stub/k --ks-pass pass:stubstub stub/a.apk
adb install -r stub/a.apk; adb shell mkdir -p $ASSETS

shot() { sleep 3; adb exec-out screencap -p > "shots/$1.png"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > ui.xml; }
# Tap the first node whose text or description starts with $1.
press() {
  for _ in 1 2 3 4; do
    dump
    at=$(python3 - "$1" <<'P'
import re, sys
for n in re.findall(r'<node [^>]*>', open('ui.xml', encoding='utf-8', errors='replace').read()):
    a = dict(re.findall(r'([\w-]+)="([^"]*)"', n))
    if (a.get('content-desc') or a.get('text') or '').startswith(sys.argv[1]):
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', a['bounds'])); print((x1 + x2) // 2, (y1 + y2) // 2); break
P
)
    [ -n "$at" ] && { echo "press $1 at $at"; adb shell input tap $at; sleep 2; return 0; }
    sleep 2
  done
  echo "not found on screen: $1"; return 1
}
files() { adb shell "find $ASSETS -type f 2>/dev/null | wc -l" | tr -d '\r '; }

press Wait >/dev/null   # the emulator's own System UI sometimes hangs on first boot
adb shell am force-stop $APP; adb shell am start -W -n $APP/.MainActivity >/dev/null; sleep 8
adb shell cmd uimode night yes; shot 3-heroes-dark
press Settings; shot 5-settings-dark
press Extras; shot 6-extras-dark
adb shell cmd uimode night no; shot 7-extras-light
settle() { n=-1; for _ in $(seq 40); do sleep 3; m=$(files); [ "$m" -gt 0 ] && [ "$m" = "$n" ] && break; n=$m; done; echo "$m"; }
press Heroes; press Aamon; adb shell cmd uimode night yes; shot 4-hero-dark
press Install; installed=$(settle); shot 8-installed
echo "game files after install=$installed"; adb shell "find $ASSETS -type f | head -5"
adb shell "rm -rf $ASSETS/*"; adb shell input keyevent 4; sleep 2
press Settings; adb shell input swipe 540 1900 540 500 300; sleep 2
press "Restore and history"; press "Restore 1 active"; press "Run restore"
restored=$(settle); shot 9-restored; echo "game files after restore=$restored"

fail=0
adb shell ps -A | grep -q "$APP:service" || { echo "FAIL: user service process is not running"; fail=1; }
[ -n "$ok" ] && echo "PASS: bound as shell and wrote into Android/data" || { echo "FAIL: not verified"; fail=1; }
[ "$installed" -gt 0 ] && echo "PASS: package downloaded, checked and installed" || { echo "FAIL: nothing installed"; fail=1; }
[ "$restored" = "$installed" ] && echo "PASS: restore re-applied the active skin" || { echo "FAIL: restore gave $restored files, expected $installed"; fail=1; }
exit $fail
