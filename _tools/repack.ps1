Add-Type -AssemblyName 'System.IO.Compression'
Add-Type -AssemblyName 'System.IO.Compression.FileSystem'

# ===== 1. 海天充电动画: AndroidManifest.xml 包名等长替换 DevicesOverlay -> HaitianOverlay =====
$apk = 'C:\Users\Administrator\AppData\Local\Temp\artbuild2\assets\charge\海天充电动画\充电动画.apk'
$tmp = 'C:\Users\Administrator\AppData\Local\Temp\artbuild2\_tools'
$srcZip = [IO.Compression.ZipFile]::OpenRead($apk)
$manifestBytes = $null
try {
  $e = $srcZip.GetEntry('AndroidManifest.xml')
  $ms = New-Object IO.MemoryStream
  $st = $e.Open(); $st.CopyTo($ms); $st.Dispose()
  $manifestBytes = $ms.ToArray()
} finally { $srcZip.Dispose() }

function ToUtf16([string]$s) { $s.ToCharArray() | ForEach-Object { [byte]([int]$_ -band 0xFF); [byte](([int]$_ -shr 8) -band 0xFF) } }
$oldArr = ToUtf16 'DevicesOverlay'
$newArr = ToUtf16 'HaitianOverlay'
$hits = 0
for ($i = 0; $i -le $manifestBytes.Length - $oldArr.Length; $i++) {
  $match = $true
  for ($j = 0; $j -lt $oldArr.Length; $j++) { if ($manifestBytes[$i+$j] -ne $oldArr[$j]) { $match = $false; break } }
  if ($match) {
    for ($j = 0; $j -lt $newArr.Length; $j++) { $manifestBytes[$i+$j] = $newArr[$j] }
    $hits++
    $i += $oldArr.Length - 1
  }
}
Write-Output "manifest replacements: $hits"

$outApk = "$tmp\repacked.apk"
if (Test-Path $outApk) { Remove-Item $outApk -Force }
$outZip = [IO.Compression.ZipFile]::Open($outApk, 'Create')
try {
  $srcZip2 = [IO.Compression.ZipFile]::OpenRead($apk)
  try {
    foreach ($entry in $srcZip2.Entries) {
      $ne = $outZip.CreateEntry($entry.FullName, [IO.Compression.CompressionLevel]::Optimal)
      $ns = $ne.Open(); $es = $entry.Open()
      if ($entry.FullName -eq 'AndroidManifest.xml') {
        $ns.Write($manifestBytes, 0, $manifestBytes.Length)
        $es.Dispose()
      } else {
        $es.CopyTo($ns); $es.Dispose()
      }
      $ns.Dispose()
    }
  } finally { $srcZip2.Dispose() }
} finally { $outZip.Dispose() }
Move-Item $outApk $apk -Force
Write-Output "repack done: $((Get-Item $apk).Length) bytes"

# ===== 2. IQOO指纹特效: 预打包主题 zip (com.android.systemui) =====
$srcRoot = 'C:\Users\Administrator\AppData\Local\Temp\comfy4\更换系统指纹特效和息屏指纹显示IQOO\mods\files\zhiwen'
$files = @{}
Get-ChildItem $srcRoot -File | ForEach-Object { $files[$_.Name] = $_.FullName }
Get-ChildItem "$srcRoot\drawable-xxhdpi" -File | ForEach-Object { $files[$_.Name] = $_.FullName }
Write-Output "iqoo files: $($files.Count)"

$themeDir = 'C:\Users\Administrator\AppData\Local\Temp\artbuild2\assets\zhiwen\IQOO指纹特效'
New-Item -ItemType Directory -Force -Path $themeDir | Out-Null
$themeZip = Join-Path $themeDir 'com.android.systemui'
if (Test-Path $themeZip) { Remove-Item $themeZip -Force }
$z = [IO.Compression.ZipFile]::Open($themeZip, 'Create')
try {
  foreach ($kv in $files.GetEnumerator()) {
    foreach ($prefix in @('res/drawable-xxhdpi/', 'nightmode/res/drawable-xxhdpi/')) {
      $ne = $z.CreateEntry($prefix + $kv.Key, [IO.Compression.CompressionLevel]::Optimal)
      $ns = $ne.Open()
      $fs = [IO.File]::OpenRead($kv.Value)
      $fs.CopyTo($ns); $fs.Dispose(); $ns.Dispose()
    }
  }
} finally { $z.Dispose() }
Write-Output "theme built: $((Get-Item $themeZip).Length) bytes, entries: $($files.Count * 2)"
