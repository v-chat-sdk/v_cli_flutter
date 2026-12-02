#!/bin/bash
set -euo pipefail
if [[ $# -ne 3 || ! -d "$2" || -e "$3" ]]; then
  printf 'Usage: run_device.sh <paired-device-id> <development-signed FenceFixture.app> <new evidence directory>\n' >&2
  exit 64
fi
device=$1
app=$2
out=$3
source_dir=$(cd -- "$(dirname -- "$0")" && pwd)
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
if [[ "$bundle" != com.example.vf.synthetic.* || ! -f "$app/embedded.mobileprovision" ]]; then
  printf 'BLOCKED: supply the development-signed synthetic fixture.\n' >&2
  exit 78
fi
codesign --verify --strict "$app"
group=$(codesign -d --entitlements - "$app" 2>/dev/null | python3 -c '
import plistlib, sys
entitlements = plistlib.load(sys.stdin.buffer)
app_id = entitlements.get("application-identifier", "")
groups = entitlements.get("keychain-access-groups")
assert app_id.endswith("." + sys.argv[1]) and groups == [app_id + ".probe"]
print(groups[0])
' "$bundle")
umask 077
mkdir -p -- "$out"
out=$(cd -- "$out" && pwd)
nonce=$(uuidgen)
if ! xcrun devicectl device install app --device "$device" "$app" > "$out/install.log" 2>&1; then
  printf 'BLOCKED: the selected phone did not accept the signed fixture. See install.log.\n' >&2
  exit 78
fi
for phase in seed retire reopen; do
  if ! xcrun devicectl device process launch --device "$device" --terminate-existing \
      --json-output "$out/$phase.launch.json" "$bundle" "$phase" "$nonce" "$group" \
      > "$out/$phase.launch.log" 2>&1; then
    printf 'BLOCKED: the fixture could not run on the selected device. See the launch log.\n' >&2
    exit 78
  fi
  pid=$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["result"]["process"]["processIdentifier"]))' "$out/$phase.launch.json")
  for ((attempt=0; attempt<20; attempt++)); do
    if xcrun devicectl device copy from --device "$device" --timeout 5 \
        --domain-type appDataContainer --domain-identifier "$bundle" \
        --source "Documents/status-$nonce-$phase.json" --destination "$out/$phase.json" \
        >> "$out/$phase.copy.log" 2>&1; then
      break
    fi
    sleep 0.25
  done
  xcrun devicectl device process terminate --device "$device" --pid "$pid" --kill \
    > "$out/$phase.terminate.log" 2>&1
  if [[ ! -s "$out/$phase.json" ]]; then
    printf 'Fixture did not write a result for %s.\n' "$phase" >&2
    exit 1
  fi
done
python3 "$source_dir/verify_status.py" "$out"
