$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName 'System.IO.Compression'
Add-Type -AssemblyName 'System.IO.Compression.FileSystem'

$FF = 'D:\ruanjianzhongxin\ffmpeg-master-latest-win64-gpl\bin\ffmpeg.exe'
if (-not (Test-Path $FF)) { throw "ffmpeg not found at $FF" }

$themes = @('指纹特效一','指纹特效二','指纹特效三','IQOO指纹特效')
$base = 'C:\Users\Administrator\AppData\Local\Temp\artbuild2\assets\zhiwen'
$work = 'C:\Users\Administrator\AppData\Local\Temp\themework'
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $work | Out-Null

foreach ($name in $themes) {
  $themeZip = Join-Path $base "$name\com.android.systemui"
  $extDir = Join-Path $work $name
  New-Item -ItemType Directory -Force -Path $extDir | Out-Null

  # 1. 解包主题 zip
  [IO.Compression.ZipFile]::ExtractToDirectory($themeZip, $extDir)

  # 2. 逐帧处理：降采样到最长边 400px + 转 webp（保留原文件名）
  $imgs = Get-ChildItem $extDir -Recurse -File
  $i = 0
  foreach ($img in $imgs) {
    $i++
    $outFile = "$($img.FullName).webp"
    # 纵横比保持，最长边压到 400，小图不动
    $vf = 'scale=''if(gt(iw,ih),min(iw\,400),-2)'':''if(gt(iw,ih),-2,min(ih\,400))'''
    & $FF -y -loglevel error -i $img.FullName -vf $vf -c:v libwebp -lossless 0 -quality 80 -preset picture $outFile 2> "$($img.FullName).err.txt"
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $outFile)) {
      Write-Output "  SKIP(ffmpeg fail): $($img.Name)"
      if (Test-Path $outFile) { Remove-Item $outFile -Force }
      continue
    }
    Remove-Item $img.FullName -Force
    Remove-Item "$($img.FullName).err.txt" -Force
    # 保留原文件名（含 .png 扩展名），内容为 webp 数据
    Move-Item $outFile $img.FullName -Force
  }
  Write-Output "$name : processed $i frames"

  # 3. 重建主题 zip（deflate）
  $newZip = "$($themeZip).new"
  if (Test-Path $newZip) { Remove-Item $newZip -Force }
  $z = [IO.Compression.ZipFile]::Open($newZip, 'Create')
  try {
    Get-ChildItem $extDir -Recurse -File | ForEach-Object {
      $rel = $_.FullName.Substring($extDir.Length + 1).Replace('\', '/')
      $e = $z.CreateEntry($rel, [IO.Compression.CompressionLevel]::Optimal)
      $es = $e.Open()
      $fs = [IO.File]::OpenRead($_.FullName)
      $fs.CopyTo($es); $fs.Dispose(); $es.Dispose()
    }
  } finally { $z.Dispose() }
  $oldSize = (Get-Item $themeZip).Length
  Move-Item $newZip $themeZip -Force
  $newSize = (Get-Item $themeZip).Length
  # 校验帧数不变
  $zv = [IO.Compression.ZipFile]::OpenRead($themeZip)
  $cnt = ($zv.Entries | Where-Object { $_.Name -ne '' }).Count
  $zv.Dispose()
  Write-Output ("$name : {0}MB -> {1}MB, entries {2}" -f [math]::Round($oldSize/1MB,1), [math]::Round($newSize/1MB,1), $cnt)
  Remove-Item $extDir -Recurse -Force
}
Write-Output 'ALL DONE'
