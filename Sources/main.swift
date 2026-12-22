import AppKit
import AVFoundation
import Carbon

let home = NSHomeDirectory()
let logURL = URL(fileURLWithPath: home + "/Library/Logs/Dicteer.log")
let promptURL = URL(fileURLWithPath: home + "/.local/share/transcribe/prompts/opschonen.txt")
let cohereURL = URL(fileURLWithPath: home + "/.local/bin/cohere-transcribe")
let llmModel = "qwen2.5:3b-instruct"
let fallbackPrompt = "Je schoont ingesproken tekst op voor gebruik in een tekstveld. Houd de taal van de spreker en vertaal nooit. Verwijder alleen stopwoorden, herhalingen en versprekingen; herstel zelfcorrecties. Behoud alle zinnen en alle informatie, ook triviale. Maak vloeiende zinnen met leestekens. Geef alleen de tekst terug."

func logLine(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    let line = "[\(stamp)] \(message)\n"
    if let data = line.data(using: .utf8) {
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }
    NSLog("%@", message)
}

final class HUD {
    private let panel: NSPanel
    private let label: NSTextField
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 48),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 280, height: 48))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true

        label = NSTextField(labelWithString: "")
        label.alignment = .center
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
        ])
        panel.contentView = effect
    }

    func show(_ text: String, color: NSColor = .labelColor) {
        hideWork?.cancel()
        label.stringValue = text
        label.textColor = color
        let width = max(240, min(700, label.intrinsicContentSize.width + 44))
        panel.setContentSize(NSSize(width: width, height: 48))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - width / 2, y: frame.minY + 96))
        }
        panel.orderFrontRegardless()
    }

    func hide(after seconds: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func hideNow() {
        hideWork?.cancel()
        panel.orderOut(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private let hud = HUD()

    private var engine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var recordingURL: URL?
    private var isRecording = false
    private var isStarting = false
    private var isProcessing = false
    private var handledURL = false
    private var lastText: String?
    private var ollamaStarting = false
    private var promptedAccessibility = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        logLine("start args=\(CommandLine.arguments)")
        setupStatusItem()
        registerHotKey()
        let background = CommandLine.arguments.contains("--background")
        if background {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.hud.hideNow() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if !self.handledURL { self.toggle() }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == "dicteer" }) else { return }
        handledURL = true
        logLine("url open \(urls)")
        toggle()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        logLine("reopen")
        toggle()
        return false
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Dicteer")
        let menu = NSMenu()
        let header = NSMenuItem(title: "Dicteer — ⌃⌥T", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        toggleItem = NSMenuItem(title: "Start dicteren", action: #selector(toggleAction), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        let pasteItem = NSMenuItem(title: "Laatste tekst opnieuw plakken", action: #selector(pasteLastAction), keyEquivalent: "")
        pasteItem.target = self
        menu.addItem(pasteItem)
        menu.addItem(.separator())
        let promptItem = NSMenuItem(title: "Open opschoonprompt", action: #selector(openPromptAction), keyEquivalent: "")
        promptItem.target = self
        menu.addItem(promptItem)
        let accessItem = NSMenuItem(title: "Toegang tot Accessibility…", action: #selector(openAccessibilityAction), keyEquivalent: "")
        accessItem.target = self
        menu.addItem(accessItem)
        let logItem = NSMenuItem(title: "Open logboek", action: #selector(openLogAction), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Stop Dicteer", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
        statusItem.button?.toolTip = "Dicteer — ⌃⌥T of zoek ‘Dicteer’ in Spotlight"
    }

    private func registerHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let install = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let userData = userData else { return noErr }
            let app = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            var id = EventHotKeyID()
            if let event = event {
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            }
            if id.id == 1 { DispatchQueue.main.async { app.toggle() } }
            return noErr
        }, 1, &eventType, pointer, &hotKeyHandler)
        let hotKeyID = EventHotKeyID(signature: OSType(0x44494354), id: 1)
        let reg = RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        logLine("hotkey install=\(install) register=\(reg)")
    }

    private func updateIcon() {
        if isRecording {
            statusItem.button?.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Dicteer neemt op")
            statusItem.button?.contentTintColor = .systemRed
            toggleItem?.title = "Stop en verwerk"
        } else if isProcessing {
            statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Dicteer verwerkt")
            statusItem.button?.contentTintColor = .systemOrange
            toggleItem?.title = "Bezig…"
        } else {
            statusItem.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Dicteer")
            statusItem.button?.contentTintColor = nil
            toggleItem?.title = "Start dicteren"
        }
    }

    @objc private func toggleAction() { toggle() }

    func toggle() {
        if isProcessing || isStarting {
            logLine("toggle genegeerd: bezig")
            return
        }
        if isRecording { stopRecording() } else { startRecording() }
    }

    private func startRecording() {
        isStarting = true
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            isStarting = false
            beginRecording()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    self.isStarting = false
                    if granted { self.beginRecording() } else { self.micDenied() }
                }
            }
        default:
            isStarting = false
            micDenied()
        }
    }

    private func micDenied() {
        logLine("microfoon-toegang geweigerd")
        hud.show("Microfoon-toegang nodig", color: .systemRed)
        hud.hide(after: 4)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    private func beginRecording() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dicteer-\(UUID().uuidString).caf")
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            logLine("ongeldig microfoonformaat")
            hud.show("Geen microfoon gevonden", color: .systemRed)
            hud.hide(after: 3)
            return
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                do { try file.write(from: buffer) } catch { logLine("schrijffout \(error)") }
            }
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.audioFile = file
            self.recordingURL = url
            self.isRecording = true
            updateIcon()
            hud.show("● Opnemen…  ⌃⌥T om te stoppen", color: .systemRed)
            logLine("opname gestart")
        } catch {
            logLine("start opname mislukt \(error)")
            input.removeTap(onBus: 0)
            hud.show("Opname mislukt", color: .systemRed)
            hud.hide(after: 3)
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        audioFile = nil
        updateIcon()
        guard let url = recordingURL else { return }
        recordingURL = nil
        isProcessing = true
        updateIcon()
        hud.show("Even transcriberen…")
        let started = Date()
        logLine("opname gestopt, verwerken")

        DispatchQueue.global(qos: .userInitiated).async {
            let raw = self.transcribe(url)
            guard !raw.isEmpty else {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.updateIcon()
                    self.hud.show("Geen spraak herkend", color: .systemOrange)
                    self.hud.hide(after: 2.5)
                }
                return
            }
            DispatchQueue.main.async { self.hud.show("Opschonen…") }
            let cleaned = self.cleanup(raw)
            let seconds = Date().timeIntervalSince(started)
            DispatchQueue.main.async {
                self.isProcessing = false
                self.finish(cleaned, seconds: seconds)
            }
        }
    }

    private func transcribe(_ url: URL) -> String {
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("dicteer-out-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: outDir)
            try? FileManager.default.removeItem(at: url)
        }
        guard FileManager.default.isExecutableFile(atPath: cohereURL.path) else {
            logLine("cohere-transcribe ontbreekt")
            return ""
        }
        let process = Process()
        process.executableURL = cohereURL
        process.arguments = [url.path, "-o", outDir.path, "-l", "auto", "--clean"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            logLine("transcribe start mislukt \(error)")
            return ""
        }
        let base = url.deletingPathExtension().lastPathComponent
        let txtURL = outDir.appendingPathComponent(base + ".txt")
        let text = ((try? String(contentsOf: txtURL, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        logLine("transcribe exit=\(process.terminationStatus) raw=\(text)")
        return text
    }

    private func cleanup(_ raw: String) -> String {
        ensureOllama()
        let prompt = (try? String(contentsOf: promptURL, encoding: .utf8)) ?? fallbackPrompt
        let payload: [String: Any] = [
            "model": llmModel,
            "stream": false,
            "keep_alive": "10m",
            "options": ["temperature": 0, "num_predict": 512],
            "messages": [
                ["role": "system", "content": prompt],
                ["role": "user", "content": raw],
            ],
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return raw }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/chat")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let semaphore = DispatchSemaphore(value: 0)
        var result: String?
        let started = Date()
        URLSession.shared.dataTask(with: request) { data, _, error in
            defer { semaphore.signal() }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let message = json["message"] as? [String: Any],
               let content = message["content"] as? String {
                result = content
            } else if let error = error {
                logLine("ollama fout \(error)")
            }
        }.resume()
        _ = semaphore.wait(timeout: .now() + 35)
        guard var text = result?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            logLine("opschonen overgeslagen, ruwe tekst used")
            return raw
        }
        for prefix in ["Uit: ", "Output: ", "Tekst: "] {
            if text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        }
        if text.hasPrefix("\"") && text.hasSuffix("\"") && text.count > 1 {
            text = String(text.dropFirst().dropLast())
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        logLine(String(format: "cleanup %.2fs output=%@", Date().timeIntervalSince(started), text))
        return text.isEmpty ? raw : text
    }

    private func ensureOllama() {
        if ollamaReachable() { return }
        if !ollamaStarting {
            ollamaStarting = true
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ollama")
            process.arguments = ["serve"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                logLine("ollama serve gestart")
            } catch {
                logLine("kon ollama niet starten \(error)")
            }
        }
        for _ in 0..<24 {
            if ollamaReachable() { ollamaStarting = false; return }
            Thread.sleep(forTimeInterval: 0.25)
        }
        ollamaStarting = false
        logLine("ollama niet bereikbaar")
    }

    private func ollamaReachable() -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!)
        request.timeoutInterval = 0.5
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        URLSession.shared.dataTask(with: request) { _, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 { reachable = true }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 1.0)
        return reachable
    }

    private func finish(_ text: String, seconds: TimeInterval) {
        lastText = text
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        logLine(String(format: "klaar in %.2fs, tekst=%@", seconds, text))
        updateIcon()
        logLine("finish trusted=\(AXIsProcessTrusted())")
        if AXIsProcessTrusted() {
            hud.show("Klaar — geplakt en op klembord")
            hud.hide(after: 1.3)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.pasteFromClipboard() }
        } else {
            hud.show("Staat op klembord. Accessibility-toegang nodig om direct te plakken.", color: .systemOrange)
            hud.hide(after: 5)
            if !promptedAccessibility {
                promptedAccessibility = true
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                AXIsProcessTrustedWithOptions(options)
            }
        }
    }

    private func pasteFromClipboard() {
        guard AXIsProcessTrusted() else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        usleep(30000)
        up.post(tap: .cghidEventTap)
    }

    @objc private func pasteLastAction() {
        guard let text = lastText, !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if AXIsProcessTrusted() {
            pasteFromClipboard()
        } else {
            hud.show("Staat op klembord", color: .systemOrange)
            hud.hide(after: 2)
        }
    }

    @objc private func openPromptAction() {
        NSWorkspace.shared.open(promptURL)
    }

    @objc private func openAccessibilityAction() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func openLogAction() {
        NSWorkspace.shared.open(logURL)
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
