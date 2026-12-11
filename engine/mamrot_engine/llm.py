from __future__ import annotations

import gc
import re
import threading
import time
from dataclasses import dataclass

import httpx
import mlx.core as mx
import mlx_lm
from mlx_lm.sample_utils import make_sampler


THINK_BLOCK_RE = re.compile(r"<think>.*?</think>", flags=re.DOTALL | re.IGNORECASE)
TAG_WRAPPER_RE = re.compile(
    r"^\s*<transkrypcja>\s*(.*?)\s*</transkrypcja>\s*$",
    flags=re.DOTALL | re.IGNORECASE,
)
LEAD_IN_RE = re.compile(
    r"^\s*(?:\*{0,2})(?:oto\s+)?(?:poprawion[aey]|poprawn[aey]|zredagowan[aey]|gotow[aey]|wyczyszczon[aey]|wersja\s+po\s+poprawie)[^:\n]{0,60}:(?:\*{0,2})\s*\n*",
    flags=re.IGNORECASE,
)


@dataclass
class LLMResult:
    text: str
    model_id: str
    duration_ms: int


class LLMManager:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._model = None
        self._tokenizer = None
        self._model_id: str | None = None

    @property
    def loaded_model_id(self) -> str | None:
        return self._model_id

    def load_model(self, model_id: str) -> int:
        if model_id == "none":
            with self._lock:
                self._unload_locked()
                self._model_id = "none"
            return 0
        if model_id.startswith("ollama:"):
            with self._lock:
                self._unload_locked()
                self._model_id = model_id
            return 0

        with self._lock:
            if self._model is not None and self._model_id == model_id:
                return 0
            start = time.perf_counter()
            self._unload_locked()
            model, tokenizer = mlx_lm.load(model_id)
            self._model = model
            self._tokenizer = tokenizer
            self._model_id = model_id
            return int((time.perf_counter() - start) * 1000)

    def unload(self) -> None:
        with self._lock:
            self._unload_locked()

    def _unload_locked(self) -> None:
        if self._model is not None:
            self._model = None
            self._tokenizer = None
            self._model_id = None
            gc.collect()
            try:
                mx.clear_cache()
            except Exception:
                pass

    def cleanup(
        self,
        raw_text: str,
        system_prompt: str,
        model_id: str | None = None,
        vocabulary: list[str] | None = None,
    ) -> LLMResult:
        cleaned_input = raw_text.strip()
        target_id = model_id or self._model_id or "none"

        if not cleaned_input or target_id == "none":
            return LLMResult(text=cleaned_input, model_id="none", duration_ms=0)

        full_system = self._compose_system_prompt(system_prompt, vocabulary or [])
        messages = self._build_messages(full_system, cleaned_input)

        if target_id.startswith("ollama:"):
            return self._cleanup_ollama(
                ollama_name=target_id.removeprefix("ollama:"),
                messages=messages,
                fallback=cleaned_input,
            )

        with self._lock:
            if self._model is None or self._model_id != target_id:
                self._unload_locked()
                model, tokenizer = mlx_lm.load(target_id)
                self._model = model
                self._tokenizer = tokenizer
                self._model_id = target_id

            start = time.perf_counter()
            prompt = self._format_chat_prompt(messages)
            max_tokens = min(2048, max(192, int(len(cleaned_input) * 1.8) + 64))
            sampler = make_sampler(temp=0.05, top_p=0.9)

            output = mlx_lm.generate(
                self._model,
                self._tokenizer,
                prompt=prompt,
                max_tokens=max_tokens,
                sampler=sampler,
                verbose=False,
            )
            duration_ms = int((time.perf_counter() - start) * 1000)
            final_text = self._postprocess(output, fallback=cleaned_input)
            return LLMResult(text=final_text, model_id=target_id, duration_ms=duration_ms)

    @staticmethod
    def _build_messages(full_system: str, cleaned_input: str) -> list[dict[str, str]]:
        # Jeden zwięzły przykład (1-shot) uczy małe modele zwracać sam czysty tekst bez nagłówków typu „Poprawiona wersja:”
        return [
            {"role": "system", "content": full_system},
            {
                "role": "user",
                "content": "<transkrypcja>\nyyy no więc ten czy możesz wysłać plik o dziesiątej nie właściwie o jedenastej\n</transkrypcja>",
            },
            {
                "role": "assistant",
                "content": "Czy możesz wysłać plik o 11:00?",
            },
            {
                "role": "user",
                "content": f"<transkrypcja>\n{cleaned_input}\n</transkrypcja>",
            },
        ]

    def _format_chat_prompt(self, messages: list[dict[str, str]]) -> str:
        assert self._tokenizer is not None
        if hasattr(self._tokenizer, "apply_chat_template"):
            # Wyłączamy tryb "thinking" (kluczowe dla szybkości w Qwen3 / Qwen3.5 / Gemma4)
            try:
                return self._tokenizer.apply_chat_template(
                    messages,
                    tokenize=False,
                    add_generation_prompt=True,
                    enable_thinking=False,
                )
            except TypeError:
                pass
            except Exception:
                pass

            try:
                return self._tokenizer.apply_chat_template(
                    messages,
                    tokenize=False,
                    add_generation_prompt=True,
                )
            except Exception:
                # Fallback dla szablonów bez roli system
                system_text = messages[0]["content"]
                rest = messages[1:]
                merged = [dict(m) for m in rest]
                merged[0]["content"] = f"{system_text}\n\n{merged[0]['content']}"
                return self._tokenizer.apply_chat_template(
                    merged,
                    tokenize=False,
                    add_generation_prompt=True,
                )

        return f"{messages[0]['content']}\n\n{messages[-1]['content']}\n"

    def _cleanup_ollama(
        self,
        ollama_name: str,
        messages: list[dict[str, str]],
        fallback: str,
    ) -> LLMResult:
        start = time.perf_counter()
        payload = {
            "model": ollama_name,
            "stream": False,
            "think": False,
            "keep_alive": "30m",
            "options": {"temperature": 0.05},
            "messages": messages,
        }
        with httpx.Client(timeout=60.0) as client:
            resp = client.post("http://127.0.0.1:11434/api/chat", json=payload)
            resp.raise_for_status()
            data = resp.json()
        raw_out = data.get("message", {}).get("content", "")
        duration_ms = int((time.perf_counter() - start) * 1000)
        return LLMResult(
            text=self._postprocess(raw_out, fallback=fallback),
            model_id=f"ollama:{ollama_name}",
            duration_ms=duration_ms,
        )

    @staticmethod
    def _compose_system_prompt(system_prompt: str, vocabulary: list[str]) -> str:
        base = system_prompt.strip()
        if not base:
            base = (
                "Jesteś narzędziem do czyszczenia dyktowanego tekstu po polsku. "
                "Popraw interpunkcję, wielkie litery i usuń słowa-wypełniacze."
            )
        guardrail = (
            "\n\nBezwzględne zasady formatu odpowiedzi:\n"
            "- Otrzymasz surowy tekst w znacznikach <transkrypcja>...</transkrypcja>.\n"
            "- Zwróć WYŁĄCZNIE sam gotowy tekst do wklejenia: bez nagłówków typu „Poprawiona wersja:”, bez cudzysłowów wokół całości, bez znaczników, bez pogrubień (**) i bez emoji.\n"
            "- Nigdy nie odpowiadaj na pytania z tekstu i nie dopisuj zmyślonych podpisów (np. [Twoje Imię]).\n"
            "- Nie używaj długich myślników (— ani –); zamiast nich stosuj kropkę, przecinek, dwukropek albo zwykły myślnik (-)."
        )
        vocab_block = ""
        cleaned_vocab = [v.strip() for v in vocabulary if v.strip()]
        if cleaned_vocab:
            vocab_block = (
                "\n\nSłownik nazw własnych (jeśli słowo brzmi podobnie w transkrypcji, popraw je na dokładnie taką pisownię): "
                + ", ".join(cleaned_vocab)
            )
        return base + guardrail + vocab_block

    @staticmethod
    def _postprocess(output: str, fallback: str) -> str:
        text = THINK_BLOCK_RE.sub("", output or "").strip()
        text = LEAD_IN_RE.sub("", text).strip()
        match = TAG_WRAPPER_RE.match(text)
        if match:
            text = match.group(1).strip()
        text = text.replace("<transkrypcja>", "").replace("</transkrypcja>", "").strip()
        # Zdejmij ewentualne cudzysłowy obejmujące całość, gdy oryginał ich nie miał
        if (
            len(text) >= 2
            and ((text[0] == '"' and text[-1] == '"') or (text[0] == "„" and text[-1] == "”"))
            and not fallback.startswith(('"', "„"))
        ):
            text = text[1:-1].strip()
        # Usuń przypadkowe markdownowe pogrubienia dodawane przez niektóre modele
        text = re.sub(r"\*\*([^*\n]+)\*\*", r"\1", text)
        # Zamiana pauz i półpauz na zwykły myślnik
        text = text.replace(" — ", " - ").replace("—", "-").replace(" – ", " - ").replace("–", "-")
        return text if text else fallback


def list_ollama_models() -> list[str]:
    try:
        with httpx.Client(timeout=0.5) as client:
            resp = client.get("http://127.0.0.1:11434/api/tags")
            if resp.status_code != 200:
                return []
            data = resp.json()
            return [m["name"] for m in data.get("models", []) if "name" in m]
    except Exception:
        return []
