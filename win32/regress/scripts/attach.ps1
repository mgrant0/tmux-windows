# Attaching: a tmux client inside a pane of another tmux, as upstream's tests do.
# The outer server plays the user's terminal: keys go in with send-keys and
# what the user would see comes out with capture-pane.
$tmux = if ($env:TMUX_EXE) { $env:TMUX_EXE } else { (Resolve-Path (Join-Path $PSScriptRoot "..\tmux\tmux.exe")).Path }
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$work = Join-Path $base ("work-" + [System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Force $work | Out-Null
Set-Location $work
$env:TMUX_WIN32_LOG = Join-Path $work "layer.log"
$script:failed = 0
# OpenSSH sets SHELL to its own default shell; these scripts type cmd.exe commands.
Remove-Item Env:SHELL -ErrorAction SilentlyContinue

function T {
    param([string]$line, [int]$ms = 20000, [string]$expect = $null, [int]$code = 0, [switch]$quiet)
    Write-Host ">>> tmux $line"
    $out = Join-Path $work "out.txt"; $err = Join-Path $work "err.txt"
    $p = Start-Process -FilePath $tmux -ArgumentList $line -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle
    if (-not $p.WaitForExit($ms)) { $p.Kill(); Write-Host "FAIL timeout after $ms ms"; $script:failed++ }
    $text = (Get-Content $out -Raw -Encoding UTF8)
    if ($text -and -not $quiet) { Write-Host $text.TrimEnd() }
    Get-Content $err | ForEach-Object { Write-Host "stderr: $_" }
    Write-Host "<<< exit $($p.ExitCode)"
    if ($p.ExitCode -ne $code) { Write-Host "FAIL exit code $($p.ExitCode), want $code"; $script:failed++ }
    if ($expect -and -not ($text -and $text.Contains($expect))) {
        Write-Host "FAIL output does not contain: $expect"; $script:failed++
    } elseif ($expect) { Write-Host "PASS output contains: $expect" }
}
# Wait until the outer pane shows some text.
function Shown {
    param([string]$text, [int]$seconds = 15)
    $out = Join-Path $work "shown.txt"
    for ($i = 0; $i -lt $seconds * 4; $i++) {
        $p = Start-Process -FilePath $tmux -ArgumentList "-L outer capture-pane -p -t o1" -NoNewWindow `
            -PassThru -RedirectStandardOutput $out
        $null = $p.WaitForExit(10000)
        $screen = Get-Content $out -Raw
        if ($screen -and $screen.Contains($text)) { Write-Host "PASS the user sees: $text"; return }
        Start-Sleep -Milliseconds 250
    }
    Write-Host "FAIL the user does not see: $text"; $script:failed++
    Write-Host "----- the screen"; Write-Host $screen; Write-Host "-----"
}

T "-L outer -f /dev/null new-session -d -s o1 -x 80 -y 24"
T "-L inner -vv -f /dev/null new-session -d -s in1 -x 80 -y 24"
# The user types "tmux attach" at the shell prompt of the outer pane.
T "-L outer send-keys -t o1 `"`"`"$tmux`"`" -L inner attach -t in1`" Enter"
Shown "[in1]"
T "-L inner list-clients -F `"#{client_tty} #{client_width}x#{client_height} #{client_termname} utf8=#{client_utf8} #{client_session}`"" -expect "80x24"
# Keys typed by the user reach the shell in the inner pane.
T "-L outer send-keys -t o1 `"echo typed-by-the-user`" Enter"
Shown "typed-by-the-user"
T "-L inner capture-pane -p -t in1" -expect "typed-by-the-user"
# The user makes the window bigger.
T "-L outer resize-window -t o1 -x 100 -y 30"
Start-Sleep -Seconds 2
T "-L inner list-clients -F `"#{client_width}x#{client_height}`"" -expect "100x30"
T "-L inner display-message -p -t in1 `"#{window_width}x#{window_height}`"" -expect "100x29"
# The prefix key and a command: split the window, then detach.
T "-L outer send-keys -t o1 C-b %"
Start-Sleep -Seconds 1
T "-L inner list-panes -t in1 -F `"#{pane_index} #{pane_width}x#{pane_height}`"" -expect "1 "
T "-L outer send-keys -t o1 C-b d"
Shown "[detached (from session in1)]"
T "-L inner list-clients" 
T "-L inner ls" -expect "in1: 1 windows"
# The shell in the outer pane has its prompt back and takes a command.
T "-L outer send-keys -t o1 `"echo back-at-the-prompt`" Enter"
Shown "back-at-the-prompt"
# Attach again and end the session from inside: the client exits.
T "-L outer send-keys -t o1 `"`"`"$tmux`"`" -L inner attach`" Enter"
Shown "[in1]"
T "-L inner kill-server"
Shown "[server exited]"
T "-L outer kill-server"
Write-Host "===== files in $work"
Get-ChildItem $work | ForEach-Object { Write-Host "$($_.Name) $($_.Length)" }
foreach ($log in Get-ChildItem $work -Filter "*.log") {
    Write-Host "===== last lines of $($log.Name)"
    Get-Content $log.FullName -Tail 40 | ForEach-Object { Write-Host $_ }
}
Write-Host "checks that failed: $script:failed"
