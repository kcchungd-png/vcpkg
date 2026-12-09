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
    throw 'rar.exe was not found. Install WinRAR and add the WinRAR directory to PATH. The default location is C:\Program Files\WinRAR.'
}
$Rar = $rarCommand.Source

$files = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
foreach ($path in $Paths) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Path not found: $path"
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
            throw "Archive or temporary file already exists: $archive"
        }

        Write-Host "Compressing: $($file.FullName)"
        $tempFiles.Add($tempArchive)

        & $Rar a -m5 $tempArchive $file.FullName | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "WinRAR compression failed: $($file.FullName)"
        }

        & $Rar t $tempArchive | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "RAR integrity test failed: $($file.FullName)"
        }

        $compressedSize = (Get-Item -LiteralPath $tempArchive).Length
        if ($compressedSize -ge $Limit) {
            throw "Compressed archive is still at least 100 MB; original file was preserved: $($file.FullName)"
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
            throw "Archive appeared while processing; original file was preserved: $($entry.Archive)"
        }
        Move-Item -LiteralPath $entry.Temp -Destination $entry.Archive
    }

    foreach ($entry in $pending) {
        Remove-Item -LiteralPath $entry.Source -Force
    }

    if ($pending.Count -eq 0) {
        Write-Host 'No files of at least 100 MB were found.'
    }
    else {
        Write-Host "Done: compressed and removed $($pending.Count) original file(s)."
    }
}
finally {
    foreach ($tempFile in $tempFiles) {
        if (Test-Path -LiteralPath $tempFile) {
            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
        }
    }
}
