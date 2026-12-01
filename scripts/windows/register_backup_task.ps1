# 註冊（或更新）每週自動備份的 Windows 排程工作。重複執行是安全的。
$ErrorActionPreference = "Stop"
$taskName = "MiracleNikkiBot 每週備份"
$wrapper = Join-Path $PSScriptRoot "scheduled_backup.ps1"

try {
    $action = New-ScheduledTaskAction -Execute "powershell.exe" `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$wrapper`""
    # 每週日晚上 9 點；電腦當時沒開機的話，下次開機後會補跑。
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At "21:00"
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
    # 只在你登入時執行，使用你自己的 SSH 金鑰，不需要儲存 Windows 密碼。
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive

    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal -Force | Out-Null

    Write-Host "已設定排程工作：$taskName" -ForegroundColor Green
    Write-Host "時間：每週日 21:00（錯過的話開機後補跑）"
    Write-Host "紀錄檔：文件\MiracleNikkiBackups\backup.log"
}
catch {
    Write-Host "設定失敗：$($_.Exception.Message)" -ForegroundColor Red
}
Read-Host "按 Enter 關閉視窗" | Out-Null
