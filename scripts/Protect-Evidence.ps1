param(
    [Parameter(Mandatory)][string]$Evidence,
    [Parameter(Mandatory)][string]$PublicKeyBase64,
    [Parameter(Mandatory)][string]$Output
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$paths = @(Get-ChildItem -LiteralPath $Evidence -File)
if ($paths | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {
    throw 'Evidence must contain regular files.'
}
$bytes = ($paths | Measure-Object -Property Length -Sum).Sum
if ($paths.Count -eq 0 -or $bytes -gt 24MB) { throw 'Invalid evidence size.' }
$archive = [IO.MemoryStream]::new()
$plain = $null
$rsa = [Security.Cryptography.RSA]::Create()
$key = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
$nonce = [Security.Cryptography.RandomNumberGenerator]::GetBytes(12)
try {
    $public = [Convert]::FromBase64String($PublicKeyBase64)
    $read = 0
    $rsa.ImportSubjectPublicKeyInfo($public,[ref]$read)
    if ($read -ne $public.Length -or $rsa.KeySize -lt 3072) { throw 'Invalid RSA recipient key.' }
    $zip = [IO.Compression.ZipArchive]::new($archive,[IO.Compression.ZipArchiveMode]::Create,$true)
    try {
        foreach ($file in $paths) {
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$file.FullName,$file.Name)
        }
    } finally { $zip.Dispose() }
    $plain = $archive.ToArray()
    $cipher = [byte[]]::new($plain.Length)
    $tag = [byte[]]::new(16)
    $aes = [Security.Cryptography.AesGcm]::new($key,16)
    try { $aes.Encrypt($nonce,$plain,$cipher,$tag) } finally { $aes.Dispose() }
    @{
        version = 1
        key = [Convert]::ToBase64String($rsa.Encrypt($key,[Security.Cryptography.RSAEncryptionPadding]::OaepSHA256))
        nonce = [Convert]::ToBase64String($nonce)
        tag = [Convert]::ToBase64String($tag)
        ciphertext = [Convert]::ToBase64String($cipher)
    } | ConvertTo-Json -Compress | Set-Content -LiteralPath $Output -Encoding utf8NoBOM
} finally {
    [Array]::Clear($key,0,$key.Length)
    $rsa.Dispose()
    if ($null -ne $plain) { [Array]::Clear($plain,0,$plain.Length) }
    $storage = $archive.GetBuffer()
    [Array]::Clear($storage,0,$storage.Length)
    $archive.Dispose()
}
