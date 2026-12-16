# Ajoute la permission Internet dans le manifeste Android
$f = "build_app\android\app\src\main\AndroidManifest.xml"
$c = Get-Content $f -Raw
if ($c -notmatch "android.permission.INTERNET") {
  $c = $c -replace "<application", '<uses-permission android:name="android.permission.INTERNET"/><application'
  Set-Content -Path $f -Value $c -NoNewline
}
Write-Host "Permission Internet OK"
