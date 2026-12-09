[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string[]]$Paths
)

$ErrorActionPreference = 'Stop'
$Limit = 100000000

$rarCommand = Get-Command 'rar.exe' -ErrorAction SilentlyContinue
if (-not $rarCommand) {
    $rarCommand = Get-Command 'rar' -ErrorAction SilentlyContinue
}
if (-not $rarCommand) {
    throw '找不到 rar.exe。請確認 WinRAR 已安裝，且 rar.exe 所在資料夾已加入 PATH。WinRAR 通常安裝在 C:\Program Files\WinRAR。'
}
$Rar = $rarCommand.Source

$files = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
foreach ($path in $Paths) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "找不到路徑：$path"
    }

    $item = Get-Item -LiteralPath $path -Force
    if ($item.PSIsContainer) {
        Get-ChildItem -LiteralPath $item.FullName -File -Recurse -Force |
            Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } |
            ForEach-Object { $files.Add($_) }
    }
    elseif ($item -is [System.IO.FileInfo] -and $item.FullName -notmatch '[\\/]\.git[\\/]') {
        $files.Add($item)
    }
}

# Use full paths and de-duplicate files when input paths overlap.
$uniqueFiles = $files | Sort-Object -Property FullName -Unique
$pending = [System.Collections.Generic.List[object]]::new()
$tempFiles = [System.Collections.Generic.List[string]]::new()

try {
    # Compress and test all qualifying files before deleting any originals.
    foreach ($file in $uniqueFiles) {
        if ($file.Length -lt $Limit) {
            continue
        }

        $archive = "$($file.FullName).rar"
        $tempArchive = "$($file.FullName).tmp.$PID.rar"

        if ((Test-Path -LiteralPath $archive) -or (Test-Path -LiteralPath $tempArchive)) {
            throw "壓縮檔或暫存檔已存在：$archive"
        }

        Write-Host "壓縮：$($file.FullName)"
        $tempFiles.Add($tempArchive)

        & $Rar a -m5 $tempArchive $file.FullName | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "WinRAR 壓縮失敗：$($file.FullName)"
        }

        & $Rar t $tempArchive | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "RAR 完整性檢查失敗：$($file.FullName)"
        }

        $compressedSize = (Get-Item -LiteralPath $tempArchive).Length
        if ($compressedSize -ge $Limit) {
            throw "壓縮後仍達 100 MB，保留原檔並停止：$($file.FullName)"
        }

        $pending.Add([pscustomobject]@{
            Source  = $file.FullName
            Archive = $archive
            Temp    = $tempArchive
        })
    }

    # Move verified archives into place, then remove the originals.
    foreach ($entry in $pending) {
        if (Test-Path -LiteralPath $entry.Archive) {
            throw "壓縮檔在處理期間出現，保留原檔：$($entry.Archive)"
        }
        Move-Item -LiteralPath $entry.Temp -Destination $entry.Archive
    }

    foreach ($entry in $pending) {
        Remove-Item -LiteralPath $entry.Source -Force
    }

    if ($pending.Count -eq 0) {
        Write-Host '沒有找到達到 100 MB 的檔案。'
    }
    else {
        Write-Host "完成：已壓縮並移除 $($pending.Count) 個原始檔案。"
    }
}
finally {
    foreach ($tempFile in $tempFiles) {
        if (Test-Path -LiteralPath $tempFile) {
            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
        }
    }
}
