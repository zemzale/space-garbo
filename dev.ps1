param(
    [ValidateSet('run', 'build', 'check')]
    [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $odin = Get-Command odin -ErrorAction SilentlyContinue
    $odinPath = if ($odin) { $odin.Source } else {
        Join-Path $env:LOCALAPPDATA 'Programs\Odin\dev-2026-12\dist\odin.exe'
    }
    if (-not (Test-Path -LiteralPath $odinPath)) {
        throw 'Install Odin dev-2026-12 and add its directory to PATH.'
    }
    if ($Action -eq 'check') {
        & $odinPath check .
        if ($LASTEXITCODE -ne 0) { throw 'Odin check failed.' }
    } else {
        New-Item -ItemType Directory -Force build | Out-Null
        & $odinPath build . -out:build/space-garbo.exe -debug
        if ($LASTEXITCODE -ne 0) { throw 'Odin build failed.' }
        $odinRoot = (& $odinPath root).Trim()
        Copy-Item (Join-Path $odinRoot 'vendor\sdl3\SDL3.dll') build\SDL3.dll -Force
        if ($Action -eq 'run') {
            & .\build\space-garbo.exe
            if ($LASTEXITCODE -ne 0) { throw "Application exited with code $LASTEXITCODE." }
        }
    }
} finally {
    Pop-Location
}
