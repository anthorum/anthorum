# Persona night run as a Windows scheduled task: survives crashes, bluescreens and reboots.
#
#   powershell -ExecutionPolicy Bypass -File tool\persona_audit\night_task.ps1 -Install   # once
#   powershell -ExecutionPolicy Bypass -File tool\persona_audit\night_task.ps1            # what the task runs
#
# Settings live in night-config.ps1 next to the repo (NOT committed: it names local paths), e.g.
#   $Serial  = "emulator-5554"
#   $Avd     = "p30_android10"                  # emulator -list-avds
#   $OutBase = ""                              # empty: %LOCALAPPDATA%\Anthorum\dev\persona-night (docs/app-folders.md);
#                                              # outside the vault, one folder per night, reviewed before anything moves
#   $Until   = "07:00"
#   $LlmUrl  = "http://127.0.0.1:8888/v1"       # Studio on the GPU (default), or a CPU server
#   $LlmModel = ""                              # empty: the 1-bit Qwen 4 Studio lists (UD-IQ1_S)
#   $LlmKey  = ""                               # empty: local_review.py finds the Studio key itself
#   $QwenCmd = ""                               # optional: a server to start if $LlmUrl is down
#   $QwenArgs = ""
#   $BeforeNight = { }                          # optional: pause jobs that swap Studio's model
#   $AfterNight  = { }                          # and bring them back (also runs at the end time)
#   $Sdk     = "$HOME\Android\Sdk"
#   $Vault   = "/sdcard/Documents/TyLogPersonaVault"   # seed vault on the emulator, reset before each persona
#   $Team    = $true                            # team roles too (test/personas/team): needs $Vault
#
# The task: keeps the PC awake while it runs (this process only, no power settings changed), starts
# the model server (if one is configured), pauses jobs that would swap the Studio model
# ($BeforeNight), then runs night.py, which starts the emulator and skips everything already
# finished; at the end the emulator and that server are stopped and the jobs restored.
# After a crash it simply starts again; once the night's end time is past,
# night.py restores the font scale and exits at once.
param([switch]$Install)
$ErrorActionPreference = "Continue"
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Config = Join-Path (Split-Path $Repo) "night-config.ps1"
if (-not (Test-Path $Config)) { Write-Host "No $Config (see the head of this file): nothing started"; exit 1 }
. $Config
Set-Location $Repo
if (-not $OutBase) { $OutBase = Join-Path $env:LOCALAPPDATA "Anthorum\dev\persona-night" }

if ($Install) {
    $action = New-ScheduledTaskAction -Execute "powershell.exe" `
        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -WorkingDirectory $Repo
    $triggers = @((New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME),
                  (New-ScheduledTaskTrigger -Daily -At "21:30"))
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew `
        -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 5) -ExecutionTimeLimit (New-TimeSpan -Hours 12) `
        -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName "Anthorum persona night" -Action $action -Trigger $triggers `
        -Settings $settings -Force | Out-Null
    # the task's name before the rename
    Unregister-ScheduledTask -TaskName "TyLog persona night" -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "Registered 'Anthorum persona night' (at log-on and daily 21:30). Remove: Unregister-ScheduledTask 'Anthorum persona night'"
    exit 0
}

# one folder per night: a start between noon and noon the next day belongs to the same night
$Out = Join-Path $OutBase (Get-Date).AddHours(-12).ToString("yyyy-MM-dd")
New-Item -ItemType Directory -Force $Out | Out-Null
$Log = Join-Path $Out "task.log"
function Say($m) { "$(Get-Date -Format s) $m" | Tee-Object -FilePath $Log -Append }

# Stop at once if tonight's run is already over (night.py wrote the end time on its first start).
$State = Join-Path $Out "state.json"
if (Test-Path $State) {
    $end = (Get-Content $State -Raw | ConvertFrom-Json).end
    if ($end -and (Get-Date) -ge [datetime]$end) {
        Say "night already over ($end)"
        if ($AfterNight) { & $AfterNight }   # in case the PC crashed before the restore ran
        exit 0
    }
}

# The log-on trigger also fires in the daytime: only a night already begun goes on then.
$now = (Get-Date).TimeOfDay
if (-not (Test-Path $State) -and $now -ge [timespan]$Until -and $now -lt [timespan]"21:00") {
    Say "daytime, no night to continue"
    if ($AfterNight) { & $AfterNight }
    exit 0
}

Add-Type -Namespace Win -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[Win.Power]::SetThreadExecutionState(0x80000001) | Out-Null   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED

$adb = Join-Path $Sdk "platform-tools\adb.exe"
$env:PATH += ";" + (Join-Path $Sdk "platform-tools")
$env:ADB = $adb
$env:ANDROID_HOME = $Sdk
$env:PYTHONUTF8 = "1"
if (-not $LlmUrl) { $LlmUrl = "http://127.0.0.1:8888/v1" }
$env:ANTHORUM_LLM_URL = $LlmUrl
if ($LlmModel) { $env:ANTHORUM_LLM_MODEL = $LlmModel }
if ($LlmKey) { $env:ANTHORUM_LLM_KEY = $LlmKey }
$u = [uri]$LlmUrl
function LlmUp { Test-NetConnection $u.Host -Port $u.Port -InformationLevel Quiet -WarningAction SilentlyContinue }

if ($QwenCmd -and -not (LlmUp)) {
    Say "starting model server"
    Start-Process -FilePath $QwenCmd -ArgumentList $QwenArgs -WindowStyle Minimized `
        -RedirectStandardError (Join-Path $Out "qwen.log")
    for ($i = 0; $i -lt 120 -and -not (LlmUp); $i++) { Start-Sleep 5 }
}
if ($BeforeNight) { Say "pausing other model jobs"; & $BeforeNight }

$nightArgs = @($Serial, $Out, "--until", $Until)
if ($Avd) { $nightArgs += @("--avd", $Avd) }
if ($Vault) { $nightArgs += @("--vault", $Vault) }
if ($Team) { $nightArgs += @("--team") }
for ($try = 1; $try -le 20; $try++) {
    Say "night.py try $try"
    & uv run --no-project --with pyyaml python tool/persona_audit/night.py @nightArgs *>> $Log
    if ($LASTEXITCODE -eq 0) { Say "night run finished"; break }
    Say "night.py exited $LASTEXITCODE; again in 60 s"
    Start-Sleep 60
}
if ($Avd) { & $adb -s $Serial emu kill | Out-Null }
$server = (Get-NetTCPConnection -LocalPort $u.Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1).OwningProcess
if ($QwenCmd -and $server -and (Get-Process -Id $server).Path -eq $QwenCmd) { Stop-Process -Id $server; Say "model server stopped" }
if ($AfterNight) { Say "restoring other model jobs"; & $AfterNight }
[Win.Power]::SetThreadExecutionState(0x80000000) | Out-Null
