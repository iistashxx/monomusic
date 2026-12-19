import SwiftUI
import Combine
import AVFoundation
import MediaPlayer

enum Page: Hashable { case player, library, add }
enum Loop: Int { case off, all, one }

@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var playing = false
    @Published private(set) var position: Double = 0
    @Published private(set) var speed: Float = 1
    @Published private(set) var shuffled = false
    @Published private(set) var loop: Loop = .off
    @Published private(set) var deadline: Date?
    @Published var page: Page = .player
    @Published var picking = false
    @Published var preparing = false
    @Published private(set) var importStatus = "Открываем музыку…"
    @Published var batch: Batch?
    @Published var problem: String?
    @Published var queueVisible = false
    private var order: [UUID] = []
    private var audio: AVAudioPlayer?
    private var clockTimer: Timer?
    private var sleepTimer: Timer?
    private var resumeAfterInterruption = false
    private var catalogReadable = true
    private var session: AVAudioSession { AVAudioSession.sharedInstance() }
    var current: Track? { tracks.first { $0.id == selected } }

    override init() {
        super.init()
        do {
            tracks = try Disk.open()
            let last = UserDefaults.standard.string(forKey: "lastTrack")
            selected = tracks.first { $0.id.uuidString == last }?.id ?? tracks.first?.id
            resetOrder()
        } catch {
            catalogReadable = false
            problem = "Не удалось открыть медиатеку. Файлы сохранены. Попробуй перезапустить MONO."
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        installRemote()
    }

    var upcoming: [Track] {
        guard let id = selected, let i = order.firstIndex(of: id) else { return [] }
        var rest = Array(order.dropFirst(i + 1))
        if loop == .all { rest.append(contentsOf: order.prefix(i)) }
        let map = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return rest.compactMap { map[$0] }
    }

    private func resetOrder() {
        order = tracks.map(\.id)
        if shuffled, let id = selected { order = [id] + order.filter { $0 != id }.shuffled() }
    }

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !preparing else { return }
        guard catalogReadable else {
            problem = "Медиатека недоступна. Закрой MONO и открой снова."
            return
        }
        importStatus = "Открываем музыку…"
        preparing = true
        let existing = tracks
        Task {
            let result = await Task.detached(priority: .userInitiated) { [self] in
                await Disk.prepare(urls, existing: existing) { [self] n in
                    await self.reportProgress(n, total: urls.count)
                }
            }.value
            preparing = false
            guard !result.drafts.isEmpty else {
                problem = result.message
                return
            }
            batch = Batch(items: result.drafts, editing: false, skipped: urls.count - result.drafts.count)
        }
    }

    private func reportProgress(_ n: Int, total: Int) {
        importStatus = total > 1 ? "Открываем трек \(n) из \(total)" : "Читаем трек и обложку…"
    }

    // Load only the currently visible waveform. New tracks are immediately playable.
    func requestWaveform(_ track: Track) async {
        guard track.waveform.isEmpty, selected == track.id else { return }
        let job = Task.detached(priority: .utility) { () -> [Float] in
            do {
                let file = try AVAudioFile(forReading: track.url, commonFormat: .pcmFormatFloat32, interleaved: false)
                return try Disk.peaks(file)
            } catch { return [] }
        }
        let values = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
        guard !Task.isCancelled, !values.isEmpty,
              let i = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[i].waveform = values
    }

    func edit() {
        if let track = current { batch = Batch(items: [Draft(track: track)], editing: true) }
    }

    func commit(_ drafts: [Draft], editing: Bool) async throws {
        guard catalogReadable else { throw CocoaError(.fileReadCorruptFile) }
        let first = selected == nil
        let previous = tracks
        let next = try await Task.detached(priority: .userInitiated) {
            try Disk.commit(drafts, into: previous)
        }.value
        tracks = next
        if first { selected = next.first?.id }
        if !editing {
            resetOrder()
            page = first ? .player : .library
        }
        if audio != nil { publish() }
        batch = nil
    }

    func favorite(_ track: Track) {
        guard let i = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        var updated = tracks
        updated[i].favorite.toggle()
        do {
            try Disk.write(updated)
            tracks = updated
        } catch { problem = "Не удалось сохранить избранное." }
    }

    func delete(_ track: Track) {
        let next = tracks.filter { $0.id != track.id }
        do { try Disk.write(next) }
        catch { problem = "Не удалось обновить медиатеку."; return }
        if selected == track.id {
            stop()
            selected = upcoming.first?.id ?? next.first?.id
        }
        tracks = next
        resetOrder()
        if tracks.isEmpty { setSleep(0) }
        do {
            try FileManager.default.removeItem(at: track.url)
            if let cover = track.cover { try FileManager.default.removeItem(at: Disk.library.appendingPathComponent(cover)) }
        } catch { problem = "Трек удалён из списка, но очистить все его файлы не удалось." }
    }

    func choose(_ track: Track) {
        if selected != track.id {
            stop()
            selected = track.id
            if !order.contains(track.id) { resetOrder() }
        }
        page = .player
        queueVisible = false
        play()
    }

    func toggle() { if playing { pause() } else { play() } }

    func play() {
        guard let t = current else { return }
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            if audio == nil {
                let p = try AVAudioPlayer(contentsOf: t.url)
                p.delegate = self
                p.enableRate = true
                p.prepareToPlay()
                audio = p
            }
            guard let p = audio else { return }
            p.rate = speed
            p.currentTime = position >= t.duration - 0.02 ? 0 : position
            guard p.play() else { throw CocoaError(.fileReadUnknown) }
            playing = true
            UserDefaults.standard.set(t.id.uuidString, forKey: "lastTrack")
            publish()
            clockTimer?.invalidate()
            clockTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.playing else { return }
                    self.position = self.audio?.currentTime ?? 0
                    self.checkSleep()
                }
            }
        } catch {
            stop()
            problem = "Не удалось воспроизвести «\(t.title)». Проверь формат аудиофайла."
        }
    }

    func pause() {
        audio?.pause()
        position = audio?.currentTime ?? position
        playing = false
        clockTimer?.invalidate()
        publish()
    }

    private func stop() {
        audio?.stop()
        audio = nil
        playing = false
        position = 0
        clockTimer?.invalidate()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func seek(_ seconds: Double) {
        guard let t = current else { return }
        position = min(max(0, seconds), t.duration)
        audio?.currentTime = position
        if audio != nil { publish() }
    }

    func step(_ delta: Int, automatic: Bool = false) {
        guard let id = selected, let i = order.firstIndex(of: id), !order.isEmpty else { return }
        if automatic, loop == .one { seek(0); play(); return }
        if automatic, i + 1 == order.count, loop == .off {
            pause()
            seek(0)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        let destination = (i + delta + order.count) % order.count
        stop()
        selected = order[destination]
        play()
    }

    func shuffle() { shuffled.toggle(); resetOrder() }
    func cycle() { loop = Loop(rawValue: (loop.rawValue + 1) % 3) ?? .off }
    func rate(_ new: Float) {
        speed = new
        audio?.rate = new
        if audio != nil { publish() }
    }

    func setSleep(_ minutes: Int) {
        sleepTimer?.invalidate()
        deadline = nil
        guard minutes > 0 else { return }
        let delay = TimeInterval(minutes * 60)
        deadline = Date().addingTimeInterval(delay)
        sleepTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.checkSleep() }
        }
    }

    func checkSleep() {
        guard let end = deadline, Date() >= end else { return }
        setSleep(0)
        pause()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let active = self.audio, ObjectIdentifier(active) == id, self.playing else { return }
            if flag { self.step(1, automatic: true) }
            else { self.stop(); self.problem = "Не удалось дочитать аудиофайл." }
        }
    }

    @objc nonisolated private func routeChanged(_ notification: Notification) {
        let value = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        if value == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            Task { @MainActor [weak self] in self?.pause() }
        }
    }

    @objc nonisolated private func interrupted(_ note: Notification) {
        let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
        let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let resume = AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if began { self.resumeAfterInterruption = self.playing; self.pause() }
            else if resume && self.resumeAfterInterruption { self.resumeAfterInterruption = false; self.play() }
        }
    }

    private func publish() {
        guard let t = current, audio != nil else { return }
        let image = Art.image(t)
        let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyArtwork: art,
            MPMediaItemPropertyPlaybackDuration: t.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? speed : Float(0)
        ]
    }

    private func installRemote() {
        let remote = MPRemoteCommandCenter.shared()
        remote.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        remote.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        remote.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        remote.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.step(1) }
            return .success
        }
        remote.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.step(-1) }
            return .success
        }
        remote.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = event.positionTime
            Task { @MainActor in self?.seek(seconds) }
            return .success
        }
    }
}
