#Requires -Version 5.1
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$SdkRoot = Join-Path $Root ".android-sdk"
$JdkRoot = Join-Path $Root ".jdk"
$DistDir = Join-Path (Split-Path -Parent $Root) "dist"
$CmdlineZip = Join-Path $env:TEMP "android-cmdline-tools.zip"
$JdkZip = Join-Path $env:TEMP "temurin17-jdk.zip"
$GradleVersion = "8.7"

function Find-JavaHome {
  if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME "bin\java.exe"))) {
    return $env:JAVA_HOME
  }
  $candidates = @(
    (Join-Path $JdkRoot "jdk-17.0.21+35"),
    (Join-Path $JdkRoot "jdk-17.0.21+35-hotspot"),
    "C:\Program Files\Eclipse Adoptium\jdk-17*",
    "C:\Program Files\Microsoft\jdk-17*",
    "C:\Program Files\Java\jdk-17*"
  )
  foreach ($pattern in $candidates) {
    $hit = Get-Item $pattern -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit -and (Test-Path (Join-Path $hit.FullName "bin\java.exe"))) {
      return $hit.FullName
    }
  }
  # Portable JDK extracted under .jdk (any folder with bin\java.exe)
  $nested = Get-ChildItem $JdkRoot -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName "bin\java.exe") } |
    Select-Object -First 1
  if ($nested) { return $nested.FullName }
  return $null
}

function Ensure-Jdk {
  $existing = Find-JavaHome
  if ($existing) { return $existing }

  Write-Host "Downloading portable Temurin JDK 17…"
  New-Item -ItemType Directory -Force -Path $JdkRoot | Out-Null
  $api = "https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse?project=jdk"
  Invoke-WebRequest -Uri $api -OutFile $JdkZip
  Write-Host "Extracting JDK…"
  Expand-Archive -Path $JdkZip -DestinationPath $JdkRoot -Force
  $installed = Find-JavaHome
  if (-not $installed) { throw "JDK download succeeded but java.exe was not found under $JdkRoot" }
  return $installed
}

function Ensure-Sdk($javaHome) {
  $sdkManager = Join-Path $SdkRoot "cmdline-tools\latest\bin\sdkmanager.bat"
  if (-not (Test-Path $sdkManager)) {
    Write-Host "Downloading Android command-line tools…"
    New-Item -ItemType Directory -Force -Path $SdkRoot | Out-Null
    $url = "https://dl.google.com/android/repository/commandlinetools-win-11076708_latest.zip"
    Invoke-WebRequest -Uri $url -OutFile $CmdlineZip
    $tmp = Join-Path $SdkRoot "_cmdline_tmp"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    Expand-Archive -Path $CmdlineZip -DestinationPath $tmp -Force
    $dest = Join-Path $SdkRoot "cmdline-tools\latest"
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    Move-Item (Join-Path $tmp "cmdline-tools") $dest
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }

  $env:JAVA_HOME = $javaHome
  $env:ANDROID_HOME = $SdkRoot
  $env:ANDROID_SDK_ROOT = $SdkRoot
  $env:Path = "$(Join-Path $javaHome 'bin');$env:Path"

  $licenseDir = Join-Path $SdkRoot "licenses"
  New-Item -ItemType Directory -Force -Path $licenseDir | Out-Null
  $licenseFiles = @{
    "android-sdk-license" = @("24333f8a63b6825ea9c5514f6c6846f1ffaba7a", "601085b94cd77f0b54ff86406957099ebe79c4d6")
    "android-sdk-preview-license" = @("84831b9409646a918e30573bab4c9c91346d8abd")
    "google-gdk-license" = @("33b6a2b64607f11b759f320ef9dff4ae5c47d97a")
    "intel-android-extra-license" = @("d975f751698a77b662f1254ddbeed3901e976f5a")
  }
  foreach ($pair in $licenseFiles.GetEnumerator()) {
    $content = "`n" + ($pair.Value -join "`n") + "`n"
    Set-Content -Path (Join-Path $licenseDir $pair.Key) -Value $content -Encoding ASCII
  }

  Write-Host "Installing Android SDK packages…"
  cmd /c "echo y| `"$sdkManager`" --sdk_root=$SdkRoot `"platform-tools`" `"platforms;android-34`" `"build-tools;34.0.0`""
  if ($LASTEXITCODE -ne 0) { throw "sdkmanager failed with exit $LASTEXITCODE" }

  $sdkDirProp = ($SdkRoot -replace '\\', '/')
  "sdk.dir=$sdkDirProp" | Set-Content -Path (Join-Path $Root "local.properties") -Encoding ASCII
}

function Ensure-GradleWrapper {
  $wrapperJar = Join-Path $Root "gradle\wrapper\gradle-wrapper.jar"
  if (Test-Path $wrapperJar) { return }
  Write-Host "Bootstrapping Gradle wrapper…"
  $gradleZip = Join-Path $env:TEMP "gradle-$GradleVersion-bin.zip"
  $gradleHome = Join-Path $env:TEMP "gradle-$GradleVersion"
  if (-not (Test-Path (Join-Path $gradleHome "bin\gradle.bat"))) {
    Invoke-WebRequest -Uri "https://services.gradle.org/distributions/gradle-$GradleVersion-bin.zip" -OutFile $gradleZip
    Expand-Archive -Path $gradleZip -DestinationPath $env:TEMP -Force
  }
  Push-Location $Root
  try {
    & (Join-Path $gradleHome "bin\gradle.bat") wrapper --gradle-version $GradleVersion
  } finally {
    Pop-Location
  }
}

Write-Host "Auto Crafter Remote — APK build"
$javaHome = Ensure-Jdk
Write-Host "JAVA_HOME=$javaHome"
Ensure-Sdk $javaHome
Ensure-GradleWrapper

$env:JAVA_HOME = $javaHome
$env:ANDROID_HOME = $SdkRoot
$env:ANDROID_SDK_ROOT = $SdkRoot
$env:Path = "$(Join-Path $javaHome 'bin');$env:Path"

Push-Location $Root
try {
  & .\gradlew.bat assembleDebug --no-daemon
  if ($LASTEXITCODE -ne 0) { throw "gradle assembleDebug failed" }
} finally {
  Pop-Location
}

$apk = Join-Path $Root "app\build\outputs\apk\debug\app-debug.apk"
if (-not (Test-Path $apk)) { throw "APK not found at $apk" }
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$out = Join-Path $DistDir "AutoCrafterRemote-debug.apk"
Copy-Item $apk $out -Force
Write-Host ""
Write-Host "Built: $out"
Write-Host "Install on your phone, paste the Vendor Arb Remote phone link, Start monitoring."
