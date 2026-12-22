# EDK2 Developer Setup

A Windows x64 setup manager for preparing an EDK II development environment.
The MSI is built by GitHub Actions; when launched on the target PC, the setup
manager checks for prerequisites and installs missing components.

## What it manages

- Windows Package Manager (`winget`)
- Git
- Python 3
- NASM
- LLVM/Clang and Clang++
- MSYS2 with GCC and G++
- ACPICA `iasl` (if configured in the setup script)
- EDK II source and submodules
- EDK II BaseTools
- Optional OVMF X64 build using the Visual Studio toolchain

> Important: `winget` is a prerequisite manager, not a prerequisite that can
> always be assumed to exist. `src/Setup.ps1` must call its `Ensure-WinGet`
> bootstrap function before using `winget`. On supported Windows versions,
> this function should first check `Get-Command winget.exe`, then install or
> repair Microsoft's **App Installer** package when absent, and finally
> re-check `winget --version`. The setup must stop with a clear error if the
> Windows edition cannot install App Installer or the machine is offline.
>
> Do not attempt to install WinGet by downloading an arbitrary executable.
> WinGet is distributed as part of Microsoft's App Installer package.
> App Installer may also require its framework dependencies on older Windows
> installations.

## Repository layout

```text
EDK2-Developer-Setup/
├── .github/
│   └── workflows/
│       └── build.yml
├── installer/
│   └── Product.wxs
├── src/
│   ├── Setup.ps1
│   └── Launch-Setup.cmd
└── README.md
```

The workflow below expects `installer/Product.wxs`, `src/Setup.ps1`, and
`src/Launch-Setup.cmd`. If your WiX source is named `Product.wxs` at the
repository root instead, change the `wix build` input path in `build.yml`.

## Build the MSI with GitHub Actions

1. Push the repository to GitHub.
2. Open **Actions**.
3. Select **Build EDK2 Developer Setup MSI**.
4. Choose **Run workflow**, or push to the `main` branch.
5. Download the `EDK2-Developer-Setup-MSI` artifact from the completed run.

The workflow validates the PowerShell setup script, builds the MSI with WiX,
checks that the output exists, and uploads it as a workflow artifact.

## WinGet bootstrap behavior

The setup engine should follow this order:

1. Check whether `winget.exe` is available.
2. If available, run `winget --version` and continue.
3. If missing, check whether Microsoft App Installer can be provisioned on
   this Windows installation.
4. Install/repair App Installer using Microsoft's supported distribution
   mechanism and required framework dependencies.
5. Refresh the process PATH / app execution alias visibility.
6. Check `winget.exe` and `winget --version` again.
7. If still unavailable, stop and display an actionable error instead of
   silently skipping dependency installation.

A machine without internet access cannot download missing dependencies.
For managed or restricted PCs, an administrator may need to provision App
Installer through the Microsoft Store or an organization-approved package
deployment method.

## Important implementation notes

- The MSI installs the setup manager; it is not an offline bundle of every
  compiler and SDK.
- The setup script runs on the user's PC and performs prerequisite detection.
- Check each tool independently. For GCC and G++, verify both `gcc --version`
  and `g++ --version`; do not assume one executable guarantees the other.
- Refresh environment variables after installations. A new process may be
  required for updated PATH entries and App Execution Aliases.
- Use pinned, trusted package identifiers and verify installer exit codes.
- EDK II toolchain support depends on the selected platform and build target.
  Installing GCC and Clang does not make every EDK II platform buildable with
  every compiler. The workflow's MSI build does not itself compile OVMF.
- Run the setup manager with administrator privileges only when required.
  Do not disable PowerShell execution policy machine-wide.

## Local MSI build

Install the .NET SDK and WiX CLI, then run from the repository root:

```powershell
dotnet tool install --global wix --version 7.0.1
wix --version
wix build installer/Product.wxs -arch x64 -o dist/EDK2-Developer-Setup.msi
```
