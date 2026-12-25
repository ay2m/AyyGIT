"""
تشغيل الخادم الحقيقي للاختبارات
Runs the real API over HTTP. Only the two model calls are replaced, so no
model weights are downloaded.
"""

import io
import sys
import threading
import time
from pathlib import Path
from types import SimpleNamespace

import numpy as np
import pytest
import soundfile as sf
import uvicorn

APP = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(APP))

BARK_RATE = 24000
API_KEY = "the-test-key"
WITH_KEY = {"X-API-Key": API_KEY}
ALLOWED_SITE = "https://app.example"


def tone(rate: int, pitch: int = 220) -> np.ndarray:
    """One second of a steady tone."""
    return (0.3 * np.sin(2 * np.pi * pitch * np.arange(rate) / rate)).astype(np.float32)


def wav(audio: np.ndarray) -> bytes:
    """A 16 kHz WAV file to upload."""
    buffer = io.BytesIO()
    sf.write(buffer, audio, 16000, format="WAV")
    return buffer.getvalue()


class FakeWhisper:
    """
    Returns faster-whisper's own result types and records the language asked for.
    Like the real model, it finds no segments in silence.
    """

    def __init__(self):
        self.languages = []

    def transcribe(self, audio, language=None, **options):
        from faster_whisper.transcribe import Segment, TranscriptionInfo

        self.languages.append(language)

        def segment(index, text, avg_logprob):
            return Segment(
                id=index, seek=0, start=float(index), end=float(index + 1), text=text,
                tokens=[], avg_logprob=avg_logprob, compression_ratio=1.0,
                no_speech_prob=0.0, words=None, temperature=0.0,
            )

        # faster-whisper reports probability 1 whenever the caller picks the language
        info = TranscriptionInfo(
            language=language, language_probability=1, duration=2.0, duration_after_vad=2.0,
            all_language_probs=None, transcription_options=None, vad_options=None,
        )
        spoken = [segment(0, " hello", -0.1), segment(1, " there", -0.3)]
        return iter(spoken if np.any(audio) else []), info


class FakeBark:
    """Applies Bark's own voice-name check, then returns one second of sound."""

    def __init__(self):
        self.calls = []

    def __call__(self, text, history_prompt=None, text_temp=0.7, waveform_temp=0.7):
        from bark.generation import _load_history_prompt

        if history_prompt is not None:
            _load_history_prompt(history_prompt)
        self.calls.append(SimpleNamespace(
            text=text, voice=history_prompt, text_temp=text_temp, waveform_temp=waveform_temp,
        ))
        return tone(BARK_RATE)


@pytest.fixture(scope="session")
def running_server(tmp_path_factory):
    import core_engine

    whisper, bark, holder = FakeWhisper(), FakeBark(), {}

    def init_models(self):
        self.whisper = whisper
        self.bark_generate = bark
        self.bark_sr = BARK_RATE
        self.models_loaded = True

    def serve():
        # Imported here because its SQLite connection only works in the thread that opened it.
        import api_server

        config = uvicorn.Config(api_server.app, host="127.0.0.1", port=0, log_level="warning")
        holder["server"] = uvicorn.Server(config)
        holder["server"].run()

    with pytest.MonkeyPatch.context() as patch:
        patch.chdir(tmp_path_factory.mktemp("server"))  # the API stores its data in ./voices
        patch.setenv("VOICESTUDIO_API_KEY", API_KEY)
        patch.setenv("CORS_ORIGINS", ALLOWED_SITE)
        patch.setenv("MAX_UPLOAD_MB", "1")
        patch.setattr(core_engine.VoiceStudioEngine, "_init_models", init_models)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        deadline = time.monotonic() + 60
        while not ("server" in holder and holder["server"].started):
            if not thread.is_alive() or time.monotonic() > deadline:
                raise RuntimeError("The API server did not start")
            time.sleep(0.05)

        port = holder["server"].servers[0].sockets[0].getsockname()[1]
        yield SimpleNamespace(address=f"127.0.0.1:{port}", whisper=whisper, bark=bark)

        holder["server"].should_exit = True
        thread.join(timeout=10)


@pytest.fixture
def api(running_server):
    running_server.whisper.languages.clear()
    running_server.bark.calls.clear()
    return running_server


@pytest.fixture
def clip() -> bytes:
    """A one-second recording."""
    return wav(tone(16000))
