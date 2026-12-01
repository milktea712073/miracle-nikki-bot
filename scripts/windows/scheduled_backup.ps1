# 由 Windows 工作排程器呼叫：執行備份、寫入紀錄檔，失敗時跳出提示視窗。
$ErrorActionPreference = "Continue"
$backupScript = Join-Path $PSScriptRoot "backup_vm_announcement_state.ps1"
$backupDirectory = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "MiracleNikkiBackups"
New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
$logPath = Join-Path $backupDirectory "backup.log"

Add-Content -Path $logPath -Encoding UTF8 -Value ""
Add-Content -Path $logPath -Encoding UTF8 -Value "===== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') 自動備份開始 ====="
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $backupScript -NoPause *>&1 |
    ForEach-Object { $_.ToString() } |
    Add-Content -Path $logPath -Encoding UTF8
$exitCode = $LASTEXITCODE
Add-Content -Path $logPath -Encoding UTF8 -Value "===== 結束，exit code $exitCode ====="

if ($exitCode -ne 0) {
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show(
        "Miracle Nikki Bot 自動備份失敗。`n請查看紀錄檔：`n$logPath",
        "備份失敗",
        "OK",
        "Error"
    ) | Out-Null
}
exit $exitCode
