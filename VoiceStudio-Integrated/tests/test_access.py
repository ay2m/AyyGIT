"""
اختبارات الوصول
Who may use the API: the key, the websites allowed to call it, and the files it hands out.
"""

import io
import os
import subprocess
import sys
from pathlib import Path

import pytest
import requests
import soundfile as sf
from conftest import ALLOWED_SITE, API_KEY, APP, WITH_KEY, tone, wav
from websockets.exceptions import InvalidStatus
from websockets.sync.client import connect


# ===== The key =====

def test_every_route_but_the_health_check_needs_the_key(api):
    paths = requests.get(f"http://{api.address}/openapi.json", timeout=10).json()["paths"]
    routes = [(method.upper(), path) for path, methods in paths.items() for method in methods]

    answered = [
        f"{method} {path}" for method, path in routes
        if requests.request(method, f"http://{api.address}{path}", timeout=30).status_code != 401
    ]

    assert answered == ["GET /health"]


@pytest.mark.parametrize("key", ["", "wrong", API_KEY + "x", API_KEY.upper(), "é"])
def test_a_wrong_key_is_refused(api, key):
    response = requests.get(
        f"http://{api.address}/languages", headers={"X-API-Key": key}, timeout=10
    )

    assert response.status_code == 401
    assert "Missing or wrong API key" in response.json()["detail"]


def test_a_request_cannot_pass_itself_off_as_the_health_check(api):
    # The framework builds request.url from the Host header, which the caller controls.
    response = requests.get(
        f"http://{api.address}/languages", headers={"Host": "localhost/health?"}, timeout=10
    )

    assert response.status_code == 401


def test_the_live_conversation_needs_the_key(api):
    with pytest.raises(InvalidStatus) as refused:
        connect(f"ws://{api.address}/ws/conversation")

    assert refused.value.response.status_code == 403


@pytest.mark.parametrize("key", ["", "  "])
def test_the_server_does_not_start_without_a_key(tmp_path, key):
    started = subprocess.run(
        [sys.executable, "-W", "ignore", "-c", "import api_server"],
        cwd=tmp_path, capture_output=True, text=True, timeout=60,
        env={**os.environ, "PYTHONPATH": str(APP), "HF_HUB_OFFLINE": "1", "VOICESTUDIO_API_KEY": key},
    )

    assert started.returncode != 0
    assert "VOICESTUDIO_API_KEY is not set" in started.stderr
    assert list(tmp_path.iterdir()) == []  # it stopped before creating anything


# ===== Other websites =====

def ask_as_website(api, site):
    """What a browser asks before it lets a page on that site send a request with the key."""
    return requests.options(f"http://{api.address}/voices/some-voice", timeout=10, headers={
        "Origin": site,
        "Access-Control-Request-Method": "DELETE",
        "Access-Control-Request-Headers": "x-api-key",
    })


def test_other_websites_may_not_call_the_api(api):
    site = "https://other.example"
    page = requests.get(f"http://{api.address}/health", headers={"Origin": site}, timeout=10)

    assert "access-control-allow-origin" not in ask_as_website(api, site).headers
    assert "access-control-allow-origin" not in page.headers


def test_an_allowed_website_may_send_the_key(api):
    response = ask_as_website(api, ALLOWED_SITE)

    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == ALLOWED_SITE
    assert "x-api-key" in response.headers["access-control-allow-headers"]


# ===== Recordings =====

def download(api, voice_id):
    return requests.get(
        f"http://{api.address}/voices/{voice_id}/audio", headers=WITH_KEY, timeout=10
    )


def test_a_saved_voice_can_be_downloaded(api, clip):
    voice_id = requests.post(
        f"http://{api.address}/voices/create",
        params={"name": "voice"}, files={"file": clip}, headers=WITH_KEY, timeout=30,
    ).json()["id"]

    response = download(api, voice_id)

    assert response.status_code == 200, response.text
    audio, rate = sf.read(io.BytesIO(response.content))
    assert (len(audio), rate) == (16000, 16000)


def test_only_saved_voices_can_be_downloaded(api):
    # The name in the address must be a saved voice, never a way to pick a file on the disk.
    Path("voices/audio/stray.wav").write_bytes(wav(tone(16000)))

    assert download(api, "stray").status_code == 404
