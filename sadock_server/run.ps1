param(
    [int]$Port = 9000
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$venv = Join-Path $root ".venv"
$python = Join-Path $venv "Scripts\python.exe"

$existing = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($existing) {
    Write-Host "Sadock backend is already running at http://127.0.0.1:$Port (PID $($existing.OwningProcess))"
    exit 0
}

if (-not (Test-Path $python)) {
    python -m venv $venv
}

& $python -m pip install --upgrade pip
& $python -m pip install -r (Join-Path $root "requirements.txt")
& $python -m uvicorn main:app --host 127.0.0.1 --port $Port --reload --app-dir $root
