# Mamrot

W pełni lokalna aplikacja do dyktowania i poprawiania tekstu dla macOS (Apple Silicon), wykorzystująca wyłącznie lokalne modele na silniku Apple MLX.

## Co potrafi

- **Globalny skrót `⌥ + Spacja` (oba tryby działania)**:
  - krótkie kliknięcie: włącza nagrywanie, kolejne kliknięcie zatrzymuje i wkleja tekst,
  - przytrzymanie: nagrywa dopóki trzymasz klawisze, puszczenie zatrzymuje i wkleja tekst,
  - `Esc`: natychmiast anuluje nagrywanie.
- **Pływające okienko z wizualizacją głosu**, które nie zabiera kursora aktywnemu programowi.
- **Wklejanie w miejsce kursora + zawsze kopia w schowku** (jeśli kursor nigdzie nie stoi, tekst trafia bezpiecznie tylko do schowka).
- **Tryby z podglądem i edycją promptów**: gotowe tryby (`Zwykły`, `Mail`, `Notatka`), możliwość tworzenia własnych trybów oraz słownik własnych nazw.
- **Wybór i testowanie lokalnych modeli (w tym Podwójne ucho)**: domyślnie **Parakeet TDT v3 + Whisper Large v3 Turbo** (oba modele mowy naraz z szybką detekcją języka) + **Bielik v3 4.5B**, z możliwością przełączania na Qwen3-ASR, Bielik 11B v3.2, Qwen 3.5 (2B/4B/9B), Qwen 3, Gemmę 4 lub modele z lokalnej Ollamy.
- **Historia i laboratorium porównawcze**: każde nagranie możesz przepuścić przez inne modele i porównać wynik oraz czas.

## Wymagania

- Mac z procesorem Apple Silicon (M1/M2/M3/M4) i macOS 14+
- Xcode Command Line Tools (`swift`)
- [`uv`](https://docs.astral.sh/uv/) (do środowiska Python 3.12 i Apple MLX)

## Instalacja i uruchomienie

```bash
# 1. Przygotuj lokalny silnik AI (Apple MLX)
cd engine && uv sync --python 3.12 && cd ..

# 2. Zbuduj aplikację macOS i zainstaluj ją w folderze Aplikacje
./scripts/build_app.sh --install

# 3. Uruchom Mamrot z folderu Aplikacje (lub Spotlighta)
open /Applications/Mamrot.app
```

Przy pierwszym uruchomieniu nadaj w Ustawieniach systemu macOS dwa uprawnienia dla **Mamrot**:
1. **Mikrofon**
2. **Ułatwienia dostępu (Accessibility)** - wymagane do skrótu `⌥ + Spacja` i wklejania tekstu.
