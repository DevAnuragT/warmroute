#!/usr/bin/env bash
set -euo pipefail

: "${COGNITO_USER_POOL_ID:?Set the public Cognito user pool ID}"
: "${COGNITO_CLIENT_ID:?Set the public Cognito app client ID}"
: "${API_BASE_URL:?Set the API URL ending in /v1}"

flutter_version=3.41.9
flutter_sha256=cf2631dde02570733921a530f47a96abe896b5e334682d2743c29530ea88bb2e
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cache_root="$repo_root/.amplify-cache"
sdk_path="$cache_root/flutter-$flutter_version"
export PUB_CACHE="$cache_root/pub"
mkdir -p "$cache_root" "$PUB_CACHE"

if [[ ! -x "$sdk_path/bin/flutter" ]]; then
  scratch="$(mktemp -d "$cache_root/flutter-install.XXXXXX")"
  trap 'rm -rf "$scratch"' EXIT
  archive="$scratch/flutter.tar.xz"
  flutter_archive="https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_$flutter_version-stable.tar.xz"
  curl --fail --silent --show-error --location --retry 3 --output "$archive" "$flutter_archive"
  printf '%s  %s\n' "$flutter_sha256" "$archive" | sha256sum --check
  tar -xJf "$archive" -C "$scratch"
  mv "$scratch/flutter" "$sdk_path"
fi

cd "$repo_root/app"
"$sdk_path/bin/flutter" pub get --enforce-lockfile
"$sdk_path/bin/flutter" build web --release \
  --dart-define="COGNITO_USER_POOL_ID=$COGNITO_USER_POOL_ID" \
  --dart-define="COGNITO_CLIENT_ID=$COGNITO_CLIENT_ID" \
  --dart-define="API_BASE_URL=$API_BASE_URL"
