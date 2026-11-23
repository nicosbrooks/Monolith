import SwiftUI
import AVFoundation
import Speech
import UniformTypeIdentifiers

/// Where the audio thread writes. Kept apart from the recorder so the tap never touches main-actor state.
nonisolated private final class AudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var feeder: Feeder?

    func set(file: AVAudioFile?) { lock.withLock { self.file = file } }
    func set(request: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { self.request = request } }
    func set(feeder: Feeder?) { lock.withLock { self.feeder = feeder } }
    func write(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            try? file?.write(from: buffer)
            request?.append(buffer)
            feeder?.feed(buffer)
        }
    }
}

/// Hands microphone audio to SpeechAnalyzer, converted to the format its model wants. Runs on the audio thread.
nonisolated final class Feeder: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation

    init(from: AVAudioFormat, to: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation) {
        converter = from == to ? nil : AVAudioConverter(from: from, to: to)
        format = to
        self.input = input
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { input.yield(AnalyzerInput(buffer: buffer)); return }
        let frames = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 512
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() { input.finish() }
}

/// Apple's newer on-device speech model (SpeechAnalyzer, iOS 26). Faster and more accurate on long-form
/// speech than SFSpeechRecognizer, with no one-minute limit, so a whole lecture is one stream.
enum LiveSpeech {
    /// A transcriber for this language whose model is on the device, or nil (the recorder then uses the
    /// older recognizer). A supported language that isn't downloaded yet starts downloading for next time.
    static func transcriber() async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
        switch await AssetInventory.status(forModules: [t]) {
        case .installed: return t
        case .supported, .downloading:
            Task.detached { try? await AssetInventory.assetInstallationRequest(supporting: [t])?.downloadAndInstall() }
            return nil
        default: return nil
        }
    }

    /// A finished result as sentence-sized lines, each with the time its first word was said.
    nonisolated static func lines(_ text: AttributedString) -> [(start: Double, text: String)] {
        var out: [(start: Double, text: String)] = []
        var cur = "", start = 0.0
        for run in text.runs {
            let piece = String(text[run.range].characters)
            if cur.trimmingCharacters(in: .whitespaces).isEmpty, let range = run.audioTimeRange { start = range.start.seconds }
            cur += piece
            if piece.trimmingCharacters(in: .whitespaces).last.map({ ".?!".contains($0) }) == true || cur.count > 220 {
                let line = cur.trimmingCharacters(in: .whitespaces)
                if !line.isEmpty { out.append((start, line)) }
                cur = ""
            }
        }
        let line = cur.trimmingCharacters(in: .whitespaces)
        if !line.isEmpty { out.append((start, line)) }
        return out
    }
}

/// Records a lecture to an audio file while transcribing it live, on device.
@Observable
final class LectureRecorder {
    private(set) var item: Item?
    private(set) var isRecording = false
    /// False when speech recognition is off or unavailable; the audio is still recorded.
    private(set) var transcribing = false
    private(set) var elapsed: Double = 0
    private(set) var live = "" // words not yet final
    var error: String?

    private let engine = AVAudioEngine()
    private let sink = AudioSink()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var segmentStart: Double = 0
    private var startedAt = Date()
    private var timer: Timer?
    private var starting = false
    /// This stretch of audio, when adding to a lecture that already has a recording.
    private var part: URL?
    /// Goes up whenever recognition restarts or ends, so late answers from an older request are ignored.
    private var run = 0
    /// Recognition attempts in a row that ended at once with nothing.
    private var misses = 0
    private let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    /// The newer speech model, while it's the one listening.
    private var analyzer: SpeechAnalyzer?
    private var feeder: Feeder?
    private var listening: Task<Void, Never>?

    init() {
        // A phone call, Siri, or the microphone changing (AirPods in or out) stops the engine. Save what we have.
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began, self?.isRecording == true { self?.stop() } }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isRecording == true { self?.stop() } }
        }
    }

    func start(_ item: Item) {
        guard !isRecording, !starting else { return }
        starting = true
        Task {
            defer { starting = false }
            guard await AVAudioApplication.requestRecordPermission() else {
                error = "Microphone access is off. Turn it on in Settings → Apps → Monolith."
                return
            }
            let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            let transcriber = speech == .authorized ? await LiveSpeech.transcriber() : nil
            do {
                try await begin(item, transcribe: speech == .authorized, with: transcriber)
            } catch {
                self.error = "Couldn’t start recording. \(error.localizedDescription)"
                stop()
            }
        }
    }

    private func begin(_ item: Item, transcribe: Bool, with transcriber: SpeechTranscriber?) async throws {
        settle()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "No microphone is available."]) }
        // Recording again into a lecture that has audio: keep the earlier audio and join this stretch on when it stops.
        let hasAudio = item.audioURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let name = hasAudio ? "\(item.id.uuidString)-part-\(Int(Date.now.timeIntervalSince1970)).caf" : "\(item.id.uuidString).caf"
        let url = Storage.audio.appending(path: name)
        sink.set(file: try AVAudioFile(forWriting: url, settings: format.settings))
        if hasAudio { part = url } else { item.audioFile = name; part = nil }

        self.item = item
        startedAt = .now
        elapsed = item.duration
        misses = 0
        transcribing = false
        if let transcriber, await analyze(with: transcriber, from: format) {
            // The newer model is listening.
        } else if transcribe { newRequest() }

        let sink = sink
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in sink.write(buffer) }
        engine.prepare()
        try engine.start()
        isRecording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let item = self.item else { return }
                self.elapsed = item.duration + Date.now.timeIntervalSince(self.startedAt)
            }
        }
    }

    /// Starts SpeechAnalyzer on the microphone. False if it can't run, so the older recognizer takes over.
    private func analyze(with transcriber: SpeechTranscriber, from mic: AVAudioFormat) async -> Bool {
        guard let wanted = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return false }
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do { try await analyzer.start(inputSequence: stream) } catch { return false }
        let feeder = Feeder(from: mic, to: wanted, input: input)
        self.analyzer = analyzer
        self.feeder = feeder
        sink.set(feeder: feeder)
        transcribing = true
        // Times from the analyzer count from the start of this stretch of audio.
        segmentStart = item?.duration ?? 0
        run += 1
        let mine = run
        listening = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let lines = result.isFinal ? LiveSpeech.lines(result.text) : []
                    let text = String(result.text.characters)
                    guard let self, self.run == mine else { return }
                    if result.isFinal { self.commit(lines); self.live = "" } else { self.live = text }
                }
            } catch {
                // Keep recording audio; whatever was heard is already written down.
                guard let self, self.run == mine else { return }
                self.transcribing = false
            }
        }
        return true
    }

    /// One recognition request per stretch of speech; a new one starts when the last ends.
    private func newRequest() {
        guard let recognizer, recognizer.isAvailable else { transcribing = false; return }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        request = r
        sink.set(request: r)
        transcribing = true
        segmentStart = isRecording ? (item?.duration ?? 0) + Date.now.timeIntervalSince(startedAt) : elapsed
        run += 1
        let mine = run
        let began = Date.now
        task = recognizer.recognitionTask(with: r) { [weak self] result, err in
            let text = result?.bestTranscription.formattedString ?? ""
            let ended = result?.isFinal == true || err != nil
            let lines = ended ? (result.map { LectureRecorder.lines($0.bestTranscription) } ?? []) : []
            Task { @MainActor in self?.heard(mine, text: text, ended: ended, lines: lines, began: began) }
        }
    }

    private func heard(_ mine: Int, text: String, ended: Bool, lines: [(start: Double, text: String)], began: Date) {
        guard run == mine else { return }
        guard ended else {
            // Some recognizers start over after a long pause. Keep what was there rather than lose it.
            if live.count > 40, text.count < live.count / 2 {
                commit([(0, live)])
                segmentStart = (item?.duration ?? 0) + (isRecording ? Date.now.timeIntervalSince(startedAt) : 0)
            }
            live = text
            return
        }
        // Sentences with their own times if we got them; otherwise whatever text there is.
        commit(!lines.isEmpty ? lines : !text.isEmpty ? [(0, text)] : !live.isEmpty ? [(0, live)] : [])
        live = ""
        run += 1
        guard isRecording else { return }
        // If recognition keeps ending straight away with nothing, it isn't going to work. Keep recording the audio.
        misses = text.isEmpty && Date.now.timeIntervalSince(began) < 2 ? misses + 1 : 0
        if misses < 4 {
            newRequest()
        } else {
            request = nil
            sink.set(request: nil)
            transcribing = false
        }
    }

    private func commit(_ lines: [(start: Double, text: String)]) {
        guard let item, !lines.isEmpty else { return }
        item.transcript.append(contentsOf: lines.map { Segment(start: segmentStart + $0.start, text: $0.text) })
        item.touch()
    }

    /// Writes down anything still waiting from the last recording, and stops listening for more of it.
    private func settle() {
        if !live.isEmpty { commit([(0, live)]) }
        live = ""
        run += 1
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if engine.isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        if let item, isRecording {
            item.duration += Date.now.timeIntervalSince(startedAt)
            item.touch()
        }
        isRecording = false
        transcribing = false
        sink.set(file: nil)
        sink.set(request: nil)
        sink.set(feeder: nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        // Let the recognizer hand over its final wording. If it doesn't answer, keep what was on screen.
        let mine = run
        if let analyzer {
            feeder?.finish()
            let listening = listening
            self.analyzer = nil; feeder = nil; self.listening = nil
            Task {
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
                await listening?.value
                if run == mine { settle() }
            }
        } else {
            request?.endAudio()
            task?.finish()
            request = nil
            Task {
                try? await Task.sleep(for: .seconds(3))
                if run == mine { settle() }
            }
        }
        if let part, let item {
            self.part = nil
            Task { await join(part, into: item) }
        }
    }

    /// Adds a new stretch of audio to the end of a lecture's recording.
    private func join(_ part: URL, into item: Item) async {
        guard let old = item.audioURL else { return }
        let both = AVMutableComposition()
        do {
            guard let track = both.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
            var at = CMTime.zero
            for url in [old, part] {
                let asset = AVURLAsset(url: url)
                guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
                let length = try await asset.load(.duration)
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: at)
                at = at + length
            }
            let name = "\(item.id.uuidString)-\(Int(Date.now.timeIntervalSince1970)).m4a"
            guard let export = AVAssetExportSession(asset: both, presetName: AVAssetExportPresetAppleM4A) else { throw CocoaError(.fileWriteUnknown) }
            try await export.export(to: Storage.audio.appending(path: name), as: .m4a)
            item.audioFile = name
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.removeItem(at: part)
        } catch {
            // Both files stay on disk and the lecture keeps playing the earlier one.
            self.error = "The new audio was saved, but couldn’t be joined to the earlier recording."
        }
    }

    /// A transcription as sentence-sized lines with their start times.
    nonisolated static func lines(_ t: SFTranscription) -> [(start: Double, text: String)] {
        var out: [(start: Double, text: String)] = []
        var cur = "", start = 0.0
        for s in t.segments {
            if cur.isEmpty { start = s.timestamp }
            cur += (cur.isEmpty ? "" : " ") + s.substring
            if s.substring.last.map({ ".?!".contains($0) }) == true || cur.count > 220 {
                out.append((start, cur))
                cur = ""
            }
        }
        if !cur.isEmpty { out.append((start, cur)) }
        return out
    }

    /// Transcribes an audio file after the fact, e.g. a recording sent from the watch.
    static func transcribe(_ url: URL) async -> [Segment] {
        // The newer model reads a file much faster than real time.
        if let t = await LiveSpeech.transcriber(), let file = try? AVAudioFile(forReading: url) {
            let analyzer = SpeechAnalyzer(modules: [t])
            let collect = Task { () -> [(start: Double, text: String)] in
                var out: [(start: Double, text: String)] = []
                do { for try await r in t.results where r.isFinal { out += LiveSpeech.lines(r.text) } } catch {}
                return out
            }
            do {
                if let end = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: end) }
                else { await analyzer.cancelAndFinishNow() }
                let lines = await collect.value
                if !lines.isEmpty { return lines.map { Segment(start: $0.start, text: $0.text) } }
            } catch {
                collect.cancel()
            }
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { return [] }
        let r = SFSpeechURLRecognitionRequest(url: url)
        r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        r.addsPunctuation = true
        let lines: [(start: Double, text: String)] = await withCheckedContinuation { c in
            var done = false
            recognizer.recognitionTask(with: r) { result, err in
                guard !done else { return }
                if let result, result.isFinal {
                    done = true
                    c.resume(returning: LectureRecorder.lines(result.bestTranscription))
                } else if err != nil {
                    done = true
                    c.resume(returning: [])
                }
            }
        }
        return lines.map { Segment(start: $0.start, text: $0.text) }
    }
}

/// Plays a lecture's audio and says whether it's playing, so the button can show it.
@Observable
final class Playback: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    private var player: AVAudioPlayer?
    private var url: URL?
    var position: Double { player?.currentTime ?? 0 }
    var duration: Double { player?.duration ?? 0 }

    func toggle(_ url: URL) {
        if isPlaying { pause() } else { play(url, from: self.url == url ? player?.currentTime ?? 0 : 0) }
    }

    func play(_ url: URL, from t: Double) {
        if self.url != url || player == nil {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            self.url = url
        }
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.currentTime = min(max(0, t), max(0, player.duration - 0.1))
        isPlaying = player.play()
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func seek(_ time: Double, in url: URL) {
        if self.url != url || player == nil {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            self.url = url
        }
        guard let player else { return }
        player.currentTime = min(max(0, time), max(0, player.duration - 0.1))
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.isPlaying = false }
    }
}

/// A recording, like Granola or Hark: title and when, then its Summary or Transcript, with the player held at the
/// foot of the screen. Before there's audio it's one big Record button; while recording, the clock and the words as
/// they're heard, with Stop at the foot. No boxes, no lines.
struct LectureView: View {
    @Bindable var item: Item
    @Environment(LectureRecorder.self) private var recorder
    @Environment(Router.self) private var router
    @State private var playback = Playback()
    @State private var pane: Pane?
    @State private var working = false
    @State private var notesError: String?
    @State private var scrubPosition: Double?
    @State private var scrubbing = false
    @State private var importing = false
    @State private var transcribing = false
    @Environment(\.dismiss) private var dismiss

    private enum Pane: String, CaseIterable { case summary = "Summary", transcript = "Transcript" }
    /// Summary first once there is one; until then, the words.
    private var shownPane: Pane { pane ?? (item.studyNotes == nil ? .transcript : .summary) }
    private var recordingThis: Bool { recorder.isRecording && recorder.item?.id == item.id }
    private var hasAudio: Bool { item.audioFile != nil }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if recordingThis { live }
                    else if !hasAudio && item.transcript.isEmpty { start }
                    else {
                        if !item.transcript.isEmpty { switcher.padding(.top, 22).padding(.bottom, 14) }
                        else { Spacer().frame(height: 22) }
                        switch shownPane {
                        case .summary: summary
                        case .transcript: transcript(proxy)
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, Space.page + 4)
                .padding(.top, 4).padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
        }
        .paper()
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Group {
                if recordingThis { stopBar }
                else if let url = item.audioURL { player(url) }
            }
            .padding(.horizontal, 14).padding(.bottom, 8).padding(.top, 16)
            .background {
                LinearGradient(stops: [.init(color: Theme.paper.opacity(0), location: 0), .init(color: Theme.paper, location: 0.4)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
        }
        .onChange(of: item.title) { item.touch() }
        .onDisappear { playback.stop(); Toaster.shared.lift = 0 }
        .onChange(of: recordingThis) { if recordingThis { playback.stop() } }
        .onAppear(perform: measure)
        // The player or Stop sits at the foot; toasts go above it.
        .onChange(of: hasAudio || recordingThis, initial: true) { Toaster.shared.lift = hasAudio || recordingThis ? 110 : 0 }
        // The web app's recording menu: Record again, Transcribe again, Upload audio, then Pin and Delete.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ItemMenu(item: item, onDelete: { dismiss() }, extra: AnyView(Group {
                        if hasAudio && !recorder.isRecording {
                            Button("Record again", systemImage: "mic") { playback.stop(); recorder.start(item) }
                            Button(transcribing ? "Transcribing…" : "Transcribe again", systemImage: "captions.bubble") { Task { await retranscribe() } }
                                .disabled(transcribing)
                        }
                        if !recordingThis && hasAudio {
                            Button("Upload audio", systemImage: "square.and.arrow.up") { importing = true }
                        }
                        if item.studyNotes != nil && !item.transcript.isEmpty {
                            Button(working ? "Writing summary…" : "Write summary again", systemImage: "arrow.clockwise") { Task { await makeNotes() } }
                                .disabled(working)
                        }
                    }))
                } label: { Icon.more }
                .accessibilityLabel("More options")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            guard case .success(let src) = result else { return }
            Task { await useAudio(src) }
        }
    }

    // MARK: Header: where it lives, the title, and when · how long · how many words.

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.folder ?? "Recordings").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            TextField("Untitled recording", text: $item.title, axis: .vertical)
                .font(.system(size: 30, weight: .bold)).tracking(-0.5)
                .onChange(of: item.title) { if item.title.contains(where: \.isNewline) { item.title = item.title.filter { !$0.isNewline } } }
            Text(meta).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var meta: String {
        let words = item.transcript.reduce(0) { $0 + $1.text.split(separator: " ").count }
        let length = recordingThis ? nil : (item.duration > 0 ? item.duration.clock : nil)
        return [item.createdAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()),
                length, words > 0 ? "\(words.formatted()) words" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Before any audio: one clear way to start, and the other way in beneath it.

    private var start: some View {
        VStack(spacing: 14) {
            Button { Haptics.tap(); recorder.start(item) } label: {
                Image(systemName: "mic.fill").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 84, height: 84).background(.red, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(recorder.isRecording)
            .accessibilityLabel("Record")
            Text(recorder.isRecording ? "Another recording is running" : "Record").font(.headline)
            Text("Transcribed on this iPhone as you talk. Nothing leaves it.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Upload audio instead") { importing = true }
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.top, 6)
                .disabled(recorder.isRecording)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
    }

    // MARK: While recording: the clock, then the words as they come.

    private var live: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(.red).frame(width: 10, height: 10)
                    .phaseAnimator([1.0, 0.3]) { c, o in c.opacity(o) } animation: { _ in .easeInOut(duration: 0.9) }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                Text(recorder.elapsed.clock).font(.system(size: 44, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            .padding(.top, 24)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(item.transcript.suffix(40).enumerated()), id: \.offset) { _, seg in
                    Text(seg.text).foregroundStyle(.secondary)
                }
                if !recorder.live.isEmpty {
                    Text(recorder.live).foregroundStyle(.primary)
                } else if item.transcript.isEmpty {
                    Text("Listening…").foregroundStyle(.tertiary)
                }
            }
            .lineSpacing(3)
        }
    }

    private var stopBar: some View {
        Button { Haptics.success(); recorder.stop() } label: {
            Label("Stop recording", systemImage: "stop.fill").font(.headline)
                .frame(maxWidth: .infinity).frame(height: 54)
                .foregroundStyle(.white)
                .background(.red, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    // MARK: Summary and Transcript

    private var switcher: some View {
        HStack(spacing: 6) {
            ForEach(Pane.allCases, id: \.self) { p in
                let on = shownPane == p
                Button { Haptics.tap(); withAnimation(.snappy) { pane = p } } label: {
                    Text(p.rawValue).font(.subheadline.weight(on ? .semibold : .medium))
                        .padding(.horizontal, 14).frame(height: 34)
                        .foregroundStyle(on ? Theme.paper : .secondary)
                        .background(on ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Theme.wash), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let notes = item.studyNotes {
                MarkdownBlocks(markdown: notes, roomy: true)
            } else if item.transcript.isEmpty {
                Text(transcribing ? "Transcribing…" : "No words yet. Transcribe it from ⋯ to get a summary.").foregroundStyle(.secondary)
            } else if Assistant.isAvailable {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Key points and to-dos from what was said, written on this iPhone.").foregroundStyle(.secondary)
                    Button { Task { await makeNotes() } } label: {
                        Text(working ? "Writing summary…" : "Write summary").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(working)
                    if let notesError { Text(notesError).font(.footnote).foregroundStyle(.secondary) }
                }
            } else {
                Text(Assistant.ModelError.unavailable.localizedDescription).foregroundStyle(.secondary)
            }
            if Assistant.isAvailable && !item.transcript.isEmpty {
                Button { router.ask(question: "", about: item) } label: {
                    HStack(spacing: 10) {
                        MarkIcon(size: 16)
                        Text("Ask about this recording")
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: Space.row).contentShape(.rect)
                }
                .buttonStyle(.row)
            }
        }
    }

    /// Every line with its time. While it plays, the line being said is lit and kept in view; tap a line to go there.
    private func transcript(_ proxy: ScrollViewProxy) -> some View {
        TimelineView(.animation(minimumInterval: 0.3, paused: !playback.isPlaying)) { _ in
            let now = currentLine
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(item.transcript.enumerated()), id: \.offset) { i, seg in
                    let on = playback.isPlaying && i == now
                    Button { play(from: seg.start) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(seg.start.clock).font(.caption.monospacedDigit()).foregroundStyle(on ? .primary : .tertiary)
                                .frame(width: 44, alignment: .leading)
                            Text(seg.text)
                                .foregroundStyle(playback.isPlaying && !on ? .secondary : .primary)
                                .lineSpacing(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8).padding(.horizontal, 10)
                        .background(on ? Theme.wash : .clear, in: .rect(cornerRadius: 12))
                        .padding(.horizontal, -10)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .id(i)
                }
                if item.transcript.isEmpty {
                    Text(transcribing ? "Transcribing…" : "No transcript yet.").foregroundStyle(.secondary)
                }
            }
            .onChange(of: now) { if playback.isPlaying, let now { withAnimation(.snappy) { proxy.scrollTo(now, anchor: .center) } } }
        }
    }

    private var currentLine: Int? {
        let t = playback.position
        return item.transcript.lastIndex { $0.start <= t + 0.2 }
    }

    // MARK: The player at the foot: scrub, back 15, play, ahead 15.

    private func player(_ url: URL) -> some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !playback.isPlaying && !scrubbing)) { _ in
            let duration = max(playback.duration, item.duration, 1)
            let position = scrubPosition ?? playback.position
            VStack(spacing: 4) {
                Slider(value: Binding(get: { position }, set: { value in
                    if scrubbing { scrubPosition = value } else { playback.seek(value, in: url) }
                }), in: 0...duration) { editing in
                    scrubbing = editing
                    if !editing, let scrubPosition { playback.seek(scrubPosition, in: url); self.scrubPosition = nil }
                }
                .controlSize(.mini)
                .accessibilityLabel("Playback position")
                HStack {
                    Text(position.clock).frame(width: 56, alignment: .leading)
                    Spacer()
                    Button { skip(-15, url) } label: { Image(systemName: "gobackward.15").font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel("Back 15 seconds")
                    Button { Haptics.tap(); playback.toggle(url) } label: {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2).foregroundStyle(Theme.paper)
                            .frame(width: 54, height: 54).background(Color.primary, in: .circle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .padding(.horizontal, 10)
                    .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                    Button { skip(15, url) } label: { Image(systemName: "goforward.15").font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel("Ahead 15 seconds")
                    Spacer()
                    Text("-" + max(0, duration - position).clock).frame(width: 56, alignment: .trailing)
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
            .background(Theme.raised, in: .rect(cornerRadius: 26, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.rule) }
        }
    }

    private func skip(_ by: Double, _ url: URL) {
        Haptics.tap()
        playback.seek(playback.position + by, in: url)
    }

    private func play(from t: Double) {
        guard !recordingThis, let url = item.audioURL else { return }
        playback.play(url, from: t)
    }

    /// A recording cut short (the app was closed mid-lecture) has audio but no length yet.
    private func measure() {
        guard item.duration == 0, !recordingThis, let url = item.audioURL, let file = try? AVAudioFile(forReading: url) else { return }
        item.duration = Double(file.length) / file.fileFormat.sampleRate
    }

    private func retranscribe() async {
        guard let url = item.audioURL else { return }
        transcribing = true
        defer { transcribing = false }
        let segs = await LectureRecorder.transcribe(url)
        if segs.isEmpty { Toaster.shared.show("Couldn\u{2019}t transcribe this recording", error: true); return }
        let old = item.transcript
        item.transcript = segs
        item.touch()
        Toaster.shared.show("Transcript updated", action: ("Undo", { [item] in item.transcript = old }))
    }

    /// Copies a picked audio file in as this recording's audio, then transcribes it.
    private func useAudio(_ src: URL) async {
        let ok = src.startAccessingSecurityScopedResource()
        defer { if ok { src.stopAccessingSecurityScopedResource() } }
        let name = "\(item.id.uuidString)-import-\(Int(Date.now.timeIntervalSince1970)).\(src.pathExtension.isEmpty ? "m4a" : src.pathExtension)"
        let dest = Storage.audio.appending(path: name)
        do { try FileManager.default.copyItem(at: src, to: dest) } catch { Toaster.shared.show("Couldn\u{2019}t use that file", error: true); return }
        playback.stop()
        item.audioFile = name
        item.duration = 0
        measure()
        item.touch()
        Toaster.shared.show("Audio added", detail: "Transcribing…")
        await retranscribe()
    }

    private func makeNotes() async {
        working = true
        notesError = nil
        defer { working = false }
        let text = item.transcript.map(\.text).joined(separator: " ")
        do {
            item.studyNotes = try await Assistant.studyNotes(for: text)
            item.touch()
        } catch {
            notesError = error.localizedDescription
        }
    }
}
