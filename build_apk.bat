@echo off
chcp 65001 >nul
echo === PR Social Assistant : creation de l'APK ===

where flutter >nul 2>nul
if errorlevel 1 (
  echo Flutter est introuvable. Installe Flutter puis relance ce fichier.
  pause
  exit /b 1
)

if exist build_app rmdir /s /q build_app

call flutter create --platforms=android --org com.prsocial --project-name pr_social_assistant build_app
if errorlevel 1 goto erreur

copy /y pubspec.yaml build_app\pubspec.yaml >nul
rmdir /s /q build_app\lib
rmdir /s /q build_app\test
xcopy /e /i /y lib build_app\lib >nul

powershell -ExecutionPolicy Bypass -File patch_manifest.ps1
if errorlevel 1 goto erreur

cd build_app
call flutter pub get
if errorlevel 1 goto erreur
call flutter build apk --release
if errorlevel 1 goto erreur

copy /y build\app\outputs\flutter-apk\app-release.apk ..\PR-Social-Assistant.apk >nul
cd ..
echo.
echo TERMINE : le fichier PR-Social-Assistant.apk est dans ce dossier.
pause
exit /b 0

:erreur
echo.
echo ERREUR : copie le message ci-dessus pour obtenir de l'aide.
pause
exit /b 1
