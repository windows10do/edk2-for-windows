#requires -Version 5.1
<#
.SYNOPSIS
  Installs and prepares a Windows EDK II development environment.

.DESCRIPTION
  Detects tools before installing them. WinGet is bootstrapped through
  Microsoft's Microsoft.WinGet.Client PowerShell module when it is missing.
  Installs Git, Python, NASM, LLVM, MSYS2/GCC, and Visual Studio Build Tools;
  clones/updates EDK II; initializes submodules; and optionally builds OVMF.

.NOTES
  Run from an elevated Windows PowerShell 5.1 or PowerShell 7 session.
  Internet access is required for missing dependencies and EDK II source.
  This script is an online installer, not an offline package.
#>

[CmdletBinding()]
param(
    [string]$InstallPath = 'C:\EDK2',
    [switch]$BuildOvmf,
    [switch]$SkipVisualStudio,
    [switch]$SkipGcc,
    [switch]$SkipEfiBuild,
    [switch]$UpdateEfiSource
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LogDirectory = Join-Path $env:ProgramData 'EDK2-Developer-Setup\Logs'
$null = New-Item -ItemType Directory -Path $LogDirectory -Force
$LogFile = Join-Path $LogDirectory ("Setup-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Start-Transcript -Path $LogFile -Force | Out-Null

function Write-Info {
    param([Parameter(Mandatory)][string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-Good {
    param([Parameter(Mandatory)][string]$Message)
    Write-Host "[ OK ] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([Parameter(Mandatory)][string]$Message)
    Write-Host "[WARN] $Message" -ForegroundColor Yellow
}

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    if (-not $isAdmin) {
        throw 'Please open PowerShell with Run as administrator and run Setup.ps1 again.'
    }
}

function Refresh-ProcessPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = @($machinePath, $userPath) -join ';'
}

function Get-CommandPath {
    param([Parameter(Mandatory)][string]$Name)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandType -eq 'Application' } |
        Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-CommandVersion {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string[]]$Arguments = @('--version')
    )

    $exe = Get-CommandPath -Name $Name
    if (-not $exe) { return $false }

    try {
        $null = & $exe @Arguments 2>&1
        return ($LASTEXITCODE -eq 0)
    }
    catch {
        return $false
    }
}

function Ensure-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
    catch {
        Write-Warn "Could not explicitly set TLS 1.2: $($_.Exception.Message)"
    }
}

function Ensure-WinGet {
    Write-Info 'Checking Windows Package Manager (winget)...'
    Refresh-ProcessPath

    if (Test-CommandVersion -Name 'winget' -Arguments @('--version')) {
        Write-Good 'WinGet is already installed.'
        return
    }

    Write-Warn 'WinGet is missing. Attempting Microsoft's supported App Installer bootstrap.'

    Ensure-Tls12
    try {
        # Microsoft distributes WinGet as part of the App Installer package.
        # The Microsoft.WinGet.Client module exposes Install-WinGetPackageManager.
        if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' `
                -Force -Scope AllUsers | Out-Null
        }

        $gallery = Get-PSRepository -Name PSGallery -ErrorAction SilentlyContinue
        if (-not $gallery) {
            Register-PSRepository -Default -ErrorAction Stop
        }

        $module = Get-Module -ListAvailable -Name Microsoft.WinGet.Client |
            Sort-Object Version -Descending |
            Select-Object -First 1

        if (-not $module) {
            Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery `
                -Scope AllUsers -Force -AllowClobber -Confirm:$false
        }

        Import-Module Microsoft.WinGet.Client -Force -ErrorAction Stop

        $installCommand = Get-Command Install-WinGetPackageManager -ErrorAction SilentlyContinue
        if (-not $installCommand) {
            throw 'Microsoft.WinGet.Client did not provide Install-WinGetPackageManager.'
        }

        Install-WinGetPackageManager -Force -ErrorAction Stop | Out-Host
        Refresh-ProcessPath

        # On some Windows builds the package registration is not visible
        # until the App Execution Alias path is added to this process.
        $aliasPath = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
        if ((Test-Path $aliasPath) -and ($env:Path -notlike "*$aliasPath*")) {
            $env:Path = "$aliasPath;$env:Path"
        }

        if (-not (Test-CommandVersion -Name 'winget' -Arguments @('--version'))) {
            throw 'App Installer bootstrap completed, but winget.exe is still unavailable. Sign out/in or install App Installer from Microsoft Store, then rerun.'
        }

        Write-Good 'WinGet was installed successfully.'
    }
    catch {
        throw @"
Unable to install WinGet automatically.
WinGet is distributed by Microsoft as part of App Installer. Install or update
Microsoft App Installer using Microsoft Store or your organization's approved
deployment method, then rerun this setup.

Underlying error: $($_.Exception.Message)
"@
    }
}

function Invoke-WinGetInstall {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$DisplayName,
        [string]$CheckCommand,
        [string[]]$CheckArguments = @('--version'),
        [switch]$Override
    )

    Refresh-ProcessPath
    if ($CheckCommand -and (Test-CommandVersion -Name $CheckCommand -Arguments $CheckArguments)) {
        Write-Good "$DisplayName is already available."
        return
    }

    Write-Info "Installing or repairing $DisplayName ($Id)..."
    $wingetArgs = @(
        'install', '--id', $Id, '--exact',
        '--silent', '--disable-interactivity',
        '--accept-package-agreements',
        '--accept-source-agreements'
    )
    if ($Override) { $wingetArgs += @('--override', '--wait --quiet --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended') }

    & winget @wingetArgs
    $code = $LASTEXITCODE

    # WinGet may return a reboot-required code. Do not silently treat arbitrary
    # nonzero exit codes as success.
    if ($code -ne 0 -and $code -ne 3010) {
        throw "WinGet failed to install $DisplayName (exit code $code)."
    }

    Refresh-ProcessPath
    if ($CheckCommand -and -not (Test-CommandVersion -Name $CheckCommand -Arguments $CheckArguments)) {
        Write-Warn "$DisplayName was installed, but '$CheckCommand' is not yet discoverable in PATH."
    }
    else {
        Write-Good "$DisplayName installation completed."
    }
}

function Ensure-Msys2Gcc {
    if ($SkipGcc) {
        Write-Info 'Skipping MSYS2/GCC as requested.'
        return
    }

    $msysRoot = 'C:\msys64'
    $gcc = Join-Path $msysRoot 'ucrt64\bin\gcc.exe'
    $gpp = Join-Path $msysRoot 'ucrt64\bin\g++.exe'
    $bash = Join-Path $msysRoot 'usr\bin\bash.exe'

    if (-not (Test-Path $bash)) {
        Invoke-WinGetInstall -Id 'MSYS2.MSYS2' -DisplayName 'MSYS2'
    }

    if (-not (Test-Path $bash)) {
        throw "MSYS2 was not found at $bash after installation."
    }

    Write-Info 'Updating MSYS2 package database and installing GCC/G++...'
    & $bash -lc 'pacman -Syu --noconfirm'
    if ($LASTEXITCODE -ne 0) {
        Write-Warn 'MSYS2 update requested a restart or shell restart; retrying package installation.'
    }

    # Run package install separately; MSYS2 may update its runtime in the first call.
    & $bash -lc 'pacman -S --needed --noconfirm mingw-w64-ucrt-x86_64-gcc'
    if ($LASTEXITCODE -ne 0) {
        throw 'MSYS2 could not install mingw-w64-ucrt-x86_64-gcc.'
    }

    if (-not (Test-Path $gcc) -or -not (Test-Path $gpp)) {
        throw 'MSYS2 package installation finished, but gcc.exe or g++.exe is missing.'
    }

    Add-MachinePath -Directory (Join-Path $msysRoot 'ucrt64\bin')
    Refresh-ProcessPath
    Write-Good 'GCC and G++ are installed.'
}

function Add-MachinePath {
    param([Parameter(Mandatory)][string]$Directory)

    if (-not (Test-Path $Directory)) { return }

    $current = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $parts = @($current -split ';' | Where-Object { $_ })
    if ($parts -notcontains $Directory) {
        $newPath = (@($parts) + $Directory) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'Machine')
        Write-Info "Added to system PATH: $Directory"
    }
}

function Ensure-VisualStudioBuildTools {
    if ($SkipVisualStudio) {
        Write-Info 'Skipping Visual Studio Build Tools as requested.'
        return
    }

    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vsInstall = $null

    if (Test-Path $vswhere) {
        $vsInstall = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
    }

    if ($vsInstall) {
        Write-Good "Visual Studio C++ Build Tools already installed: $vsInstall"
        return
    }

    Write-Info 'Installing Visual Studio 2022 Build Tools with the x64 C++ toolchain...'
    Invoke-WinGetInstall -Id 'Microsoft.VisualStudio.2022.BuildTools' `
        -DisplayName 'Visual Studio 2022 Build Tools' `
        -CheckCommand 'cl' -CheckArguments @('/?') -Override

    if (-not (Test-Path $vswhere)) {
        Write-Warn 'Visual Studio Build Tools installer ran, but vswhere.exe was not found. Verify the Visual Studio installation.'
    }
}

function Ensure-Edk2Source {
    $repo = Join-Path $InstallPath 'edk2'
    $gitDir = Join-Path $repo '.git'

    if (-not (Test-Path $gitDir)) {
        if (Test-Path $repo) {
            throw "The destination $repo exists but is not an EDK II Git repository. Move it or choose another -InstallPath."
        }

        Write-Info "Cloning TianoCore EDK II into $repo..."
        $parent = Split-Path $repo -Parent
        $null = New-Item -ItemType Directory -Path $parent -Force
        & git clone https://github.com/tianocore/edk2.git $repo
        if ($LASTEXITCODE -ne 0) { throw 'Git clone of EDK II failed.' }
    }
    elseif ($UpdateEfiSource) {
        Write-Info 'Updating existing EDK II checkout...'
        Push-Location $repo
        try {
            & git pull --ff-only
            if ($LASTEXITCODE -ne 0) { throw 'git pull failed; local changes may exist.' }
        }
        finally { Pop-Location }
    }
    else {
        Write-Good 'EDK II source already exists; leaving its current revision unchanged.'
    }

    Write-Info 'Initializing and updating EDK II submodules...'
    Push-Location $repo
    try {
        & git submodule update --init --recursive
        if ($LASTEXITCODE -ne 0) { throw 'EDK II submodule initialization failed.' }
    }
    finally { Pop-Location }

    return $repo
}

function Build-EfiBaseTools {
    param([Parameter(Mandatory)][string]$Repo)

    if ($SkipEfiBuild) {
        Write-Info 'Skipping EDK II BaseTools build as requested.'
        return
    }

    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) {
        Write-Warn 'vswhere.exe is unavailable; cannot reliably locate the Visual Studio developer environment. Skipping BaseTools build.'
        return
    }

    $vsInstall = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
    if (-not $vsInstall) {
        Write-Warn 'Visual Studio C++ tools are not detected; skipping BaseTools build.'
        return
    }

    $devCmd = Join-Path $vsInstall 'Common7\Tools\VsDevCmd.bat'
    if (-not (Test-Path $devCmd)) {
        Write-Warn 'VsDevCmd.bat not found; skipping BaseTools build.'
        return
    }

    Write-Info 'Building EDK II BaseTools using the Visual Studio x64 environment...'
    $baseTools = Join-Path $Repo 'BaseTools'
    $command = 'call "{0}" -arch=x64 && cd /d "{1}" && nmake' -f $devCmd, $baseTools
    & cmd.exe /d /s /c $command
    if ($LASTEXITCODE -ne 0) {
        throw "EDK II BaseTools build failed (exit code $LASTEXITCODE)."
    }

    Write-Good 'EDK II BaseTools build completed.'
}

function Build-Ovmf {
    param([Parameter(Mandatory)][string]$Repo)

    if (-not $BuildOvmf) { return }

    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) {
        throw 'OVMF build requested, but Visual Studio vswhere.exe is missing.'
    }

    $vsInstall = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
    if (-not $vsInstall) { throw 'OVMF build requested, but Visual Studio C++ tools are not installed.' }

    $devCmd = Join-Path $vsInstall 'Common7\Tools\VsDevCmd.bat'
    $buildCmd = Join-Path $Repo 'edksetup.bat'
    if (-not (Test-Path $buildCmd)) { throw "edksetup.bat not found in $Repo." }

    Write-Info 'Building OVMF X64 (VS2022, RELEASE)...'
    $command = 'call "{0}" -arch=x64 && cd /d "{1}" && call edksetup.bat && build -a X64 -t VS2022 -b RELEASE -p OvmfPkg\OvmfPkgX64.dsc' -f $devCmd, $Repo
    & cmd.exe /d /s /c $command
    if ($LASTEXITCODE -ne 0) {
        throw "OVMF build failed (exit code $LASTEXITCODE)."
    }

    Write-Good 'OVMF X64 build completed.'
}

function Show-Report {
    Write-Host ''
    Write-Host '========== EDK2 Developer Setup Report ==========' -ForegroundColor White
    $checks = @(
        @{ Name = 'WinGet'; Command = 'winget'; Args = @('--version') },
        @{ Name = 'Git'; Command = 'git'; Args = @('--version') },
        @{ Name = 'Python'; Command = 'python'; Args = @('--version') },
        @{ Name = 'NASM'; Command = 'nasm'; Args = @('-v') },
        @{ Name = 'Clang'; Command = 'clang'; Args = @('--version') },
        @{ Name = 'Clang++'; Command = 'clang++'; Args = @('--version') },
        @{ Name = 'GCC'; Command = 'gcc'; Args = @('--version') },
        @{ Name = 'G++'; Command = 'g++'; Args = @('--version') }
    )

    foreach ($check in $checks) {
        if (Test-CommandVersion -Name $check.Command -Arguments $check.Args) {
            Write-Good $check.Name
        }
        else {
            Write-Warn "$($check.Name) not detected in this PowerShell session."
        }
    }

    Write-Host "EDK II source: $(Join-Path $InstallPath 'edk2')"
    Write-Host "Log file: $LogFile"
    Write-Host '=================================================' -ForegroundColor White
}

try {
    Write-Host ''
    Write-Host 'EDK2 Developer Setup' -ForegroundColor White
    Write-Host 'Dependency detection and installation' -ForegroundColor White
    Write-Host ''

    Assert-Administrator
    Ensure-Tls12
    $null = New-Item -ItemType Directory -Path $InstallPath -Force

    # WinGet is checked/bootstrapped before any WinGet package operations.
    Ensure-WinGet

    Invoke-WinGetInstall -Id 'Git.Git' -DisplayName 'Git' -CheckCommand 'git'
    Invoke-WinGetInstall -Id 'Python.Python.3.12' -DisplayName 'Python 3.12' `
        -CheckCommand 'python' -CheckArguments @('--version')
    Invoke-WinGetInstall -Id 'NASM.NASM' -DisplayName 'NASM' `
        -CheckCommand 'nasm' -CheckArguments @('-v')
    Invoke-WinGetInstall -Id 'LLVM.LLVM' -DisplayName 'LLVM/Clang' `
        -CheckCommand 'clang' -CheckArguments @('--version')

    Ensure-Msys2Gcc
    Ensure-VisualStudioBuildTools

    Refresh-ProcessPath

    $repo = Ensure-Edk2Source
    Build-EfiBaseTools -Repo $repo
    Build-Ovmf -Repo $repo

    Show-Report

    Write-Host ''
    Write-Good 'Setup process completed.'
    Write-Host "Installation directory: $InstallPath"
    Write-Host "Transcript: $LogFile"
}
catch {
    Write-Host ''
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "See log: $LogFile" -ForegroundColor Yellow
    exit 1
}
finally {
    try { Stop-Transcript | Out-Null } catch {}
}
