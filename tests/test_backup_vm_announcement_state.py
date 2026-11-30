from __future__ import annotations

import gzip
import os
import sqlite3
import subprocess
from pathlib import Path

import pytest


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SCRIPT_PATH = PROJECT_ROOT / "scripts" / "windows" / "backup_vm_announcement_state.ps1"


def make_archive(path: Path) -> None:
    database_path = path.with_suffix("")
    connection = sqlite3.connect(database_path)
    try:
        connection.execute("CREATE TABLE announcements (id INTEGER PRIMARY KEY)")
        connection.execute("CREATE TABLE announcement_deliveries (id INTEGER PRIMARY KEY)")
        connection.execute("INSERT INTO announcements VALUES (1)")
        connection.commit()
    finally:
        connection.close()
    with database_path.open("rb") as source, gzip.open(path, "wb") as destination:
        destination.write(source.read())


def write_command(path: Path, body: str) -> None:
    path.write_text("@echo off\r\n" + body + "\r\n", encoding="ascii")


def run_backup_script(
    tmp_path: Path,
    *,
    ssh_body: str,
    scp_body: str,
) -> subprocess.CompletedProcess[str]:
    ssh = tmp_path / "mock_ssh.cmd"
    scp = tmp_path / "mock_scp.cmd"
    write_command(ssh, ssh_body)
    write_command(scp, scp_body)
    output_dir = tmp_path / "local-backups"
    return subprocess.run(
        [
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(SCRIPT_PATH),
            "-NoPause",
            "-LocalBackupDirectory",
            str(output_dir),
            "-SshExecutable",
            str(ssh),
            "-ScpExecutable",
            str(scp),
            "-PythonExecutable",
            os.sys.executable,
        ],
        text=True,
        capture_output=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )


@pytest.mark.skipif(os.name != "nt", reason="PowerShell double-click helper is Windows-only")
def test_windows_backup_downloads_and_validates_a_mock_remote_archive(tmp_path: Path) -> None:
    remote_archive = tmp_path / "remote.db.gz"
    make_archive(remote_archive)
    result = run_backup_script(
        tmp_path,
        ssh_body=(
            "echo Backup path: /opt/miracle-nikki-bot/database/backups/announcement_state-20261102-120000.db.gz\r\n"
            "echo Backup completed and integrity_check returned ok.\r\nexit /b 0"
        ),
        scp_body=f'copy /Y "{remote_archive}" "%~2" >nul\r\nexit /b 0',
    )

    assert result.returncode == 0, result.stdout + result.stderr
    archives = list((tmp_path / "local-backups").glob("*.db.gz"))
    assert len(archives) == 1
    assert not list((tmp_path / "local-backups").glob("*.partial*"))


@pytest.mark.skipif(os.name != "nt", reason="PowerShell double-click helper is Windows-only")
def test_windows_backup_does_not_report_success_when_remote_backup_fails(tmp_path: Path) -> None:
    result = run_backup_script(
        tmp_path,
        ssh_body="echo remote backup failed 1>&2\r\nexit /b 1",
        scp_body="exit /b 1",
    )

    assert result.returncode == 1
    backup_dir = tmp_path / "local-backups"
    assert not list(backup_dir.glob("*.db.gz"))
    assert not list(backup_dir.glob("*.partial*"))


@pytest.mark.skipif(os.name != "nt", reason="PowerShell double-click helper is Windows-only")
def test_windows_backup_removes_corrupt_download_when_local_validation_fails(tmp_path: Path) -> None:
    corrupt_archive = tmp_path / "corrupt.db.gz"
    corrupt_archive.write_bytes(b"not a gzip archive")
    result = run_backup_script(
        tmp_path,
        ssh_body=(
            "echo Backup path: /opt/miracle-nikki-bot/database/backups/announcement_state-20261102-120000.db.gz\r\n"
            "echo Backup completed and integrity_check returned ok.\r\nexit /b 0"
        ),
        scp_body=f'copy /Y "{corrupt_archive}" "%~2" >nul\r\nexit /b 0',
    )

    assert result.returncode == 1
    assert "備份完成" not in result.stdout
    assert not list((tmp_path / "local-backups").glob("*.db.gz"))
    assert not list((tmp_path / "local-backups").glob("*.partial*"))
