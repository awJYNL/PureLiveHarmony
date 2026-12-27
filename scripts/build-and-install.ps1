$ErrorActionPreference = "Stop"
$env:HVIGOR_USER_HOME = "D:\harmony\.hvigor"
$env:DEVECO_SDK_HOME = "D:\harmony\DevEcoStudio\sdk"
$env:DEVECO_HVIGOR_TOOLS = "D:\harmony\DevEcoStudio\tools\hvigor"
$env:JAVA_HOME = "D:\harmony\DevEcoStudio\jbr"
$env:PATH = "D:\harmony\DevEcoStudio\tools\node;D:\harmony\DevEcoStudio\tools\ohpm\bin;D:\harmony\DevEcoStudio\tools\hvigor\bin;D:\harmony\DevEcoStudio\sdk\default\openharmony\toolchains;" + $env:PATH

Set-Location "D:\harmony\PureLiveHarmony"
if (Test-Path "build-profile.local.json5") {
  Copy-Item "build-profile.local.json5" "build-profile.json5" -Force
}

Write-Host "[1/3] Building HAP..." -ForegroundColor Cyan
$nodeExe = "D:\harmony\DevEcoStudio\tools\node\node.exe"
$hvigorJs = "D:\harmony\DevEcoStudio\tools\hvigor\hvigor\bin\hvigor.js"
$preload = "D:\harmony\PureLiveHarmony\scripts\hvigor-resolve-preload.js"

& $nodeExe --require $preload $hvigorJs assembleHap --mode module -p module=entry@default -p product=default -p buildMode=debug -p requiredDeviceType=default --no-daemon
if ($LASTEXITCODE -ne 0) {
  throw "hvigor build failed with exit code $LASTEXITCODE"
}

$signedHap = "entry\build\default\outputs\default\entry-default-signed.hap"
if (-not (Test-Path $signedHap)) {
  throw "Signed HAP not found at $signedHap. Configure Signing Configs in DevEco Studio (or build-profile.local.json5) first."
}

Write-Host "[2/3] Installing to connected HarmonyOS device..." -ForegroundColor Cyan
hdc install -r $signedHap

Write-Host "[3/3] Launching PureLive..." -ForegroundColor Cyan
hdc shell aa start -a EntryAbility -b com.purelive.harmony
Write-Host "Done!" -ForegroundColor Green
