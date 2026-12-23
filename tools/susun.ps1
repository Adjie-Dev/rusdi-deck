# Menyalin editor dan APK yang sudah di-build ke sebelah rusdi-deck.exe.
param([string]$Tujuan = "$PSScriptRoot\..\host\target\release")
$ErrorActionPreference = 'Stop'
$app = "$PSScriptRoot\..\app\build"
robocopy "$app\windows\x64\runner\Release" "$Tujuan\editor" /MIR /XF *.pdb *.lib *.exp /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Salin editor gagal ($LASTEXITCODE)" }
$apk = "$app\app\outputs\flutter-apk\app-release.apk"
if (Test-Path $apk) { Copy-Item $apk "$Tujuan\rusdi-deck.apk" -Force }
$ukuran = (Get-ChildItem "$Tujuan\editor" -Recurse -File | Measure-Object Length -Sum).Sum / 1MB
"editor {0:N1} MB" -f $ukuran
exit 0
