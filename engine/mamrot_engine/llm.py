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
    r"^\s*<transkrypcja(?:_[AB])?>\s*(.*?)\s*</transkrypcja(?:_[AB])?>\s*$",
    flags=re.DOTALL | re.IGNORECASE,
)
LEAD_IN_RE = re.compile(
    r"^\s*(?:\*{0,2})(?:oto\s+)?(?:poprawion[aey]|poprawn[aey]|zredagowan[aey]|gotow[aey]|wyczyszczon[aey]|wersja\s+po\s+poprawie)[^:\n]{0,60}:(?:\*{0,2})\s*\n*",
    flags=re.IGNORECASE,
)
PUNCT_SPACE_RE = re.compile(r"[^\w]+", flags=re.UNICODE)


def texts_effectively_equal(a: str, b: str) -> bool:
    """
    Sprawdza, czy obie transkrypcje mają dokładnie te same słowa
    (różniąc się co najwyżej wielkością liter lub przecinkiem).
    Gdy tak jest, modelowi językowemu wysyłamy tylko jedną wersję - szybciej i czyściej.
    """
    norm_a = PUNCT_SPACE_RE.sub(" ", (a or "").lower()).strip()
    norm_b = PUNCT_SPACE_RE.sub(" ", (b or "").lower()).strip()
    return bool(norm_a) and norm_a == norm_b


@dataclass
class LLMResult:
    text: str
    model_id: str
    duration_ms: int
    used_dual_input: bool = False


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
        secondary_raw_text: str | None = None,
    ) -> LLMResult:
        primary_clean = (raw_text or "").strip()
        secondary_clean = (secondary_raw_text or "").strip()
        target_id = model_id or self._model_id or "none"

        # Gdy brak jakiegokolwiek tekstu lub wyłączono poprawę przez model językowy
        if not primary_clean and not secondary_clean:
            return LLMResult(text="", model_id=target_id, duration_ms=0, used_dual_input=False)
        if target_id == "none":
            # Jeśli wyłączono LLM, przy podwójnym uchu preferujemy Whisper (lepiej trzyma słownik), o ile jest
            chosen = secondary_clean or primary_clean
            return LLMResult(text=chosen, model_id="none", duration_ms=0, used_dual_input=False)

        # Inteligentna ścieżka szybka: jeśli oba modele usłyszały te same słowa, nie dublujemy wejścia
        use_dual = bool(
            primary_clean
            and secondary_clean
            and not texts_effectively_equal(primary_clean, secondary_clean)
        )
        fallback_text = secondary_clean or primary_clean

        full_system = self._compose_system_prompt(
            system_prompt=system_prompt,
            vocabulary=vocabulary or [],
            dual_mode=use_dual,
        )
        if use_dual:
            messages = self._build_dual_messages(full_system, primary_clean, secondary_clean)
        else:
            single_input = secondary_clean if (secondary_clean and not primary_clean) else primary_clean
            messages = self._build_single_messages(full_system, single_input)

        if target_id.startswith("ollama:"):
            return self._cleanup_ollama(
                ollama_name=target_id.removeprefix("ollama:"),
                messages=messages,
                fallback=fallback_text,
                used_dual_input=use_dual,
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
            ref_len = max(len(primary_clean), len(secondary_clean))
            max_tokens = min(2048, max(192, int(ref_len * 1.65) + 64))
            sampler = make_sampler(temp=0.0, top_p=1.0)

            # Dzielimy prefill na mniejsze porcje (128 tokenów) i dajemy GPU mikro-oddech
            # co kilkanaście tokenów, żeby WindowServer macOS nie tracił płynności kursora i okien.
            chunks: list[str] = []
            step_idx = 0
            for response in mlx_lm.stream_generate(
                self._model,
                self._tokenizer,
                prompt=prompt,
                max_tokens=max_tokens,
                sampler=sampler,
                prefill_step_size=128,
            ):
                if response.text:
                    chunks.append(response.text)
                step_idx += 1
                if step_idx % 10 == 0:
                    time.sleep(0.004)

            output = "".join(chunks)
            duration_ms = int((time.perf_counter() - start) * 1000)
            try:
                mx.clear_cache()
            except Exception:
                pass
            final_text = self._postprocess(output, fallback=fallback_text)
            return LLMResult(
                text=final_text,
                model_id=target_id,
                duration_ms=duration_ms,
                used_dual_input=use_dual,
            )

    @staticmethod
    def _build_single_messages(full_system: str, cleaned_input: str) -> list[dict[str, str]]:
        # Neutralne przykłady w tonie „na ty” (stwierdzenia, bez skłaniania modelu do zamiany zdań w pytania)
        return [
            {"role": "system", "content": full_system},
            {
                "role": "user",
                "content": "<transkrypcja>\ndobra chciałbym żebyś poprawił ten napis i wysłał o dziesiątej nie właściwie o jedenastej\n</transkrypcja>",
            },
            {
                "role": "assistant",
                "content": "Dobra, chciałbym, żebyś poprawił ten napis i wysłał o 11:00.",
            },
            {
                "role": "user",
                "content": "<transkrypcja>\ntu jest przejęzuczenie bo brakuje jednego slajdu\n</transkrypcja>",
            },
            {
                "role": "assistant",
                "content": "Tu jest przejęzyczenie, bo brakuje jednego slajdu.",
            },
            {
                "role": "user",
                "content": f"<transkrypcja>\n{cleaned_input}\n</transkrypcja>",
            },
        ]

    @staticmethod
    def _build_dual_messages(
        full_system: str, primary_text: str, secondary_text: str
    ) -> list[dict[str, str]]:
        return [
            {"role": "system", "content": full_system},
            {
                "role": "user",
                "content": (
                    "<transkrypcja_A>\ndobra chciałbym żebyś poprawił ten napis i wysłał o 10 nie właściwie o 11\n</transkrypcja_A>\n"
                    "<transkrypcja_B>\nDobra, chciałbym żebyś poprawił ten napis i wysłał o 10, nie, właściwie o 11.\n</transkrypcja_B>"
                ),
            },
            {
                "role": "assistant",
                "content": "Dobra, chciałbym, żebyś poprawił ten napis i wysłał o 11:00.",
            },
            {
                "role": "user",
                "content": (
                    "<transkrypcja_A>\ntu jest przejęzuczenie bo brakuje jednego slajdu\n</transkrypcja_A>\n"
                    "<transkrypcja_B>\nTu jest przejęzyczenie, bo brakuje jednego slajdu.\n</transkrypcja_B>"
                ),
            },
            {
                "role": "assistant",
                "content": "Tu jest przejęzyczenie, bo brakuje jednego slajdu.",
            },
            {
                "role": "user",
                "content": (
                    f"<transkrypcja_A>\n{primary_text}\n</transkrypcja_A>\n"
                    f"<transkrypcja_B>\n{secondary_text}\n</transkrypcja_B>"
                ),
            },
        ]

    def _format_chat_prompt(self, messages: list[dict[str, str]]) -> str:
        assert self._tokenizer is not None
        if hasattr(self._tokenizer, "apply_chat_template"):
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
        used_dual_input: bool,
    ) -> LLMResult:
        start = time.perf_counter()
        payload = {
            "model": ollama_name,
            "stream": False,
            "think": False,
            "keep_alive": "30m",
            "options": {"temperature": 0.0},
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
            used_dual_input=used_dual_input,
        )

    @staticmethod
    def _compose_system_prompt(
        system_prompt: str,
        vocabulary: list[str],
        dual_mode: bool = False,
    ) -> str:
        base = system_prompt.strip()
        if not base:
            base = (
                "Jesteś precyzyjnym korektorem dyktowanego tekstu. "
                "Popraw wyłącznie błędy ze słuchu, interpunkcję, wielkie litery i zająknięcia."
            )

        dual_block = ""
        if dual_mode:
            dual_block = (
                "\n\nOtrzymasz dwie niezależne transkrypcje TEGO SAMEGO nagrania głosowego:\n"
                "- <transkrypcja_A> (szybki model 1 - dobrze słyszy rytm, pytajniki i cyfry, ale czasem myli angielskie lub rzadkie nazwy),\n"
                "- <transkrypcja_B> (model 2 ze słownikiem - lepiej słyszy angielskie nazwy własne i polskie końcówki).\n"
                "Złóż z obu wersji JEDNĄ najwierniejszą wypowiedź: tam gdzie A i B się różnią, wybierz słowo bardziej sensowne w kontekście lub zgodne ze słownikiem (np. usuń zniekształcenia lub znaki spoza alfabetu łacińskiego)."
            )

        guardrail = (
            "\n\nBezwzględne zasady formatu odpowiedzi:\n"
            "- Zwróć WYŁĄCZNIE sam gotowy tekst do wklejenia: bez nagłówków typu „Poprawiona wersja:”, bez cudzysłowów wokół całości, bez znaczników, bez pogrubień (**) i bez emoji.\n"
            "- NIE zamieniaj zdania twierdzącego w pytanie, NIE dopisuj komentarzy narratora (np. „- pyta użytkownik”) i NIE odpowiadaj na pytania z tekstu.\n"
            "- Jeśli wypowiedź jest po angielsku, pozostaw ją po angielsku i popraw wyłącznie interpunkcję oraz oczywiste literówki.\n"
            "- Nie używaj długich myślników (— ani –); zamiast nich stosuj kropkę, przecinek, dwukropek albo zwykły myślnik (-)."
        )
        vocab_block = ""
        cleaned_vocab = [v.strip() for v in vocabulary if v.strip()]
        if cleaned_vocab:
            vocab_block = (
                "\n\nSłownik nazw własnych (jeśli słowo brzmi podobnie w transkrypcji, użyj dokładnie tej pisowni): "
                + ", ".join(cleaned_vocab)
            )
        return base + dual_block + guardrail + vocab_block

    @staticmethod
    def _postprocess(output: str, fallback: str) -> str:
        text = THINK_BLOCK_RE.sub("", output or "").strip()
        text = LEAD_IN_RE.sub("", text).strip()
        match = TAG_WRAPPER_RE.match(text)
        if match:
            text = match.group(1).strip()
        for tag in (
            "<transkrypcja>",
            "</transkrypcja>",
            "<transkrypcja_A>",
            "</transkrypcja_A>",
            "<transkrypcja_B>",
            "</transkrypcja_B>",
        ):
            text = text.replace(tag, "")
        text = text.strip()
        if (
            len(text) >= 2
            and ((text[0] == '"' and text[-1] == '"') or (text[0] == "„" and text[-1] == "”"))
            and not fallback.startswith(('"', "„"))
        ):
            text = text[1:-1].strip()
        text = re.sub(r"\*\*([^*\n]+)\*\*", r"\1", text)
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
