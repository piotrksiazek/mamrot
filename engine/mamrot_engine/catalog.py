from __future__ import annotations

from dataclasses import asdict, dataclass
from pathlib import Path
import os
import shutil


DEFAULT_STT_MODEL = "mlx-community/parakeet-tdt-0.6b-v3"
DEFAULT_SECONDARY_STT_MODEL = "mlx-community/whisper-large-v3-turbo"
DEFAULT_LLM_MODEL = "speakleash/Bielik-4.5B-v3.0-Instruct-MLX-4bit"


@dataclass(frozen=True)
class ModelSpec:
    id: str
    name: str
    kind: str  # "stt" | "llm"
    engine: str  # "parakeet" | "whisper" | "qwen_asr" | "mlx_lm" | "none" | "ollama"
    size_label: str
    description: str
    recommended: bool = False


STT_MODELS: list[ModelSpec] = [
    ModelSpec(
        id="mlx-community/parakeet-tdt-0.6b-v3",
        name="Parakeet TDT v3 (NVIDIA)",
        kind="stt",
        engine="parakeet",
        size_label="2,3 GB",
        description="Najszybszy model z obsługą polskiego i angielskiego (ok. 0,1-0,2 s). Domyślny pierwszy model.",
        recommended=True,
    ),
    ModelSpec(
        id="mlx-community/whisper-large-v3-turbo",
        name="Whisper Large v3 Turbo (OpenAI)",
        kind="stt",
        engine="whisper",
        size_label="1,5 GB",
        description="Świetny ze słownikiem i nazwami angielskimi. Idealny jako drugi model w Podwójnym uchu.",
        recommended=True,
    ),
    ModelSpec(
        id="mlx-community/Qwen3-ASR-1.7B-8bit",
        name="Qwen3-ASR 1.7B",
        kind="stt",
        engine="qwen_asr",
        size_label="2,3 GB",
        description="Nowoczesny model o dobrej jakości po polsku i przy mieszaniu języków.",
    ),
    ModelSpec(
        id="mlx-community/Qwen3-ASR-0.6B-8bit",
        name="Qwen3-ASR 0.6B",
        kind="stt",
        engine="qwen_asr",
        size_label="0,9 GB",
        description="Lżejszy i szybszy wariant Qwen3-ASR.",
    ),
]


LLM_MODELS: list[ModelSpec] = [
    ModelSpec(
        id="speakleash/Bielik-4.5B-v3.0-Instruct-MLX-4bit",
        name="Bielik v3 4.5B (lekki)",
        kind="llm",
        engine="mlx_lm",
        size_label="2,9 GB",
        description="Polski model: szybki i oszczędny na dysku. Domyślny na start.",
        recommended=True,
    ),
    ModelSpec(
        id="speakleash/Bielik-11B-v3.2-Instruct-MLX-4bit",
        name="Bielik v3.2 11B (najwyższa polszczyzna)",
        kind="llm",
        engine="mlx_lm",
        size_label="6,5 GB",
        description="Duży polski model - znacznie stabilniejszy przy łączeniu dwóch transkrypcji.",
        recommended=True,
    ),
    ModelSpec(
        id="mlx-community/Qwen3.5-9B-MLX-4bit",
        name="Qwen 3.5 9B (najlepsza dyscyplina)",
        kind="llm",
        engine="mlx_lm",
        size_label="5,6 GB",
        description="Świetnie trzyma instrukcje, angielskie nazwy techniczne i porównuje dwie wersje tekstu.",
        recommended=True,
    ),
    ModelSpec(
        id="speakleash/Bielik-4.5B-v3.0-Instruct-MLX-8bit",
        name="Bielik v3 4.5B (wysoka precyzja)",
        kind="llm",
        engine="mlx_lm",
        size_label="4,7 GB",
        description="Dokładniejszy wariant Bielika 4.5B.",
    ),
    ModelSpec(
        id="speakleash/Bielik-1.5B-v3.0-Instruct-MLX-8bit",
        name="Bielik v3 1.5B (ultraszybki)",
        kind="llm",
        engine="mlx_lm",
        size_label="1,6 GB",
        description="Bardzo lekki polski model do błyskawicznej poprawy tekstu.",
    ),
    ModelSpec(
        id="mlx-community/Qwen3.5-4B-MLX-4bit",
        name="Qwen 3.5 4B",
        kind="llm",
        engine="mlx_lm",
        size_label="2,9 GB",
        description="Bardzo dokładnie słucha instrukcji i pilnuje angielskich nazw własnych.",
    ),
    ModelSpec(
        id="mlx-community/Qwen3.5-2B-MLX-4bit",
        name="Qwen 3.5 2B",
        kind="llm",
        engine="mlx_lm",
        size_label="1,6 GB",
        description="Szybki i lekki model wielojęzyczny z serii Qwen 3.5.",
    ),
    ModelSpec(
        id="mlx-community/Qwen3-4B-Instruct-2507-4bit",
        name="Qwen 3 4B Instruct",
        kind="llm",
        engine="mlx_lm",
        size_label="2,1 GB",
        description="Sprawdzony model bez zbędnego opóźnienia, dobrze trzyma format.",
    ),
    ModelSpec(
        id="mlx-community/gemma-4-e4b-it-4bit",
        name="Gemma 4 E4B (Google)",
        kind="llm",
        engine="mlx_lm",
        size_label="4,8 GB",
        description="Nowoczesny model Google, szybki i dobry w porządkowaniu notatek.",
    ),
    ModelSpec(
        id="mlx-community/gemma-4-e2b-it-4bit",
        name="Gemma 4 E2B (Google)",
        kind="llm",
        engine="mlx_lm",
        size_label="3,3 GB",
        description="Lżejszy i szybszy wariant Gemmy 4.",
    ),
    ModelSpec(
        id="none",
        name="Bez poprawy (surowy tekst)",
        kind="llm",
        engine="none",
        size_label="0 GB",
        description="Wkleja tekst prosto z modelu mowy bez dodatkowej obróbki.",
    ),
]


def hf_cache_dir() -> Path:
    custom = os.environ.get("HF_HUB_CACHE")
    if custom:
        return Path(custom)
    hf_home = os.environ.get("HF_HOME")
    if hf_home:
        return Path(hf_home) / "hub"
    return Path.home() / ".cache" / "huggingface" / "hub"


def is_hf_model_downloaded(repo_id: str) -> bool:
    if repo_id == "none" or repo_id.startswith("ollama:"):
        return True
    folder_name = "models--" + repo_id.replace("/", "--")
    model_dir = hf_cache_dir() / folder_name
    snapshots = model_dir / "snapshots"
    if not snapshots.exists():
        return False
    for snap in snapshots.iterdir():
        if snap.is_dir():
            files = list(snap.iterdir())
            if any(f.name.endswith((".safetensors", ".npz", ".gguf", ".bin")) for f in files):
                return True
    return False


def free_disk_gb() -> float:
    usage = shutil.disk_usage(Path.home())
    return round(usage.free / (1024**3), 1)


def infer_stt_engine(model_id: str) -> str:
    lower = model_id.lower()
    if "parakeet" in lower:
        return "parakeet"
    if "whisper" in lower:
        return "whisper"
    if "qwen" in lower:
        return "qwen_asr"
    return "auto"


def serialize_catalog(
    loaded_stt: str | None = None,
    loaded_stt_models: list[str] | None = None,
    loaded_llm: str | None = None,
    ollama_models: list[str] | None = None,
) -> dict:
    loaded_stt_set = set(loaded_stt_models or [])
    if loaded_stt:
        loaded_stt_set.add(loaded_stt)

    stt_list = []
    for m in STT_MODELS:
        d = asdict(m)
        d["downloaded"] = is_hf_model_downloaded(m.id)
        d["loaded"] = m.id in loaded_stt_set
        stt_list.append(d)

    llm_list = []
    for m in LLM_MODELS:
        d = asdict(m)
        d["downloaded"] = is_hf_model_downloaded(m.id)
        d["loaded"] = m.id == loaded_llm
        llm_list.append(d)

    for om in ollama_models or []:
        om_id = f"ollama:{om}"
        llm_list.append(
            {
                "id": om_id,
                "name": f"Ollama: {om}",
                "kind": "llm",
                "engine": "ollama",
                "size_label": "lokalny",
                "description": "Model wykryty w lokalnej Ollamie.",
                "recommended": False,
                "downloaded": True,
                "loaded": om_id == loaded_llm,
            }
        )

    return {
        "stt": stt_list,
        "llm": llm_list,
        "free_disk_gb": free_disk_gb(),
    }
