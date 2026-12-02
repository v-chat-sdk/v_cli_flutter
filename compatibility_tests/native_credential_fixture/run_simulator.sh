#!/bin/bash
set -euo pipefail
if [[ $# -ne 2 || ! "$1" =~ ^[0-9A-Fa-f-]{36}$ || -e "$2" ]]; then
  printf 'Usage: run_simulator.sh <booted simulator UUID> <new evidence directory>\n' >&2
  exit 64
fi
device=$1
out=$2
if ! xcrun simctl list devices booted | grep -Fq "($device) (Booted)"; then
  printf 'BLOCKED: select an already booted iOS simulator.\n' >&2
  exit 78
fi
source_dir=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -m 700 -p -- "$out"
out=$(cd -- "$out" && pwd)
nonce=$(uuidgen)
bundle_id="com.example.vf.synthetic.$nonce"
if ! xcodebuild -project "$source_dir/FenceFixture.xcodeproj" -target FenceFixture \
    -configuration Debug -sdk iphonesimulator \
    PRODUCT_BUNDLE_IDENTIFIER="$bundle_id" CONFIGURATION_BUILD_DIR="$out/product" \
    OBJROOT="$out/objects" SYMROOT="$out/products" > "$out/xcodebuild.log" 2>&1; then
  printf 'Fixture build failed. Review xcodebuild.log.\n' >&2
  exit 1
fi
app="$out/product/FenceFixture.app"
simulated_entitlements="$out/objects/FenceFixture.build/Debug-iphonesimulator/FenceFixture.build/FenceFixture.app-Simulated.xcent"
group=$(python3 - "$simulated_entitlements" "$bundle_id" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as file:
    entitlements = plistlib.load(file)
bundle = sys.argv[2]
app_id = entitlements.get("application-identifier", "")
groups = entitlements.get("keychain-access-groups")
assert app_id.endswith("." + bundle) and groups == [app_id + ".probe"]
print(groups[0])
PY
)
xcrun simctl install "$device" "$app"
data=$(xcrun simctl get_app_container "$device" "$bundle_id" data)
for phase in seed retire reopen; do
  xcrun simctl launch "$device" "$bundle_id" "$phase" "$nonce" "$group" >> "$out/launch.log"
  receipt="$data/Documents/status-$nonce-$phase.json"
  for ((attempt=0; attempt<60; attempt++)); do
    if [[ -s "$receipt" ]]; then break; fi
    sleep 0.2
  done
  xcrun simctl terminate "$device" "$bundle_id"
  if [[ ! -s "$receipt" ]]; then
    printf 'Fixture did not write a result for %s.\n' "$phase" >&2
    exit 1
  fi
  cp "$receipt" "$out/$phase.json"
  if [[ "$phase" == seed ]] && grep -q -- '-34018' "$out/seed.json"; then
    printf 'BLOCKED: Keychain refused the fixture entitlement.\n' >&2
    exit 78
  fi
done
python3 "$source_dir/verify_status.py" "$out"
