# EDK2 Developer Setup

A Windows x64 MSI that installs a small dependency-manager application. When the manager is opened, it scans the computer and installs missing development tools. It also clones EDK II, prepares the Python build environment, compiles BaseTools, and can build the OVMF X64 firmware target.

## Included checks and installers

| Component | How it is handled |
|---|---|
| Python 3.13 | Installed with WinGet when missing |
| Git | Installed with WinGet when missing |
| NASM | Installed with WinGet when missing |
| LLVM Clang and Clang++ | Installed with WinGet when missing |
| MSYS2 UCRT64 GCC and G++ | MSYS2 is installed with WinGet; GCC/G++ are installed with pacman |
| Visual Studio 2022 C++ Build Tools | Installed with WinGet when missing; includes the recommended C++ toolchain components |
| iASL | Downloads the last ACPICA Windows binary package (2025-08-07) when missing |
| EDK II | Cloned from `https://github.com/tianocore/edk2.git`; submodules initialized |

## Important notes

- The MSI installs the manager, not a giant offline copy of every compiler. The manager downloads missing packages when it is run.
- Windows x64 and administrator permission are required.
- Windows Package Manager (`winget`, distributed through Microsoft App Installer) and an internet connection are required for dependency installation.
- Visual Studio 2022 C++ Build Tools is included because it is the straightforward native Windows toolchain for the `VS2022` EDK II build target.
- GCC/G++ from MSYS2 and Clang are installed as additional compiler toolchains. Their presence does not mean every EDK II platform automatically supports every compiler configuration.
- ACPICA discontinued publishing Windows binary packages after 2026-09-30. The manager therefore uses the final published Windows iASL binary package from 2025-08-07. Treat it as a legacy optional tool and verify whether a project requires a newer ASL compiler.
- The installer does not silently modify existing tool installations. It only installs components that fail the manager's detection checks. Machine PATH and `NASM_PREFIX` are configured after installation. Uninstalling the MSI removes the manager, not shared compilers or the EDK II workspace.
- A reboot or a new terminal window may be needed after Visual Studio or compiler installation so Windows processes pick up the changed environment.

## Build the MSI on GitHub Actions

1. Create a GitHub repository and push this project to the `main` branch.
2. Open **Actions**.
3. Run **Build EDK2 Developer Setup MSI**, or push a commit to `main`.
4. Download the `EDK2-Developer-Setup-MSI` artifact from the completed workflow run.

The workflow compiles `EDK2-Developer-Setup.msi` using WiX Toolset 7 and checks the PowerShell source for syntax errors before packaging it.

## Install and use

1. Install `EDK2-Developer-Setup.msi`.
2. Open **EDK2 Developer Setup** from the Start menu. Approve the UAC prompt.
3. Click **Install missing dependencies**.
4. Click **Clone / update EDK II** to fetch the source and prepare its Python virtual environment.
5. Click **Build BaseTools**.
6. Click **Build OVMF X64** to compile `OvmfPkg/OvmfPkgX64.dsc` with the VS2022 toolchain.

Default EDK II workspace: `C:\EDK2\edk2`

Python virtual environment: `C:\EDK2\venv`

Log file: `%ProgramData%\EDK2DeveloperSetup\setup.log`

## Project layout

```text
EDK2-Developer-Setup/
├── .github/workflows/build.yml
├── src/
│   ├── Setup.ps1
│   └── Launch-Setup.cmd
├── Product.wxs
└── README.md
```

## License and trademarks

EDK II is maintained by TianoCore and is not owned by this project. Visual Studio, Python, Git, LLVM, NASM, MSYS2, and ACPICA retain their respective licenses and trademarks. This installer is an independent community setup utility.
