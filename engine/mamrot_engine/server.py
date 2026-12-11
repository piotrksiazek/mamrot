from __future__ import annotations

import argparse
import os
import tempfile
import threading
from pathlib import Path
from typing import Optional

import uvicorn
from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from pydantic import BaseModel

from .catalog import DEFAULT_LLM_MODEL, DEFAULT_STT_MODEL, serialize_catalog
from .llm import LLMManager, list_ollama_models
from .stt import STTManager


app = FastAPI(title="Mamrot Local MLX Engine", version="0.1.0")

stt_manager = STTManager()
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
    llm_model: Optional[str] = None


class CleanupRequest(BaseModel):
    raw_text: str
    llm_model: str
    system_prompt: str = ""
    vocabulary: list[str] = []


class TranscribePathRequest(BaseModel):
    audio_path: str
    stt_model: str
    llm_model: str = "none"
    language: str = "pl"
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
        "loaded_llm": llm_manager.loaded_model_id,
    }


@app.get("/models")
def get_models():
    return serialize_catalog(
        loaded_stt=stt_manager.loaded_model_id,
        loaded_llm=llm_manager.loaded_model_id,
        ollama_models=list_ollama_models(),
    )


@app.post("/models/load")
def load_models(req: LoadModelsRequest):
    results: dict = {}
    try:
        if req.stt_model:
            set_state("loading", f"Ładuję model mowy: {req.stt_model}", req.stt_model)
            ms = stt_manager.load_model(req.stt_model)
            results["stt_load_ms"] = ms
            results["loaded_stt"] = stt_manager.loaded_model_id

        if req.llm_model:
            set_state("loading", f"Ładuję model językowy: {req.llm_model}", req.llm_model)
            ms = llm_manager.load_model(req.llm_model)
            results["llm_load_ms"] = ms
            results["loaded_llm"] = llm_manager.loaded_model_id

        set_state("ready", "Modele gotowe w pamięci RAM")
        return {"ok": True, **results}
    except Exception as exc:
        set_state("error", f"Błąd ładowania modelu: {exc}")
        raise HTTPException(status_code=500, detail=str(exc)) from exc


@app.post("/process")
async def process_audio(
    audio: UploadFile = File(...),
    stt_model: str = Form(DEFAULT_STT_MODEL),
    llm_model: str = Form(DEFAULT_LLM_MODEL),
    language: str = Form("pl"),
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

        stt_res = stt_manager.transcribe(
            audio_path=tmp_path,
            model_id=stt_model,
            language=language,
            vocabulary=vocab_list,
        )
        llm_res = llm_manager.cleanup(
            raw_text=stt_res.text,
            system_prompt=system_prompt,
            model_id=llm_model,
            vocabulary=vocab_list,
        )
        set_state("ready", "Modele gotowe w pamięci RAM")
        return {
            "raw_text": stt_res.text,
            "final_text": llm_res.text,
            "stt_model": stt_res.model_id,
            "llm_model": llm_res.model_id,
            "stt_ms": stt_res.duration_ms,
            "llm_ms": llm_res.duration_ms,
            "total_ms": stt_res.duration_ms + llm_res.duration_ms,
        }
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
        stt_res = stt_manager.transcribe(
            audio_path=req.audio_path,
            model_id=req.stt_model,
            language=req.language,
            vocabulary=req.vocabulary,
        )
        llm_res = llm_manager.cleanup(
            raw_text=stt_res.text,
            system_prompt=req.system_prompt,
            model_id=req.llm_model,
            vocabulary=req.vocabulary,
        )
        set_state("ready", "Modele gotowe w pamięci RAM")
        return {
            "raw_text": stt_res.text,
            "final_text": llm_res.text,
            "stt_model": stt_res.model_id,
            "llm_model": llm_res.model_id,
            "stt_ms": stt_res.duration_ms,
            "llm_ms": llm_res.duration_ms,
            "total_ms": stt_res.duration_ms + llm_res.duration_ms,
        }
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


@app.post("/cleanup")
def cleanup_only(req: CleanupRequest):
    try:
        llm_res = llm_manager.cleanup(
            raw_text=req.raw_text,
            system_prompt=req.system_prompt,
            model_id=req.llm_model,
            vocabulary=req.vocabulary,
        )
        return {
            "final_text": llm_res.text,
            "llm_model": llm_res.model_id,
            "llm_ms": llm_res.duration_ms,
        }
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


def main() -> None:
    parser = argparse.ArgumentParser(description="Lokalny serwer MLX dla aplikacji Mamrot")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--preload-stt", default="")
    parser.add_argument("--preload-llm", default="")
    args = parser.parse_args()

    def _preload():
        try:
            if args.preload_stt:
                set_state("loading", f"Ładuję model mowy: {args.preload_stt}", args.preload_stt)
                stt_manager.load_model(args.preload_stt)
            if args.preload_llm:
                set_state("loading", f"Ładuję model językowy: {args.preload_llm}", args.preload_llm)
                llm_manager.load_model(args.preload_llm)
            set_state("ready", "Modele gotowe w pamięci RAM")
        except Exception as exc:
            set_state("error", f"Błąd wstępnego ładowania: {exc}")

    if args.preload_stt or args.preload_llm:
        threading.Thread(target=_preload, daemon=True).start()
    else:
        set_state("ready", "Silnik gotowy (wybierz modele)")

    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
