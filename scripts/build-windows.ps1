<#
.SYNOPSIS
    VeloxOS Windows entry point — validates workspace and builds via WSL2/Podman
    or guides you through zero-install GitHub Actions Cloud ISO builds.
#>
param(
    [ValidateSet("latest", "nvidia-open", "compat")]
    [string]$Variant = "latest",
    [switch]$ImageOnly
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot

Write-Host "=== VeloxOS Windows Build Helper ===" -ForegroundColor Cyan
Write-Host "Repo    : $RepoRoot"
Write-Host "Variant : $Variant"
Write-Host ""

# Step 1: Run static repository validation
Write-Host "[1/2] Running static validator..." -ForegroundColor Yellow
& "$PSScriptRoot\validate-repo.ps1"
if ($LASTEXITCODE -ne 0) {
    throw "Static validation failed. Fix reported issues before building."
}

# Step 2: Check for WSL2 distro with Podman installed
Write-Host ""
Write-Host "[2/2] Checking local WSL2 + Podman availability..." -ForegroundColor Yellow
$wslAvailable = $false
$podmanInWsl = $false

if (Get-Command wsl -ErrorAction SilentlyContinue) {
    $distros = wsl -l -q 2>$null
    if ($LASTEXITCODE -eq 0 -and ($distros | Where-Object { $_ -and $_.Trim() -ne "" })) {
        $wslAvailable = $true
        $null = wsl which podman 2>$null
        if ($LASTEXITCODE -eq 0) {
            $podmanInWsl = $true
        }
    }
}

if ($wslAvailable -and $podmanInWsl) {
    $driveLetter = $RepoRoot.Substring(0, 1).ToLower()
    $subPath = $RepoRoot.Substring(2).Replace("\", "/")
    $wslPath = "/mnt/$driveLetter$subPath"
    $extraFlag = ""
    if ($ImageOnly) { $extraFlag = "--image-only" }

    Write-Host "WSL2 + Podman detected! Launching local build at $wslPath ..." -ForegroundColor Green
    wsl bash -c "cd '$wslPath' && chmod +x scripts/build-local.sh && ./scripts/build-local.sh '$Variant' $extraFlag"
    exit $LASTEXITCODE
}

Write-Host ""
Write-Host "No WSL2 distro with Podman is installed on this PC." -ForegroundColor Yellow
Write-Host "Recommended: Build your bootable universal ISO in the cloud (GitHub Actions, zero installs):" -ForegroundColor Green
Write-Host ""
Write-Host "  1. Create an empty repo named 'velox-os' on GitHub."
Write-Host "  2. Run these commands:"
Write-Host "       cd $RepoRoot"
Write-Host "       git add -A"
Write-Host "       git commit -m `"Initial VeloxOS build pipeline`""
Write-Host "       git remote add origin https://github.com/<your-username>/velox-os.git"
Write-Host "       git push -u origin main"
Write-Host "  3. On GitHub -> Actions:"
Write-Host "       - Wait for 'Build VeloxOS Images' to push ghcr.io/<your-username>/velox-os:$Variant"
Write-Host "       - Run 'Build Universal ISO' (select variant '$Variant') and download VeloxOS-$Variant.iso"
Write-Host ""
Write-Host "Optional local build: run 'wsl --install -d FedoraLinux-42', install podman inside WSL2, then re-run this script."
