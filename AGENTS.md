# AGENTS.md

Leidraad voor toekomstige agents die aan Dicteer werken.

## Doel

Dicteer is een kleine, lokale macOS-app waarmee Coen met één sneltoets (`⌃⌥T`) tekst kan inspreken. De tekst wordt automatisch opgeschoond, in het actieve tekstveld geplakt en op het klembord gezet. Alles lokaal, open source (MIT), zonder kosten of clouddiensten.

## Harde eisen

- Volledig lokaal: geen cloud-ASR, geen cloud-LLM, geen API-sleutels, geen telemetrie.
- Open source en gratis: alleen open modellen en open tools (Cohere Transcribe 2 Nano, qwen2.5 via Ollama, MLX, ffmpeg).
- Taal automatisch herkennen. Coen spreekt meestal Nederlands en Engels, af en toe Duits. Nooit forceren op één taal; gebruik `-l auto`.
- Snel en batterijzuinig: geen polling-timers op de achtergrond, geen permanente modellen in geheugen. Een korte dicteeractie moet binnen enkele seconden klaar zijn.
- Toggle, geen push-to-talk: één keer drukken start, nogmaals drukken stopt en verwerkt.
- De opgeschoonde tekst moet in het actieve veld komen én op het klembord blijven staan.
- Werken via Spotlight: de app is een accessory (`LSUIElement`) app zonder Dock-icoon en steelt geen focus.

## Architectuur

Eén Swift-bestand: `Sources/main.swift` (AppKit + AVFoundation + Carbon). Geen Xcode-project.

- **Hotkey**: Carbon `RegisterEventHotKey` voor `⌃⌥T` (`kVK_ANSI_T`, `controlKey | optionKey`).
- **Spotlight / Shortcuts**: URL-scheme `dicteer://toggle`; `application(_:open:)` toggelt. Bij openen van de app vanaf Spotlight terwijl die al draait, vangt `applicationShouldHandleReopen` de toggle op. Bij een koude start zonder `--background` start de app na 0,6 s automatisch met opnemen, tenzij een URL-event al is verwerkt.
- **Opnemen**: `AVAudioEngine` input tap schrijft naar een tijdelijk `.caf`-bestand. `isStarting` voorkomt dubbele start tijdens de asynchrone microfoontoestemming.
- **Transcriptie**: start `~/.local/bin/cohere-transcribe <bestand> -o <tmp> -l auto --clean`, leest `<naam>.txt`. Dit script gebruikt `mlx_audio.stt.generate` met model `mlx-community/cohere-transcribe-2.0-nano-8bit`. `--clean` zet `transcript_mode=clean`; de ruwe tekst gaat daarna nog door de LLM.
- **Opschonen**: HTTP POST naar `http://127.0.0.1:11434/api/chat`, model `qwen2.5:3b-instruct`, `keep_alive: 10m`, `temperature: 0`. Prompt uit `~/.local/share/transcribe/prompts/opschonen.txt` met ingebakken fallback. Bij fout of lege tekst: ruwe transcriptie gebruiken. De prompt bevat voorbeelden in NL, EN en DE en eist dat alle zinnen en informatie behouden blijven.
- **Ollama**: als `127.0.0.1:11434` niet bereikbaar is, start de app `/opt/homebrew/bin/ollama serve` en wacht kort.
- **Plakken**: `NSPasteboard` vullen, daarna Cmd+V via `CGEvent` (keycode 9). Alleen als `AXIsProcessTrusted()` waar is; anders blijft de tekst op het klembord staan en toont de HUD een melding. De Accessibility-prompt wordt maximaal één keer per app-run getoond.
- **UI**: `NSStatusItem` met menu en een niet-activerende `NSPanel` HUD onderin het scherm. Geen activatie, geen focusdiefstal.
- **Logging**: `~/Library/Logs/Dicteer.log` (tijd, events, ruwe transcriptie, opgeschoonde tekst, timings).

## Bestanden

- `Assets/AppIcon.icns`: app-icoon (SF Symbol `mic.fill` op blauw-cyaan verloop)
- `Assets/make-icon.swift`: genereert de 1024-px bron-PNG voor het icoon
- `Sources/main.swift`: volledige app
- `Info.plist`: bundle `com.coen.dicteer`, `LSUIElement`, icoon, microfoonbeschrijving, URL-scheme `dicteer`
- `build.sh`: compileert met `swiftc -O -swift-version 5` naar `/Applications/Dicteer.app` en doet ad-hoc codesign
- `com.coen.dicteer.plist`: LaunchAgent voor start bij inloggen met `--background`
- `~/.local/bin/cohere-transcribe`: externe CLI, geen deel van deze repo (zie hieronder)
- `~/.local/share/transcribe/prompts/opschonen.txt`: prompt, buiten de repo
- `~/Library/Logs/Dicteer.log`: runtime-log

## Testen

- Bouwen: `cd ~/Developer/dicteer && ./build.sh`
- Starten: `open -a /Applications/Dicteer.app --args --background`
- Toggle: `open "dicteer://toggle"` of via `osascript -e 'tell application "System Events" to key code 17 using {control down, option down}'`
- Log volgen: `tail -f ~/Library/Logs/Dicteer.log`
- Transcriptie los: `~/.local/bin/cohere-transcribe test.wav -o /tmp/out -l auto --clean`
- Opschonen los: `curl -s localhost:11434/api/chat -d '{"model":"qwen2.5:3b-instruct","stream":false,"messages":[{"role":"system","content":"..."},{"role":"user","content":"..."}]}'`
- Verwacht resultaat: log toont `opname gestart`, `opname gestopt, verwerken`, `transcribe exit=0 raw=...`, `cleanup ... output=...`, `klaar in ...s, tekst=...`, `finish trusted=...`.

## Valkuilen

- **Ad-hoc codesign en TCC**: elke rebuild verandert de cdhash en maakt bestaande Accessibility- en Microfoon-toestemmingen ongeldig. Er is geen Developer ID. Na een rebuild: `tccutil reset Accessibility com.coen.dicteer` en `tccutil reset Microphone com.coen.dicteer`, daarna Dicteer opnieuw toevoegen onder Systeeminstellingen → Privacy en veiligheid → Accessibility en de microfoonvraag toestaan. Probeer niet om een zelfondertekend certificaat in de trust store te zetten; dat gaf een vastlopende SecurityAgent-prompt en is teruggedraaid.
- **Geen geldige signing identity**: `security find-identity -v -p codesigning` is leeg. Blijf ad-hoc signeren.
- **Prompt kan duur zijn**: qwen2.5:3b opschonen duurt warm ongeveer 1 s. Houd de prompt kort en gebruik de bestaande voorbeelden; een uitgebreidere prompt maakt het trager en verhoogt het risico op weggelaten zinnen.
- **Opschonen mag niet samenvatten**: de prompt moet expliciet eisen dat alle zinnen en informatie behouden blijven. Eerder gooide het model zinnen weg bij een korte prompt.
- **Modelnamen**: Cohere MLX-model `mlx-community/cohere-transcribe-2.0-nano-8bit` (550 MB). Grote broer `mlx-community/cohere-transcribe-2.0-8bit` is verwijderd wegens ruimte. Ollama-model `qwen2.5:3b-instruct` (1,9 GB); `qwen3:4b` is verwijderd omdat het te lang nadacht.
- **Cohere CLI**: `~/.local/bin/cohere-transcribe` is een bash-wrapper om `mlx_audio.stt.generate`; vereist `PATH` met `~/.local/bin` en `/opt/homebrew/bin` (de app zet die zelf in het Process-environment).
- **Spotlight-focus**: test dat `open -a Dicteer` de frontmost app niet verandert; de app gebruikt `setActivationPolicy(.accessory)` en roept nergens `NSApp.activate` aan.
- **Microfoontoestemming**: bij `.notDetermined` vraagt de app toestemming; `open "dicteer://toggle"` direct na launch kan lang wachten op de dialoog. `isStarting` vangt dubbele toggles op.
- **Audio-formaat**: opnemen gebeurt in het hardware-formaat; `ffmpeg` in `cohere-transcribe` zet om naar 16 kHz mono.
- **Talen buiten Cohere**: voor talen buiten de 14 van Cohere is `~/.local/bin/transcribe` (whisper.cpp) nog beschikbaar, maar Dicteer zelf gebruikt alleen Cohere.

## ideeën / nog niet gebouwd

- Optionele tweede modus voor samenvatten van langere dictees.
- Instelbare sneltoets via menu.
- Extra engine-keuze (whisper) in de app.
- Betere HUD met audio-levelmeter.
- Reparatie van de TCC-ervaring bij rebuilds (bijv. een vast Developer ID-certificaat voor de gebruiker).
