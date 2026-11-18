// Hitches: every refresh the headset's frames miss, with what they were waiting for (ROADMAP
// W19: a stutter every few seconds, which the log counted only in part).
//
// A refresh is lost two ways. The main thread starts a frame late: the display link's call waits
// in the main queue behind other work, and a refresh goes by with no frame at all (counted nowhere
// before: only the `fps=` of the `[stat]` line dipped). Or the frame is left out: the lens thread
// still holds the two frames before it, because the GPU or the lens pass is behind (the 600-frame
// line's "skipped"). Either way the panel shows the last picture again, not turned for the head,
// and what should stand still jerks with it.
//
// Each hitch is a `[hitch]` line: when (seconds since launch), which kind, the gap since the
// frame before, what the main thread spent on the frame before and on what (`part` marks in
// `HeadsetView.frame` and `AppDelegate.frameTick`), how much of the gap went to other work on the
// main thread, and on the GPU the last frames' scene time, how long their lens pass waited after
// its scene and for a drawable, and its own time. At most `perWindow` lines in five seconds; the
// rest are counted.

import Foundation
import QuartzCore

final class FrameTrace: @unchecked Sendable {
    static let shared = FrameTrace()
    static let perWindow = 12

    // Main thread only.
    private var current: [(String, Double)] = []
    private var previous: [(String, Double)] = []
    private var mark = 0.0
    private var started = 0.0
    private var previousStart = 0.0
    private var previousLength = 0.0
    private let launched = CACurrentMediaTime()

    /// What happened on the main thread lately (a hover sound, a panel's redraw), with when: a
    /// hitch lists the ones of the last 300 ms.
    private var notes: [(Double, String)] = []

    // Any thread (the lens passes' completion).
    private let lock = NSLock()
    private var gpu: [(scene: Double, queued: Double, drawable: Double, lens: Double)] = []
    private var windowStart = 0.0
    private var listed = 0
    private var unlisted = 0
    private var kinds: [String: Int] = [:]

    /// A frame starts on the main thread at `now`; a refresh was lost if the frame before it
    /// started more than one and a half `period`s ago.
    func begin(now: Double, period: Double) {
        if started > 0 {
            previous = current
            previousStart = started
            previousLength = mark - started
        }
        current = []
        started = now
        mark = now
        let gap = previousStart > 0 ? now - previousStart : 0
        if previousStart > 0, gap > period * 1.5 {
            hitch("main thread late", gap: gap, at: now)
        }
    }

    /// The main thread's work since the last mark was `name`. Ignored outside a traced frame
    /// (the desktop view marks too, and never begins one).
    func part(_ name: String) {
        guard started > 0, current.count < 32 else { return }
        let now = CACurrentMediaTime()
        current.append((name, now - mark))
        mark = now
    }

    /// Something that may cost a frame happened now (main thread).
    func note(_ what: String) {
        guard started > 0 else { return }
        notes.append((CACurrentMediaTime(), what))
        if notes.count > 12 { notes.removeFirst(notes.count - 12) }
    }

    /// A frame's lens pass finished: its scene's GPU time, how long after the scene the lens
    /// thread took it up, how long it waited for a drawable, and the lens pass's GPU time (s).
    func drawn(scene: Double, queued: Double, drawable: Double, lens: Double) {
        lock.lock(); defer { lock.unlock() }
        gpu.append((scene, queued, drawable, lens))
        if gpu.count > 4 { gpu.removeFirst(gpu.count - 4) }
    }

    /// The frame starting now was left out (the lens thread still has two).
    func leftOut(at now: Double) {
        hitch("left out, GPU or lens pass behind", gap: previousStart > 0 ? started - previousStart : 0, at: now)
    }

    private func hitch(_ kind: String, gap: Double, at now: Double) {
        lock.lock()
        if now - windowStart > 5 {
            if unlisted > 0 {
                let counts = kinds.map { "\($0.value) \($0.key)" }.sorted().joined(separator: ", ")
                log("[hitch] and \(unlisted) more in those 5 s (all of them: \(counts))")
            }
            windowStart = now
            listed = 0
            unlisted = 0
            kinds = [:]
        }
        kinds[kind, default: 0] += 1
        guard listed < Self.perWindow else {
            unlisted += 1
            lock.unlock()
            return
        }
        listed += 1
        let frames = gpu
        lock.unlock()
        let ms = { (s: Double) in String(format: "%.1f", s * 1000) }
        let work = previous.filter { $0.1 >= 0.0002 }.map { "\($0.0) \(ms($0.1))" }.joined(separator: ", ")
        let outside = max(0, gap - previousLength)
        let scenes = frames.map { ms($0.scene) }.joined(separator: "/")
        let queued = frames.map { ms($0.queued) }.joined(separator: "/")
        let drawables = frames.map { ms($0.drawable) }.joined(separator: "/")
        let lens = frames.map { ms($0.lens) }.joined(separator: "/")
        let lately = notes.filter { now - $0.0 < 0.3 }.map { "\($0.1) \(ms(now - $0.0)) ms before" }.joined(separator: ", ")
        log("[hitch] \(String(format: "%.3f", now - launched)) s: \(kind); \(ms(gap)) ms since the frame before, "
            + "which took \(ms(previousLength)) ms on the main thread (\(work.isEmpty ? "nothing measured" : work)), "
            + "\(ms(outside)) ms of other main-thread work or waiting; GPU, last frames: scene \(scenes) ms, "
            + "lens pass taken up \(queued) ms after its scene, \(drawables) ms for a drawable, lens \(lens) ms"
            + (lately.isEmpty ? "" : "; just before: \(lately)"))
    }
}
