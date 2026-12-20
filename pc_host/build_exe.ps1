<#
.SYNOPSIS
    Packages PocketPad PC Host into a standalone single-file Windows executable (PocketPad.exe).
.DESCRIPTION
    Uses PyInstaller inside pc_host/.venv with temporary build folders under %TEMP%
    so OneDrive sync locks do not interrupt the build.
#>

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptDir
$venvPython = Join-Path $scriptDir ".venv\Scripts\python.exe"

if (-not (Test-Path $venvPython)) {
    throw "Virtual environment not found at $venvPython. Run: cd pc_host; python -m venv .venv; .\.venv\Scripts\pip.exe install -r requirements.txt"
}

Write-Host "[1/3] Installing PyInstaller (if needed)..." -ForegroundColor Cyan
& $venvPython -m pip install --upgrade pyinstaller
if ($LASTEXITCODE -ne 0) { throw "Failed to install PyInstaller." }

$workPath = Join-Path $env:TEMP "pocketpad_pyinstaller_build"
$specPath = Join-Path $env:TEMP "pocketpad_pyinstaller_spec"
$webDir = Join-Path $scriptDir "web"
$profilesDir = Join-Path $scriptDir "profiles"
New-Item -ItemType Directory -Force -Path $workPath, $specPath | Out-Null

Write-Host "[2/3] Building single-file PocketPad.exe..." -ForegroundColor Cyan
Push-Location $scriptDir
try {
    & $venvPython -m PyInstaller `
        --noconfirm `
        --clean `
        --onefile `
        --name PocketPad `
        --collect-all vgamepad `
        --add-data "$webDir;web" `
        --add-data "$profilesDir;profiles" `
        --workpath $workPath `
        --specpath $specPath `
        --distpath $repoRoot `
        run.py
    if ($LASTEXITCODE -ne 0) { throw "PyInstaller build failed." }
} finally {
    Pop-Location
}

$exePath = Join-Path $repoRoot "PocketPad.exe"
if (-not (Test-Path $exePath)) {
    throw "Expected output executable not found at $exePath"
}

$sizeMb = [Math]::Round((Get-Item $exePath).Length / 1MB, 2)
Write-Host "[3/3] Built $exePath ($sizeMb MB)" -ForegroundColor Green
