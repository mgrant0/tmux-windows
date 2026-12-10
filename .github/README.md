# tmux for Windows

[tmux](https://github.com/tmux/tmux), the terminal multiplexer, built as a
native Windows program: one `tmux.exe`, with no Cygwin, MSYS2 or WSL. Panes
run cmd.exe, PowerShell, Git's bash or any other console program, and
sessions keep running when you detach or your SSH connection drops.

This is tmux's own code, following tmux's `master`, with a layer under it in
[`win32/`](../win32) that gives tmux the POSIX calls it uses (the layer is
in `win32/compat`, its tests in `win32/regress`). tmux's own files
are almost untouched: the four places that start a process call the layer
instead of `fork()`, and five places ask whether a path is absolute instead
of looking for a leading `/`.

![tmux on Windows: cmd.exe, PowerShell and bash in one window](../win32/tmux-on-windows.gif)

## Install

Download the zip for your machine (x64 or Arm64) from
[Releases](https://github.com/adios-404/tmux-windows/releases), unzip it and
put `tmux.exe` somewhere on your `PATH`. It needs Windows 10 version 1903 or
later; every change is tested on Windows Server 2022 and 2025 (x64) and
Windows 11 (Arm64).

Then run `tmux` in cmd, PowerShell or Windows Terminal, or over SSH to a
Windows machine.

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
[issues](https://github.com/adios-404/tmux-windows/issues), not to tmux's.

## Building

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
