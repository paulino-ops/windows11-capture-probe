$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Exercise the real validation and termination gate without starting the Windows probe.
$repository = Split-Path $PSScriptRoot
$source = Join-Path $repository 'scripts/Probe-Capture.ps1'
$tokens = $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in 'Get-IdentityCheck','Get-PrivacyWindowIdentity','Initialize-GuiDesktop','Get-ProbeWindowsScope') {
    $definition = $ast.Find({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    . ([scriptblock]::Create($definition.Extent.Text.Replace('[CaptureProbe]', '[MockPrivacyDesktop]')))
}

class MockPrivacyDesktop {
    static [IntPtr] $Foreground
    static [int] $ProcessId
    static [IntPtr] GetShellWindow() { return [IntPtr]1 }
    static [IntPtr] GetForegroundWindow() { return [MockPrivacyDesktop]::Foreground }
    static [int] WindowProcessId([IntPtr]$Window) { return [MockPrivacyDesktop]::ProcessId }
}

function Get-Foreground { $script:foreground }
function Get-PrivacyHeadingVisibility($Window, $ProcessId) {
    if ($script:uiaError) { throw [InvalidOperationException]::new('Mock UI Automation error') }
    $script:headingVisibility
}
function Get-AuthenticodeSignature($LiteralPath) {
    if ($script:signatureError) { throw [UnauthorizedAccessException]::new('Mock signature query denied') }
    $script:signature
}
function Wait-Until($Predicate, $Failure, $Seconds) {
    if (-not (& $Predicate)) { throw $Failure }
}
function New-Item($Path, [switch]$Force) { $script:registryWrites++ }
function New-ItemProperty($LiteralPath, $Name, $PropertyType, $Value, [switch]$Force) { $script:registryWrites++ }
function Get-ProbeRunContext {
    @{
        stage = 'gui'
        environment = @{
            GITHUB_REPOSITORY = 'paulino-ops/windows11-capture-probe'
            GITHUB_REF = 'refs/heads/capture'
            GITHUB_EVENT_NAME = 'workflow_dispatch'
            GITHUB_EVENT_PATH = 'mock-event'
            SystemRoot = [IO.Path]::GetTempPath()
        }
    }
}
function Get-Content($LiteralPath, [switch]$Raw) {
    if ($LiteralPath -ne 'mock-event') { throw 'Unexpected file read' }
    '{"repository":{"private":false,"visibility":"public"}}'
}

$heading = 'Choose privacy settings for your device'
$context = Get-ProbeRunContext
$Stage = $context.stage
$previous = @{}
foreach ($key in $context.environment.Keys) {
    $previous[$key] = [Environment]::GetEnvironmentVariable($key)
    [Environment]::SetEnvironmentVariable($key, $context.environment[$key])
}

function Reset-Mocks {
    $script:kills = $script:registryWrites = 0
    $script:pathError = $script:signatureError = $script:uiaError = $false
    $script:headingVisibility = 'visible'
    $script:diagnostic = @{ checks = @{} }
    $script:path = Join-Path $env:SystemRoot 'System32\WWAHost.exe'
    $owner = [pscustomobject]@{
        ProcessName = 'WWAHost'
        Id = 314
        SessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
    }
    $owner | Add-Member ScriptMethod get_MainModule {
        if ($script:pathError) { throw [UnauthorizedAccessException]::new('Mock process access denied') }
        @{ FileName = $script:path }
    }
    $owner | Add-Member ScriptMethod Kill {
        $script:kills++
        [MockPrivacyDesktop]::Foreground = [IntPtr]::Zero
        $script:foreground.Process = $null
    }
    $owner | Add-Member ScriptMethod WaitForExit { param($timeout) $true }
    [MockPrivacyDesktop]::Foreground = [IntPtr]9
    [MockPrivacyDesktop]::ProcessId = 314
    $script:foreground = @{
        Window = [IntPtr]9
        Process = $owner
        ProcessId = 314
        Class = 'Windows.UI.Core.CoreWindow'
        Title = $heading
    }
    $script:publisher = 'Microsoft Windows'
    $cert = [pscustomobject]@{}
    $cert | Add-Member ScriptMethod GetNameInfo { param($type, $issuer) $script:publisher }
    $script:signature = @{ Status = 'Valid'; SignerCertificate = $cert }
}

$cases = @(
    @{ Check = 'pid'; Status = 'missing'; Setup = { $foreground.Process.Id = 0 } }
    @{ Check = 'pid'; Status = 'mismatch'; Setup = { $foreground.ProcessId = 13 } }
    @{ Check = 'session_id'; Status = 'missing'; Setup = { $foreground.Process.SessionId = $null } }
    @{ Check = 'session_id'; Status = 'mismatch'; Setup = { $foreground.Process.SessionId += 1 } }
    @{ Check = 'executable_path'; Status = 'missing'; Setup = { $script:path = $null } }
    @{ Check = 'executable_path'; Status = 'mismatch'; Setup = { $script:path = 'unexpected/WWAHost.exe' } }
    @{ Check = 'executable_path'; Status = 'query-error'; Setup = { $script:pathError = $true } }
    @{ Check = 'window_class'; Status = 'missing'; Setup = { $foreground.Class = '' } }
    @{ Check = 'window_class'; Status = 'mismatch'; Setup = { $foreground.Class = 'OtherWindow' } }
    @{ Check = 'signature'; Status = 'missing'; Setup = { $script:signature = $null } }
    @{ Check = 'signature'; Status = 'mismatch'; Setup = { $signature.Status = 'NotSigned' } }
    @{ Check = 'signature'; Status = 'query-error'; Setup = { $script:signatureError = $true } }
    @{ Check = 'publisher'; Status = 'missing'; Setup = { $signature.SignerCertificate = $null } }
    @{ Check = 'publisher'; Status = 'mismatch'; Setup = { $script:publisher = 'Other Publisher' } }
    @{ Check = 'uia_heading'; Status = 'missing'; Setup = { $script:headingVisibility = 'root-unavailable' } }
    @{ Check = 'uia_heading'; Status = 'missing'; Setup = { $foreground.Title = 'Microsoft account'; $script:headingVisibility = 'heading-not-found' } }
    @{ Check = 'uia_heading'; Status = 'mismatch'; Setup = { $foreground.Title = 'Other window'; $script:headingVisibility = 'offscreen' } }
    @{ Check = 'uia_heading'; Status = 'query-error'; Setup = { $foreground.Title = ''; $script:uiaError = $true } }
)

try {
    foreach ($case in $cases) {
        Reset-Mocks
        & $case.Setup
        $reason = "$($case.Check):$($case.Status)"
        try {
            Initialize-GuiDesktop
            throw 'The unsafe identity unexpectedly passed.'
        } catch {
            if ($_.Exception.Message -notlike "*$reason*") { throw }
        }
        $identity = $diagnostic.checks.gui_privacy_identity[0]
        if ($kills -or $registryWrites -or $identity.status -ne 'rejected' -or
            $identity.rejection_reason -ne $reason -or $identity[$case.Check].status -ne $case.Status) {
            throw "Incorrect rejection for $reason."
        }
        if ($case.Status -eq 'query-error' -and (-not $identity[$case.Check].error_category -or -not $identity[$case.Check].exception_type)) {
            throw "Missing exception information for $reason."
        }
        "PASS: $reason blocks registry writes and termination"
    }

    foreach ($name in '', 'Unknown') {
        Reset-Mocks
        $foreground.Process.ProcessName = $name
        $identity = Get-PrivacyWindowIdentity $foreground
        if ($identity.status -ne 'rejected' -or $identity.rejection_reason -notlike 'process_name:*') {
            throw 'An absent or unknown process name was accepted.'
        }
        Initialize-GuiDesktop
        if ($kills -or $registryWrites) { throw 'An unidentified process was modified.' }
    }
    'PASS: absent and unknown process names cannot trigger intervention'

    Reset-Mocks
    [MockPrivacyDesktop]::ProcessId = 315
    try {
        Initialize-GuiDesktop
        throw 'Changed foreground owner unexpectedly passed.'
    } catch {
        if ($diagnostic.checks.gui_privacy_identity[0].intervention_rejection -ne 'foreground-window-or-owner-changed' -or $kills) {
            throw
        }
    }
    'PASS: a changed foreground owner prevents termination'

    foreach ($useTitle in $true, $false) {
        Reset-Mocks
        if (-not $useTitle) {
            $foreground.Title = ''
            $script:headingVisibility = 'visible'
        }
        Initialize-GuiDesktop
        $identity = $diagnostic.checks.gui_privacy_identity[0]
        if ($kills -ne 1 -or $identity.status -ne 'validated' -or $identity.uia_heading.status -ne 'validated') {
            throw 'Complete identity did not permit exactly one termination.'
        }
        $encoded = $diagnostic | ConvertTo-Json -Depth 6 | ConvertFrom-Json
        if ($encoded.checks.gui_privacy_identity[0].signature.value -cne 'Valid') {
            throw 'Signature status did not survive diagnostic serialization.'
        }
        "PASS: visible UIA heading $(if ($useTitle) { 'with exact title' } else { 'with absent title' })"
    }
} finally {
    foreach ($key in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($key, $previous[$key])
    }
}

class MockRawDesktop {
    static [IntPtr[]] $Children
    static [IntPtr[]] OwnedChildWindows([IntPtr]$Window, [int]$ProcessId) { return [MockRawDesktop]::Children }
    static [bool] IsOwnedWindow([IntPtr]$Root, [IntPtr]$Window, [int]$ProcessId) {
        return $ProcessId -eq 314 -and $Root -eq [IntPtr]9 -and ($Window -eq $Root -or $Window -in [MockRawDesktop]::Children)
    }
    static [bool] IsWindowVisible([IntPtr]$Window) { return $Window -ne [IntPtr]12 }
}
class MockRawElement {
    static [hashtable] $Roots
    static [object] FromHandle([IntPtr]$Handle) { return [MockRawElement]::Roots[$Handle.ToInt32()] }
}
class MockRawWalker {
    static [MockRawWalker] $RawViewWalker = [MockRawWalker]::new()
    [object] GetFirstChild($Element) { return $Element.Child }
    [object] GetNextSibling($Element) { return $Element.Sibling }
}

$definition = $ast.Find({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-PrivacyHeadingVisibility'
}, $true)
$rawFunction = $definition.Extent.Text.Replace('function Get-PrivacyHeadingVisibility', 'function Read-MockRawHeading').
    Replace('[CaptureProbe]', '[MockRawDesktop]').
    Replace('[Windows.Automation.TreeWalker]', '[MockRawWalker]').
    Replace('[Windows.Automation.AutomationElement]', '[MockRawElement]')
. ([scriptblock]::Create($rawFunction))

function New-RawNode([string]$Name, [int]$ProcessId = 314, [int]$Handle = 0, [bool]$Hidden = $false) {
    @{
        Child = $null
        Sibling = $null
        Current = @{ Name = $Name; ProcessId = $ProcessId; NativeWindowHandle = $Handle; IsOffscreen = $Hidden }
    }
}
function Assert-RawHeading([string]$Expected) {
    $actual = Read-MockRawHeading ([IntPtr]9) 314
    if ($actual -cne $Expected) { throw "Expected $Expected, received $actual." }
    "PASS: raw UIA traversal returns $actual"
}

[MockRawDesktop]::Children = @([IntPtr]10, [IntPtr]12)
[MockRawElement]::Roots = @{}
Assert-RawHeading 'root-unavailable'
$root = New-RawNode 'Microsoft account' -Handle 9
$foreign = New-RawNode $heading -ProcessId 400
$unrelated = New-RawNode $heading -Handle 99
$nearMatch = New-RawNode "$heading."
$root.Child = $foreign
$foreign.Sibling = $unrelated
$unrelated.Sibling = $nearMatch
[MockRawElement]::Roots[9] = $root
Assert-RawHeading 'heading-not-found'

$nearMatch.Sibling = New-RawNode $heading -Hidden $true
[MockRawElement]::Roots[12] = New-RawNode $heading -Handle 12
Assert-RawHeading 'offscreen'
$childRoot = New-RawNode '' -Handle 10
$childRoot.Child = New-RawNode $heading
[MockRawElement]::Roots[10] = $childRoot
Assert-RawHeading 'visible'
[MockRawElement]::Roots.Remove(9)
Assert-RawHeading 'visible'

$server = @{architecture='X64'; process_architecture='X64'; type='Server'; build=26100}
$client = @{architecture='Arm64'; process_architecture='Arm64'; type='Client'; build=26200}
if ((Get-ProbeWindowsScope $server x64 gui) -ne 'windows-server-2025-gui-diagnostic' -or
    (Get-ProbeWindowsScope $client arm64 gui) -ne 'windows-11-client') { throw 'Incorrect edition classification.' }
foreach ($stage in 'win-e','win-v','win-d','win-l') {
    try { Get-ProbeWindowsScope $server x64 $stage; throw 'Unexpected x64 shortcut access.' } catch {
        if ($_.Exception.Message -cne 'O runner x64 está limitado ao diagnóstico gui.') { throw }
    }
}
try { Get-ProbeWindowsScope $server arm64 gui; throw 'Unexpected architecture acceptance.' } catch {
    if ($_.Exception.Message -notlike 'A arquitetura do Windows*') { throw }
}
$server.type = 'Server Core'
try { Get-ProbeWindowsScope $server x64 gui; throw 'Unexpected Server Core acceptance.' } catch {
    if ($_.Exception.Message -notlike 'A edição do Windows*') { throw }
}
'PASS: runner architecture, editions and x64 shortcut rejection'
