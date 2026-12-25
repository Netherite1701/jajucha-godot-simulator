# Installs the Jajucha simulator for the current user and puts `jajucha` on PATH.
#   irm https://github.com/Netherite1701/jajucha-godot-simulator/releases/latest/download/install.ps1 | iex
# From files already downloaded:  .\install.ps1 -From C:\path\to\folder
param([string]$From = "", [string]$Version = "latest", [switch]$NoPath, [switch]$Quiet)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not [Environment]::Is64BitOperatingSystem) { throw "64-bit Windows 10 or 11 is required." }
$setupName = "JajuchaGodotSimulator-win-x64-Setup.exe"
$base = "https://github.com/Netherite1701/jajucha-godot-simulator/releases/" + $(if ($Version -eq "latest") { "latest/download" } else { "download/v$Version" })
$temp = $null
if (-not $From) {
    $temp = Join-Path ([IO.Path]::GetTempPath()) ("jajucha-install-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $temp | Out-Null
    foreach ($name in $setupName, "SHA256SUMS.txt") {
        Write-Host "Downloading $name ..."
        Invoke-WebRequest "$base/$name" -OutFile (Join-Path $temp $name) -UseBasicParsing
    }
    $From = $temp
}
try {
    $setup = Join-Path $From $setupName
    if (-not (Test-Path -LiteralPath $setup)) { throw "$setupName is not in $From" }
    $line = Get-Content (Join-Path $From "SHA256SUMS.txt") | Where-Object { $_ -match "\s$([regex]::Escape($setupName))$" } | Select-Object -First 1
    if (-not $line) { throw "SHA256SUMS.txt does not list $setupName" }
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $setup).Hash -ne ($line -split "\s+")[0]) { throw "Checksum mismatch: the installer is damaged or changed." }
    Write-Host "Installing ..."
    $arguments = @(); if ($Quiet) { $arguments += "--silent" }
    if ($arguments) { $p = Start-Process -FilePath $setup -ArgumentList $arguments -Wait -PassThru }
    else { $p = Start-Process -FilePath $setup -Wait -PassThru }
    if ($p.ExitCode -ne 0) { throw "Setup failed with exit code $($p.ExitCode)." }
} finally {
    if ($temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}
$app = Join-Path $env:LOCALAPPDATA "Netherite1701.JajuchaGodotSimulator\current"
$kit = Join-Path $app "agent"
if (-not (Test-Path -LiteralPath (Join-Path $kit "jajucha.py"))) { throw "Installed, but the agent kit is missing in $kit" }
if (-not $NoPath) {
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (($userPath -split ";") -notcontains $kit) {
        [Environment]::SetEnvironmentVariable("Path", (@($userPath.TrimEnd(";"), $kit) | Where-Object { $_ }) -join ";", "User")
    }
    if (($env:Path -split ";") -notcontains $kit) { $env:Path = "$env:Path;$kit" }
}
Write-Host ""
Write-Host "Installed in $app"
Write-Host "Agent guide : $app\AGENTS.md"
Write-Host "Try         : jajucha start   (in a new terminal)"
Write-Host "Claude Code : claude mcp add jajucha -- `"$app\python\python.exe`" `"$kit\jajucha.py`" mcp"
