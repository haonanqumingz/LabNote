param([switch]$CreateSigningKey)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $project
. .\work\env.ps1
$keyPath = Join-Path $project 'signing\labnote.p12'
$secret = Join-Path $project 'signing\password.dpapi'
try {
    if ($CreateSigningKey) {
        if ((Test-Path -LiteralPath $keyPath) -or (Test-Path -LiteralPath $secret)) { throw 'Signing files already exist. Rebuild without -CreateSigningKey.' }
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $keyPath))
        $env:LABNOTE_SIGN_PASSWORD = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
        ConvertTo-SecureString -String $env:LABNOTE_SIGN_PASSWORD -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $secret
        keytool.exe -genkeypair -keystore $keyPath -storetype PKCS12 -alias labnote -keyalg RSA -keysize 3072 -validity 12000 -dname 'CN=LabNote' -storepass:env LABNOTE_SIGN_PASSWORD
        if ($LASTEXITCODE) {throw 'Cannot create the local signing key.'}
    } else {
        if (!(Test-Path -LiteralPath $keyPath)) {throw 'Signing key missing. Use the original signing files for updates.'}
        $pwdSecure = Get-Content -LiteralPath $secret | ConvertTo-SecureString
        $env:LABNOTE_SIGN_PASSWORD = [Net.NetworkCredential]::new('', $pwdSecure).Password
    }
    $sdk = $env:ANDROID_HOME.Replace('\','/')
    $flutter = $env:FLUTTER_ROOT.Replace('\','/')
    $version = ((Get-Content pubspec.yaml | Where-Object { $_ -match '^version:' }) -replace '^version:\s*','').Split('+')
    @("flutter.sdk=$flutter","sdk.dir=$sdk","flutter.versionCode=$($version[1])","flutter.versionName=$($version[0])","flutter.buildMode=release") | Set-Content -LiteralPath android/local.properties -Encoding UTF8
    if (!(Test-Path -LiteralPath '.dart_tool\package_config.json')) {
        flutter --no-version-check pub get
        if ($LASTEXITCODE){throw 'Flutter dependencies are unavailable.'}
    }
    & "$toolchain\gradle\bin\gradle.bat" -p android :app:assembleRelease '-Ptarget-platform=android-arm,android-arm64,android-x64' --console=plain --info --stacktrace --no-daemon
    if ($LASTEXITCODE) {throw 'Android release build failed.'}
    $apk = 'build\app\outputs\apk\release\app-release.apk'
    & "$sdk/build-tools/36.0.0/apksigner.bat" verify --verbose $apk
    if ($LASTEXITCODE) {throw 'Signature verification failed.'}
    [void][IO.Directory]::CreateDirectory((Join-Path $project 'outputs'))
    Copy-Item -LiteralPath $apk -Destination "outputs\LabNote-$($version[0])-Android.apk" -Force
} finally {
    $env:LABNOTE_SIGN_PASSWORD = $null
}
