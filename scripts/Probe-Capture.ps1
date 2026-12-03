param(
    [Parameter(Mandatory)][ValidateSet('gui','win-e','win-v','win-d','win-l')][string]$Stage,
    [ValidateSet('arm64','x64')][string]$Architecture = 'arm64',
    [Parameter(Mandatory)][string]$OutputDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (New-Item -Path $OutputDirectory -ItemType Directory -Force).FullName
$diagnostic = [ordered]@{ stage = $Stage; status = 'falhou'; checks = [ordered]@{} }
$fixtures = [Collections.Generic.List[Diagnostics.Process]]::new()

function Wait-Until([scriptblock]$Predicate, [string]$Failure, [int]$Seconds = 8) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $value = & $Predicate
        if ($value) { return $value }
        Start-Sleep -Milliseconds 160
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw $Failure
}

function Act([byte]$Modifier,[byte]$Key,[string]$Name) {
    if ($script:recorder.HasExited) { throw 'O gravador terminou antes da ação.' }
    $script:actions.Add(@{ key = $Name; at = [Math]::Round($script:captureClock.Elapsed.TotalSeconds,3) })
    [CaptureProbe]::Chord($Modifier,$Key)
}

function Open-Fixture {
    param([string]$Label,[int]$Left = 85,[int]$Top = 115,[switch]$Interactive)
    $ready = Join-Path $env:RUNNER_TEMP ("capture-probe-" + [guid]::NewGuid().ToString('N'))
    $stdout = "$ready.stdout.log"
    $stderr = "$ready.stderr.log"
    $arguments = @(
        '-NoProfile','-STA','-File', ('"{0}"' -f (Join-Path $PSScriptRoot 'Probe-Fixture.ps1')),
        '-Ready', ('"{0}"' -f $ready), '-Title', ('"{0}"' -f $Label), '-Left',$Left,'-Top',$Top
    )
    if ($Interactive) { $arguments += '-Interactive' }
    $startup = if ($Interactive) { @{NoNewWindow = $true} } else { @{WindowStyle = 'Hidden'} }
    $p = Start-Process -RedirectStandardOutput $stdout -RedirectStandardError $stderr -FilePath (Join-Path $PSHOME 'pwsh.exe') -PassThru -ArgumentList $arguments @startup
    $fixtures.Add($p)
    $handle = Wait-Until {
        if ($p.HasExited) { throw 'A aplicação gráfica de teste terminou prematuramente.' }
        if (Test-Path -LiteralPath $ready) {
            $raw = [IO.File]::ReadAllText($ready)
            if ($raw -match '^\d+$') { [IntPtr][long]$raw }
        }
    } 'A aplicação gráfica não criou uma janela.'
    $fixture = @{ Handle = $handle; Ready = $ready }
    if ($Interactive) { $fixture.Button = [IntPtr][long][IO.File]::ReadAllText("$ready.button") }
    $fixture
}

function Focus-Fixture($Fixture) {
    [void][CaptureProbe]::SetForegroundWindow($Fixture.Handle)
    [void](Wait-Until { [CaptureProbe]::GetForegroundWindow() -eq $Fixture.Handle } 'A janela de teste não recebeu o foco.')
}

function Get-Foreground {
    $window = [CaptureProbe]::GetForegroundWindow()
    $processId = [CaptureProbe]::WindowProcessId($window)
    @{
        Window = $window
        ProcessId = $processId
        Process = Get-Process -Id $processId -ErrorAction SilentlyContinue
        Class = [CaptureProbe]::WindowClass($window)
        Title = [CaptureProbe]::WindowTitle($window)
    }
}

function Test-WindowsOwner($Process, [string]$RelativePath) {
    $expectedPath = Join-Path $env:SystemRoot $RelativePath
    if ($Process.SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId -or
        $Process.Path -ne $expectedPath) { return $false }
    $signature = Get-AuthenticodeSignature -LiteralPath $expectedPath
    $signature.Status -eq 'Valid' -and
        $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false) -in
            @('Microsoft Windows','Microsoft Corporation','Microsoft Windows Publisher')
}

function Get-IdentityCheck([scriptblock]$ReadValue, [scriptblock]$Matches) {
    try {
        $value = & $ReadValue
        $status = if ($null -eq $value -or ($value -is [string] -and [string]::IsNullOrWhiteSpace($value))) {
            'missing'
        } elseif (& $Matches $value) {
            'validated'
        } else {
            'mismatch'
        }
        [ordered]@{ status = $status; value = $value }
    } catch {
        [ordered]@{
            status = 'query-error'
            value = $null
            error_category = $_.CategoryInfo.Category.ToString()
            exception_type = $_.Exception.GetBaseException().GetType().Name
        }
    }
}

function Get-PrivacyHeadingVisibility([IntPtr]$Window, [int]$ProcessId) {
    $heading = 'Choose privacy settings for your device'
    $walker = [Windows.Automation.TreeWalker]::RawViewWalker
    $roots = @( $Window ) + @([CaptureProbe]::OwnedChildWindows($Window, $ProcessId))
    $pending = [Collections.Generic.Stack[object]]::new()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $visited = 0
    $rootAvailable = $false
    $hiddenHeading = $false
    foreach ($handle in $roots) {
        if (-not [CaptureProbe]::IsOwnedWindow($Window, $handle, $ProcessId)) { continue }
        $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
        if (-not $root -or $root.Current.ProcessId -ne $ProcessId) { continue }
        $rootAvailable = $true
        $pending.Push(@{ Element = $root; Siblings = $false })
        while ($pending.Count -gt 0) {
            $visited++
            if ($visited -gt 256 -or $clock.Elapsed.TotalSeconds -ge 5) {
                throw [TimeoutException]::new('Limite da pesquisa por UI Automation atingido.')
            }
            $entry = $pending.Pop()
            $element = $entry.Element
            if ($entry.Siblings) {
                $sibling = $walker.GetNextSibling($element)
                if ($sibling) { $pending.Push(@{ Element = $sibling; Siblings = $true }) }
            }
            $info = $element.Current
            if ($info.ProcessId -ne $ProcessId) { continue }
            $native = [IntPtr][long]$info.NativeWindowHandle
            if ($native -ne [IntPtr]::Zero -and -not [CaptureProbe]::IsOwnedWindow($Window, $native, $ProcessId)) { continue }
            if ($info.Name -ceq $heading) {
                if (-not $info.IsOffscreen -and [CaptureProbe]::IsWindowVisible($handle) -and
                    ($native -eq [IntPtr]::Zero -or [CaptureProbe]::IsWindowVisible($native))) { return 'visible' }
                $hiddenHeading = $true
            }
            $child = $walker.GetFirstChild($element)
            if ($child) { $pending.Push(@{ Element = $child; Siblings = $true }) }
        }
    }
    if (-not $rootAvailable) { return 'root-unavailable' }
    if ($hiddenHeading) { return 'offscreen' }
    'heading-not-found'
}

function Get-PrivacyWindowIdentity($Foreground) {
    $heading = 'Choose privacy settings for your device'
    $owner = $Foreground.Process
    $expectedPath = Join-Path $env:SystemRoot 'System32\WWAHost.exe'
    $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $notChecked = @{ status = 'not-checked'; value = $null }
    $identity = [ordered]@{
        status = 'rejected'
        rejection_reason = $null
        expected_session_id = $sessionId
        expected_path = $expectedPath
        process_name = Get-IdentityCheck { $owner.ProcessName } { param($value) $value -eq 'WWAHost' }
        pid = Get-IdentityCheck { if ($owner.Id -gt 0) { $owner.Id } } { param($value) $value -eq $Foreground.ProcessId }
        session_id = Get-IdentityCheck { $owner.SessionId } { param($value) $value -eq $sessionId }
        executable_path = Get-IdentityCheck {
            # Process.Path can suppress access errors while resolving MainModule.
            $module = $owner.get_MainModule()
            if ($module) { $module.FileName }
        } { param($value) $value -eq $expectedPath }
        signature = $notChecked
        publisher = $notChecked
        window_class = Get-IdentityCheck { $Foreground.Class } { param($value) $value -ceq 'Windows.UI.Core.CoreWindow' }
        window_title = Get-IdentityCheck { $Foreground.Title } { param($value) $value -ceq $heading }
        uia_heading = $notChecked
    }
    foreach ($check in 'process_name','pid','session_id','executable_path','window_class') {
        if ($identity[$check].status -ne 'validated') {
            $identity.rejection_reason = "$($check):$($identity[$check].status)"
            return $identity
        }
    }

    $identity.signature = Get-IdentityCheck {
        $signature = Get-AuthenticodeSignature -LiteralPath $expectedPath
        if ($signature) {
            # Keep the certificate separate from the signature status without logging certificate contents.
            $identity.publisher = Get-IdentityCheck {
                if ($signature.SignerCertificate) {
                    $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
                }
            } {
                param($value)
                $value -in @('Microsoft Windows','Microsoft Corporation','Microsoft Windows Publisher')
            }
            [string]$signature.Status
        }
    } { param($value) $value -eq 'Valid' }

    foreach ($check in 'signature','publisher') {
        if ($identity[$check].status -ne 'validated') {
            $identity.rejection_reason = "$($check):$($identity[$check].status)"
            return $identity
        }
    }

    $identity.uia_heading = Get-IdentityCheck {
        Get-PrivacyHeadingVisibility $Foreground.Window $owner.Id
    } { param($value) $value -ceq 'visible' }
    if ($identity.uia_heading.value -in @('root-unavailable','heading-not-found')) {
        $identity.uia_heading.status = 'missing'
    }
    if ($identity.uia_heading.status -ne 'validated') {
        $identity.rejection_reason = "uia_heading:$($identity.uia_heading.status)"
        return $identity
    }
    $identity.status = 'validated'
    $identity
}

function Initialize-GuiDesktop {
    $eventRepository = (Get-Content -Raw -LiteralPath $env:GITHUB_EVENT_PATH | ConvertFrom-Json).repository
    if ($Stage -cne 'gui' -or $env:GITHUB_REPOSITORY -cne 'paulino-ops/windows11-capture-probe' -or
        $env:GITHUB_REF -cne 'refs/heads/capture' -or $env:GITHUB_EVENT_NAME -cne 'workflow_dispatch' -or
        $eventRepository.private -ne $false -or $eventRepository.visibility -cne 'public') {
        throw 'A preparação gráfica só está autorizada na prova gui do repositório público.'
    }
    $diagnostic.checks.gui_shell_ready = $false
    [void](Wait-Until { [CaptureProbe]::GetShellWindow() -ne [IntPtr]::Zero } 'A shell do Windows não ficou disponível.')
    $diagnostic.checks.gui_shell_ready = $true
    $diagnostic.checks.gui_preparation = @()
    $diagnostic.checks.gui_privacy_identity = @()
    $privacyStopped = $false
    for ($pass = 0; $pass -lt 4; $pass++) {
        $foreground = Get-Foreground
        if (-not $foreground.Process) { break }
        $owner = $foreground.Process
        switch ($owner.ProcessName) {
            'WWAHost' {
                $identity = Get-PrivacyWindowIdentity $foreground
                $diagnostic.checks.gui_privacy_identity += $identity
                if ($identity.status -ne 'validated') {
                    throw "Não foi possível validar a identidade de WWAHost: $($identity.rejection_reason)."
                }
                if ($privacyStopped) {
                    $identity.intervention_rejection = 'privacy-host-already-stopped'
                    throw 'O assistente de privacidade reapareceu após a primeira intervenção.'
                }
                try {
                    $policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE'
                    New-Item -Path $policy -Force | Out-Null
                    New-ItemProperty -LiteralPath $policy -Name DisablePrivacyExperience -PropertyType DWord -Value 1 -Force | Out-Null
                    $diagnostic.checks.gui_privacy_policy = 'applied'
                } catch {
                    $diagnostic.checks.gui_privacy_policy = 'not-applied'
                }
                if ([CaptureProbe]::GetForegroundWindow() -ne $foreground.Window -or
                    [CaptureProbe]::WindowProcessId($foreground.Window) -ne $owner.Id) {
                    $identity.intervention_rejection = 'foreground-window-or-owner-changed'
                    throw 'A janela de privacidade mudou antes de poder ser fechada.'
                }
                $owner.Kill()
                if (-not $owner.WaitForExit(3000)) { throw 'O assistente de privacidade não terminou.' }
                $privacyStopped = $true
                $diagnostic.checks.gui_preparation += 'verified-privacy-host-stopped'
            }
            'StartMenuExperienceHost' {
                if ($foreground.Class -cne 'Windows.UI.Core.CoreWindow' -or $foreground.Title -cne 'Start' -or
                    -not (Test-WindowsOwner $owner 'SystemApps\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\StartMenuExperienceHost.exe') -or
                    -not [CaptureProbe]::DismissForeground($foreground.Window, $owner.Id, $true)) {
                    throw 'Não foi possível confirmar e fechar o menu Iniciar.'
                }
                $diagnostic.checks.gui_preparation += 'verified-start-menu-dismissed'
            }
            'SystemPropertiesPerformance' {
                if ($foreground.Class -cne '#32770' -or $foreground.Title -cnotin @('System Properties','Performance Options') -or
                    -not (Test-WindowsOwner $owner 'System32\SystemPropertiesPerformance.exe') -or
                    -not [CaptureProbe]::DismissForeground($foreground.Window, $owner.Id, $false)) {
                    throw 'Não foi possível confirmar e fechar o diálogo de desempenho.'
                }
                $diagnostic.checks.gui_preparation += 'verified-performance-dialog-closed'
            }
            default { return }
        }
        [void](Wait-Until { [CaptureProbe]::GetForegroundWindow() -ne $foreground.Window } 'A janela identificada continuou em primeiro plano.' 3)
    }
}

function Confirm-GuiInteraction($Fixture, [int]$ExpectedClicks) {
    [void](Wait-Until {
        [CaptureProbe]::TryClickControl($Fixture.Handle, $Fixture.Button)
    } 'O botão da aplicação de teste está oculto ou tapado.')
    [void](Wait-Until {
        if ([CaptureProbe]::GetForegroundWindow() -ne $Fixture.Handle) { return $false }
        $receipt = "$($Fixture.Ready).clicks"
        (Test-Path -LiteralPath $receipt) -and ([IO.File]::ReadAllText($receipt) -ceq "$ExpectedClicks")
    } 'A aplicação de teste não recebeu o foco ou não confirmou o clique.')
}

function Clipboard-Element([string]$Name) {
    $filter = [Windows.Automation.PropertyCondition]::new(
        [Windows.Automation.AutomationElement]::NameProperty,$Name)
    $shellIds = @(Get-Process -Name TextInputHost,ShellExperienceHost -ErrorAction SilentlyContinue | ForEach-Object Id)
    foreach ($window in [Windows.Automation.AutomationElement]::RootElement.FindAll(
            [Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)) {
        if ($window.Current.ProcessId -notin $shellIds -or $window.Current.IsOffscreen) { continue }
        $item = $window.FindFirst([Windows.Automation.TreeScope]::Descendants,$filter)
        if ($item -and -not $item.Current.IsOffscreen) { return $item }
    }
}

function Click-Element($Element) {
    $point = $Element.GetClickablePoint()
    [CaptureProbe]::Click([int]$point.X,[int]$point.Y)
}

function Record([string]$Name,[scriptblock]$Procedure,[int]$Tail = 2) {
    $file = Join-Path $root "$Name.mp4"
    $log = Join-Path $root "$Name.ffmpeg.log"
    $progress = Join-Path $root "$Name.progress.txt"
    $start = [Diagnostics.ProcessStartInfo]::new($ffmpeg)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardError = $true
    foreach ($arg in @('-hide_banner','-v','warning','-y','-f','gdigrab','-framerate','24',
            '-draw_mouse','1','-i','desktop','-an','-c:v','libx264','-threads','2','-preset','ultrafast',
            '-vf','scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2',
            '-pix_fmt','yuv420p','-crf','23','-maxrate','2M','-bufsize','4M','-t','46','-movflags','+faststart','-progress',$progress,$file)) {
        $start.ArgumentList.Add($arg)
    }
    $script:actions = [Collections.Generic.List[object]]::new()
    $script:captureClock = [Diagnostics.Stopwatch]::StartNew()
    $script:recorder = [Diagnostics.Process]::Start($start)
    $stderr = $script:recorder.StandardError.ReadToEndAsync()
    try {
        [void](Wait-Until {
            if ($script:recorder.HasExited) { throw 'FFmpeg terminou sem iniciar a captura gráfica.' }
            (Test-Path -LiteralPath $progress) -and ((Get-Content -Raw -LiteralPath $progress) -match '(?m)^frame=\s*[1-9]\d*\s*$')
        } 'FFmpeg não confirmou fotogramas do ambiente de trabalho.')
        Start-Sleep -Milliseconds 850
        & $Procedure
        Start-Sleep -Seconds $Tail
        if ($script:recorder.HasExited) { throw 'A gravação terminou antes do fim do procedimento.' }
    } finally {
        if (-not $script:recorder.HasExited) {
            try { $script:recorder.StandardInput.WriteLine('q') } catch [IO.IOException] {}
            if (-not $script:recorder.WaitForExit(7000)) { $script:recorder.Kill(); $script:recorder.WaitForExit() }
        }
        $stderr.GetAwaiter().GetResult() | Set-Content -LiteralPath $log -Encoding utf8
        @{ timebase = 'segundos monotónicos desde o arranque do gravador'; events = @($script:actions.ToArray()) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $root "$Name.teclas.json") -Encoding utf8
    }
    if ($script:recorder.ExitCode -ne 0) { throw 'FFmpeg falhou. Consulte o diagnóstico da gravação.' }
    $info = & $ffprobe -v error -select_streams 'v:0' -show_entries 'stream=codec_name,nb_frames,width,height:format=duration' -of json $file
    if ($LASTEXITCODE) { throw 'O MP4 não abriu no FFprobe.' }
    $info | Set-Content -LiteralPath (Join-Path $root "$Name.media.json") -Encoding utf8
    $media = ($info -join [Environment]::NewLine) | ConvertFrom-Json
    if ($media.streams[0].codec_name -ne 'h264' -or [int]$media.streams[0].nb_frames -lt 24) {
        throw 'O MP4 não contém vídeo H.264 suficiente.'
    }
    $decodeArgs = @('-hide_banner','-nostdin','-v','info','-xerror','-threads','2','-i',$file,
                    '-vf','blackdetect=d=0.8:pix_th=0.10,freezedetect=n=-50dB:d=0.8','-an','-f','null','NUL')
    $decoding = & $ffmpeg @decodeArgs 2>&1
    $exit = $LASTEXITCODE
    $decoding | Set-Content -LiteralPath (Join-Path $root "$Name.decode.log") -Encoding utf8
    if ($exit) { throw 'O MP4 falhou na descodificação integral.' }
    return [double]$media.format.duration
}

function Get-ProbeWindowsScope($OS, [string]$Architecture, [string]$Stage) {
    if ($OS.architecture -ne $Architecture -or $OS.process_architecture -ne $Architecture) {
        throw 'A arquitetura do Windows e do PowerShell deve corresponder ao runner selecionado.'
    }
    if ($Architecture -eq 'x64' -and $Stage -ne 'gui') {
        throw 'O runner x64 está limitado ao diagnóstico gui.'
    }
    if ($OS.type -ceq 'Client' -and $OS.build -ge 22000) { return 'windows-11-client' }
    if ($Architecture -eq 'x64' -and $OS.type -ceq 'Server' -and $OS.build -eq 26100) {
        return 'windows-server-2025-gui-diagnostic'
    }
    throw 'A edição do Windows não é suportada para esta prova.'
}

try {
    if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
        throw 'A prova corre apenas no runner hospedado.'
    }
    $os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $diagnostic.checks.os = @{
        build = [int]$os.CurrentBuild
        type = $os.InstallationType
        architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
        process_architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
    }
    $diagnostic.checks.windows_scope = Get-ProbeWindowsScope $diagnostic.checks.os $Architecture $Stage
    if (-not [Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) {
        throw 'O runner não tem sessão de utilizador interativa.'
    }
    Add-Type -AssemblyName System.Windows.Forms, UIAutomationClient, UIAutomationTypes
    Add-Type -Path (Join-Path $PSScriptRoot 'Probe-Desktop.cs')
    [CaptureProbe]::UsePhysicalCoordinates()
    $diagnostic.checks.desktop_initial = [CaptureProbe]::InputDesktop()
    if ($diagnostic.checks.desktop_initial -ne 'Default' -or [Windows.Forms.Screen]::AllScreens.Count -ne 1) {
        throw 'A prova exige um ecrã acessível num ambiente de trabalho interativo Default.'
    }

    $release = 'https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/autobuild-2026-11-30-12-45'
    if ($Architecture -eq 'x64') {
        $url = "$release/ffmpeg-n8.1.3-1018-g945159fc5b-win64-gpl-shared-8.1.zip"
        $expected = 'c857d67074b27ebbe31f22aaffea840dbf471d199c141b7fa89f1f18c28c4022'
    } else {
        $url = "$release/ffmpeg-n8.1.3-1018-g945159fc5b-winarm64-gpl-8.1.zip"
        $expected = '2c33782b84f6f6693a6a850a0905cfe570cc49016514c72c4c20b71ae52bfdd8'
    }
    $archive = Join-Path $env:RUNNER_TEMP "capture-probe-ffmpeg-$Architecture.zip"
    $tools = Join-Path $env:RUNNER_TEMP 'capture-probe-ffmpeg'
    Invoke-WebRequest -Uri $url -OutFile $archive -TimeoutSec 75
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expected) { throw 'O hash de FFmpeg diverge.' }
    Expand-Archive -LiteralPath $archive -DestinationPath $tools
    $ffmpeg = (Get-ChildItem -LiteralPath $tools -Filter ffmpeg.exe -Recurse | Select-Object -First 1).FullName
    $ffprobe = Join-Path (Split-Path $ffmpeg) 'ffprobe.exe'
    $devices = & $ffmpeg -hide_banner -devices
    if ($LASTEXITCODE -ne 0 -or ($devices -join [Environment]::NewLine) -notmatch '\bgdigrab\b') {
        throw 'FFmpeg não conseguiu listar o dispositivo gdigrab.'
    }
    $encoders = & $ffmpeg -hide_banner -encoders
    if ($LASTEXITCODE -ne 0 -or ($encoders -join [Environment]::NewLine) -notmatch '\blibx264\b') {
        throw 'FFmpeg não conseguiu listar o codificador libx264.'
    }
    $diagnostic.checks["ffmpeg_${Architecture}_sha256"] = $expected

    switch ($Stage) {
        'gui' {
            try {
                $name = 'gui'
                $title = 'Windows capture probe - janela de teste'
                if ($diagnostic.checks.windows_scope -eq 'windows-11-client') {
                    Initialize-GuiDesktop
                } else {
                    $name = 'gui-server-diagnostic'
                    $title = 'Windows Server 2025 - diagnostico grafico'
                }
                $fixture = Open-Fixture $title -Interactive
                Confirm-GuiInteraction $fixture 1
                $diagnostic.checks.gui_preflight_click = $true
                $diagnostic.checks.gui_duration = Record $name {
                    Confirm-GuiInteraction $fixture 2
                    $diagnostic.checks.gui_recorded_click = $true
                }
            } finally {
                $foreground = Get-Foreground
                $diagnostic.checks.gui_foreground_class = $foreground.Class
                if ($foreground.Process) { $diagnostic.checks.gui_foreground_process = $foreground.Process.ProcessName }
            }
        }
        { $_ -in @('win-e','win-v','win-d') } {
            . (Join-Path $PSScriptRoot 'Probe-Shortcuts.ps1')
        }
        'win-l' {
            $fixture = Open-Fixture 'Windows capture probe - teste de bloqueio sem dados pessoais'
            Focus-Fixture $fixture
            $diagnostic.checks.win_l_duration = Record 'win-l' {
                Act 0x5b 0x4c 'Windows+L'
                $diagnostic.checks.desktop_after_win_l = Wait-Until {
                    $desktop = [CaptureProbe]::InputDesktop()
                    if ($desktop -ne 'Default') { $desktop }
                } 'Windows + L não produziu uma mudança observável no ambiente de trabalho de entrada.'
            } 4
            $lockTime = $script:actions[0].at
            if ($diagnostic.checks.win_l_duration -lt $lockTime+2) { throw 'O MP4 não contém dois segundos depois da tecla.' }
            $before = [Math]::Max(0,$lockTime-.4).ToString([Globalization.CultureInfo]::InvariantCulture)
            $after = ($lockTime+1.5).ToString([Globalization.CultureInfo]::InvariantCulture)
            $firstFrame = & $ffmpeg -nostdin -v error -ss $before -i (Join-Path $root 'win-l.mp4') -frames:v 1 -f framemd5 -
            if ($LASTEXITCODE) { throw 'O fotograma anterior ao bloqueio não abriu.' }
            $lastFrame = & $ffmpeg -nostdin -v error -ss $after -i (Join-Path $root 'win-l.mp4') -frames:v 1 -f framemd5 -
            if ($LASTEXITCODE) { throw 'O fotograma posterior ao bloqueio não abriu.' }
            $beforeHash = ($firstFrame[-1] -split ',')[-1].Trim()
            $afterHash = ($lastFrame[-1] -split ',')[-1].Trim()
            if ($beforeHash -notmatch '^[a-f0-9]{32}$' -or $afterHash -notmatch '^[a-f0-9]{32}$' -or $beforeHash -eq $afterHash) {
                throw 'O MP4 não mostrou uma diferença de imagem verificável após a tecla.'
            }
            $sampleArgs = @('-nostdin','-v','info','-ss',$after,'-i',(Join-Path $root 'win-l.mp4'),
                            '-vf','blackframe=amount=98:threshold=32','-frames:v','1','-f','null','NUL')
            $sample = & $ffmpeg @sampleArgs 2>&1
            if ($LASTEXITCODE -or ($sample -join [Environment]::NewLine) -match 'pblack:') {
                throw 'O fotograma posterior à tecla está preto ou não é legível.'
            }
            $diagnostic.checks.lock_frames = @{ before = $beforeHash; after = $afterHash }
        }
    }
    $diagnostic.status = 'validação visual pendente'
} catch {
    $diagnostic.error = $_.Exception.Message
    throw
} finally {
    foreach ($p in $fixtures) { if (-not $p.HasExited) { $p.Kill() } }
    $diagnostic | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $root 'diagnostico.json') -Encoding utf8
}
