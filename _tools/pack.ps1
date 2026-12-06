$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName 'System.IO.Compression'
Add-Type -AssemblyName 'System.IO.Compression.FileSystem'

$src = 'C:\Users\Administrator\AppData\Local\Temp\artbuild2'
$out = 'C:\Users\Administrator\Documents\Trae-CN\temp_20261120_01\miui14美化模块-WebUI三合一-v1.9.3.zip'
if (Test-Path $out) { Remove-Item $out -Force }

$zip = [IO.Compression.ZipFile]::Open($out, 'Create')
try {
  Get-ChildItem -LiteralPath $src -Recurse -File | Where-Object { $_.FullName -notmatch '\\_tools\\' } | ForEach-Object {
    $rel = $_.FullName.Substring($src.Length).TrimStart('\').Replace('\', '/')
    $e = $zip.CreateEntry($rel, [IO.Compression.CompressionLevel]::Optimal)
    $es = $e.Open()
    $fs = [IO.File]::OpenRead($_.FullName)
    $fs.CopyTo($es)
    $fs.Dispose()
    $es.Dispose()
  }
} finally { $zip.Dispose() }

$zi = [IO.Compression.ZipFile]::OpenRead($out)
$count = $zi.Entries.Count
$zi.Dispose()
Write-Output "zip entries: $count, size: $([math]::Round((Get-Item $out).Length/1MB,1)) MB"
