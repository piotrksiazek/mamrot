from __future__ import annotations

import gc
import inspect
import re
import threading
import time
from collections import OrderedDict
from dataclasses import dataclass
from pathlib import Path

import mlx.core as mx
from mlx_audio.stt import load as stt_load

from .catalog import infer_stt_engine


POLISH_DIACRITICS_RE = re.compile(r"[ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]")
ENGLISH_COMMON_WORDS = {
    "the", "and", "is", "are", "was", "were", "this", "that", "with", "from",
    "have", "has", "for", "not", "but", "you", "your", "can", "will", "would",
    "should", "there", "their", "about", "which", "when", "where", "what",
    "into", "over", "under", "between", "closest", "margin", "file", "code",
}
POLISH_COMMON_WORDS = {
    "jest", "nie", "tak", "ale", "oraz", "czy", "jak", "tylko", "jeszcze",
    "bardzo", "teraz", "tutaj", "tutaj", "tego", "ktory", "ktora", "ktore",
    "chcialbym", "zebys", "mozna", "trzeba", "bedzie", "mam", "mamy", "dla",
}


def detect_language_hint(text: str, preferred_language: str = "pl") -> str:
    """
    Błyskawicznie (w ułamku milisekundy) zgaduje język na podstawie tekstu
    z pierwszego, szybkiego modelu (np. Parakeet), żeby Whisper nie musiał
    tracić ok. 0,45 s na osobne wykrywanie języka, a jednocześnie bezbłędnie
    rozpoznawał czyste zdania po angielsku.
    """
    cleaned = (text or "").strip()
    if not cleaned:
        return preferred_language

    if POLISH_DIACRITICS_RE.search(cleaned):
        return "pl"

    words = re.findall(r"[a-zA-Z]+", cleaned.lower())
    if not words:
        return preferred_language

    en_hits = sum(1 for w in words if w in ENGLISH_COMMON_WORDS)
    pl_hits = sum(1 for w in words if w in POLISH_COMMON_WORDS)

    if en_hits >= 2 and en_hits > pl_hits:
        return "en"
    if len(words) <= 5 and en_hits >= 1 and pl_hits == 0:
        return "en"

    return preferred_language


@dataclass
class STTResult:
    text: str
    model_id: str
    duration_ms: int


class STTManager:
    """
    Trzyma w pamięci RAM do `max_cached_models` modeli STT (domyślnie 2),
    dzięki czemu tryb Podwójnego ucha (np. Parakeet + Whisper Turbo) działa
    bez przeładowywania wag z dysku przy każdym dyktowaniu.
    """

    def __init__(self, max_cached_models: int = 2) -> None:
        self._lock = threading.Lock()
        self._max_cached = max(1, max_cached_models)
        self._models: OrderedDict[str, tuple[object, str]] = OrderedDict()
        self._primary_id: str | None = None

    @property
    def loaded_model_id(self) -> str | None:
        return self._primary_id

    @property
    def loaded_model_ids(self) -> list[str]:
        return list(self._models.keys())

    def _ensure_loaded_locked(self, model_id: str, set_primary: bool = True) -> tuple[object, str]:
        if model_id in self._models:
            self._models.move_to_end(model_id)
            if set_primary:
                self._primary_id = model_id
            return self._models[model_id]

        # Zwalniamy najstarszy nieużywany model, jeśli osiągnęliśmy limit w RAM
        while len(self._models) >= self._max_cached:
            evicted_id, _ = self._models.popitem(last=False)
            if self._primary_id == evicted_id:
                self._primary_id = None
            gc.collect()
            try:
                mx.clear_cache()
            except Exception:
                pass

        model = stt_load(model_id)
        engine_kind = infer_stt_engine(model_id)
        if engine_kind == "whisper" and getattr(model, "_processor", None) is None:
            from transformers import WhisperProcessor

            fallback_proc = (
                "openai/whisper-large-v3-turbo"
                if "turbo" in model_id.lower()
                else "openai/whisper-large-v3"
            )
            model._processor = WhisperProcessor.from_pretrained(fallback_proc)

        self._models[model_id] = (model, engine_kind)
        if set_primary or self._primary_id is None:
            self._primary_id = model_id
        return model, engine_kind

    def load_model(self, model_id: str, set_primary: bool = True) -> int:
        with self._lock:
            if model_id in self._models:
                self._models.move_to_end(model_id)
                if set_primary:
                    self._primary_id = model_id
                return 0
            start = time.perf_counter()
            self._ensure_loaded_locked(model_id, set_primary=set_primary)
            return int((time.perf_counter() - start) * 1000)

    def unload(self) -> None:
        with self._lock:
            if self._models:
                self._models.clear()
                self._primary_id = None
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
        set_primary: bool = True,
    ) -> STTResult:
        target_id = model_id or self._primary_id
        if not target_id:
            raise ValueError("Nie wybrano modelu mowy (STT).")

        with self._lock:
            model, engine_kind = self._ensure_loaded_locked(target_id, set_primary=set_primary)
            start = time.perf_counter()
            text = self._run_generate_locked(
                model=model,
                engine_kind=engine_kind,
                audio_path=str(audio_path),
                language=language,
                vocabulary=vocabulary or [],
            )
            duration_ms = int((time.perf_counter() - start) * 1000)
            try:
                mx.clear_cache()
            except Exception:
                pass
            return STTResult(text=text.strip(), model_id=target_id, duration_ms=duration_ms)

    def _run_generate_locked(
        self,
        model,
        engine_kind: str,
        audio_path: str,
        language: str,
        vocabulary: list[str],
    ) -> str:
        sig = inspect.signature(model.generate)
        params = sig.parameters
        kwargs: dict = {}

        if engine_kind == "whisper":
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
        elif engine_kind == "qwen_asr":
            if "language" in params and language and language != "auto":
                lang_map = {"pl": "Polish", "en": "English", "de": "German"}
                kwargs["language"] = lang_map.get(language.lower(), language)
            if "verbose" in params:
                kwargs["verbose"] = False
            if vocabulary and "hotwords" in params:
                kwargs["hotwords"] = vocabulary[:40]
        elif engine_kind == "parakeet":
            # Parakeet v3 automatycznie wykrywa jeden z 25 języków (w tym polski i angielski)
            pass
        else:
            if "language" in params and language and language != "auto":
                kwargs["language"] = language
            if "verbose" in params:
                kwargs["verbose"] = False

        output = model.generate(audio_path, **kwargs)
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
