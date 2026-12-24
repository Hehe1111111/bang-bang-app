#!/usr/bin/env bash
# Fails when R8 removed what Shizuku needs (the original release bug).
set -euo pipefail
tmp=$(mktemp -d); unzip -qo "$1" 'classes*.dex' -d "$tmp"
dump=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)/dexdump
"$dump" -d "$tmp"/classes*.dex > "$tmp/dump.txt"
for c in 'Lapp/bangbang/shizuku/UserService;' 'Lmoe/shizuku/server/IShizukuService$Stub$Proxy;'; do
  grep -qF "Class descriptor  : '$c'" "$tmp/dump.txt" || { echo "missing class $c"; exit 1; }
done
grep -A4 -F "Class descriptor  : 'Lapp/bangbang/shizuku/UserService;'" "$tmp/dump.txt" \
  | grep -qF 'IGameFileService$Stub' || { echo 'UserService is not a binder stub'; exit 1; }
# addUserService must transact with code 12 (0x0c).
awk '/IShizukuService\$Stub\$Proxy\.addUserService:/{f=1} f{print} f&&/return /{exit}' "$tmp/dump.txt" > "$tmp/add.txt"
grep -q '#int 12' "$tmp/add.txt" && grep -q 'transact' "$tmp/add.txt" \
  || { echo 'addUserService transaction 12 is missing'; cat "$tmp/add.txt"; exit 1; }
echo "OK: UserService is an IGameFileService.Stub and addUserService transacts with code 12"
