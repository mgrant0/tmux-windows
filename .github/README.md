# tmux for Windows

[tmux](https://github.com/tmux/tmux), the terminal multiplexer, built as a
native Windows program: one `tmux.exe`, with no Cygwin, MSYS2 or WSL. Panes
run cmd.exe, PowerShell, Git's bash or any other console program, and
sessions keep running when you detach or your SSH connection drops.

This is tmux's own code, following tmux's `master`, with a layer under it in
[`win32/`](../win32) that gives tmux the POSIX calls it uses (the layer is
in `win32/compat`, its tests in `win32/regress`). tmux's own files
are almost untouched: the four places that start a process call the layer
instead of `fork()`, and `tmux.h` lets the layer say what an absolute path
is.

![tmux on Windows: cmd.exe, PowerShell and bash in one window](../win32/tmux-on-windows.gif)

## Install

In PowerShell:

    irm https://raw.githubusercontent.com/tmux/tmux-windows/main/win32/install.ps1 | iex

This downloads the newest release for your machine (x64 or Arm64) from
[Releases](https://github.com/tmux/tmux-windows/releases), or the newest
preview build while there are only previews, checks it against the SHA-256
GitHub has for it, puts `tmux.exe` in `%LOCALAPPDATA%\Programs\tmux` and adds
that folder to your `PATH`. It needs no administrator rights. Then run `tmux`
in a new cmd, PowerShell or Windows Terminal window, or over SSH to a Windows
machine.

Run the same line again to update. A tmux server that is running keeps the
build it started with until `tmux kill-server`.

The line runs [`win32/install.ps1`](../win32/install.ps1) as it is on `main`.
To read it first, save it and run the copy, which also takes options
(`-Version` for one release, `-Dir` for another folder, `-NoPath`,
`-Uninstall`):

    irm https://raw.githubusercontent.com/tmux/tmux-windows/main/win32/install.ps1 -OutFile install.ps1
    powershell -ExecutionPolicy Bypass -File install.ps1

Or by hand: there is no installer, `tmux.exe` is the whole program. Download
the zip for your machine from Releases, unzip it and put `tmux.exe` in a
folder on your `PATH`. To update, run `tmux kill-server` and replace
`tmux.exe`.

It needs Windows 10 version 1903 or later; every change is tested on Windows
Server 2022 and 2025 (x64) and Windows 11 (Arm64).

- The configuration file is `%USERPROFILE%\.tmux.conf` (or
  `%USERPROFILE%\.config\tmux\tmux.conf`). A configuration for all users can
  go in an `etc` folder beside `tmux.exe`.
- New panes run cmd.exe. For another shell, for example:
  `set -g default-shell "C:/Program Files/PowerShell/7/pwsh.exe"`. Windows
  paths work wherever tmux takes a path.
- tmux's server for each user is reached through a socket in `%TEMP%`; only
  the same Windows user can connect to it.

## Compared with other ways to run tmux on Windows

- **WSL**: tmux there runs Linux programs. Use it for Linux work; this is for
  Windows programs.
- **Cygwin and MSYS2** have tmux packages (Cygwin's is tmux 3.3a). They need
  that environment installed, run under x64 emulation on Arm64 Windows, and
  give tmux Unix paths. On the same machine, a new window takes about 40 ms
  here and 80 to 95 ms with theirs.

## Differences from tmux on Unix

- Images (sixel and the kitty protocol) are not built in.
- tmux's terminal descriptions are built in, since Windows has no terminfo
  database.
- Between each pane's program and tmux sits the Windows console host, which
  keeps its own screen; a few things (for example, how text is reflowed when
  a pane is resized) are done its way.

Problems with the Windows build go to this repository's
[issues](https://github.com/tmux/tmux-windows/issues), not to tmux's.

## Building

No Visual Studio is needed: tmux.exe is built with clang for mingw-w64 and
uses the C runtime that comes with Windows 10 and later (UCRT).

On Linux or macOS, with [llvm-mingw](https://github.com/mstorsjo/llvm-mingw)
(a UCRT build) on your `PATH`:

    win32/build.sh x86_64      # or aarch64

It fetches libevent and a few MSYS2 library packages (checking each against
its SHA-256) and leaves `tmux.exe`, the tests and the licences in
`build-x86_64`.

On Windows itself, in MSYS2's CLANG64 or CLANGARM64 shell, with the source
checked out with `git -c core.autocrlf=false clone`:

    pacman -S $MINGW_PACKAGE_PREFIX-{clang,libevent,libsystre,libutf8proc,pkgconf} autoconf automake make bison
    sh autogen.sh && ./configure --enable-utf8proc --enable-static && make

## How the release zips are built

Each release is built by `release.yml` on GitHub's machines, from the commit
named in its notes, which also link the full build log. It runs
`win32/build.sh` with llvm-mingw, libevent's release tarball and a few MSYS2
library packages, each checked against a SHA-256 written in `windows.yml` or
`win32/build.sh`. The `VERSIONS` file in each zip gives the tmux commit, the
compiler version and the SHA-256 of each library. The same binaries are
tested on Windows before they are published.

GitHub also keeps a signed record (an attestation) of where each zip and each
`tmux.exe` was built, so you can check a download with the
[GitHub CLI](https://cli.github.com):

    gh attestation verify tmux.exe -R tmux/tmux-windows

## Signing

The zips are not code-signed yet, so Windows may warn that the publisher is
unknown when a zip was downloaded with a browser. If you trust the download,
unblock the zip before you unzip it: tick "Unblock" in its Properties, or run
`Unblock-File` on it in PowerShell. The install script's download is not
marked this way.

## Tests

    powershell -ExecutionPolicy Bypass -File win32\regress\run.ps1 build-x86_64

runs the tests of the layer and five scripts that drive `tmux.exe` end to
end. GitHub Actions runs them for every change (`windows.yml`). tmux's own
`regress` suite also runs under Git's `sh`: 199 of its 385 tests pass; most of
the others compare a pane's screen cell by cell and meet the console host, or
need Unix tools.

## How it follows tmux

`main` is tmux's `master` with the Windows layer. Every week a workflow
(`sync.yml`) merges tmux's `master`, builds it and runs the tests before `main`
moves; a merge that conflicts or fails opens an issue instead. Preview builds
of `main` are published weekly (`release.yml`), and releases follow tmux's.

## Security

Please report security problems privately, with "Report a vulnerability" on
this repository's Security tab.

## Licence

ISC, as tmux. Each zip has the licences of the libraries in `tmux.exe`:
libevent, utf8proc, TRE, libsystre, libintl and libiconv (the last two are
LGPL; their source is in [MSYS2's packages](https://github.com/msys2/MINGW-packages)).
