"""
اختبارات العميل
The example client works with a server that asks for a key.
"""

import asyncio

import pytest
import requests
from client_example import VoiceStudioClient
from conftest import API_KEY, tone


def test_the_client_sends_its_key(api, tmp_path, clip):
    client = VoiceStudioClient(f"http://{api.address}", api_key=API_KEY)
    recording = tmp_path / "clip.wav"
    recording.write_bytes(clip)

    assert client.transcribe_file(str(recording), language="en")["text"] == "hello there"
    assert client.full_conversation(str(recording), language="en")["user_input"] == "hello there"
    assert client.get_supported_languages()["supported"]


def test_the_client_sends_its_key_in_a_live_conversation(api):
    client = VoiceStudioClient(f"http://{api.address}", api_key=API_KEY)

    audio = asyncio.run(client.websocket_conversation(tone(16000)))

    assert len(audio) == 24000 * 4  # one second of 32-bit samples


def test_the_client_finds_the_key_in_the_environment(api, monkeypatch):
    monkeypatch.setenv("VOICESTUDIO_API_KEY", API_KEY)

    assert VoiceStudioClient(f"http://{api.address}").get_supported_languages()["supported"]


def test_a_refused_request_is_not_saved_as_audio(api, tmp_path):
    client = VoiceStudioClient(f"http://{api.address}", api_key="wrong")
    output = tmp_path / "speech.wav"

    with pytest.raises(requests.HTTPError, match="401"):
        client.text_to_speech("hello", language="en", output_path=str(output))
    assert not output.exists()
