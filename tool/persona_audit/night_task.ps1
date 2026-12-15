# Persona night run as a Windows scheduled task: survives crashes, bluescreens and reboots.
#
#   powershell -ExecutionPolicy Bypass -File tool\persona_audit\night_task.ps1 -Install   # once
#   powershell -ExecutionPolicy Bypass -File tool\persona_audit\night_task.ps1            # what the task runs
#
# Settings live in night-config.ps1 next to the repo (NOT committed: it names local paths), e.g.
#   $Serial  = "emulator-5554"
#   $Avd     = "p30_android10"                  # emulator -list-avds
#   $OutBase = "C:\Users\me\persona-night"   # outside the vault; one folder per night, reviewed before anything moves
#   $Until   = "07:00"
#   $QwenCmd = "C:\llama\llama-server.exe"      # local Qwen 4 server on the CPU (not Studio)
#   $QwenArgs = "-m C:\models\Qwen4-35B-A3B-UD-IQ1_S.gguf --port 8899 --alias qwen4-iq1s-cpu"
#   $Sdk     = "$HOME\Android\Sdk"
#   $Vault   = "/sdcard/Documents/TyLogPersonaVault"   # seed vault on the emulator, reset before each persona
#   $env:CUDA_VISIBLE_DEVICES = "-1"                   # keeps the Qwen server off the graphics card
#
# The task: keeps the PC awake while it runs (this process only, no power settings changed), starts
# the Qwen server if it is not up, then runs night.py, which starts the emulator and skips everything
# already finished; at the end both are stopped again. After a crash it simply starts again; once the night's end time is past,
# night.py restores the font scale and exits at once.
param([switch]$Install)
$ErrorActionPreference = "Continue"
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Config = Join-Path (Split-Path $Repo) "night-config.ps1"
. $Config
Set-Location $Repo

if ($Install) {
    $action = New-ScheduledTaskAction -Execute "powershell.exe" `
        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -WorkingDirectory $Repo
    $triggers = @((New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME),
                  (New-ScheduledTaskTrigger -Daily -At "21:30"))
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew `
        -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 5) -ExecutionTimeLimit (New-TimeSpan -Hours 12) `
        -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName "TyLog persona night" -Action $action -Trigger $triggers `
        -Settings $settings -Force | Out-Null
    Write-Host "Registered 'TyLog persona night' (at log-on and daily 21:30). Remove: Unregister-ScheduledTask 'TyLog persona night'"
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
    if ($end -and (Get-Date) -ge [datetime]$end) { Say "night already over ($end)"; exit 0 }
}

Add-Type -Namespace Win -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[Win.Power]::SetThreadExecutionState(0x80000001) | Out-Null   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED

$adb = Join-Path $Sdk "platform-tools\adb.exe"
$env:PATH += ";" + (Join-Path $Sdk "platform-tools")
$env:ADB = $adb
$env:ANDROID_HOME = $Sdk
$env:PYTHONUTF8 = "1"
$env:TYLOG_LLM_URL = "http://127.0.0.1:8899/v1"
$env:TYLOG_LLM_MODEL = "qwen4-iq1s-cpu"
$env:TYLOG_LLM_KEY = "none"

if (-not (Test-NetConnection 127.0.0.1 -Port 8899 -InformationLevel Quiet -WarningAction SilentlyContinue)) {
    Say "starting Qwen server"
    Start-Process -FilePath $QwenCmd -ArgumentList $QwenArgs -WindowStyle Minimized `
        -RedirectStandardError (Join-Path $Out "qwen.log")
    for ($i = 0; $i -lt 120 -and -not (Test-NetConnection 127.0.0.1 -Port 8899 -InformationLevel Quiet -WarningAction SilentlyContinue); $i++) { Start-Sleep 5 }
}

$nightArgs = @($Serial, $Out, "--until", $Until)
if ($Avd) { $nightArgs += @("--avd", $Avd) }
if ($Vault) { $nightArgs += @("--vault", $Vault) }
for ($try = 1; $try -le 20; $try++) {
    Say "night.py try $try"
    & uv run --no-project --with pyyaml python tool/persona_audit/night.py @nightArgs *>> $Log
    if ($LASTEXITCODE -eq 0) { Say "night run finished"; break }
    Say "night.py exited $LASTEXITCODE; again in 60 s"
    Start-Sleep 60
}
if ($Avd) { & $adb -s $Serial emu kill | Out-Null }
$server = (Get-NetTCPConnection -LocalPort 8899 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1).OwningProcess
if ($server -and (Get-Process -Id $server).Path -eq $QwenCmd) { Stop-Process -Id $server; Say "Qwen server stopped" }
[Win.Power]::SetThreadExecutionState(0x80000000) | Out-Null
