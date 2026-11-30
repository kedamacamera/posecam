import AVFoundation

/// 録画の開始・停止音とタイマーの音。停止音にはエコーと残響をかける（SoundEcho）。
///
/// 以前は iOS のシステム音（AudioServicesPlaySystemSound の 1117・1118・1103）を鳴らしていたが、
/// 録画用に音声の設定（playAndRecord）にしているときにシステム音を鳴らすと、その後の録画で
/// マイクの声が入らず、端末の中の音（開始音）だけが入っていた（無音の設定で音を鳴らさないときは声が入る）。
/// そこで、iOS の録画開始・停止の音のファイル（以前と同じ音）を、アプリ自身の音声の設定のまま
/// AVAudioPlayer で鳴らす。ファイルが読めない端末では、アプリの中で作った電子音で代わりにする。
enum Sounds {
    enum Kind: CaseIterable {
        case recordStart, recordStop, tick
    }

    private static var players: [Kind: AVAudioPlayer] = [:]

    /// iOS の音のファイル（AudioServicesPlaySystemSound の 1117・1118・1103 と同じ音）
    private static func systemSoundURL(for kind: Kind) -> URL? {
        let names: [String]
        switch kind {
        case .recordStart: names = ["begin_video_record.caf", "begin_record.caf"]
        case .recordStop: names = ["end_video_record.caf", "end_record.caf"]
        case .tick: names = ["Tink.caf"]
        }
        let folders = ["/System/Library/Audio/UISounds/", "/System/Library/Audio/UISounds/Modern/"]
        for folder in folders {
            for name in names where FileManager.default.isReadableFile(atPath: folder + name) {
                return URL(fileURLWithPath: folder + name)
            }
        }
        return nil
    }

    /// メインスレッドから呼ぶ
    static func play(_ kind: Kind) {
        if players[kind] == nil {
            players[kind] = makePlayer(for: kind)
            players[kind]?.prepareToPlay()
        }
        guard let player = players[kind] else { return }
        if kind == .recordStart {
            // 前の録画の停止音の余韻が、次の録画に入らないよう止める
            players[.recordStop]?.stop()
            // 停止音（エコーをかける計算がある）は録画中に用意しておき、止めたときにすぐ鳴らせるようにする
            if players[.recordStop] == nil {
                DispatchQueue.main.async {
                    guard players[.recordStop] == nil else { return }
                    players[.recordStop] = makePlayer(for: .recordStop)
                    players[.recordStop]?.prepareToPlay()
                }
            }
        }
        player.volume = Float(compensation(for: AVAudioSession.sharedInstance().outputVolume))
        player.currentTime = 0
        player.play()
    }

    /// 鳴っている音が鳴り終わるまでの秒数（鳴っていなければ 0）。メインスレッドから呼ぶ
    static func remainingTime(_ kind: Kind) -> TimeInterval {
        guard let player = players[kind], player.isPlaying else { return 0 }
        return max(0, player.duration - player.currentTime)
    }

    /// 停止音だけ、エコーと残響をかけて少しリッチにする（開始音とタイマーの音は余韻が録画や撮影に重なるのでそのまま）
    private static func makePlayer(for kind: Kind) -> AVAudioPlayer? {
        if kind == .recordStop {
            let source = systemSoundURL(for: kind).flatMap { SoundEcho.loadMono($0) }
                ?? (samples: synthesized(for: kind), rate: synthRate)
            let rich = SoundEcho.apply(source.samples, rate: source.rate)
            if let player = try? AVAudioPlayer(data: SoundEcho.wav(rich, rate: source.rate)) { return player }
        }
        if let url = systemSoundURL(for: kind), let player = try? AVAudioPlayer(contentsOf: url) { return player }
        return try? AVAudioPlayer(data: SoundEcho.wav(synthesized(for: kind), rate: synthRate))
    }

    /// 端末の音量で大きさが変わりすぎないよう、音量を上げているときほど音そのものを小さくする。
    /// 端末の音量（0〜1）は、目盛り 1 つごとに一定の割合（デシベル）で大きくなるので、
    /// 音量 50% のときと同じ大きさになるよう、デシベルで打ち消す（以前は比で割っていて、大きい音量では打ち消しが足りなかった）。
    /// 50% より下げたときは、そのまま小さくなる
    static func compensation(for output: Float) -> Double {
        // 音量 50%→100% で約 20dB 大きくなるとみなす
        min(1, pow(10, Double(0.5 - output) * 2.0))
    }

    private static let synthRate = 44_100.0

    /// 短い電子音（モノラル）。開始は上がる 2 音、停止は下がる 2 音、タイマーは 1 音
    static func synthesized(for kind: Kind) -> [Float] {
        let tones: [(frequency: Double, seconds: Double)]
        switch kind {
        case .recordStart: tones = [(1046.5, 0.07), (0, 0.03), (1568, 0.09)]
        case .recordStop: tones = [(1568, 0.07), (0, 0.03), (1046.5, 0.09)]
        case .tick: tones = [(1318.5, 0.05)]
        }
        let rate = synthRate
        var samples: [Float] = []
        for tone in tones {
            let count = Int(rate * tone.seconds)
            for i in 0..<count {
                // 端をなめらかに上げ下げして、プツッという音が出ないようにする
                let t = Double(i) / rate
                let edge = min(1, min(Double(i), Double(count - i)) / (rate * 0.006))
                let value = tone.frequency > 0 ? sin(2 * .pi * tone.frequency * t) * 0.35 * edge : 0
                samples.append(Float(value))
            }
        }
        return samples
    }
}
