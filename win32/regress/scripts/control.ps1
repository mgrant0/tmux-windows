# Control mode over pipes, and what needs an attached client: jobs in the status
# line, popups, copy mode with copy-pipe, detach -E, a new session started attached.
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
function Shown { param([string]$text, [int]$seconds = 15)
    for ($i = 0; $i -lt $seconds * 4; $i++) {
        T "-L outer capture-pane -p -t o1" -quiet
        if ($script:text -and $script:text.Contains($text)) { Write-Host "PASS the user sees: $text"; return }
        Start-Sleep -Milliseconds 250
    }
    Write-Host "FAIL the user does not see: $text"; $script:failed++
    Write-Host "----- the screen"; Write-Host $script:text; Write-Host "-----"
}

# ---- Control mode: commands on standard input, replies on standard output.
T "-L ctl -f /dev/null new-session -d -s c1 -x 90 -y 25"
[System.IO.File]::WriteAllText("$work\ctl.txt",
    "display-message -p hello-from-control`nlist-windows -F `"win=#{window_index}`"`nnew-window -d -n made-by-control`nno-such-command`n")
T "-L ctl -C attach -t c1" -stdin "$work\ctl.txt"
$c = $script:text
Check ($c -and $c.Contains("%begin") -and $c.Contains("%end")) "control mode frames replies"
Check ($c -and $c.Contains("hello-from-control")) "a command's output comes back"
Check ($c -and $c.Contains("win=0")) "list-windows comes back"
Check ($c -and $c.Contains("%error")) "an unknown command gives %error"
Check ($c -and $c.Contains("%window-add")) "a notification arrives"
Check ($c -and $c.TrimEnd().EndsWith("%exit")) "it ends with %exit when its input ends"
Check ($c -and -not $c.Contains("`r")) "no CR in what control mode prints"
T "-L ctl list-windows -F `"#{window_name}`"" -expect "made-by-control"
# Output of a pane, as %output, on a control client whose input stays open (a pipe).
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $tmux; $psi.Arguments = "-L ctl -C attach -t c1"
$psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.UseShellExecute = $false
$cp = [System.Diagnostics.Process]::Start($psi)
# Windows PowerShell 5.1 (.NET Framework) puts a UTF-8 byte order mark into the
# pipe as the process starts when the console code page is UTF-8, so the first
# line may fail as an unknown command: make it one that does not matter (not an
# empty line, which ends control mode). Then plain bytes.
$cin = $cp.StandardInput.BaseStream
function Send([string]$line) { $b = [System.Text.Encoding]::UTF8.GetBytes($line); $cin.Write($b, 0, $b.Length); $cin.Flush() }
Send "list-sessions`n"
Send "send-keys -t c1:0 `"echo seen-through-control`" Enter`n"
# Wait until the pane has printed it (a slow machine can take more than a second or two).
for ($i = 0; $i -lt 60; $i++) {
    T "-L ctl capture-pane -p -t c1:0" -quiet
    if ($script:text -and ([regex]::Matches($script:text, "seen-through-control")).Count -ge 2) { break }
    Start-Sleep -Milliseconds 250
}
Start-Sleep -Milliseconds 500
Send "refresh-client -C 120x40`n"
Start-Sleep -Seconds 1
$cin.Close()
$ctl = $cp.StandardOutput.ReadToEnd()
Check ($cp.WaitForExit(10000)) "the control client exits when its input is closed"
Write-Host $ctl.TrimEnd()
Check ($ctl.Contains("%output %0") -and $ctl.Contains("seen-through-control")) "pane output arrives as %output"
Check ($ctl.Contains("%layout-change") -or $ctl.Contains("120x40")) "the control client's size change is seen"
T "-L ctl display-message -p -t c1 `"#{window_width}x#{window_height}`""
T "-L ctl kill-server"

# ---- Attached, inside a pane of another tmux.
T "-L outer -f /dev/null new-session -d -s o1 -x 90 -y 28"
T "-L inner -vv -f /dev/null new-session -d -s in1 -x 90 -y 28"
T "-L inner set-option -g status-right `"#(echo job-in-status)`""
T "-L inner set-option -g status-interval 1"
T "-L outer send-keys -t o1 `"`"`"$tmux`"`" -L inner attach -t in1`" Enter"
Shown "[in1]"
Shown "job-in-status"
# The console host answers DA1 itself but passes XTVERSION (and on Server 2022 also
# DECRQM) on, so their replies come after DA1, when tmux takes what arrives for keys
# (D47, D77): they must not be typed. A reply taken for keys starts as ESC P or ESC [.
Start-Sleep -Seconds 2
$late = @(Get-ChildItem $work -Filter "tmux-server-*.log" | Select-String -Pattern 'complete key \\033(P|\[) ')
Check ($late.Count -eq 0) "no terminal reply is taken for keys ($($late.Count) seen)"
T "-L inner capture-pane -p -t in1" -quiet
Check (-not ($script:text -and $script:text.Contains(">|"))) "no terminal reply is typed into the pane"

# A popup, which is a job in a pseudo console drawn over the window.
# (display-popup returns when the popup closes, so it is started and left.)
$pp = Start-Process -FilePath $tmux -ArgumentList "-L inner display-popup -E -t in1 -w 40 -h 8 `"echo popup-says-hello& pause >nul`"" `
    -NoNewWindow -PassThru -RedirectStandardOutput "$work\popup.txt"
Shown "popup-says-hello"
T "-L outer send-keys -t o1 Enter"
Check ($pp.WaitForExit(10000)) "the popup closes when its program ends (exit $($pp.ExitCode))"

# Copy mode: select a line and pipe it to a program.
T "-L outer send-keys -t o1 `"echo line-to-copy`" Enter"
Shown "line-to-copy"
T "-L inner copy-mode -t in1"
T "-L inner send-keys -X -t in1 search-backward line-to-copy"
T "-L inner send-keys -X -t in1 select-line"
T "-L inner send-keys -X -t in1 copy-pipe-and-cancel `"findstr /r . > copied.txt`""
Start-Sleep -Seconds 1
Check ((Test-Path "$work\copied.txt") -and (Get-Content "$work\copied.txt" -Raw).Contains("line-to-copy")) "copy-pipe gave the selection to a program"
T "-L inner show-buffer" -expect "line-to-copy"

# Typing in UTF-8 through the console.
T "-L outer send-keys -t o1 -l `"echo caf$E-$J1$J2`""
T "-L outer send-keys -t o1 Enter"
Shown "caf$E-$J1$J2"
T "-L inner capture-pane -p -t in1" -expect "caf$E-$J1$J2"

# detach -E: the client runs a command in place of itself.
T "-L inner detach-client -s in1 -E `"echo ran-after-detach`""
Shown "ran-after-detach"
T "-L inner list-clients" -quiet
Check (-not $script:text) "no client is left attached"

# A session created attached: the client starts the server and uses the console at once.
T "-L outer send-keys -t o1 `"`"`"$tmux`"`" -L direct -f /dev/null new-session -s direct`" Enter"
Shown "[direct]"
T "-L direct list-clients -F `"#{client_session} #{client_width}x#{client_height}`"" -expect "direct 90x28"
T "-L outer send-keys -t o1 `"exit`" Enter"
Shown "[exited]"
T "-L direct ls" -code 1

T "-L inner kill-server"
T "-L outer kill-server"
Write-Host "===== console input in layer.log"
if (Test-Path "$work\layer.log") { Select-String -Path "$work\layer.log" -Pattern "console:" | Select-Object -First 70 | ForEach-Object { Write-Host $_.Line } }
Write-Host "===== keys in the inner server's log"
foreach ($log in Get-ChildItem $work -Filter "tmux-server-*.log") {
    Select-String -Path $log.FullName -Pattern "keys are|complete key|partial key|unknown key|received|tty_keys|write.*\\033\[c|sending" |
        Select-Object -First 90 | ForEach-Object { Write-Host $_.Line.Substring(0, [Math]::Min(190, $_.Line.Length)) }
}
Write-Host "checks that failed: $script:failed"
