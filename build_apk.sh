#!/usr/bin/env bash
# Local build. Needs Flutter + Android SDK (flutter doctor must pass).
set -e
cd "$(dirname "$0")"
if [ ! -d app/android ]; then
  flutter create --platforms=android --project-name offer_finder _scaffold
  cp -r _scaffold/android app/android && rm -rf _scaffold
  sed -i 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' app/android/app/src/main/AndroidManifest.xml
fi
cd app && flutter pub get && flutter build apk --release --dart-define=OFFERS_URL="${OFFERS_URL:-}"
echo "APK: $(pwd)/build/app/outputs/flutter-apk/app-release.apk"
