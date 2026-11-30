[CmdletBinding()]
param(
    [string]$SshHost = "miracle-nikki-bot",
    [string]$RemoteProjectPath = "/opt/miracle-nikki-bot",
    [string]$LocalBackupDirectory = (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "MiracleNikkiBackups"),
    [string]$SshExecutable = "ssh",
    [string]$ScpExecutable = "scp",
    [string]$PythonExecutable = "python",
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
$remoteBackupRoot = "$RemoteProjectPath/database/backups"
$remoteBackupPattern = "^$([regex]::Escape($remoteBackupRoot))/announcement_state-\d{8}-\d{6}(?:-\d+)?\.db\.gz$"
$temporaryArchive = $null
$temporaryRestore = $null

function Assert-Executable([string]$Executable, [string]$Label) {
    if (-not (Get-Command $Executable -ErrorAction SilentlyContinue)) {
        throw "$Label 找不到：$Executable"
    }
}

function Test-DownloadedBackup([string]$ArchivePath, [string]$RestorePath, [string]$Python) {
    $validationPath = "$RestorePath.validation.py"
    $validationScript = @'
import gzip
import shutil
import sqlite3
import sys
from pathlib import Path

archive_path = Path(sys.argv[1])
restore_path = Path(sys.argv[2])
with gzip.open(archive_path, "rb") as source, restore_path.open("wb") as destination:
    shutil.copyfileobj(source, destination)

connection = sqlite3.connect(restore_path)
try:
    integrity = [str(row[0]) for row in connection.execute("PRAGMA integrity_check")]
    if integrity != ["ok"]:
        raise RuntimeError(f"SQLite integrity_check failed: {integrity}")
    tables = {str(row[0]) for row in connection.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
    required = {"announcements", "announcement_deliveries"}
    missing = required - tables
    if missing:
        raise RuntimeError(f"Missing announcement tables: {', '.join(sorted(missing))}")
finally:
    connection.close()
'@

    try {
        [System.IO.File]::WriteAllText($validationPath, $validationScript, [System.Text.UTF8Encoding]::new($false))
        & $Python $validationPath $ArchivePath $RestorePath
        if ($LASTEXITCODE -ne 0) {
            throw "本機 gzip 或 SQLite 驗證失敗。"
        }
    }
    finally {
        Remove-Item -LiteralPath $validationPath -Force -ErrorAction SilentlyContinue
    }
}

$exitCode = 1
try {
    Assert-Executable $SshExecutable "SSH"
    Assert-Executable $ScpExecutable "SCP"
    Assert-Executable $PythonExecutable "Python"
    New-Item -ItemType Directory -Path $LocalBackupDirectory -Force | Out-Null

    Write-Host "正在 VM 建立 SQLite 備份..."
    $remoteCommand = "cd '$RemoteProjectPath' && '$RemoteProjectPath/.venv/bin/python' scripts/announcement/backup_announcement_state.py"
    $remoteOutput = @(& $SshExecutable $SshHost $remoteCommand 2>&1 | ForEach-Object { $_.ToString() })
    $sshExitCode = $LASTEXITCODE
    $remoteText = $remoteOutput -join "`n"
    if ($sshExitCode -ne 0) {
        throw "遠端備份腳本失敗（SSH exit code $sshExitCode）：$remoteText"
    }
    if ($remoteText -notmatch "(?m)^Backup completed and integrity_check returned ok\.\s*$") {
        throw "遠端未回報 integrity_check 成功：$remoteText"
    }
    $backupMatch = [regex]::Match($remoteText, "(?m)^Backup path:\s*(?<path>/[^\r\n]+\.db\.gz)\s*$")
    if (-not $backupMatch.Success) {
        throw "無法從遠端輸出取得備份檔名：$remoteText"
    }

    $remoteArchive = $backupMatch.Groups["path"].Value.Trim()
    if ($remoteArchive -notmatch $remoteBackupPattern) {
        throw "遠端備份路徑不符合預期：$remoteArchive"
    }
    $fileName = Split-Path -Leaf $remoteArchive
    $localArchive = Join-Path $LocalBackupDirectory $fileName
    if (Test-Path -LiteralPath $localArchive) {
        throw "本機已存在同名備份，為避免覆蓋已停止：$localArchive"
    }

    $temporaryArchive = Join-Path $LocalBackupDirectory ".${fileName}.partial"
    $temporaryRestore = Join-Path $LocalBackupDirectory ".${fileName}.restore.partial.db"
    $remoteSource = "${SshHost}:$remoteArchive"

    Write-Host "正在下載備份..."
    & $ScpExecutable $remoteSource $temporaryArchive
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $temporaryArchive)) {
        throw "SCP 下載失敗。"
    }

    Write-Host "正在驗證本機備份..."
    Test-DownloadedBackup $temporaryArchive $temporaryRestore $PythonExecutable
    Move-Item -LiteralPath $temporaryArchive -Destination $localArchive
    $temporaryArchive = $null

    $size = (Get-Item -LiteralPath $localArchive).Length
    Write-Host ""
    Write-Host "備份完成" -ForegroundColor Green
    Write-Host "本機路徑：$localArchive"
    Write-Host "檔案大小：$size bytes"
    $exitCode = 0
}
catch {
    Write-Host "" 
    Write-Host "備份失敗：$($_.Exception.Message)" -ForegroundColor Red
}
finally {
    if ($temporaryArchive) {
        Remove-Item -LiteralPath $temporaryArchive -Force -ErrorAction SilentlyContinue
    }
    if ($temporaryRestore) {
        Remove-Item -LiteralPath $temporaryRestore -Force -ErrorAction SilentlyContinue
    }
    if (-not $NoPause) {
        Read-Host "按 Enter 關閉視窗" | Out-Null
    }
}

exit $exitCode
