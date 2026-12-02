#!/usr/bin/env bash
set -eu
if [ "$(uname -s)" != Linux ]; then
  printf '%s\n' 'Run this verifier on the selected Linux desktop host.' >&2
  exit 78
fi
if [ "$#" -ne 2 ]; then
  printf '%s\n' 'Usage: verify_desktop_host.sh <Flutter SDK root> <new evidence directory>' >&2
  exit 64
fi
suite_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
sdk_dir="$(cd -- "$1" && pwd -P)"
exec "$sdk_dir/bin/cache/dart-sdk/bin/dart" "$suite_dir/verify_desktop_host.dart" linux "$sdk_dir" "$2"
