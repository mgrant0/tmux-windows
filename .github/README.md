# tmux for Windows

[tmux](https://github.com/tmux/tmux) is a terminal multiplexer. The native
Windows build runs as a single executable, `tmux.exe`, without Cygwin, MSYS2
or WSL. Panes can run `cmd.exe`, PowerShell, Git Bash or any other console
program. Sessions keep running when you detach or your SSH connection drops.

The Windows build follows tmux's `master` branch. A compatibility layer in
[`win32/compat`](../win32/compat) provides the POSIX calls tmux needs, and
`win32/regress` contains its tests. The four places that start a process call
the compatibility layer instead of `fork()`. The layer also defines what
counts as an absolute path through `tmux.h`.

![tmux on Windows: cmd.exe, PowerShell and bash in one window](../win32/tmux-on-windows.gif)

## Install

### Quick install

Run this command in PowerShell.

    irm https://raw.githubusercontent.com/tmux/tmux-windows/main/win32/install.ps1 | iex

This installs the latest regular release, or the latest preview if no
regular release is available. Run the same command again to update.

### Two-step install

Download the installer first if you want to read the script or pass options
such as `-Preview` or `-Version`.

#### Step 1. Download the installer

In PowerShell, save [`install.ps1`](../win32/install.ps1) to the current folder.

    irm https://raw.githubusercontent.com/tmux/tmux-windows/main/win32/install.ps1 -OutFile install.ps1

#### Step 2. Run the installer

In the same PowerShell window, run **one** of the commands below.

**Latest regular release.** This is the default. If no regular release is
available, the installer uses the latest preview.

    powershell -ExecutionPolicy Bypass -File install.ps1

**Newest build, including previews.** Add `-Preview` to get whichever build
was published most recently.

    powershell -ExecutionPolicy Bypass -File install.ps1 -Preview

**Specific build.** Copy a tag from
[Releases](https://github.com/tmux/tmux-windows/releases) and replace
`REPLACE-WITH-TAG` below. Tags starting with `preview-` select previews.

    powershell -ExecutionPolicy Bypass -File install.ps1 -Version 'REPLACE-WITH-TAG'

The installer downloads the build for your machine (x64 or Arm64), verifies
its SHA-256 checksum, installs `tmux.exe` in `%LOCALAPPDATA%\Programs\tmux`
and adds that folder to your `PATH`. It requires no administrator rights.
Run `tmux` in a new Command Prompt, PowerShell or Windows Terminal window,
or over SSH to a Windows machine.

To update tmux, rerun the saved installer. If using `-Version`, specify the
tag for the build to install. Download the script again to get the latest
version of the installer itself. A running tmux server continues to use the
build it started with until you stop it with `tmux kill-server`.

The script also accepts `-Dir` to choose an installation folder, `-NoPath` to
skip the `PATH` update and `-Uninstall` to remove tmux.

To install manually, download the ZIP file for your machine from Releases,
extract it and put `tmux.exe` in a folder on your `PATH`. The executable is
self-contained. To update, run `tmux kill-server` and replace `tmux.exe`.

tmux requires Windows 10 version 1903 or later. Every change is tested on
Windows Server 2022 and 2025 (x64) and Windows 11 (Arm64).

- The configuration file is `%USERPROFILE%\.tmux.conf` (or
  `%USERPROFILE%\.config\tmux\tmux.conf`). A configuration for all users can
  go in an `etc` folder beside `tmux.exe`.
- New panes run `cmd.exe` by default. To open Windows PowerShell in a new
  window from a shell inside tmux, run `tmux new-window powershell`.
  To make PowerShell 7 the default shell, use
  `set -g default-shell "C:/Program Files/PowerShell/7/pwsh.exe"` in your
  `.tmux.conf` configuration file. Windows paths work wherever tmux takes a
  path.
- Each user's tmux server listens on a socket in `%TEMP%`. Only that Windows
  user can connect to it.

## Compared with other ways to run tmux on Windows

- **WSL** runs the Linux version of tmux inside a Linux distribution. New
  panes open with the configured Linux shell by default. Windows executables
  can be launched through WSL interoperability.
- **Cygwin and MSYS2** package tmux for their Unix-like environments. Panes
  typically start a shell from that environment, such as Bash. They can
  also launch Windows programs such as Command Prompt and PowerShell.
  The packages require their respective runtimes and use Unix-style paths.
  In a test on the same machine, opening a new tmux window took about
  40 ms with the native build and 80 to 95 ms with those packages.

## Differences from tmux on Unix

- Images (sixel and the kitty protocol) are not built in.
- tmux's terminal descriptions are built in, since Windows has no terminfo
  database.
- The Windows console host sits between tmux and the program in each pane.
  It maintains its own screen and handles operations such as reflowing text
  when a pane is resized.

Report problems with the Windows build in this repository's
[issue tracker](https://github.com/tmux/tmux-windows/issues).

## Building

`tmux.exe` builds with Clang for mingw-w64 and uses the Universal C Runtime
(UCRT) included with Windows 10 and later. The build requires no Visual Studio
installation.

On Linux or macOS, with [llvm-mingw](https://github.com/mstorsjo/llvm-mingw)
(a UCRT build) on your `PATH`:

    win32/build.sh x86_64      # or aarch64

The script fetches libevent and several MSYS2 library packages and verifies
their SHA-256 checksums. For an x86-64 build, it writes `tmux.exe`, the tests
and the licences to `build-x86_64`.

On Windows, clone the source with `git -c core.autocrlf=false clone`, then
run these commands in an MSYS2 CLANG64 or CLANGARM64 shell.

    pacman -S $MINGW_PACKAGE_PREFIX-{clang,libevent,libsystre,libutf8proc,pkgconf} autoconf automake make bison
    sh autogen.sh && ./configure --enable-utf8proc --enable-static && make

## How the release ZIP files are built

GitHub Actions builds each release using `release.yml`. The release notes
identify the source commit and link to the full build log. The workflow runs
`win32/build.sh` with llvm-mingw, the libevent release tarball and several
MSYS2 library packages. The build checks each against a SHA-256 checksum
recorded in `windows.yml` or `win32/build.sh`. The `VERSIONS` file in each
ZIP file lists the tmux commit, compiler version and SHA-256 checksum of each
library. The workflow tests the same binaries on Windows before publishing them.

GitHub also provides a signed attestation for each ZIP file and
`tmux.exe`. To verify a download, use the [GitHub CLI](https://cli.github.com).

    gh attestation verify tmux.exe -R tmux/tmux-windows

## Signing

The release ZIP files are currently unsigned. Windows may warn that the
publisher is unknown when you download a ZIP file with a browser. If you
trust the download, unblock the ZIP file before extracting it. Select
**Unblock** in the file's properties or run `Unblock-File` on it in
PowerShell. Downloads made by the install script do not carry this mark.

## Tests

The following command runs the compatibility layer tests and five end-to-end
test scripts for `tmux.exe`. GitHub Actions runs these tests for every change
through `windows.yml`.

    powershell -ExecutionPolicy Bypass -File win32\regress\run.ps1 build-x86_64

The upstream `regress` suite also runs under Git's `sh`. Of its 385 tests,
199 pass. Most of the other tests either compare pane contents cell by cell
and are affected by the Windows console host, or require Unix tools.

## How it follows tmux

The `main` branch combines tmux's `master` branch with the Windows
compatibility layer. Each week, `sync.yml` merges changes from `master`,
builds the result and runs the tests before updating `main`. If the merge
conflicts or a check fails, the workflow opens an issue. The `release.yml`
workflow publishes weekly preview builds of `main`, and Windows releases
follow upstream tmux releases.

## Security

To report a security problem privately, select **Report a vulnerability** on
this repository's **Security** tab.

## Licence

The Windows build uses the ISC licence, just like upstream tmux. Each ZIP
file includes the licences for libevent, utf8proc, TRE, libsystre, libintl
and libiconv. The last two use the LGPL, and their source is available through
[MSYS2's packages](https://github.com/msys2/MINGW-packages).
