from __future__ import annotations

import gc
import inspect
import threading
import time
from dataclasses import dataclass
from pathlib import Path

import mlx.core as mx
from mlx_audio.stt import load as stt_load

from .catalog import infer_stt_engine


@dataclass
class STTResult:
    text: str
    model_id: str
    duration_ms: int


class STTManager:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._model = None
        self._model_id: str | None = None
        self._engine_kind: str = "auto"

    @property
    def loaded_model_id(self) -> str | None:
        return self._model_id

    def _load_locked(self, model_id: str) -> None:
        self._unload_locked()
        self._model = stt_load(model_id)
        self._model_id = model_id
        self._engine_kind = infer_stt_engine(model_id)
        if self._engine_kind == "whisper" and getattr(self._model, "_processor", None) is None:
            from transformers import WhisperProcessor

            fallback_proc = (
                "openai/whisper-large-v3-turbo"
                if "turbo" in model_id.lower()
                else "openai/whisper-large-v3"
            )
            self._model._processor = WhisperProcessor.from_pretrained(fallback_proc)

    def load_model(self, model_id: str) -> int:
        with self._lock:
            if self._model is not None and self._model_id == model_id:
                return 0
            start = time.perf_counter()
            self._load_locked(model_id)
            elapsed_ms = int((time.perf_counter() - start) * 1000)
            return elapsed_ms

    def unload(self) -> None:
        with self._lock:
            self._unload_locked()

    def _unload_locked(self) -> None:
        if self._model is not None:
            self._model = None
            self._model_id = None
            gc.collect()
            try:
                mx.clear_cache()
            except Exception:
                pass

    def transcribe(
        self,
        audio_path: str | Path,
        model_id: str | None = None,
        language: str = "pl",
        vocabulary: list[str] | None = None,
    ) -> STTResult:
        target_id = model_id or self._model_id
        if not target_id:
            raise ValueError("Nie wybrano modelu mowy (STT).")

        with self._lock:
            if self._model is None or self._model_id != target_id:
                self._load_locked(target_id)

            start = time.perf_counter()
            text = self._run_generate_locked(
                audio_path=str(audio_path),
                language=language,
                vocabulary=vocabulary or [],
            )
            duration_ms = int((time.perf_counter() - start) * 1000)
            return STTResult(text=text.strip(), model_id=target_id, duration_ms=duration_ms)

    def _run_generate_locked(
        self,
        audio_path: str,
        language: str,
        vocabulary: list[str],
    ) -> str:
        assert self._model is not None
        sig = inspect.signature(self._model.generate)
        params = sig.parameters
        kwargs: dict = {}

        if self._engine_kind == "whisper":
            if "language" in params and language and language != "auto":
                kwargs["language"] = language
            if "verbose" in params:
                kwargs["verbose"] = False
            if "temperature" in params:
                kwargs["temperature"] = 0.0
            if vocabulary:
                if "initial_prompt" in params:
                    kwargs["initial_prompt"] = "Słownik: " + ", ".join(vocabulary[:40])
                if "hotwords" in params:
                    kwargs["hotwords"] = vocabulary[:40]
        elif self._engine_kind == "qwen_asr":
            if "language" in params and language and language != "auto":
                lang_map = {"pl": "Polish", "en": "English", "de": "German"}
                kwargs["language"] = lang_map.get(language.lower(), language)
            if "verbose" in params:
                kwargs["verbose"] = False
            if vocabulary and "hotwords" in params:
                kwargs["hotwords"] = vocabulary[:40]
        elif self._engine_kind == "parakeet":
            # Parakeet v3 automatycznie wykrywa jeden z 25 języków (w tym polski)
            pass
        else:
            if "language" in params and language and language != "auto":
                kwargs["language"] = language
            if "verbose" in params:
                kwargs["verbose"] = False

        output = self._model.generate(audio_path, **kwargs)
        return self._extract_text(output)

    @staticmethod
    def _extract_text(output) -> str:
        if output is None:
            return ""
        if isinstance(output, str):
            return output
        if isinstance(output, dict):
            return str(output.get("text", ""))
        if isinstance(output, list):
            parts = [STTManager._extract_text(item) for item in output]
            return " ".join(p.strip() for p in parts if p.strip())
        if hasattr(output, "text"):
            return str(output.text)
        return str(output)
