# Install tmux for Windows for the current user. No administrator rights are
# needed and nothing outside the install folder is touched except your PATH.
#
#	irm https://raw.githubusercontent.com/tmux/tmux-windows/main/win32/install.ps1 | iex
#
# or, from a saved copy, with options:
#
#	powershell -ExecutionPolicy Bypass -File install.ps1 [-Version TAG]
#	    [-Preview] [-Dir FOLDER] [-Zip FILE] [-NoPath] [-Uninstall]
#
# It downloads the release zip for this machine (x64 or Arm64) from
# https://github.com/tmux/tmux-windows/releases, checks it against the SHA-256
# GitHub has for it, copies tmux.exe and the licences to
# %LOCALAPPDATA%\Programs\tmux and adds that folder to your PATH. Run it again
# to update.
#
#	-Version TAG	that release, not the newest
#	-Preview	the newest build even if it is a preview (while there
#			is no release yet, the newest preview is what you get
#			anyway)
#	-Dir FOLDER	another folder; it should be one for tmux alone
#	-Zip FILE	a zip you have already downloaded (it is not checked
#			against GitHub's SHA-256)
#	-NoPath		leave PATH alone
#	-Uninstall	remove what an install added
#
# With "irm | iex" the options can be given as TMUX_INSTALL_VERSION,
# TMUX_INSTALL_PREVIEW, TMUX_INSTALL_DIR and TMUX_INSTALL_NO_PATH in the
# environment. If GITHUB_TOKEN is set, it is used to ask GitHub which release
# is newest.
#
# Works with Windows PowerShell 5.1 and PowerShell 7.

# Why a script block: piped into a session ("irm | iex"), a param() block or
# a function at the top would stay behind in that session, over any variable
# of the user's with the same name.
try {
    & {
        param(
            [string]$Version = $env:TMUX_INSTALL_VERSION,
            [switch]$Preview,
            [string]$Dir = $env:TMUX_INSTALL_DIR,
            [string]$Zip,
            [switch]$NoPath,
            [switch]$Uninstall
        )
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        $repo = 'tmux/tmux-windows'
        if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
            throw "this PowerShell is in $($ExecutionContext.SessionState.LanguageMode) mode; take the zip from https://github.com/$repo/releases by hand"
        }
        if ($env:TMUX_INSTALL_PREVIEW) { $Preview = $true }
        if ($env:TMUX_INSTALL_NO_PATH) { $NoPath = $true }
        if (-not $Dir) {
            if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA is not set; give -Dir' }
            $Dir = Join-Path $env:LOCALAPPDATA 'Programs\tmux'
        }
        # Why not [IO.Path]::GetFullPath: that goes by the process's
        # directory, which "cd" in PowerShell does not change.
        $Dir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Dir)
        if ($Dir -match ';') { throw "the folder's name has a ';' in it, which PATH cannot hold: $Dir" }
        if ($Dir.Length -gt 3) { $Dir = $Dir.TrimEnd('\') }

        # The user's PATH as it is stored, with any %NAME% kept as written.
        function Get-UserPath {
            $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
            if (-not $key) { return '' }
            try {
                return [string]$key.GetValue('Path', '',
                    [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            } finally { $key.Close() }
        }
        function Set-UserPath([string]$value) {
            $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
            try {
                $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
                if ($key.GetValueNames() -contains 'Path') { $kind = $key.GetValueKind('Path') }
                $key.SetValue('Path', $value, $kind)
            } finally { $key.Close() }
            # Why: programs learn of a changed PATH from a WM_SETTINGCHANGE
            # message, and setting (here: removing) any user variable this
            # way sends one.
            [Environment]::SetEnvironmentVariable('TMUX_INSTALL_NOTIFY', $null, 'User')
        }
        function Test-SameDir([string]$a, [string]$b) {
            $a = [Environment]::ExpandEnvironmentVariables($a).Trim().Trim('"')
            if ($a.Length -gt 3) { $a = $a.TrimEnd('\') }
            return $a -ieq $b
        }
        function Edit-UserPath([string]$dir, [bool]$add) {
            $old = @((Get-UserPath) -split ';' | Where-Object { $_ })
            $new = @($old | Where-Object { -not (Test-SameDir $_ $dir) })
            if ($add) {
                if ($new.Count -ne $old.Count) { return $false }
                $new += $dir
            } elseif ($new.Count -eq $old.Count) { return $false }
            Set-UserPath ($new -join ';')
            return $true
        }

        if ($Uninstall) {
            $exe = Join-Path $Dir 'tmux.exe'
            $ours = (Test-Path -LiteralPath $exe) -or (Test-Path -LiteralPath "$exe.old")
            foreach ($f in 'tmux.exe', 'tmux.exe.old', 'tmux.exe.new') {
                $p = Join-Path $Dir $f
                if (Test-Path -LiteralPath $p) {
                    try { Remove-Item -LiteralPath $p -Force } catch {
                        throw "cannot remove $p; if tmux is running, run 'tmux kill-server' first"
                    }
                }
            }
            # Only beside a tmux.exe are these two tmux's.
            if ($ours) {
                foreach ($f in 'VERSIONS', 'licences') {
                    $p = Join-Path $Dir $f
                    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
                }
            }
            if ((Test-Path -LiteralPath $Dir) -and
                -not @(Get-ChildItem -LiteralPath $Dir -Force).Count) {
                Remove-Item -LiteralPath $Dir -Force
            }
            # A folder that stays, because something else is in it, stays
            # on PATH too.
            if (-not $NoPath -and -not (Test-Path -LiteralPath $Dir) -and
                (Edit-UserPath $Dir $false)) {
                Write-Host "Removed $Dir from your PATH."
            }
            Write-Host "tmux is removed from $Dir. Your configuration files are untouched."
            return
        }

        # Which build: that of the machine, not of this PowerShell, which
        # may be an x64 or x86 one running on Arm64.
        $arch = $null
        try {
            $arch = (Get-ItemProperty -ErrorAction Stop `
                'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE
        } catch { }
        if (-not $arch) { $arch = $env:PROCESSOR_ARCHITEW6432 }
        if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
        switch ($arch) {
            'AMD64' { $arch = 'x64' }
            'ARM64' { $arch = 'arm64' }
            default { throw "there is no tmux build for this machine ($arch); x64 and Arm64 only" }
        }
        if ([Environment]::OSVersion.Version.Build -lt 18362) {
            throw 'tmux needs Windows 10 version 1903 or later'
        }

        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('tmux-install-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $protocols = [Net.ServicePointManager]::SecurityProtocol
        try {
            if ($Zip) {
                $bytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Zip).ProviderPath)
                $what = Split-Path -Leaf $Zip
            } else {
                if ($Version -and $Version -notmatch '^[A-Za-z0-9._-]+$') {
                    throw "not a release tag: $Version"
                }
                # Windows PowerShell 5.1 does not offer TLS 1.2 by itself
                # on older Windows 10.
                [Net.ServicePointManager]::SecurityProtocol =
                    $protocols -bor [Net.SecurityProtocolType]::Tls12
                $agent = @{ 'User-Agent' = 'tmux-windows-install' }
                $api = "https://api.github.com/repos/$repo/releases"
                $url = if ($Version) { "$api/tags/$Version" } else { "$api`?per_page=30" }
                $headers = $agent + @{ 'Accept' = 'application/vnd.github+json' }
                $answer = $null
                # Why the token: GitHub answers only 60 questions an hour
                # from one address without one, which a shared address can
                # use up. A token GitHub does not take (an old one, or some
                # other service's) is no reason to fail: ask again without.
                if ($env:GITHUB_TOKEN) {
                    try {
                        $answer = Invoke-RestMethod -UseBasicParsing -Uri $url `
                            -Headers ($headers + @{ 'Authorization' = "Bearer $env:GITHUB_TOKEN" })
                    } catch { }
                }
                if ($null -eq $answer) {
                    try {
                        $answer = Invoke-RestMethod -UseBasicParsing -Uri $url -Headers $headers
                    } catch {
                        $why = $_.Exception.Message
                        if ($Version -and $why -match '404') {
                            throw "there is no release $Version at https://github.com/$repo/releases"
                        }
                        if ($why -match '403|429') { $why += ' (too many questions from this address? set GITHUB_TOKEN)' }
                        throw "cannot ask GitHub for the releases: $why"
                    }
                }
                if ($Version) {
                    $release = $answer
                } else {
                    # Newest first. A release if there is one; with
                    # -Preview, or while there is no release, whatever is
                    # newest.
                    $all = @($answer | ForEach-Object { $_ } | Where-Object { -not $_.draft })
                    $release = $null
                    if (-not $Preview) {
                        $release = $all | Where-Object { -not $_.prerelease } | Select-Object -First 1
                    }
                    if (-not $release) { $release = $all | Select-Object -First 1 }
                    if (-not $release) { throw "no releases at https://github.com/$repo/releases" }
                }
                $asset = @($release.assets | Where-Object { $_.name -like "*-windows-$arch.zip" })
                if ($asset.Count -ne 1) {
                    throw "release $($release.tag_name) has no zip for windows-$arch"
                }
                $asset = $asset[0]
                if ($asset.digest -notmatch '^sha256:([0-9a-fA-F]{64})$') {
                    throw "GitHub gives no SHA-256 for $($asset.name); not installing it"
                }
                $want = $Matches[1]
                $from = [string]$asset.browser_download_url
                if (-not $from.StartsWith("https://github.com/$repo/releases/download/")) {
                    throw "$($asset.name) is not at this repository's releases: $from"
                }
                $what = "$($release.tag_name) ($arch)"
                Write-Host "Downloading $($asset.name)"
                $file = Join-Path $tmp 'tmux.zip'
                try {
                    Invoke-WebRequest -UseBasicParsing -Headers $agent -Uri $from -OutFile $file
                } catch {
                    throw "cannot download ${from}: $($_.Exception.Message)"
                }
                # Read once: what is checked is what is unzipped.
                $bytes = [IO.File]::ReadAllBytes($file)
                # Why .NET and not Get-FileHash and Expand-Archive: those
                # are missing in a Windows PowerShell started from
                # PowerShell 7, which hands it its own module path.
                $sha = [Security.Cryptography.SHA256]::Create()
                try { $got = [BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '' }
                finally { $sha.Dispose() }
                if ($got -ine $want) {
                    throw "$($asset.name): SHA-256 is $got, not $want; not installing it"
                }
            }

            # Unzip, letting no name in the zip lead out of the folder.
            Add-Type -AssemblyName System.IO.Compression
            $un = Join-Path $tmp 'unzipped'
            $archive = New-Object IO.Compression.ZipArchive (New-Object IO.MemoryStream (, $bytes))
            try {
                foreach ($entry in $archive.Entries) {
                    $to = [IO.Path]::GetFullPath((Join-Path $un $entry.FullName))
                    if (-not $to.StartsWith($un + '\', [StringComparison]::OrdinalIgnoreCase)) {
                        throw "the zip has a file that would land outside it: $($entry.FullName)"
                    }
                    if ($entry.FullName -match '[\\/]$') {
                        New-Item -ItemType Directory -Force -Path $to | Out-Null
                        continue
                    }
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
                    $in = $entry.Open()
                    try {
                        $out = [IO.File]::Create($to)
                        try { $in.CopyTo($out) } finally { $out.Close() }
                    } finally { $in.Close() }
                }
            } finally { $archive.Dispose() }
            $exe = @(Get-ChildItem -LiteralPath $un -Recurse -Filter tmux.exe)
            if ($exe.Count -ne 1) { throw "expected one tmux.exe in the zip, found $($exe.Count)" }
            $v = (& $exe[0].FullName -V) 2>$null
            if ($LASTEXITCODE -ne 0 -or -not $v) {
                throw 'the tmux.exe in the zip does not run on this machine'
            }

            # The new one is put beside the old before the old is touched.
            New-Item -ItemType Directory -Force -Path $Dir | Out-Null
            $dest = Join-Path $Dir 'tmux.exe'
            Copy-Item -LiteralPath $exe[0].FullName -Destination "$dest.new" -Force
            $running = $false
            if (Test-Path -LiteralPath "$dest.old") {
                Remove-Item -LiteralPath "$dest.old" -Force -ErrorAction SilentlyContinue
            }
            if (Test-Path -LiteralPath $dest) {
                try {
                    Remove-Item -LiteralPath $dest -Force
                } catch {
                    # Why: Windows does not let a running program's file be
                    # replaced or removed, but it can be renamed. The
                    # server that is running keeps the old one until it
                    # exits.
                    if (Test-Path -LiteralPath "$dest.old") {
                        Remove-Item -LiteralPath "$dest.new" -Force -ErrorAction SilentlyContinue
                        throw "cannot replace $dest; run 'tmux kill-server' and try again"
                    }
                    Rename-Item -LiteralPath $dest -NewName 'tmux.exe.old'
                    $running = $true
                }
            }
            Rename-Item -LiteralPath "$dest.new" -NewName 'tmux.exe'
            foreach ($f in 'VERSIONS', 'licences') {
                $p = Join-Path $exe[0].DirectoryName $f
                if (Test-Path -LiteralPath $p) {
                    $q = Join-Path $Dir $f
                    if (Test-Path -LiteralPath $q) { Remove-Item -LiteralPath $q -Recurse -Force }
                    Copy-Item -LiteralPath $p -Destination $q -Recurse
                }
            }
        } finally {
            [Net.ServicePointManager]::SecurityProtocol = $protocols
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }

        Write-Host "$v, $what, is installed in $Dir."
        if ($running) {
            Write-Host "A tmux server is still running the previous build: run 'tmux kill-server' to change over."
        }
        if ($NoPath) { return }
        # From here on tmux is installed, whatever happens to PATH.
        try {
            if (Edit-UserPath $Dir $true) {
                Write-Host "Added $Dir to your PATH. Open a new terminal window and run: tmux"
            } else {
                Write-Host 'Run: tmux'
            }
            if (-not @(([string]$env:Path) -split ';' | Where-Object { $_ -and (Test-SameDir $_ $Dir) }).Count) {
                $env:Path = ([string]$env:Path).TrimEnd(';') + ';' + $Dir
            }
        } catch {
            Write-Host "PATH could not be changed ($($_.Exception.Message)): add $Dir to it yourself." -ForegroundColor Yellow
        }
    } @args
} catch {
    Write-Host "tmux is not installed: $($_.Exception.Message)" -ForegroundColor Red
    # Why: as a script file this ends the script with a failure; pasted or
    # piped into a session ("irm | iex"), exit would close the window.
    if ($PSCommandPath) { exit 1 }
}
