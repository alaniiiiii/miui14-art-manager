# 主题帧图 PNG->WebP 原分辨率无损尺寸转换（保持 .png 文件名，内容换 webp）
# 用法: powershell -File webpcompact.ps1 <皮肤名>
param([string]$Name)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName 'System.IO.Compression'
Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
$ffmpeg = 'D:\ruanjianzhongxin\ffmpeg-master-latest-win64-gpl\bin\ffmpeg.exe'
$f = "C:\Users\Administrator\AppData\Local\Temp\artbuild2\assets\zhiwen\$Name\com.android.systemui"

$zin = [IO.Compression.ZipFile]::OpenRead($f)
$entries = @()
$pngCount = 0; $pngBytes = 0; $otherBytes = 0
foreach ($e in $zin.Entries) {
  if ($e.Length -eq 0) { continue }
  $ms = New-Object IO.MemoryStream
  $s = $e.Open(); $s.CopyTo($ms); $s.Dispose()
  $isPng = $e.FullName -match '\.png$'
  if ($isPng) { $pngCount++; $pngBytes += $ms.Length } else { $otherBytes += $ms.Length }
  $entries += ,@($e.FullName, $ms.ToArray(), $isPng)
}
$zin.Dispose()

$out = New-Object IO.MemoryStream
$nz = New-Object IO.Compression.ZipArchive($out, [IO.Compression.ZipArchiveMode]::Create, $true)
$done = 0
$tmpIn = [IO.Path]::GetTempFileName()
$tmpOut = [IO.Path]::GetTempFileName() + '.webp'
foreach ($ent in $entries) {
  $name = $ent[0]; $bytes = $ent[1]; $isPng = $ent[2]
  if ($isPng) {
    [IO.File]::WriteAllBytes($tmpIn, $bytes)
    $o = & $ffmpeg -hide_banner -loglevel error -y -i $tmpIn -c:v libwebp -quality 75 $tmpOut 2>&1
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tmpOut) -or (Get-Item $tmpOut).Length -lt 100) { Write-Output "  跳过(非PNG内容): $name"; if (Test-Path $tmpOut) { Remove-Item $tmpOut -Force }; $bytes = $ent[1] }
    else { $bytes = [IO.File]::ReadAllBytes($tmpOut); Remove-Item $tmpOut -Force; $done++ }
  }
  $ne = $nz.CreateEntry($name)
  $ws = $ne.Open(); $ws.Write($bytes, 0, $bytes.Length); $ws.Dispose()
}
$nz.Dispose()
[IO.File]::WriteAllBytes($f, $out.ToArray())
$orig = [math]::Round($pngBytes/1MB, 1)
$newB = 0
foreach ($ent in $entries) { if ($ent[2]) { } }
Write-Output "${Name}: PNG帧 $pngCount 张 $orig MB -> WebP $([math]::Round($done,0)) 张, 其他条目 $([math]::Round($otherBytes/1MB,1))MB, 新文件 $([math]::Round($out.Length/1MB,1))MB"
