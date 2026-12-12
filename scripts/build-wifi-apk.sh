#!/usr/bin/env bash
set -euo pipefail
umask 077

root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/dist/home-glance-wifi.apk"}
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-"${HOME}/Library/Android/sdk"}}
java_bin=${JAVA_HOME:+$JAVA_HOME/bin/}
tools="$sdk/build-tools/36.0.0"
platform="$sdk/platforms/android-35/android.jar"
if [ ! -r "$platform" ] || [ ! -x "$tools/apksigner" ]; then
  echo 'Install SDK Platform 35 and Build-Tools 36.0.0, then set ANDROID_HOME.' >&2
  exit 1
fi

build=$(mktemp -d)
trap 'rm -rf -- "$build"' EXIT
mkdir -p "$build/classes" "$(dirname "$output")"
"${java_bin}javac" --release 8 -Xlint:-options -classpath "$platform" -d "$build/classes" "$root/android/WifiLevelReceiver.java"
"$tools/d8" --min-api 30 --lib "$platform" --output "$build" \
  "$build/classes/local/airtel/dashboard/signal/WifiLevelReceiver.class"
"$tools/aapt" package -f -M "$root/android/AndroidManifest.xml" -I "$platform" -F "$build/unsigned.apk"
(cd "$build" && "$tools/aapt" add unsigned.apk classes.dex)
"$tools/zipalign" -f 4 "$build/unsigned.apk" "$build/aligned.apk"

# This is a per-checkout development identity. Keep signing keys outside Git.
key="$root/.signing/wifi-dev.p12"
mkdir -p "$(dirname "$key")"
if [ ! -e "$key" ]; then
  "${java_bin}keytool" -genkeypair -storetype PKCS12 -keystore "$key" \
    -storepass android -alias home-glance-dev -keyalg RSA -keysize 2048 \
    -validity 10000 -dname 'CN=Home Glance development'
fi
"$tools/apksigner" sign --ks "$key" --ks-pass pass:android \
  --v4-signing-enabled false --out "$output" "$build/aligned.apk"
"$tools/apksigner" verify "$output"
printf 'Built %s\n' "$output"
