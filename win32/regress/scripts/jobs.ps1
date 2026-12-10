# Jobs, pipes, buffers, config files, other shells, dead panes.
$tmux = if ($env:TMUX_EXE) { $env:TMUX_EXE } else { (Resolve-Path (Join-Path $PSScriptRoot "..\tmux\tmux.exe")).Path }
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$work = Join-Path $base ("work-" + [System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Force $work | Out-Null
Set-Location $work
$env:TMUX_WIN32_LOG = Join-Path $work "layer.log"
$script:failed = 0
# OpenSSH sets SHELL to its own default shell; these scripts type cmd.exe commands.
Remove-Item Env:SHELL -ErrorAction SilentlyContinue
$E = [string][char]0xE9; $J1 = [string][char]0x65E5; $J2 = [string][char]0x672C; $SM = [char]::ConvertFromUtf32(0x1F600)
$script:text = ""

function T {
    param([string]$line, [int]$ms = 20000, [string]$expect = $null, [int]$code = 0,
        [string]$stdin = $null, [switch]$quiet, [switch]$anycode)
    Write-Host ">>> tmux $line"
    $out = Join-Path $work "out.txt"; $err = Join-Path $work "err.txt"
    $a = @{ FilePath = $tmux; ArgumentList = $line; NoNewWindow = $true; PassThru = $true
        RedirectStandardOutput = $out; RedirectStandardError = $err }
    if ($stdin) { $a.RedirectStandardInput = $stdin }
    $p = Start-Process @a
    $null = $p.Handle
    if (-not $p.WaitForExit($ms)) { $p.Kill(); Write-Host "FAIL timeout after $ms ms"; $script:failed++ }
    $script:text = (Get-Content $out -Raw -Encoding UTF8)
    if ($script:text -and -not $quiet) { Write-Host $script:text.TrimEnd() }
    Get-Content $err | ForEach-Object { Write-Host "stderr: $_" }
    Write-Host "<<< exit $($p.ExitCode)"
    if (-not $anycode -and $p.ExitCode -ne $code) { Write-Host "FAIL exit code $($p.ExitCode), want $code"; $script:failed++ }
    if ($expect -and -not ($script:text -and $script:text.Contains($expect))) {
        Write-Host "FAIL output does not contain: $expect"; $script:failed++
    } elseif ($expect) { Write-Host "PASS output contains: $expect" }
}
function Check { param([bool]$ok, [string]$what)
    if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failed++ } }
function Pane { param([string]$target, [string]$text, [int]$seconds = 15)
    for ($i = 0; $i -lt $seconds * 4; $i++) {
        T "capture-pane -p -t $target" -quiet
        if ($script:text -and $script:text.Contains($text)) { Write-Host "PASS pane $target shows: $text"; return }
        Start-Sleep -Milliseconds 250
    }
    Write-Host "FAIL pane $target does not show: $text"; $script:failed++
    Write-Host "----- the pane"; Write-Host $script:text; Write-Host "-----"
}

# A config file with Windows line endings, given at start.
[System.IO.File]::WriteAllText("$work\start.conf", "set -g @fromstart one`r`nset -g history-limit 5000`r`n")
T "-f start.conf new-session -d -s t1 -x 100 -y 30"
T 'display-message -p "[#{@fromstart}] #{history-limit}"' -expect "[one] 5000"

# source-file: a relative glob, a Windows path with backslashes, a Unix-style path.
[System.IO.File]::WriteAllText("$work\c1.conf", "set -g @c1 yes`r`n")
[System.IO.File]::WriteAllText("$work\c2.conf", "set -g @c2 yes`n")
T "source-file c*.conf"
T 'display-message -p "[#{@c1}#{@c2}]"' -expect "[yesyes]"
[System.IO.File]::WriteAllText("$work\c3.conf", "set -g @c3 three`r`n")
T "source-file `"$work\c3.conf`""
T 'display-message -p "[#{@c3}]"' -expect "[three]"
T "source-file `"$work\missing.conf`"" -code 1

# Jobs.
# (#() is per client and empty the first time on any system; it is checked attached, in m5.)
T 'run-shell "echo one& echo two"' -expect "two"
Check ($script:text -eq "one`ntwo`n") "run-shell output has LF line ends and nothing else"
T 'run-shell "exit 3"' -code 3 -expect "returned 3"
T 'if-shell "exit 1" "display-message -p was-true" "display-message -p was-false"' -expect "was-false"
T 'run-shell -b "echo background-ran> bg.txt"'
Start-Sleep -Seconds 1
Check ((Test-Path "$work\bg.txt") -and (Get-Content "$work\bg.txt" -Raw).Contains("background-ran")) "run-shell -b ran in the client's directory"
T 'run-shell "echo [%TMUX_TEST_NOT_SET%] [%SystemRoot%]"' -expect "[%TMUX_TEST_NOT_SET%] ["
T 'set-environment -g TMUX_TEST_SET from-tmux'
T 'run-shell "echo [%TMUX_TEST_SET%]"' -expect "[from-tmux]"

# Buffers through the client's standard streams.
[System.IO.File]::WriteAllText("$work\in.txt", "buffer line 1`nbuffer line 2`n")
T "load-buffer -" -stdin "$work\in.txt"
T "show-buffer" -expect "buffer line 2"
T "save-buffer -" -expect "buffer line 1"
Check ($script:text -eq "buffer line 1`nbuffer line 2`n") "save-buffer - gives the bytes back"
T "save-buffer `"$work\saved.txt`""
Check ((Get-Content "$work\saved.txt" -Raw) -eq "buffer line 1`nbuffer line 2`n") "save-buffer to a file"
T "load-buffer `"$work\saved.txt`""
# tmux must not take input it was not asked to read: the next program gets it all.
$p = Start-Process -FilePath cmd -ArgumentList "/c `"`"$tmux`" ls & findstr /n . `"" -NoNewWindow -PassThru `
    -RedirectStandardInput "$work\in.txt" -RedirectStandardOutput "$work\next.txt"
$null = $p.WaitForExit(20000)
$next = Get-Content "$work\next.txt" -Raw
Write-Host $next
Check ($next -and $next.Contains("1:buffer line 1") -and $next.Contains("2:buffer line 2")) "tmux ls leaves standard input for the next program"
T "set-buffer pasted-by-tmux"
T "paste-buffer -t t1"
Pane "t1" "pasted-by-tmux"
T "send-keys -t t1 Escape"

# The pane's environment and directory.
T 'send-keys -t t1 "echo [%TMUX_PANE%] [%TERM%]" Enter'
Pane "t1" "[%0] [screen]"
T "new-window -t t1 -n indir -c C:\Windows"
T 'send-keys -t t1:indir "cd& echo [%TMUX_TEST_SET%]" Enter'
Pane "t1:indir" "C:\Windows"
Pane "t1:indir" "[from-tmux]"

# pipe-pane: what the pane prints goes to a program.
T 'pipe-pane -t t1:0 "findstr /r . > piped.txt"'
T 'send-keys -t t1:0 "echo sent-to-the-pipe" Enter'
Pane "t1:0" "sent-to-the-pipe"
T "pipe-pane -t t1:0"
Start-Sleep -Seconds 1
Check ((Test-Path "$work\piped.txt") -and (Get-Content "$work\piped.txt" -Raw).Contains("sent-to-the-pipe")) "pipe-pane wrote the pane's output to the program"

# Another shell, a program found on PATH, and Unicode.
T 'new-window -t t1 -n ps "powershell -NoLogo -NoProfile"'
T "send-keys -t t1:ps `"Write-Output ('ps-' + (40+2))`" Enter"
Pane "t1:ps" "ps-42" 40
T 'display-message -p -t t1:ps "#{pane_current_command}"' -expect "powershell"
T "send-keys -t t1:0 -l `"echo caf$E $J1$J2 $SM`""
T "send-keys -t t1:0 Enter"
Pane "t1:0" "caf$E $J1$J2 $SM"
# Without LANG or LC_ALL the client still counts as a UTF-8 one: command output
# written for it is not reduced to ASCII.
T "set -g @uni `"caf$E $J1$J2 $SM`""
T "show-options -gv @uni" -expect "caf$E $J1$J2 $SM"
[System.IO.File]::WriteAllText("$work\u.conf", 'set -g @esc "\u00e9\U0001f600"' + "`n")
T "source-file u.conf"
T "show-options -gv @esc" -expect "$E$SM"

# The directory of the program in a pane, and a new pane started there.
T 'send-keys -t t1:0 "cd /d C:\Windows\System32" Enter'
$cwd = ""
for ($i = 0; $i -lt 40 -and $cwd -ne "C:/Windows/System32"; $i++) {
    Start-Sleep -Milliseconds 250
    T 'display-message -p -t t1:0 "#{pane_current_path}"' -quiet
    $cwd = if ($script:text) { $script:text.Trim() } else { "" }
}
Check ($cwd -eq "C:/Windows/System32") "pane_current_path follows the shell: $cwd"
T 'select-window -t t1:0'
T 'new-window -t t1 -n there -c "#{pane_current_path}"'
Pane "t1:there" "C:\Windows\System32>"
T 'kill-window -t t1:there'
T 'send-keys -t t1:0 "cd /d %USERPROFILE%" Enter'

# A lot of output, and the history.
T 'send-keys -t t1:0 "for /l %i in (1,1,3000) do @echo line %i of many" Enter'
Pane "t1:0" "line 3000 of many" 60
T 'display-message -p -t t1:0 "#{history_size}"'
Check ([int]$script:text.Trim() -gt 2000) "the history has the lines ($($script:text.Trim()))"

# A pane whose program has exited.
T "set-option -g remain-on-exit on"
T 'new-window -d -t t1 -n dead "exit 7"'
Start-Sleep -Seconds 2
T 'display-message -p -t t1:dead "#{pane_dead} #{pane_dead_status}"' -expect "1 7"
T "respawn-pane -t t1:dead cmd"
T 'send-keys -t t1:dead "echo alive-again" Enter'
Pane "t1:dead" "alive-again"
T "set-option -g remain-on-exit off"

# Closing a pane ends what runs in it.
T 'new-window -d -t t1 -n doomed "ping -n 300 127.0.0.1"'
Start-Sleep -Seconds 2
T 'display-message -p -t t1:doomed "#{pane_pid} #{pane_current_command}"' -expect "PING"
$doomed = [int]($script:text.Trim().Split(" ")[0])
Check ($null -ne (Get-Process -Id $doomed -ErrorAction SilentlyContinue)) "the pane's program runs (pid $doomed)"
T "kill-window -t t1:doomed"
Start-Sleep -Seconds 2
Check ($null -eq (Get-Process -Id $doomed -ErrorAction SilentlyContinue)) "and is gone once the window is killed"
Check ($null -eq (Get-Process -Name PING -ErrorAction SilentlyContinue)) "with the program it started"

# Windows paths where tmux wants an absolute path: the shell and the socket directory.
$ps = "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
T "set-option -g default-shell $ps"
T "show-options -gv default-shell" -expect "powershell.exe"
T "new-window -d -t t1 -n defps"
T "send-keys -t t1:defps `"Write-Output ('default-' + (2+3))`" Enter"
Pane "t1:defps" "default-5" 40
T 'display-message -p -t t1:defps "#{window_name}"'
T "set-option -g default-shell /bin/sh"
$env:TMUX_TMPDIR = $work
T "-L owndir -f /dev/null new-session -d -s own"
T '-L owndir display-message -p "#{socket_path}"' -expect "/tmux-"
Check ($script:text -and ($script:text -replace '\\', '/').ToLower().Contains(($work -replace '\\', '/').ToLower())) "the socket is under TMUX_TMPDIR"
T "-L owndir kill-server"
Remove-Item Env:TMUX_TMPDIR
T "load-buffer C:\no-such-dir\file.txt" -code 1

# Many windows, quickly.
$sw = [System.Diagnostics.Stopwatch]::StartNew()
for ($i = 0; $i -lt 20; $i++) { T "new-window -d -t t1 -n w$i" -quiet }
T "list-windows -t t1 -F x" -quiet
Check ((($script:text -split "`n") | Where-Object { $_ -eq "x" }).Count -ge 24) "20 more windows"
for ($i = 0; $i -lt 20; $i++) { T "kill-window -t t1:w$i" -quiet }
Write-Host "NOTE 41 commands took $($sw.ElapsedMilliseconds) ms"

# Large output to the client, and exit codes.
T "list-keys" -quiet
Check (($script:text -split "`n").Count -gt 200) "list-keys prints $(($script:text -split "`n").Count) lines"
T "has-session -t t1"
T "has-session -t nosuch" -code 1
T "kill-session -t t1"
T "ls" -code 1
Write-Host "===== last lines of layer.log"
if (Test-Path "$work\layer.log") { Get-Content "$work\layer.log" -Tail 30 | ForEach-Object { Write-Host $_ } }
Write-Host "checks that failed: $script:failed"
