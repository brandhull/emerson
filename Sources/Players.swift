import AVFoundation
import AVKit
import AppKit
import Combine
import SwiftUI

/// Where playback stopped and whether a player is open, remembered by file.
enum PlayerMemory {
    private static func key(_ kind: String, _ url: URL) -> String { "player.\(kind).\(url.standardizedFileURL.path)" }

    static func position(_ url: URL) -> Double { UserDefaults.standard.double(forKey: key("at", url)) }

    static func save(position: Double, _ url: URL) {
        let d = UserDefaults.standard
        // Within the last few seconds, or the first, there is nothing to come back to.
        position > 3 ? d.set(position, forKey: key("at", url)) : d.removeObject(forKey: key("at", url))
    }

    static func open(_ url: URL) -> Bool? { UserDefaults.standard.object(forKey: key("open", url)) as? Bool }
    static func setOpen(_ on: Bool, _ url: URL) { UserDefaults.standard.set(on, forKey: key("open", url)) }
}

/// Plays one file. Starting one stops any other.
@MainActor
final class PlayerModel: ObservableObject {
    let url: URL
    let player: AVPlayer
    @Published var time: Double = 0
    @Published var duration: Double = 0
    @Published var playing = false
    private var observer: Any?
    private var cancellables: Set<AnyCancellable> = []
    private var lastSaved: Double = 0
    private static let began = Notification.Name("EmersonPlayerBegan")

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        let start = PlayerMemory.position(url)
        if start > 0 {
            time = start
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds
                if self.playing, abs(t.seconds - self.lastSaved) > 5 {
                    self.lastSaved = t.seconds
                    PlayerMemory.save(position: t.seconds, url)
                }
            }
        }
        player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] status in
            self?.playing = status != .paused
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: Self.began).sink { [weak self] note in
            if let self, (note.object as? PlayerModel) !== self, self.playing { self.pause() }
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: player.currentItem).sink { [weak self] _ in
            guard let self else { return }
            PlayerMemory.save(position: 0, self.url)
            self.player.seek(to: .zero)
            self.time = 0
            self.playing = false
        }.store(in: &cancellables)
        Task { [weak self] in
            if let length = try? await AVURLAsset(url: url).load(.duration).seconds, length.isFinite { self?.duration = length }
        }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        NotificationCenter.default.post(name: Self.began, object: self)
        if duration > 0, time >= duration - 0.5 { seek(to: 0) }
        player.play()
    }

    func pause() {
        player.pause()
        PlayerMemory.save(position: player.currentTime().seconds, url)
    }

    /// Lets go of the file: stops it and keeps the place.
    func stop() { pause() }

    func seek(to seconds: Double) {
        let target = min(max(seconds, 0), duration > 0 ? duration : seconds)
        time = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if !playing { PlayerMemory.save(position: target, url) }
    }

    func skip(_ seconds: Double) { seek(to: player.currentTime().seconds + seconds) }

    var progress: Double { duration > 0 ? min(max(time / duration, 0), 1) : 0 }
}

/// The loudness of a recording at 70 evenly spaced places, for the card's picture.
enum Waveform {
    nonisolated(unsafe) private static var cache: [String: [Float]] = [:]
    private static let lock = NSLock()

    private static func known(_ key: String) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        return cache[key]
    }

    private static func remember(_ key: String, _ peaks: [Float]) {
        lock.lock(); defer { lock.unlock() }
        cache[key] = peaks
    }

    static func peaks(for url: URL, count: Int = 70) async -> [Float]? {
        let made = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "\(url.path)|\(made)"
        if let found = known(key) { return found }
        let result = await Task.detached(priority: .utility) { read(url, count: count) }.value
        if let result { remember(key, result) }
        return result
    }

    private static func read(_ url: URL, count: Int) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32768) else { return nil }
        let total = Double(file.length)
        var peaks = [Float](repeating: 0, count: count)
        var position = 0.0
        while file.framePosition < file.length {
            do { try file.read(into: buffer) } catch { break }
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { break }
            // Every eighth sample is plenty to see the loudness by.
            for i in stride(from: 0, to: Int(buffer.frameLength), by: 8) {
                let bucket = min(Int((position + Double(i)) / total * Double(count)), count - 1)
                peaks[bucket] = max(peaks[bucket], abs(channel[i]))
            }
            position += Double(buffer.frameLength)
        }
        guard let top = peaks.max(), top > 0 else { return nil }
        return peaks.map { $0 / top }
    }
}

/// A thin line to click or drag along to move through a recording.
private struct ScrubBar: View {
    let progress: Double
    let palette: Palette
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.text.opacity(0.14))
                Capsule().fill(palette.accent).frame(width: max(box.size.width * progress, 0))
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { seek(min(max($0.location.x / max(box.size.width, 1), 0), 1)) })
        }
        .frame(height: 18)
    }
}

/// The round play and pause button.
private struct PlayDisc: View {
    let playing: Bool
    let size: CGFloat
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(palette.background)
                .frame(width: size, height: size)
                .background(Circle().fill(palette.text))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Pause" : "Play")
    }
}

/// What the right-click menu on any played file offers.
private struct PlayedFileMenu: View {
    @EnvironmentObject var window: WindowModel
    let file: Media.File
    let page: String

    var body: some View {
        Button("Open") { NSWorkspace.shared.open(file.url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
        Divider()
        Button(file.linked ? "Remove Link" : "Remove from Note") {
            window.make("Remove File", saying: "Removed “\(file.name)” from the note") { try $0.removeFile(file, from: page) }
        }
    }
}

private func detail(_ file: Media.File, length: Double) -> String {
    let size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        .map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
    return [length > 0 ? Media.clock(length) : nil, size, file.linked ? "linked to the original" : "attached copy"]
        .compactMap { $0 }.joined(separator: " · ")
}

/// A recording as a one-line player that opens into a larger one, and back.
struct AudioPlayerBlock: View {
    let file: Media.File
    let page: String
    let palette: Palette
    @StateObject private var model: PlayerModel
    @State private var choice: Bool?
    @State private var peaks: [Float]?

    init(file: Media.File, page: String, palette: Palette) {
        self.file = file
        self.page = page
        self.palette = palette
        _model = StateObject(wrappedValue: PlayerModel(url: file.url))
        _choice = State(initialValue: PlayerMemory.open(file.url))
    }

    /// A long recording opens as the card until chosen otherwise.
    private var open: Bool { choice ?? (model.duration > Media.longAudio) }

    var body: some View {
        Group { open ? AnyView(card) : AnyView(row) }
            .contextMenu { PlayedFileMenu(file: file, page: page) }
            .onDisappear { model.stop() }
            .task(id: open) {
                if open, peaks == nil { peaks = await Waveform.peaks(for: file.url) }
            }
    }

    private func toggleOpen() {
        let now = !open
        withAnimation(.easeOut(duration: 0.15)) { choice = now }
        PlayerMemory.setOpen(now, file.url)
    }

    private var expander: some View {
        Button(action: toggleOpen) {
            Image(systemName: open ? "minus" : "plus").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondary).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(open ? "Fold the player" : "Open the larger player")
        .accessibilityLabel(open ? "Fold the player" : "Open the larger player")
    }

    private var row: some View {
        HStack(spacing: 10) {
            PlayDisc(playing: model.playing, size: 28, palette: palette) { model.toggle() }
            Text(file.name).font(.system(size: palette.size - 1.5, weight: .semibold)).foregroundStyle(palette.text)
                .lineLimit(1).frame(maxWidth: 190, alignment: .leading)
            ScrubBar(progress: model.progress, palette: palette) { model.seek(to: $0 * model.duration) }
            Text("\(Media.clock(model.time)) / \(Media.clock(model.duration))")
                .font(.system(size: palette.size - 3).monospacedDigit()).foregroundStyle(palette.secondary).fixedSize()
            expander
        }
        .padding(.leading, 11).padding(.trailing, 6).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.faint.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.5))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                PlayDisc(playing: model.playing, size: 34, palette: palette) { model.toggle() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).font(.system(size: palette.size - 1, weight: .semibold)).foregroundStyle(palette.text).lineLimit(1)
                    Text(detail(file, length: model.duration)).font(.system(size: palette.size - 3)).foregroundStyle(palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                expander
            }
            if let peaks {
                waveform(peaks)
            } else {
                ScrubBar(progress: model.progress, palette: palette) { model.seek(to: $0 * model.duration) }.padding(.vertical, 14)
            }
            HStack {
                Text("\(Media.clock(model.time)) / \(Media.clock(model.duration))")
                    .font(.system(size: palette.size - 3).monospacedDigit()).foregroundStyle(palette.secondary)
                Spacer()
                skipButton("gobackward.30", "Back 30 seconds", -30)
                skipButton("goforward.30", "Forward 30 seconds", 30)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.faint.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 0.5))
    }

    private func skipButton(_ symbol: String, _ label: String, _ seconds: Double) -> some View {
        Button { model.skip(seconds) } label: {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(palette.secondary)
                .frame(width: 30, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func waveform(_ peaks: [Float]) -> some View {
        GeometryReader { box in
            HStack(alignment: .center, spacing: 2) {
                ForEach(peaks.indices, id: \.self) { i in
                    Capsule()
                        .fill(Double(i) / Double(peaks.count) < model.progress ? palette.accent : palette.text.opacity(0.25))
                        .frame(height: max(4, CGFloat(peaks[i]) * 40))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { model.seek(to: min(max($0.location.x / max(box.size.width, 1), 0), 1) * model.duration) })
        }
        .frame(height: 44)
    }
}

/// A video file as a still picture with the play button, then a player in its place.
struct LocalVideoBlock: View {
    let file: Media.File
    let page: String
    let palette: Palette
    @State private var model: PlayerModel?
    @State private var still: NSImage?
    @State private var aspect: CGFloat = 16 / 9
    @State private var length: Double = 0

    var body: some View {
        let tall = aspect < 1
        VStack(alignment: tall ? .center : .leading, spacing: 5) {
            Color.black
                .aspectRatio(aspect, contentMode: .fit)
                .overlay {
                    if let model {
                        VideoSurface(player: model.player)
                    } else {
                        Button { start() } label: {
                            ZStack {
                                if let still { Image(nsImage: still).resizable().scaledToFill() }
                                Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                                    .frame(width: 64, height: 46)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.7)))
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play video: \(file.name)")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(maxWidth: tall ? 260 : 640)
            HStack(spacing: 8) {
                Text(file.name).foregroundStyle(palette.text).lineLimit(1)
                Text(detail(file, length: length)).foregroundStyle(palette.secondary).lineLimit(1)
            }
            .font(.system(size: palette.size - 3))
        }
        .frame(maxWidth: .infinity, alignment: tall ? .center : .leading)
        .contextMenu { PlayedFileMenu(file: file, page: page) }
        .onDisappear { model?.stop(); model = nil }
        .task { await load() }
    }

    private func start() {
        let made = PlayerModel(url: file.url)
        model = made
        made.play()
    }

    /// Its shape, length and first picture.
    private func load() async {
        let asset = AVURLAsset(url: file.url)
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
            let shown = size.applying(transform)
            if abs(shown.width) > 0, abs(shown.height) > 0 { aspect = abs(shown.width) / abs(shown.height) }
        }
        if let seconds = try? await asset.load(.duration).seconds, seconds.isFinite { length = seconds }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 1280, height: 1280)
        let at = CMTime(seconds: min(1, max(length / 10, 0)), preferredTimescale: 600)
        if let picture = try? await maker.image(at: at).image { still = NSImage(cgImage: picture, size: .zero) }
    }
}

private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

/// An attached or linked file: a player if it is a recording or video that can
/// play, otherwise the file's row.
struct PlayableFile: View {
    let file: Media.File
    let page: String
    let palette: Palette

    var body: some View {
        if FileManager.default.fileExists(atPath: file.url.path), let kind = Media.playable(file.url) {
            switch kind {
            case .audio: AudioPlayerBlock(file: file, page: page, palette: palette)
            case .video: LocalVideoBlock(file: file, page: page, palette: palette)
            }
        } else {
            FileRow(file: file, page: page, palette: palette)
        }
    }
}
