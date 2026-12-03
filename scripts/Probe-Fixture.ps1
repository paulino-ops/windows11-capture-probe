# A real WinForms example window with no personal data.
param(
    [Parameter(Mandatory)][string]$Ready,
    [Parameter(Mandatory)][string]$Title,
    [int]$Left = 85,
    [int]$Top = 115,
    [switch]$Interactive
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$window = [Windows.Forms.Form]::new()
$window.Text = $Title
$window.StartPosition = 'Manual'
$window.Location = [Drawing.Point]::new($Left,$Top)
$window.Size = [Drawing.Size]::new(515,310)
$box = [Windows.Forms.TextBox]::new()
$box.Multiline = $true
$box.Dock = 'Fill'
$box.Font = [Drawing.Font]::new('Segoe UI',22)
$box.Text = 'Windows capture probe - dados ficticios'
$window.Controls.Add($box)
if ($Interactive) {
    $script:clickCount = 0
    $button = [Windows.Forms.Button]::new()
    $button.Dock = 'Bottom'
    $button.Height = 64
    $button.Text = 'Confirmar interacao'
    $window.Controls.Add($button)
    $button.Add_Click({
        $script:clickCount++
        $button.Text = "Interacao confirmada: $script:clickCount"
        [IO.File]::WriteAllText("$Ready.clicks", $script:clickCount.ToString())
    })
}
$window.Add_Shown({
    [void]$box.Focus()
    if ($Interactive) {
        [IO.File]::WriteAllText("$Ready.button", $button.Handle.ToInt64().ToString())
    }
    [IO.File]::WriteAllText($Ready, $window.Handle.ToInt64().ToString())
})
$box.Add_TextChanged({
    [IO.File]::WriteAllText("$Ready.text", $box.Text)
})
try {
    [Windows.Forms.Application]::Run($window)
} finally {
    $window.Dispose()
}
