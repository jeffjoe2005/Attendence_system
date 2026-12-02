param([switch]$SetupOnly, [string]$DeviceId, [switch]$ServerMode)
$ErrorActionPreference = 'Stop'
$projectDirectory = $PSScriptRoot
$backendDirectory = Join-Path (Split-Path $projectDirectory -Parent) 'backend'

function Test-Backend {
    try {
        $health = Invoke-RestMethod 'http://127.0.0.1:8001/api/health' -TimeoutSec 3
        return $health.status -eq 'healthy'
    } catch { return $false }
}

$adbCommand = Get-Command adb -ErrorAction SilentlyContinue
$adbPath = if ($adbCommand) { $adbCommand.Source } else {
    Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
}
if (-not (Test-Path -LiteralPath $adbPath)) { throw 'Install Android SDK platform-tools or add adb to PATH.' }
$connectedDevices = @(& $adbPath devices | ForEach-Object {
    if ($_ -match '^([^\s]+)\s+device$') { $Matches[1] }
})
if ($DeviceId) { $connectedDevices = @($connectedDevices | Where-Object { $_ -eq $DeviceId }) }
if ($connectedDevices.Count -eq 0) { throw 'Connect your Android phone by USB and accept its USB debugging prompt, then run this launcher again.' }

if ($ServerMode -and -not (Test-Backend)) {
    $venvPython = Join-Path $backendDirectory '.venv\Scripts\python.exe'
    $pythonPath = if (Test-Path -LiteralPath $venvPython) { $venvPython } else { (Get-Command python -ErrorAction Stop).Source }
    $serverProcess = Start-Process -FilePath $pythonPath -ArgumentList '-m','uvicorn','app.main:app','--host','127.0.0.1','--port','8001' -WorkingDirectory $backendDirectory -WindowStyle Hidden -PassThru
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (Test-Backend) { break }
        if ($serverProcess.HasExited) { throw 'The login server could not start. Check backend dependencies and configuration.' }
        Start-Sleep -Milliseconds 500
    }
    if (-not (Test-Backend)) { throw 'The login server is not healthy on port 8001.' }
}

foreach ($serial in $connectedDevices) {
    if (-not $ServerMode) {
        Write-Host "Cloud mode for $serial. USB is only needed to install/debug; sign-in and attendance use AWS over the internet."
        continue
    }
    & $adbPath -s $serial reverse tcp:8001 tcp:8001
    if ($LASTEXITCODE -ne 0) { throw "Could not connect device $serial to the login server." }
    Write-Host "Local login server connected to $serial. Keep USB connected while signing in."
}
if ($SetupOnly) { exit 0 }
if ($connectedDevices.Count -gt 1) { throw 'Multiple Android devices found. Run again with -DeviceId <serial>.' }
Push-Location $projectDirectory
try {
    if ($ServerMode) {
        & flutter run -d $connectedDevices[0] --dart-define=DATA_MODE=server --dart-define=API_BASE_URL=http://127.0.0.1:8001
    } else {
        & flutter run -d $connectedDevices[0]
    }
    if ($LASTEXITCODE -ne 0) { throw 'Flutter could not launch the Android app.' }
} finally { Pop-Location }
