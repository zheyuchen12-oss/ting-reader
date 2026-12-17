import Foundation
import AVFoundation
import MediaPlayer
import Combine
import UIKit

final class AudioController: ObservableObject {
    @Published private(set) var book: Book?
    @Published private(set) var chapter: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var segIndex: Int?
    @Published var rate: Double = 1.0
    @Published private(set) var sleepRemaining: Double?
    @Published var sleepAtChapterEnd = false

    private(set) var data: ChapterData?
    private var player = AVPlayer()
    private var timeObs: Any?
    private var endObs: NSObjectProtocol?
    private var sleepTimer: Timer?
    private var lastSave = Date.distantPast
    weak var library: Library?
    var settings: ReaderSettings?

    var active: Bool { book != nil && data != nil }

    var currentSeg: Seg? {
        guard let i = segIndex, let d = data, i < d.segs.count else { return nil }
        return d.segs[i]
    }

    init() {
        player.automaticallyWaitsToMinimizeStalling = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [])
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] t in
            self?.tick(t.seconds)
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self = self, let info = n.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.isPlaying = false
                self.updateNowPlaying()
            } else if type == .ended {
                let opt = (info[AVAudioSessionInterruptionOptionKey] as? UInt).map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
                if opt.contains(.shouldResume) { self.resume() }
            }
        }
        setupRemote()
    }

    // MARK: 播放控制

    /// 从某一章的正文位置开始播放。这章没音频就返回 false
    @discardableResult
    func play(book: Book, chapter: Int, fromOffset offset: Int) -> Bool {
        guard book.hasAudio(chapter), let d = book.chapter(chapter), let url = book.audioURL(chapter) else { return false }
        let startIdx = d.segIndex(forOffset: offset)
        let start = startIdx.map { d.segs[$0].t0 } ?? 0
        load(book: book, chapter: chapter, data: d, url: url, at: start)
        segIndex = startIdx
        resume()
        return true
    }

    private func load(book: Book, chapter: Int, data d: ChapterData, url: URL, at t: Double) {
        if let o = endObs { NotificationCenter.default.removeObserver(o) }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: item)
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.chapterEnded()
        }
        self.book = book
        self.chapter = chapter
        self.data = d
        self.duration = d.dur > 0 ? d.dur : (d.segs.last?.t1 ?? 0)
        self.time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func resume() {
        guard player.currentItem != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if let s = settings { rate = s.speed }
        player.playImmediately(atRate: Float(rate))
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        saveProgress(force: true)
        updateNowPlaying()
    }

    func toggle() { isPlaying ? pause() : resume() }

    func stop() {
        pause()
        player.replaceCurrentItem(with: nil)
        book = nil
        data = nil
        segIndex = nil
        cancelSleep()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func seek(to t: Double) {
        let tt = max(0, min(t, max(duration - 0.1, 0)))
        time = tt
        player.seek(to: CMTime(seconds: tt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if let d = data { segIndex = d.segIndex(at: tt) }
        updateNowPlaying()
    }

    func skip(_ s: Double) { seek(to: time + s) }

    func setRate(_ r: Double) {
        let v = (min(max(r, 0.5), 3.0) * 10).rounded() / 10
        rate = v
        settings?.speed = v
        if isPlaying { player.rate = Float(v) }
        updateNowPlaying()
    }

    func nextChapter() { jumpChapter(+1) }
    func prevChapter() { jumpChapter(-1) }

    private func jumpChapter(_ dir: Int) {
        guard let b = book else { return }
        var c = chapter + dir
        while c >= 0 && c < b.chapters.count {
            if b.hasAudio(c) {
                let wasPlaying = isPlaying
                play(book: b, chapter: c, fromOffset: 0)
                if !wasPlaying { pause() }
                return
            }
            c += dir
        }
    }

    private func chapterEnded() {
        saveProgress(force: true)
        if sleepAtChapterEnd {
            sleepAtChapterEnd = false
            pause()
            return
        }
        guard let b = book else { return }
        var c = chapter + 1
        while c < b.chapters.count {
            if b.hasAudio(c) { play(book: b, chapter: c, fromOffset: 0); return }
            c += 1
        }
        pause()
    }

    private func tick(_ t: Double) {
        guard let d = data, player.currentItem != nil else { return }
        time = t
        let idx = d.segIndex(at: t, hint: segIndex)
        if idx != segIndex { segIndex = idx }
        if isPlaying && player.rate == 0 && player.currentItem?.status == .readyToPlay {
            // 被系统暂停（比如耳机拔了）
            if t < duration - 0.3 { isPlaying = false; updateNowPlaying() }
        }
        saveProgress(force: false)
    }

    private func saveProgress(force: Bool) {
        guard let b = book, let s = currentSeg else { return }
        if !force && Date().timeIntervalSince(lastSave) < 4 { return }
        lastSave = Date()
        library?.save(b, chapter: chapter, offset: s.start)
    }

    // MARK: 定时关闭

    func setSleep(minutes: Double?) {
        cancelSleep()
        guard let m = minutes else { return }
        sleepRemaining = m * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, let r = self.sleepRemaining else { return }
            if !self.isPlaying { return }
            if r <= 1 {
                self.cancelSleep()
                self.pause()
            } else {
                self.sleepRemaining = r - 1
            }
        }
    }

    func cancelSleep() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepRemaining = nil
    }

    // MARK: 锁屏信息和耳机/锁屏按键

    private func updateNowPlaying() {
        guard let b = book else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: b.chapters[chapter].title,
            MPMediaItemPropertyArtist: b.title,
            MPMediaItemPropertyAlbumTitle: b.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
        ]
        let img = b.cover
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.nextChapter(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.prevChapter(); return .success }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in self?.skip(15); return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(-15); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent { self?.seek(to: e.positionTime) }
            return .success
        }
    }
}
