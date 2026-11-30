param(
    [Parameter(Mandatory)][string]$Envelope,
    [Parameter(Mandatory)][string]$PrivateKeyPem,
    [Parameter(Mandatory)][string]$OutputZip
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ((Get-Item -LiteralPath $Envelope).Length -gt 36MB) { throw 'Envelope too large.' }
$document = Get-Content -LiteralPath $Envelope -Raw | ConvertFrom-Json
if ($document.version -ne 1) { throw 'Unsupported envelope.' }
$rsa = [Security.Cryptography.RSA]::Create()
$key = $null
$plain = $null
try {
    $rsa.ImportFromPem([IO.File]::ReadAllText($PrivateKeyPem))
    $key = $rsa.Decrypt([Convert]::FromBase64String($document.key),[Security.Cryptography.RSAEncryptionPadding]::OaepSHA256)
    $nonce = [Convert]::FromBase64String($document.nonce)
    $tag = [Convert]::FromBase64String($document.tag)
    $cipher = [Convert]::FromBase64String($document.ciphertext)
    $plain = [byte[]]::new($cipher.Length)
    $aes = [Security.Cryptography.AesGcm]::new($key,16)
    try { $aes.Decrypt($nonce,$cipher,$tag,$plain) } finally { $aes.Dispose() }
    [IO.File]::WriteAllBytes($OutputZip,$plain)
} finally {
    if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }
    if ($null -ne $plain) { [Array]::Clear($plain,0,$plain.Length) }
    $rsa.Dispose()
}
