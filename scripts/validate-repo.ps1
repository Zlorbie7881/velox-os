<#
.SYNOPSIS
    Static validator for the VeloxOS repository (Windows PowerShell 5.1 compatible).
    Checks:
      1. All required files exist
      2. Pure LF (no CRLF) line endings on all Linux scripts, configs, Containerfile, YAML, TOML
      3. PowerShell AST syntax check on scripts/*.ps1
      4. Python syntax check on system_files/usr/libexec/velox/velox-adaptive.py (if python is available)
      5. Key invariants in Containerfile, iso/config.toml (no /var mountpoint with btrfs), and workflows
#>
$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$Errors = New-Object System.Collections.Generic.List[string]
$Warnings = New-Object System.Collections.Generic.List[string]

Write-Host "=== VeloxOS Static Validator ===" -ForegroundColor Cyan
Write-Host "Root: $RepoRoot"
Write-Host ""

# 1. Required files check
$RequiredFiles = @(
    ".gitignore",
    ".gitattributes",
    "LICENSE",
    "README.md",
    "Containerfile",
    "Justfile",
    "docs\ARCHITECTURE.md",
    "build_files\build-hwcaps.sh",
    "build_files\01-kernel.sh",
    "build_files\02-packages.sh",
    "build_files\03-gpu.sh",
    "build_files\04-desktop-and-tuning.sh",
    "build_files\05-cleanup-and-initramfs.sh",
    "system_files\etc\scx_loader\config.toml",
    "system_files\etc\velox\adaptive.conf",
    "system_files\etc\profile.d\80-velox-defaults.sh",
    "system_files\etc\xdg\kwinrc",
    "system_files\etc\xdg\kdeglobals",
    "system_files\usr\lib\bootc\kargs.d\10-velox-core.toml",
    "system_files\usr\lib\modules-load.d\ntsync.conf",
    "system_files\usr\lib\udev\rules.d\99-ntsync.rules",
    "system_files\usr\lib\udev\rules.d\60-velox-iosched.rules",
    "system_files\usr\lib\sysctl.d\99-velox-performance.conf",
    "system_files\usr\lib\systemd\zram-generator.conf",
    "system_files\usr\lib\systemd\system\velox-adaptive.service",
    "system_files\usr\lib\systemd\system\velox-hw-detect.service",
    "system_files\usr\lib\systemd\system\velox-firstboot.service",
    "system_files\usr\libexec\velox\velox-adaptive.py",
    "system_files\usr\libexec\velox\velox-hw-detect.sh",
    "system_files\usr\libexec\velox\velox-firstboot.sh",
    "system_files\usr\bin\veloxctl",
    "system_files\usr\bin\velox-run",
    "system_files\usr\share\pipewire\pipewire.conf.d\10-velox-lowlatency.conf",
    "system_files\usr\share\pipewire\pipewire-pulse.conf.d\10-velox-lowlatency.conf",
    "system_files\usr\share\velox\distrobox\dev-arch.ini",
    "system_files\usr\share\velox\distrobox\dev-ubuntu.ini",
    "system_files\usr\share\velox\just\velox.just",
    "iso\config.toml",
    ".github\workflows\build-os.yml",
    ".github\workflows\build-iso.yml",
    "scripts\build-local.sh",
    "scripts\build-windows.ps1",
    "scripts\validate-repo.ps1"
)

$MissingCount = 0
foreach ($rel in $RequiredFiles) {
    $full = Join-Path $RepoRoot $rel
    if (-not (Test-Path $full)) {
        $Errors.Add("MISSING: $rel")
        $MissingCount++
    }
}
Write-Host ("[Check 1] Required files: {0}/{1} present" -f ($RequiredFiles.Count - $MissingCount), $RequiredFiles.Count)

# 2. Pure LF line endings on non-.ps1 files
$CrlfFiles = New-Object System.Collections.Generic.List[string]
$AllFiles = Get-ChildItem -Path $RepoRoot -Recurse -File | Where-Object {
    $_.FullName -notmatch '\\\.git\\' -and $_.Extension -ne '.ps1' -and $_.Extension -notin @('.iso', '.img', '.qcow2', '.png', '.jpg')
}
foreach ($f in $AllFiles) {
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    for ($i = 0; $i -lt ($bytes.Length - 1); $i++) {
        if ($bytes[$i] -eq 13 -and $bytes[$i + 1] -eq 10) {
            $relPath = $f.FullName.Substring($RepoRoot.Length + 1)
            $CrlfFiles.Add($relPath)
            break
        }
    }
}
if ($CrlfFiles.Count -gt 0) {
    foreach ($cf in $CrlfFiles) {
        $Errors.Add("CRLF line endings found (must be LF): $cf")
    }
    Write-Host ("[Check 2] Line endings: {0} file(s) have CRLF" -f $CrlfFiles.Count) -ForegroundColor Red
} else {
    Write-Host ("[Check 2] Line endings: OK ({0} Linux/text files checked, 0 CRLF)" -f $AllFiles.Count) -ForegroundColor Green
}

# 3. PowerShell AST syntax check
$PsFiles = Get-ChildItem -Path (Join-Path $RepoRoot "scripts") -Filter "*.ps1" -File
$PsErrCount = 0
foreach ($psf in $PsFiles) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($psf.FullName, [ref]$tokens, [ref]$parseErrors) | Out-Null
    if ($parseErrors -and $parseErrors.Count -gt 0) {
        foreach ($pe in $parseErrors) {
            $Errors.Add("PS SYNTAX ERROR in $($psf.Name): $($pe.Message)")
            $PsErrCount++
        }
    }
}
Write-Host ("[Check 3] PowerShell AST syntax: {0} file(s), {1} error(s)" -f $PsFiles.Count, $PsErrCount)

# 4. Python syntax check (if python/py available)
$PyScript = Join-Path $RepoRoot "system_files\usr\libexec\velox\velox-adaptive.py"
$PyCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $PyCmd) { $PyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
if ($PyCmd) {
    & $PyCmd.Source -m py_compile $PyScript 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        $Errors.Add("PYTHON SYNTAX ERROR in velox-adaptive.py")
        Write-Host "[Check 4] Python syntax: FAILED" -ForegroundColor Red
    } else {
        Write-Host "[Check 4] Python syntax: OK ($($PyCmd.Name))" -ForegroundColor Green
    }
    # Clean __pycache__ generated during validation
    $PyCache = Join-Path (Split-Path -Parent $PyScript) "__pycache__"
    if (Test-Path $PyCache) { Remove-Item -Recurse -Force $PyCache }
} else {
    $Warnings.Add("Python not found on host; skipped py_compile for velox-adaptive.py")
    Write-Host "[Check 4] Python syntax: SKIPPED (python not installed)" -ForegroundColor Yellow
}

# 5. Domain invariants check
$Containerfile = Get-Content -Raw (Join-Path $RepoRoot "Containerfile")
if ($Containerfile -notmatch 'RUN bootc container lint') {
    $Errors.Add("INVARIANT: Containerfile missing 'RUN bootc container lint'")
}
if ($Containerfile -notmatch 'glibc-hwcaps/x86-64-v3') {
    $Errors.Add("INVARIANT: Containerfile missing glibc-hwcaps/x86-64-v3 stage")
}

$HwcapsSh = Get-Content -Raw (Join-Path $RepoRoot "build_files\build-hwcaps.sh")
$ZstdVersionMatch = [regex]::Match($HwcapsSh, '(?m)^ZSTD_VER="(?<version>\d+\.\d+\.\d+)"$')
$ZstdVersion = if ($ZstdVersionMatch.Success) {
    [version]$ZstdVersionMatch.Groups["version"].Value
} else {
    [version]"0.0.0"
}
if ($ZstdVersion -lt [version]"1.6.0") {
    $Errors.Add("INVARIANT: build-hwcaps.sh must use zstd >= 1.6.0 to match the Fedora 45 libzstd ABI")
}

$IsoConfig = Get-Content -Raw (Join-Path $RepoRoot "iso\config.toml")
if ($IsoConfig -notmatch '\[customizations\.installer\.kickstart\]') {
    $Errors.Add("INVARIANT: iso/config.toml missing [customizations.installer.kickstart]")
}
if ($IsoConfig -match 'mountpoint\s*=\s*"/var') {
    $Errors.Add("INVARIANT: iso/config.toml has forbidden /var mountpoint with btrfs")
}
if ($IsoConfig -match '(?m)^rootfs\s*=') {
    $Errors.Add("INVARIANT: iso/config.toml should pass --rootfs btrfs on CLI, not rootfs = under [customizations]")
}

$BuildIsoYml = Get-Content -Raw (Join-Path $RepoRoot ".github\workflows\build-iso.yml")
if ($BuildIsoYml -notmatch 'anaconda-iso') {
    $Errors.Add("INVARIANT: build-iso.yml missing --type anaconda-iso")
}
if ($BuildIsoYml -notmatch '--rootfs btrfs') {
    $Errors.Add("INVARIANT: build-iso.yml missing --rootfs btrfs")
}
if ($BuildIsoYml -notmatch 'bootc-image-builder') {
    $Errors.Add("INVARIANT: build-iso.yml missing bootc-image-builder")
}

$BuildLocalSh = Get-Content -Raw (Join-Path $RepoRoot "scripts\build-local.sh")
if ($BuildLocalSh -notmatch '--rootfs btrfs') {
    $Errors.Add("INVARIANT: scripts/build-local.sh missing --rootfs btrfs")
}

$BuildOsYml = Get-Content -Raw (Join-Path $RepoRoot ".github\workflows\build-os.yml")
foreach ($v in @("latest", "compat", "nvidia-open")) {
    if ($BuildOsYml -notmatch "variant:\s*$v") {
        $Errors.Add("INVARIANT: build-os.yml missing matrix variant '$v'")
    }
}
if ($BuildOsYml -notmatch 'sudo podman login') {
    $Errors.Add("INVARIANT: build-os.yml missing rootful 'sudo podman login'")
}
if ($BuildOsYml -notmatch '--digestfile') {
    $Errors.Add("INVARIANT: build-os.yml missing --digestfile on podman push")
}
if ($BuildOsYml -notmatch 'actions/checkout@v7') {
    $Errors.Add("INVARIANT: build-os.yml should use Node 24 actions/checkout@v7")
}

$KernelSh = Get-Content -Raw (Join-Path $RepoRoot "build_files\01-kernel.sh")
if ($KernelSh -match 'enable_copr\s+"kernel-cachyos-lts"|copr\s+enable\s+bieszczaders/kernel-cachyos-lts') {
    $Errors.Add("INVARIANT: 01-kernel.sh references nonexistent COPR repo bieszczaders/kernel-cachyos-lts")
}
if ($KernelSh -match '(?m)^(?!\s*#).*scx-scheds-git') {
    $Errors.Add("INVARIANT: 01-kernel.sh must not install conflicting scx-scheds-git alongside scx-scheds")
}

$PkgsSh = Get-Content -Raw (Join-Path $RepoRoot "build_files\02-packages.sh")
if ($PkgsSh -match '(?m)^\s*mesa-va-drivers\s*\\?\s*$') {
    $Errors.Add("INVARIANT: 02-packages.sh must not install mesa-va-drivers (conflicts with mesa-va-drivers-freeworld)")
}

$GpuSh = Get-Content -Raw (Join-Path $RepoRoot "build_files\03-gpu.sh")
if ($GpuSh -match '(?m)^\s*mesa-va-drivers\s*\\?\s*$') {
    $Errors.Add("INVARIANT: 03-gpu.sh must not install mesa-va-drivers (conflicts with mesa-va-drivers-freeworld)")
}

Write-Host "[Check 5] Architecture & CI invariants: checked"

# Summary
Write-Host ""
if ($Warnings.Count -gt 0) {
    foreach ($w in $Warnings) { Write-Host "WARN: $w" -ForegroundColor Yellow }
}
if ($Errors.Count -gt 0) {
    foreach ($e in $Errors) { Write-Host "ERROR: $e" -ForegroundColor Red }
    Write-Host ""
    Write-Host ("VALIDATION FAILED with {0} error(s)." -f $Errors.Count) -ForegroundColor Red
    exit 1
}

Write-Host "VALIDATION PASSED: 0 errors." -ForegroundColor Green
exit 0
