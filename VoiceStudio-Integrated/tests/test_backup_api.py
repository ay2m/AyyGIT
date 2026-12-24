"""
اختبارات النسخ الاحتياطي
Database backups stay inside voices/backups, whatever name is sent.
"""

import sqlite3
from contextlib import closing
from pathlib import Path

import pytest
import requests
from conftest import WITH_KEY

BACKUPS = Path("voices/backups")  # the tests run in the server's working folder


def back_up(api, name=None):
    return requests.post(
        f"http://{api.address}/database/backup",
        params={"backup_name": name}, headers=WITH_KEY, timeout=10,
    )


def tables_in(path):
    with closing(sqlite3.connect(path)) as database:
        return {name for (name,) in database.execute("SELECT name FROM sqlite_master")}


@pytest.mark.parametrize("name", ["nightly", "v1.2 2026-12-23", "نسخة يومية"])
def test_a_named_backup_is_saved_in_the_backup_folder(api, name):
    response = back_up(api, name)

    assert response.status_code == 200, response.text
    assert "voice_models" in tables_in(BACKUPS / f"{name}.db")


def test_a_backup_does_not_need_a_name(api):
    response = back_up(api)

    assert response.status_code == 200, response.text
    saved = Path(response.json()["backup_path"])
    assert saved.parent == BACKUPS
    assert "voice_models" in tables_in(saved)


@pytest.mark.parametrize("name", [
    "../escaped",
    "../../../escaped",
    "{elsewhere}/escaped",
    "folder/escaped",
])
def test_a_backup_name_cannot_contain_a_path(api, tmp_path, name):
    response = back_up(api, name.format(elsewhere=tmp_path))

    assert response.status_code == 400
    assert "Invalid backup name" in response.json()["detail"]
    assert list(Path("..").rglob("escaped.db")) == []


def test_a_backup_cannot_be_aimed_at_the_live_database(api):
    response = back_up(api, "../voicestudio")

    assert response.status_code == 400
    check = requests.get(f"http://{api.address}/database/verify", headers=WITH_KEY, timeout=10)
    assert check.json()["status"] == "valid"


def test_a_failed_backup_says_so(api):
    response = back_up(api, "x" * 300)  # longer than any file name can be

    assert response.status_code == 500
    assert "Backup creation failed" in response.json()["detail"]
