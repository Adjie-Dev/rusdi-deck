# Membangun aplikasi PC. Memakai CMake dari Android SDK kalau Visual Studio tidak punya CMake sendiri.
param([string]$CMake = 'D:\myproject\android-tools\Sdk\cmake\3.22.1\bin\cmake.exe')
$app = Resolve-Path "$PSScriptRoot\..\app"
Push-Location $app
try {
    # Tetap dijalankan dulu: perintah ini juga menulis setelan yang dibaca CMake.
    flutter build windows --release --no-pub -t lib/main_editor.dart
    if ($LASTEXITCODE -eq 0) { exit 0 }
    if (-not (Test-Path $CMake)) { throw "CMake tidak ada di $CMake" }
    New-Item -ItemType Directory -Force 'build\native_assets\windows' | Out-Null
    & $CMake -S windows -B build\windows\x64 -G 'Visual Studio 17 2022' -A x64 -DFLUTTER_TARGET_PLATFORM=windows-x64
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    & $CMake --build build\windows\x64 --config Release --target INSTALL --parallel 3
    exit $LASTEXITCODE
} finally { Pop-Location }
