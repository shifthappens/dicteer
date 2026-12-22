# Dicteer

Kleine macOS-menu-balk-app voor lokaal en gratis dicteren. Eén keer op de sneltoets drukken start de opname, nogmaals drukken stopt en verwerkt (toggle, geen push-to-talk). De opgeschoonde tekst wordt in het actieve tekstveld geplakt en blijft op het klembord staan. De taal van de spreker wordt automatisch herkend, onder meer Nederlands, Engels en Duits.

Alles gebeurt lokaal. Geen cloud, geen API-sleutels, geen kosten. Open source onder de MIT-licentie.

## Snel aan de slag

- Sneltoets: `⌃⌥T` (Control + Option + T). Start en stop.
- Via Spotlight: typ `Dicteer` en druk op Enter. De app start of toggelt de opname zonder focus te stelen.
- Via een Shortcut: open URL `dicteer://toggle`.
- Menu-balkicoon: rechtsklik voor start/stop, laatste tekst opnieuw plakken, opschoonprompt openen, Accessibility-instellingen, logboek en stoppen.

## Werking

1. Neemt de standaard microfoon op met `AVAudioEngine` naar een tijdelijk `.caf`-bestand.
2. Roept `~/.local/bin/cohere-transcribe` aan: Cohere Transcribe 2 Nano (MLX, 8-bit) met `-l auto` en `--clean`.
3. Stuurt de ruwe transcriptie lokaal naar Ollama (`qwen2.5:3b-instruct`) met de prompt uit `~/.local/share/transcribe/prompts/opschonen.txt` om stopwoorden en versprekingen te verwijderen zonder te vertalen.
4. Zet de tekst op het klembord en plakt met een gesimuleerde Cmd+V in het veld waar de cursor staat. Zonder Accessibility-toegang blijft de tekst op het klembord staan.

De app is een `LSUIElement` (accessory) app: geen Dock-icoon, wordt nooit actief, en gebruikt daardoor geen focus. De HUD is een niet-activerend `NSPanel`.

## Afhankelijkheden

- `~/.local/bin/cohere-transcribe` (Cohere nano via `mlx-audio`; te installeren met `uv tool install mlx-audio`)
- `ffmpeg` via Homebrew
- Ollama met model `qwen2.5:3b-instruct` (`brew services start ollama`, daarna `ollama pull qwen2.5:3b-instruct`)
- Toegang tot Microfoon en Accessibility voor `Dicteer.app`

De app start de Ollama-server zelf als die niet bereikbaar is, en valt terug op de ruwe transcriptie als opschonen niet lukt.

## Bouwen en starten

```bash
./build.sh
open -a /Applications/Dicteer.app --args --background
```

De app staat daarna in `/Applications/Dicteer.app`. Automatisch starten bij inloggen:

```bash
cp com.coen.dicteer.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.coen.dicteer.plist
```

## Bestanden en logboek

- Bron: `Sources/main.swift`
- Logboek: `~/Library/Logs/Dicteer.log`
- Prompt: `~/.local/share/transcribe/prompts/opschonen.txt`
- Opnamen (tijdelijk): `$TMPDIR/dicteer-*.caf`

## Toestemmingen en code signing

De app wordt lokaal ad-hoc gesigned (`codesign --sign -`). De designated requirement is daardoor de cdhash van de binary. Elke rebuild geeft een nieuwe hash, waarna macOS de bestaande Microfoon- en Accessibility-toestemmingen als ongeldig ziet. Na een rebuild moet je Dicteer daarom opnieuw toevoegen onder Systeeminstellingen → Privacy en veiligheid → Accessibility en de Microfoon-toestemming opnieuw geven. Resetten kan met:

```bash
tccutil reset Accessibility com.coen.dicteer
tccutil reset Microphone com.coen.dicteer
```

## Beperkingen

- Alleen 14 talen voor Cohere (o.a. Nederlands, Engels, Duits, Frans, Spaans); voor andere talen is de bestaande whisper-CLI er nog.
- Geen push-to-talk; bewust een toggle.
- De eerste zin na een stilte kan een spatie of kleine afwijking hebben; Cohere doet de taalherkenning per chunk.
- Geen samenvatting van lange gesprekken; Dicteer is voor dictee. Anarlog doet gespreksnotulen.
