#!/usr/bin/env bash
# Sets up the release key for an Android build on GitHub, from the secrets in KEYSTORE and PASSWORD.
set -euo pipefail
if [ -z "${KEYSTORE:-}" ]; then
  if [ "${GITHUB_REF_TYPE:-}" = tag ]; then echo "::error::A release needs the signing secrets."; exit 1; fi
  echo "::warning::No release key set, signing with a throwaway debug key. Updates will need an uninstall first."
  exit 0
fi
echo "$KEYSTORE" | base64 -d > android/release.jks
printf 'storeFile=release.jks\nstorePassword=%s\nkeyAlias=justprint\nkeyPassword=%s\n' "$PASSWORD" "$PASSWORD" > android/key.properties
