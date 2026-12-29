$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
$webPort = 8080
$flag = Join-Path $PSScriptRoot '.saison_shutdown_requested'
if (-not (Test-Path 'pubspec.yaml') -or -not (Test-Path 'server.dart')) {
    Write-Error 'Place this launcher in the Flutter project root.'
    exit 1
}
if (-not (Get-Command flutter -ErrorAction SilentlyContinue) -or -not (Get-Command dart -ErrorAction SilentlyContinue)) {
    Write-Error 'Flutter/Dart were not found on PATH.'
    exit 1
}
Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
$server = $null
$flutter = $null
try {
    $server = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', 'title Saison API && dart run server.dart') -WorkingDirectory $PSScriptRoot -PassThru
    Start-Sleep -Seconds 3
    $flutter = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', "title Saison Flutter && flutter run -d chrome --web-port $webPort") -WorkingDirectory $PSScriptRoot -PassThru
    Write-Host "Dashboard launching at http://localhost:$webPort"
    while ($true) {
        if (Test-Path -LiteralPath $flag) { break }
        if ($server.HasExited -or $flutter.HasExited) { Write-Warning 'A child process exited.'; break }
        Start-Sleep -Milliseconds 700
    }
} finally {
    foreach ($p in @($flutter, $server)) {
        if ($null -ne $p -and -not $p.HasExited) {
            & taskkill.exe /PID $p.Id /T /F | Out-Null
        }
    }
    Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
}
