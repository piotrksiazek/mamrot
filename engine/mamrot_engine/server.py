from __future__ import annotations

import argparse
import os
import tempfile
import threading
import time
from pathlib import Path
from typing import Optional

import mlx.core as mx
import uvicorn
from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from pydantic import BaseModel

from .catalog import DEFAULT_LLM_MODEL, DEFAULT_STT_MODEL, serialize_catalog
from .llm import LLMManager, list_ollama_models
from .stt import STTManager, detect_language_hint


app = FastAPI(title="Mamrot Local MLX Engine", version="0.2.0")

stt_manager = STTManager(max_cached_models=2)
llm_manager = LLMManager()

state_lock = threading.Lock()
engine_state = {
    "status": "idle",  # idle | loading | ready | error
    "message": "Silnik uruchomiony",
    "loading_model": None,
}


def set_state(status: str, message: str, loading_model: str | None = None) -> None:
    with state_lock:
        engine_state["status"] = status
        engine_state["message"] = message
        engine_state["loading_model"] = loading_model


class LoadModelsRequest(BaseModel):
    stt_model: Optional[str] = None
    secondary_stt_model: Optional[str] = None
    llm_model: Optional[str] = None


class CleanupRequest(BaseModel):
    raw_text: str
    secondary_raw_text: Optional[str] = None
    llm_model: str
    system_prompt: str = ""
    vocabulary: list[str] = []


class TranscribePathRequest(BaseModel):
    audio_path: str
    stt_model: str
    secondary_stt_model: Optional[str] = None
    llm_model: str = "none"
    language: str = "pl"
    smart_language: bool = True
    system_prompt: str = ""
    vocabulary: list[str] = []


@app.get("/health")
def health():
    with state_lock:
        st = dict(engine_state)
    return {
        "ok": True,
        "status": st["status"],
        "message": st["message"],
        "loading_model": st["loading_model"],
        "loaded_stt": stt_manager.loaded_model_id,
        "loaded_stt_models": stt_manager.loaded_model_ids,
        "loaded_llm": llm_manager.loaded_model_id,
    }


@app.get("/models")
def get_models():
    return serialize_catalog(
        loaded_stt=stt_manager.loaded_model_id,
        loaded_stt_models=stt_manager.loaded_model_ids,
        loaded_llm=llm_manager.loaded_model_id,
        ollama_models=list_ollama_models(),
    )


@app.post("/models/load")
def load_models(req: LoadModelsRequest):
    results: dict = {}
    try:
        if req.stt_model:
            set_state("loading", f"Ładuję model mowy: {req.stt_model}", req.stt_model)
            ms = stt_manager.load_model(req.stt_model, set_primary=True)
            results["stt_load_ms"] = ms
            results["loaded_stt"] = stt_manager.loaded_model_id

        if req.secondary_stt_model and req.secondary_stt_model != "none" and req.secondary_stt_model != req.stt_model:
            set_state(
                "loading",
                f"Ładuję drugi model mowy: {req.secondary_stt_model}",
                req.secondary_stt_model,
            )
            ms2 = stt_manager.load_model(req.secondary_stt_model, set_primary=False)
            results["secondary_stt_load_ms"] = ms2

        if req.llm_model:
            set_state("loading", f"Ładuję model językowy: {req.llm_model}", req.llm_model)
            ms = llm_manager.load_model(req.llm_model)
            results["llm_load_ms"] = ms
            results["loaded_llm"] = llm_manager.loaded_model_id

        results["loaded_stt_models"] = stt_manager.loaded_model_ids
        set_state("ready", "Modele gotowe w pamięci RAM")
        return {"ok": True, **results}
    except Exception as exc:
        set_state("error", f"Błąd ładowania modelu: {exc}")
        raise HTTPException(status_code=500, detail=str(exc)) from exc


def _run_pipeline(
    audio_path: str,
    stt_model: str,
    secondary_stt_model: str | None,
    llm_model: str,
    language: str,
    smart_language: bool,
    system_prompt: str,
    vocabulary: list[str],
) -> dict:
    # 1. Pierwszy model mowy (zwykle błyskawiczny Parakeet)
    primary_res = stt_manager.transcribe(
        audio_path=audio_path,
        model_id=stt_model,
        language=language,
        vocabulary=vocabulary,
        set_primary=True,
    )

    secondary_text: str | None = None
    secondary_id: str | None = None
    secondary_ms = 0
    detected_lang = language

    use_secondary = bool(
        secondary_stt_model
        and secondary_stt_model != "none"
        and secondary_stt_model != stt_model
    )

    # 2. Opcjonalny drugi model mowy (Podwójne ucho, np. Whisper Turbo z szybką podpowiedzią języka)
    if use_secondary:
        # Krótka przerwa dla WindowServer macOS między kolejnymi zadaniami na GPU
        time.sleep(0.02)
        if smart_language:
            detected_lang = detect_language_hint(primary_res.text, preferred_language=language)
        sec_res = stt_manager.transcribe(
            audio_path=audio_path,
            model_id=secondary_stt_model,
            language=detected_lang,
            vocabulary=vocabulary,
            set_primary=False,
        )
        secondary_text = sec_res.text
        secondary_id = sec_res.model_id
        secondary_ms = sec_res.duration_ms

    # 3. Poprawa / złożenie przez lokalny model językowy ("Chirurg")
    if llm_model and llm_model != "none":
        time.sleep(0.02)
    llm_res = llm_manager.cleanup(
        raw_text=primary_res.text,
        secondary_raw_text=secondary_text,
        system_prompt=system_prompt,
        model_id=llm_model,
        vocabulary=vocabulary,
    )

    total_stt_ms = primary_res.duration_ms + secondary_ms
    set_state("ready", "Modele gotowe w pamięci RAM")
    return {
        "raw_text": primary_res.text,
        "secondary_raw_text": secondary_text,
        "final_text": llm_res.text,
        "stt_model": primary_res.model_id,
        "secondary_stt_model": secondary_id,
        "llm_model": llm_res.model_id,
        "detected_language": detected_lang,
        "used_dual_input": llm_res.used_dual_input,
        "stt_ms": total_stt_ms,
        "primary_stt_ms": primary_res.duration_ms,
        "secondary_stt_ms": secondary_ms,
        "llm_ms": llm_res.duration_ms,
        "total_ms": total_stt_ms + llm_res.duration_ms,
    }


@app.post("/process")
async def process_audio(
    audio: UploadFile = File(...),
    stt_model: str = Form(DEFAULT_STT_MODEL),
    secondary_stt_model: str = Form(""),
    llm_model: str = Form(DEFAULT_LLM_MODEL),
    language: str = Form("pl"),
    smart_language: bool = Form(True),
    system_prompt: str = Form(""),
    vocabulary: str = Form(""),
):
    vocab_list = [v.strip() for v in vocabulary.replace("\n", ",").split(",") if v.strip()]
    suffix = Path(audio.filename or "audio.wav").suffix or ".wav"
    tmp_path: str | None = None
    try:
        data = await audio.read()
        with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as f:
            f.write(data)
            tmp_path = f.name

        return _run_pipeline(
            audio_path=tmp_path,
            stt_model=stt_model,
            secondary_stt_model=secondary_stt_model or None,
            llm_model=llm_model,
            language=language,
            smart_language=smart_language,
            system_prompt=system_prompt,
            vocabulary=vocab_list,
        )
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc
    finally:
        if tmp_path and os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass


@app.post("/process_path")
def process_audio_path(req: TranscribePathRequest):
    if not os.path.exists(req.audio_path):
        raise HTTPException(status_code=404, detail="Nie znaleziono pliku audio.")
    try:
        return _run_pipeline(
            audio_path=req.audio_path,
            stt_model=req.stt_model,
            secondary_stt_model=req.secondary_stt_model,
            llm_model=req.llm_model,
            language=req.language,
            smart_language=req.smart_language,
            system_prompt=req.system_prompt,
            vocabulary=req.vocabulary,
        )
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


@app.post("/cleanup")
def cleanup_only(req: CleanupRequest):
    try:
        llm_res = llm_manager.cleanup(
            raw_text=req.raw_text,
            secondary_raw_text=req.secondary_raw_text,
            system_prompt=req.system_prompt,
            model_id=req.llm_model,
            vocabulary=req.vocabulary,
        )
        return {
            "final_text": llm_res.text,
            "llm_model": llm_res.model_id,
            "llm_ms": llm_res.duration_ms,
            "used_dual_input": llm_res.used_dual_input,
        }
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


def main() -> None:
    # Obniżamy priorytet procesu w tle i ograniczamy rozmiar tymczasowego bufora MLX na GPU,
    # aby system macOS (kursor, okna, Liquid Glass, DaVinci Resolve) zachował pełną płynność.
    try:
        os.nice(10)
    except OSError:
        pass
    try:
        mx.set_cache_limit(256 * 1024 * 1024)
    except Exception:
        pass

    parser = argparse.ArgumentParser(description="Lokalny serwer MLX dla aplikacji Mamrot")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--preload-stt", default="")
    parser.add_argument("--preload-stt-secondary", default="")
    parser.add_argument("--preload-llm", default="")
    args = parser.parse_args()

    def _preload():
        try:
            if args.preload_stt:
                set_state("loading", f"Ładuję model mowy: {args.preload_stt}", args.preload_stt)
                stt_manager.load_model(args.preload_stt, set_primary=True)
            if (
                args.preload_stt_secondary
                and args.preload_stt_secondary != "none"
                and args.preload_stt_secondary != args.preload_stt
            ):
                set_state(
                    "loading",
                    f"Ładuję drugi model mowy: {args.preload_stt_secondary}",
                    args.preload_stt_secondary,
                )
                stt_manager.load_model(args.preload_stt_secondary, set_primary=False)
            if args.preload_llm:
                set_state("loading", f"Ładuję model językowy: {args.preload_llm}", args.preload_llm)
                llm_manager.load_model(args.preload_llm)
            set_state("ready", "Modele gotowe w pamięci RAM")
        except Exception as exc:
            set_state("error", f"Błąd wstępnego ładowania: {exc}")

    if args.preload_stt or args.preload_stt_secondary or args.preload_llm:
        threading.Thread(target=_preload, daemon=True).start()
    else:
        set_state("ready", "Silnik gotowy (wybierz modele)")

    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
