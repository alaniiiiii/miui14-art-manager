$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName 'System.IO.Compression'
Add-Type -AssemblyName 'System.IO.Compression.FileSystem'

$FF = 'D:\ruanjianzhongxin\ffmpeg-master-latest-win64-gpl\bin\ffmpeg.exe'
if (-not (Test-Path $FF)) { throw "ffmpeg not found" }
$base = 'C:\Users\Administrator\AppData\Local\Temp\artbuild2\assets'
$tmp  = 'C:\Users\Administrator\AppData\Local\Temp\themework\previews'
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

function Make-Thumb([string]$srcFile, [string]$outName, [string]$seek = '') {
  $out = Join-Path $tmp $outName
  $vf = 'scale=480:480:force_original_aspect_ratio=increase,crop=480:480'
  if ($seek) {
    & $FF -y -loglevel error -ss $seek -i $srcFile -frames:v 1 -vf $vf -c:v libwebp -quality 70 $out
  } else {
    & $FF -y -loglevel error -i $srcFile -vf $vf -c:v libwebp -quality 70 $out
  }
  if (-not (Test-Path $out)) { throw "thumb failed: $outName" }
  return $out
}

$previews = [ordered]@{}

# ===== 指纹主题: 取 res/drawable-xxhdpi 里最大的一帧 =====
foreach ($name in @('红魔指纹','iqoo指纹','IQOO指纹特效','oppo指纹','星光指纹特效','隐藏指纹')) {
  $zipPath = Join-Path $base "zhiwen\$name\com.android.systemui"
  $z = [IO.Compression.ZipFile]::OpenRead($zipPath)
  try {
    $cand = $z.Entries | Where-Object { $_.FullName -like '*drawable-xxhdpi/*' -and $_.Name -ne '' -and $_.Length -gt 20KB } |
      Sort-Object Length -Descending | Select-Object -First 1
    if (-not $cand) { $cand = $z.Entries | Where-Object { $_.Name -ne '' } | Sort-Object Length -Descending | Select-Object -First 1 }
    $src = Join-Path $tmp "zh_$name"
    $s = $cand.Open(); $fs = [IO.File]::Create($src); $s.CopyTo($fs); $fs.Close(); $s.Close()
    $previews["zhiwen/$name"] = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Make-Thumb $src "$name.webp")))
    Remove-Item $src -Force
  } finally { $z.Dispose() }
}

# ===== 猫羽雫: 从 mp4 抽第 2 秒一帧 =====
$apk = Join-Path $base 'charge\猫羽雫\充电动画.apk'
$z = [IO.Compression.ZipFile]::OpenRead($apk)
try {
  $e = $z.GetEntry('res/raw/mzWiredCharge.mp4')
  $mp4 = Join-Path $tmp 'my.mp4'
  $s = $e.Open(); $fs = [IO.File]::Create($mp4); $s.CopyTo($fs); $fs.Close(); $s.Close()
  $previews["charge/猫羽雫"] = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Make-Thumb $mp4 '猫羽雫.webp' '6')))
  Remove-Item $mp4 -Force
} finally { $z.Dispose() }

# ===== 开机动画: 取 part0 第一帧 =====
foreach ($name in @('甘城猫猫','贾维斯')) {
  $zipPath = Join-Path $base "boot\$name\bootanimation.zip"
  $z = [IO.Compression.ZipFile]::OpenRead($zipPath)
  try {
    $frames = $z.Entries | Where-Object { $_.FullName -like 'part0/*' -and $_.Name -match '\.(jpg|png)$' } | Sort-Object FullName
    # 取 40% 进度的帧，避开开头淡入黑屏
    $idx = [math]::Floor($frames.Count * 0.4)
    if ($idx -ge $frames.Count) { $idx = $frames.Count - 1 }
    $cand = $frames[$idx]
    $src = Join-Path $tmp "boot_$name"
    $s = $cand.Open(); $fs = [IO.File]::Create($src); $s.CopyTo($fs); $fs.Close(); $s.Close()
    $previews["boot/$name"] = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Make-Thumb $src "$name.webp")))
    Remove-Item $src -Force
  } finally { $z.Dispose() }
}

# ===== 生成 previews.js =====
$json = @{}
foreach ($kv in $previews.GetEnumerator()) { $json[$kv.Key] = $kv.Value }
$js = "// 皮肤预览缩略图（base64 webp，构建时生成）`nwindow.SKIN_PREVIEWS = " + ($json | ConvertTo-Json -Depth 3) + ";"
[IO.File]::WriteAllText('C:\Users\Administrator\AppData\Local\Temp\artbuild2\webroot\previews.js', $js, (New-Object Text.UTF8Encoding $true))
$sz = [math]::Round((Get-Item 'C:\Users\Administrator\AppData\Local\Temp\artbuild2\webroot\previews.js').Length/1KB,1)
Write-Output "previews.js generated: $($previews.Count) thumbs, $sz KB"
Get-ChildItem $tmp -Filter *.webp | ForEach-Object { Write-Output ("  {0}  {1}KB" -f $_.Name, [math]::Round($_.Length/1KB)) }
