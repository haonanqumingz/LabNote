# Rebuild the Windows x64 portable bundle with the project-local Flutter and
# MSVC tools. Run in a fresh PowerShell process to keep PATH changes private.
param([switch]$IncludeBuildNumber)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
. .\work\env.ps1

$vc = Join-Path $root 'work\toolchain\msvc\VC\Tools\MSVC\14.44.35207'
$kits = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots').KitsRoot10
$version = '10.0.22621.0'
$sdkInc = Join-Path $kits "Include\$version"
$sdkLib = Join-Path $kits "Lib\$version"
$sdkBin = Join-Path $kits "bin\$version\x64"
$deps = Join-Path $root 'work\win-deps'
$build = Join-Path $root 'work\win-build'
$release = (Get-Content pubspec.yaml | Where-Object { $_ -match '^version:' }) -replace '^version:\s*',''
if (-not $IncludeBuildNumber) { $release = $release.Split('+')[0] }
$bundle = Join-Path $root "outputs\Windows-$release"
$env:Path = "$vc\bin\Hostx64\x64;$sdkBin;$deps;$env:Path"
$env:INCLUDE = "$vc\include;$sdkInc\ucrt;$sdkInc\shared;$sdkInc\um;$sdkInc\winrt;$sdkInc\cppwinrt"
$env:LIB = "$vc\lib\x64;$sdkLib\ucrt\x64;$sdkLib\um\x64"
$env:NUGET_PACKAGES = Join-Path $deps 'packages'
$env:NUGET_HTTP_CACHE_PATH = Join-Path $deps 'http-cache'
$env:NUGET_SCRATCH = Join-Path $deps 'scratch'

if (-not (Test-Path -LiteralPath '.dart_tool\package_config.json')) {
    flutter --no-version-check pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency installation failed.' }
}

# Flutter generates the per-project cmake configuration before looking for
# a Visual Studio IDE with bundled CMake. This machine uses portable MSVC.
$config = 'windows\flutter\ephemeral\generated_config.cmake'
$started = [DateTime]::UtcNow
$result = flutter --no-version-check build windows --release --no-pub --config-only 2>&1
if ($LASTEXITCODE -ne 0) {
    if ("$result" -notlike '*Unable to find suitable Visual Studio toolchain*' -or
        -not (Test-Path -LiteralPath $config) -or
        (Get-Item -LiteralPath $config).LastWriteTimeUtc -lt $started.AddSeconds(-1)) {
        throw "$result"
    }
    Write-Host 'Using Flutter generated configuration and portable MSVC with Ninja.'
}

# Flutter 3.50.4's build_hooks also looks for Visual Studio. Use a private
# Flutter Tools overlay to pass the same cl, lib and link selected by CMake.
# Keep both the original SDK and the generated plugin sources untouched.
$env:LABNOTE_MSVC_BIN = "$vc\bin\Hostx64\x64"
foreach ($tool in 'cl.exe','link.exe','lib.exe') {
    Get-Item -LiteralPath (Join-Path $env:LABNOTE_MSVC_BIN $tool) | Out-Null
}
$source = "$env:FLUTTER_ROOT\packages\flutter_tools"
$overlay = "$root\work\win-tools"
$tools = "$overlay\packages\flutter_tools"
New-Item -ItemType Directory -Path "$tools\bin","$tools\.dart_tool" -Force | Out-Null
Copy-Item -LiteralPath "$source\lib" -Destination $tools -Recurse -Force
Copy-Item -LiteralPath "$source\bin\flutter_tools.dart" -Destination "$tools\bin" -Force
$packageMap = Get-Content -LiteralPath "$source\.dart_tool\package_config.json" -Raw | ConvertFrom-Json
foreach ($package in $packageMap.packages) {
    if ($package.name -ne 'flutter_tools' -and $package.rootUri.StartsWith('../')) {
        $package.rootUri = ([uri](Join-Path $source $package.rootUri.Substring(3))).AbsoluteUri
    }
}
$packageMap | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath "$tools\.dart_tool\package_config.json" -Encoding utf8
$native = "$tools\lib\src\isolated\native_assets\windows\native_assets.dart"
$dart = Get-Content -LiteralPath $native -Raw -Encoding utf8
$marker = '  final visualStudio = VisualStudio('
if (-not $dart.Contains($marker)) { throw 'Check Flutter native-asset resolver against the installed SDK.' }
$injection = @'
  final portable = globals.platform.environment['LABNOTE_MSVC_BIN'];
  if (portable != null) {
    final bin = Uri.directory(portable, windows: true);
    return CCompilerConfig(
      compiler: bin.resolve('cl.exe'),
      archiver: bin.resolve('lib.exe'),
      linker: bin.resolve('link.exe'),
      windows: WindowsCCompilerConfig(),
    );
  }
  final visualStudio = VisualStudio(
'@
$dart.Replace($marker, $injection) | Set-Content -LiteralPath $native -Encoding utf8
$backend = Get-Content -LiteralPath "$source\bin\tool_backend.dart" -Raw -Encoding utf8
$marker = 'Process.start(flutterExecutable, <String>['
if (-not $backend.Contains($marker)) { throw 'Check desktop tool backend against the installed SDK.' }
$injection = @'
Process.start(Platform.resolvedExecutable, <String>[
    '--packages=' + Platform.script.resolve('../.dart_tool/package_config.json').toFilePath(),
    Platform.script.resolve('flutter_tools.dart').toFilePath(),
'@
$backend.Replace($marker, $injection) | Set-Content -LiteralPath "$tools\bin\tool_backend.dart" -Encoding utf8
'@"%FLUTTER_ROOT%\bin\cache\dart-sdk\bin\dart.exe" "%~dp0tool_backend.dart" %*' |
    Set-Content -LiteralPath "$tools\bin\tool_backend.bat" -Encoding ascii
# Redirect the desktop build command only. Tool environment paths still use
# the real Flutter SDK for all engine binaries, packages and native assets.
Add-Content -LiteralPath $config -Value ('set(FLUTTER_ROOT "' + $overlay.Replace('\','/') + '")')
cmake.exe -S windows -B $build -G Ninja '-DCMAKE_CXX_COMPILER=cl.exe' '-DCMAKE_C_COMPILER=cl.exe' `
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_DISABLE_FIND_PACKAGE_JNI=TRUE "-DCMAKE_INSTALL_PREFIX=$bundle" `
    -DCMAKE_POLICY_DEFAULT_CMP0091=NEW -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL
if ($LASTEXITCODE -ne 0) { throw 'Windows CMake generation failed.' }
# Flutter generates the engine import library alongside the DLL, but only
# declares the DLL as an output. Ninja requires the import library up front.
if (-not (Test-Path -LiteralPath 'windows\flutter\ephemeral\flutter_windows.dll.lib')) {
    cmake.exe --build $build --target flutter_assemble
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows engine preparation failed.' }
}
cmake.exe --build $build --target install --parallel 4
if ($LASTEXITCODE -ne 0) { throw 'Windows bundle build failed.' }
# App-local deployment of the three VC runtime dependencies reported by
# dumpbin /DEPENDENTS for the runner and DLLs. Only use the Redist package.
$redist = Join-Path $root 'work\toolchain\msvc\VC\Redist\MSVC\14.44.35112\onecore\x64\Microsoft.VC143.CRT'
$runtime = 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll'
foreach ($file in $runtime) {
    Copy-Item -LiteralPath (Join-Path $redist $file) -Destination $bundle -Force
}

# Include only this build's install manifest and the app-local runtime.
$installed = @(Get-Content -LiteralPath (Join-Path $build 'install_manifest.txt'))
$installed += @($runtime | ForEach-Object { Join-Path $bundle $_ })
$zip = Join-Path $root "outputs\LabNote-$release-Windows-x64.zip"
$temporary = Join-Path $build ("LabNote-" + [guid]::NewGuid().ToString('N') + '.zip')
$archive = [IO.Compression.ZipFile]::Open($temporary, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($file in $installed) {
        $relative = [IO.Path]::GetRelativePath($bundle, $file).Replace('\','/')
        if ($relative.StartsWith('..') -or [IO.Path]::IsPathRooted($relative)) { throw 'Unexpected install location' }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file, "Windows/$relative")
    }
} finally {
    $archive.Dispose()
}
[IO.File]::Copy($temporary, $zip, $true)
Get-Item -LiteralPath (Join-Path $bundle 'LabNote.exe'), $zip
