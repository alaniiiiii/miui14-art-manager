$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName 'System.IO.Compression'
Add-Type -AssemblyName 'System.IO.Compression.FileSystem'

# 读取 PNG / WebP 尺寸的函数
function Get-ImgSize([byte[]]$b) {
  if ($b.Length -gt 24 -and $b[0] -eq 0x89 -and $b[1] -eq 0x50) {
    $w = ($b[16]*16777216 + $b[17]*65536 + $b[18]*256 + $b[19])
    $h = ($b[20]*16777216 + $b[21]*65536 + $b[22]*256 + $b[23])
    return "png ${w}x${h}"
  }
  if ($b.Length -gt 30 -and $b[8] -eq 0x57 -and $b[9] -eq 0x45 -and $b[10] -eq 0x42 -and $b[11] -eq 0x50) {
    # VP8X: canvas size 24bit-1
    if ($b[12] -eq 0x58 -and $b[13] -eq 0x56 -and $b[14] -eq 0x50) {
      $w = (($b[24] -bor ($b[25] -shl 8) -bor ($b[26] -shl 16)) + 1)
      $h = (($b[27] -bor ($b[28] -shl 8) -bor ($b[29] -shl 16)) + 1)
      return "webp ${w}x${h}"
    }
    if ($b[12] -eq 0x56 -and $b[13] -eq 0x50 -and $b[14] -eq 0x38) { return "webp vp8" }
    return "webp other"
  }
  return "other"
}

foreach ($name in @('指纹特效二','指纹特效一','指纹特效三','IQOO指纹特效')) {
  $path = "C:\Users\Administrator\AppData\Local\Temp\artbuild2\assets\zhiwen\$name\com.android.systemui"
  $zip = [IO.Compression.ZipFile]::OpenRead($path)
  try {
    $entries = $zip.Entries | Where-Object { $_.Name -ne '' }
    $total = ($entries | Measure-Object Length -Sum).Sum
    $byRoot = $entries | Group-Object { ($_.FullName -split '/')[0] } | ForEach-Object {
      "$($_.Name): $($_.Count)个 $([math]::Round(($_.Entries | Measure-Object Length -Sum).Sum/1MB,1))MB"
    }
    Write-Output "===== $name ====="
    Write-Output ($byRoot -join ' | ')
    # 抽样前 8 个图片的尺寸
    $samples = $entries | Select-Object -First 8
    foreach ($e in $samples) {
      $ms = New-Object IO.MemoryStream
      $s = $e.Open(); $s.CopyTo($ms); $s.Dispose()
      $b = $ms.ToArray()
      Write-Output ("  {0}  {1}KB  {2}" -f $e.Name, [math]::Round($e.Length/1KB), (Get-ImgSize $b))
    }
    # 检查 nightmode 与 res 是否重复：对每个根目录取同名文件哈希对比
    $resFiles = @{}
    $nightSame = 0; $nightDiff = 0
    foreach ($e in $entries) {
      if ($e.FullName -like 'res/*') { $resFiles[$e.FullName.Substring(4)] = $e }
    }
    foreach ($e in $entries) {
      if ($e.FullName -like 'nightmode/*') {
        $k = $e.FullName.Substring(9)
        if ($resFiles.ContainsKey($k)) {
          $h1 = [System.Security.Cryptography.SHA256]::Create()
          $ms1 = New-Object IO.MemoryStream; $s1 = $resFiles[$k].Open(); $s1.CopyTo($ms1); $s1.Dispose()
          $h1a = $h1.ComputeHash($ms1.ToArray()); $ms1.Dispose()
          $ms2 = New-Object IO.MemoryStream; $s2 = $e.Open(); $s2.CopyTo($ms2); $s2.Dispose()
          $h1b = $h1.ComputeHash($ms2.ToArray()); $ms2.Dispose()
          $h1.Dispose()
          if (($h1a -join '') -eq ($h1b -join '')) { $nightSame++ } else { $nightDiff++ }
        }
      }
    }
    Write-Output ("  res文件数:{0}  nightmode与res完全相同:{1}  不同:{2}  压缩包原始大小:{3}MB" -f $resFiles.Count, $nightSame, $nightDiff, [math]::Round($total/1MB,1))
  } finally { $zip.Dispose() }
}
