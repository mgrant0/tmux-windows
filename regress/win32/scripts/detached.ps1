# First end-to-end check: a detached session with a cmd.exe pane.
$tmux = if ($env:TMUX_EXE) { $env:TMUX_EXE } else { Join-Path $PSScriptRoot "..\tmux\tmux.exe" }
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$work = Join-Path $base ("work-" + [System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Force $work | Out-Null
Set-Location $work
$env:TMUX_WIN32_LOG = Join-Path $work "layer.log"
$script:failed = 0
# OpenSSH sets SHELL to its own default shell; these scripts type cmd.exe commands.
Remove-Item Env:SHELL -ErrorAction SilentlyContinue

function T {
    param([string]$line, [int]$ms = 20000, [string]$expect = $null, [int]$code = 0)
    Write-Host ">>> tmux $line"
    $out = Join-Path $work "out.txt"; $err = Join-Path $work "err.txt"
    $p = Start-Process -FilePath $tmux -ArgumentList $line -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle
    if (-not $p.WaitForExit($ms)) { $p.Kill(); Write-Host "FAIL timeout after $ms ms"; $script:failed++ }
    $text = (Get-Content $out -Raw -Encoding UTF8)
    if ($text) { Write-Host $text.TrimEnd() }
    Get-Content $err | ForEach-Object { Write-Host "stderr: $_" }
    Write-Host "<<< exit $($p.ExitCode)"
    if ($p.ExitCode -ne $code) { Write-Host "FAIL exit code $($p.ExitCode), want $code"; $script:failed++ }
    if ($expect -and -not ($text -and $text.Contains($expect))) {
        Write-Host "FAIL output does not contain: $expect"; $script:failed++
    } elseif ($expect) { Write-Host "PASS output contains: $expect" }
}

T "-V" -expect "tmux"
T "-vv -f /dev/null new-session -d -s t1 -x 100 -y 30"
T "ls" -expect "t1: 1 windows"
T 'list-panes -a -F "#{pane_id} pid=#{pane_pid} tty=#{pane_tty} cmd=#{pane_current_command} #{pane_width}x#{pane_height}"' -expect "100x30"
T 'display-message -p "#{version} #{socket_path} server=#{pid} #{host}"'
T 'send-keys -t t1 "echo hello-from-tmux" Enter'
Start-Sleep -Seconds 2
T "capture-pane -p -t t1" -expect "hello-from-tmux"
T 'run-shell "echo job-output-here"' -expect "job-output-here"
T 'if-shell "exit 0" "display-message -p if-true" "display-message -p if-false"' -expect "if-true"
T "split-window -t t1"
T 'list-panes -t t1 -F "#{pane_index} #{pane_width}x#{pane_height} #{pane_current_command}"'
T "new-window -t t1 -n second cmd /c pause"
T "list-windows -t t1" -expect "second"
T "kill-server"
Start-Sleep -Seconds 1
T "ls" -code 1
Write-Host "===== files in $work"
Get-ChildItem $work | ForEach-Object { Write-Host "$($_.Name) $($_.Length)" }
foreach ($log in Get-ChildItem $work -Filter "*.log") {
    Write-Host "===== last lines of $($log.Name)"
    Get-Content $log.FullName -Tail 60 | ForEach-Object { Write-Host $_ }
}
Write-Host "checks that failed: $script:failed"
