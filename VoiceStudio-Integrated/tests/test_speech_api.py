"""
اختبارات واجهة الكلام
Speech endpoints: transcription, synthesis and the language setting.
"""

import io
import json
import re

import numpy as np
import pytest
import requests
import soundfile as sf
from conftest import WITH_KEY, tone, wav
from websockets.sync.client import connect

LANGUAGES = ["ar", "en", "fr", "es"]
LANGUAGES_WITH_A_BARK_VOICE = ["en", "fr", "es"]


def post(api, path, clip=None, **params):
    files = {"file": ("clip.wav", clip, "audio/wav")} if clip else None
    return requests.post(
        f"http://{api.address}{path}", params=params, files=files, headers=WITH_KEY, timeout=30
    )


def assert_playable_wav(response):
    assert response.status_code == 200, response.text
    assert response.headers["content-type"] == "audio/wav"
    audio, rate = sf.read(io.BytesIO(response.content))
    assert (len(audio), rate) == (24000, 24000)


# ===== /transcribe =====

def test_transcribe_returns_the_text(api, clip):
    response = post(api, "/transcribe", clip, language="en")

    assert response.status_code == 200, response.text
    assert response.json()["text"] == "hello there"


def test_transcribe_confidence_reflects_how_sure_whisper_was(api, clip):
    response = post(api, "/transcribe", clip, language="en")

    assert response.status_code == 200, response.text
    # The two segments score -0.1 and -0.3, and e^-0.2 = 0.8187.
    assert response.json()["confidence"] == pytest.approx(0.8187, abs=0.0001)


def test_transcribe_reports_no_confidence_when_nothing_was_said(api):
    response = post(api, "/transcribe", wav(np.zeros(16000)), language="en")

    assert response.status_code == 200, response.text
    assert (response.json()["text"], response.json()["confidence"]) == ("", 0)


@pytest.mark.parametrize("code", LANGUAGES)
def test_transcribe_listens_in_the_requested_language(api, clip, code):
    response = post(api, "/transcribe", clip, language=code)

    assert response.status_code == 200, response.text
    assert response.json()["language"] == code
    assert api.whisper.languages == [code]


@pytest.mark.parametrize("given, understood", [
    ("EN", "en"),
    ("english", "en"),
    ("de", "ar"),  # not supported, so it falls back to the default
])
def test_language_can_be_a_name_or_any_case(api, clip, given, understood):
    response = post(api, "/transcribe", clip, language=given)

    assert response.status_code == 200, response.text
    assert response.json()["language"] == understood


# ===== /synthesize =====

def test_synthesize_returns_a_playable_wav(api):
    assert_playable_wav(post(api, "/synthesize", text="hello", language="en"))


@pytest.mark.parametrize("code", LANGUAGES_WITH_A_BARK_VOICE)
def test_synthesize_speaks_with_a_voice_of_the_requested_language(api, code):
    response = post(api, "/synthesize", text="hello", language=code)

    assert response.status_code == 200, response.text
    assert re.fullmatch(rf"v2/{code}_speaker_\d", api.bark.calls[0].voice)


def test_arabic_is_not_read_by_a_foreign_voice(api):
    response = post(api, "/synthesize", text="مرحبا", language="ar")

    assert response.status_code == 200, response.text
    assert api.bark.calls[0].voice is None  # Bark ships no Arabic voice


# ===== Saved voices =====

@pytest.mark.parametrize("code", LANGUAGES)
def test_a_saved_voice_keeps_its_language(api, clip, code):
    response = post(api, "/voices/create", clip, name="voice", language=code)

    assert response.status_code == 200, response.text
    assert response.json()["language"] == code


def test_a_saved_voice_can_speak(api, clip):
    voice_id = post(api, "/voices/create", clip, name="voice", language="fr").json()["id"]

    response = post(api, "/synthesis/voice", text="bonjour", voice_id=voice_id, language="fr")

    assert_playable_wav(response)
    assert response.headers["x-voice-id"] == voice_id


@pytest.mark.parametrize("pitch", [220, 7000])
def test_a_saved_voice_stays_within_the_temperatures_bark_can_speak_at(api, pitch):
    recording = wav(tone(16000, pitch))
    voice_id = post(api, "/voices/create", recording, name="voice", language="en").json()["id"]

    response = post(api, "/synthesis/voice", text="hello", voice_id=voice_id, language="en")

    assert response.status_code == 200, response.text
    assert 0.6 <= api.bark.calls[0].text_temp <= 0.8
    assert 0.7 <= api.bark.calls[0].waveform_temp <= 0.9


# ===== Conversation =====

def test_conversation_listens_in_the_requested_language(api, clip):
    response = post(api, "/conversation", clip, language="en")

    assert response.status_code == 200, response.text
    assert response.json()["user_input"] == "hello there"
    assert api.whisper.languages == ["en"]


def test_conversation_replies_are_spoken_as_arabic(api, clip):
    # Every reply the engine can give is written in Arabic, whatever the user spoke.
    response = post(api, "/conversation", clip, language="en")

    assert response.status_code == 200, response.text
    assert api.bark.calls[0].voice is None


def test_live_conversation_sends_the_reply_and_its_audio(api):
    with connect(f"ws://{api.address}/ws/conversation", additional_headers=WITH_KEY) as socket:
        socket.send(tone(16000).tobytes())
        reply = json.loads(socket.recv(timeout=30))
        audio = np.frombuffer(socket.recv(timeout=30), dtype=np.float32)

    assert reply["user_text"] == "hello there"
    assert len(audio) == 24000


def test_the_voice_list_gives_each_recording_its_size(api, clip):
    created = requests.post(
        f"http://{api.address}/voices/create",
        params={"name": "sized"}, files={"file": clip}, headers=WITH_KEY, timeout=30,
    ).json()

    voices = requests.get(
        f"http://{api.address}/voices", params={"limit": 100}, headers=WITH_KEY, timeout=10
    ).json()["voices"]

    assert next(v for v in voices if v["id"] == created["id"])["file_size"] == 32000
