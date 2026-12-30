# release.ps1 - run from the client_app folder:  .\release.ps1
# Bumps version (1.0.1+2 -> 1.0.2+3), builds, renames the APK, prints size.
# ASCII-only on purpose: PowerShell 5.1 misparses UTF-8-no-BOM emoji files.

# 1) Bump patch + build number in pubspec.yaml (UTF-8 safe)
$path = "pubspec.yaml"
$content = Get-Content $path -Raw -Encoding UTF8
$m = [regex]::Match($content, 'version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)')
if (-not $m.Success) { Write-Error "version line not found in pubspec.yaml"; exit 1 }

$major = [int]$m.Groups[1].Value
$minor = [int]$m.Groups[2].Value
$patch = [int]$m.Groups[3].Value + 1
$build = [int]$m.Groups[4].Value + 1
$newVersion = "$major.$minor.$patch+$build"

$rx = [regex]'version:\s*\d+\.\d+\.\d+\+\d+'
$updated = $rx.Replace($content, "version: $newVersion", 1)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Resolve-Path $path).Path, $updated, $utf8NoBom)
Write-Host "[OK] Version bumped -> $newVersion"

# 2) Build the release APK (signed with your transitoo keystore)
flutter build apk --release
if ($LASTEXITCODE -ne 0) { Write-Error "Build failed"; exit 1 }

# 3) Rename to Transitoo_client_app.apk
$src = "build\app\outputs\flutter-apk\app-release.apk"
$dst = "build\app\outputs\flutter-apk\Transitoo_client_app.apk"
Copy-Item $src $dst -Force
$size = (Get-Item $dst).Length

Write-Host "[OK] APK ready: $dst"
Write-Host ("[SIZE] apkSize = {0} bytes" -f $size)
Write-Host "Next: GitHub release v$major.$minor.$patch -> attach Transitoo_client_app.apk -> POST /api/app/releases with versionCode=$build"