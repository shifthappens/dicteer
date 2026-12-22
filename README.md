# Dicteer

Kleine macOS-menu-balk-app voor lokaal dicteren. Eén keer op de sneltoets drukken start de opname, nogmaals drukken stopt en verwerkt. De opgeschoonde tekst wordt in het actieve tekstveld geplakt en blijft op het klembord staan. Taal wordt automatisch herkend (o.a. Nederlands, Engels, Duits).

Alles gebeurt lokaal. Open source, MIT-licentie.

## Gebruik

- Sneltoets: `⌃⌥T` (Control + Option + T). Start en stop (toggle, geen push-to-talk).
- Via Spotlight: typ `Dicteer` en druk op Enter. De app start of toggelt de opname zonder focus te stelen.
- Of via een Shortcut: open URL `dicteer://toggle`.
- Menu-balkicoon: rechtsklik voor start/stop, laatste tekst opnieuw plakken, prompt openen, logboek, stoppen.

## Hoe het werkt

1. Neemt de microfoon op via AVAudioEngine.
2. Cohere Transcribe 2 Nano (MLX, 8-bit) transcribeert met automatische taaldetectie en `transcript_mode=clean`.
3. `qwen2.5:3b-instruct` via Ollama schoont de tekst op volgens `~/.local/share/transcribe/prompts/opschonen.txt`, zonder te vertalen.
4. De tekst gaat naar het klembord en wordt met Cmd+V geplakt in het veld waar de cursor staat.

## Afhankelijkheden

- `~/.local/bin/cohere-transcribe` (Cohere nano via `mlx-audio`, geïnstalleerd met `uv tool install mlx-audio`)
- `ffmpeg` (Homebrew)
- Ollama met model `qwen2.5:3b-instruct` (`brew services start ollama`)
- Toegang tot Microfoon en Accessibility voor Dicteer.app

## Bouwen

```bash
./build.sh
open -a /Applications/Dicteer.app --args --background
```

## Bestanden

- Bron: `Sources/main.swift`
- Log: `~/Library/Logs/Dicteer.log`
- Prompt: `~/.local/share/transcribe/prompts/opschonen.txt`

## Autostart bij inloggen

```bash
cp com.coen.dicteer.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.coen.dicteer.plist
```
