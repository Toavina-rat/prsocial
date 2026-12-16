#!/usr/bin/env bash
set -e
echo "=== PR Social Assistant : creation de l'APK ==="

command -v flutter >/dev/null 2>&1 || { echo "Flutter est introuvable. Installe Flutter puis relance."; exit 1; }

rm -rf build_app
flutter create --platforms=android --org com.prsocial --project-name pr_social_assistant build_app

cp pubspec.yaml build_app/pubspec.yaml
rm -rf build_app/lib build_app/test
cp -r lib build_app/lib

M=build_app/android/app/src/main/AndroidManifest.xml
grep -q "android.permission.INTERNET" "$M" || \
  sed -i.bak 's#<application#<uses-permission android:name="android.permission.INTERNET"/><application#' "$M"

cd build_app
flutter pub get
flutter build apk --release
cp build/app/outputs/flutter-apk/app-release.apk ../PR-Social-Assistant.apk
echo "TERMINE : PR-Social-Assistant.apk est dans ce dossier."
