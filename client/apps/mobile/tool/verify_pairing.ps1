param(
    [Parameter(Mandatory)][string]$Device,
    [Parameter(Mandatory)][ValidateRange(1, 65535)][int]$QrPort,
    [string]$Flutter = 'flutter',
    [string]$AndroidSdk = $env:ANDROID_HOME,
    [switch]$TestInterruptions
)

$ErrorActionPreference = 'Stop'
$releaseApp = 'com.pin2deck.pin2deck_mobile'
$testApp = "$releaseApp.debug"
if (-not $AndroidSdk) { throw 'Set ANDROID_HOME or pass -AndroidSdk.' }
$adb = Join-Path $AndroidSdk 'platform-tools/adb.exe'
$aapt = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory |
    Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'aapt.exe' } |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
    Select-Object -First 1
if (-not (Test-Path -LiteralPath $adb -PathType Leaf) -or -not $aapt) {
    throw 'The Android SDK must include platform-tools and build-tools.'
}

function Get-InstalledApk([string]$App) {
    $lines = & $adb -s $Device shell pm path $App
    if ($LASTEXITCODE -ne 0 -and $lines) { throw "Unable to inspect $App on the device." }
    return ($lines -match '^package:' | Sort-Object) -join "`n"
}

& $adb -s $Device get-state
if ($LASTEXITCODE -ne 0) { throw 'The selected device is unavailable.' }

Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $target = 'integration_test/pairing_test.dart'
    $app = 'build/app/outputs/flutter-apk/app-debug.apk'
    $defines = @("--dart-define=PIN2DECK_TEST_QR_PORT=$QrPort")
    if ($TestInterruptions) { $defines += '--dart-define=PIN2DECK_TEST_INTERRUPTION=true' }
    & $Flutter build apk --debug "--target=$target" --target-platform=android-arm,android-arm64 @defines
    if ($LASTEXITCODE -ne 0) { throw 'Could not build the pairing test APK.' }

    $badging = & $aapt dump badging $app
    if ($LASTEXITCODE -ne 0 -or -not ($badging -match "^package: name='$([regex]::Escape($testApp))'")) {
        throw "The test APK must have the application ID $testApp. Installation was skipped."
    }

    $releaseBefore = Get-InstalledApk $releaseApp
    $testBefore = Get-InstalledApk $testApp
    try {
        & $Flutter drive --debug --keep-app-running -d $Device "--target=$target" `
            --driver=test_driver/pairing_driver.dart "--use-application-binary=$app"
        if ($LASTEXITCODE -ne 0) { throw 'The Android pairing test failed.' }
    } finally {
        if ((Get-InstalledApk $releaseApp) -ne $releaseBefore) {
            throw 'The installed release APK changed while running the pairing test.'
        }
        if (-not $testBefore -and (Get-InstalledApk $testApp)) {
            & $adb -s $Device uninstall $testApp
            if ($LASTEXITCODE -ne 0) { throw 'Could not remove the pairing test APK.' }
        }
    }
} finally {
    Pop-Location
}
