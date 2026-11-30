import AVFoundation

/// 音にエコー（やまびこのような繰り返し）と、小さな残響をかける。
/// 録画の停止音を少しリッチにするために使う。音の計算だけで、iOS の機能には頼らない
/// （Mac の確認用ツール tools/sound-preview からも同じコードで音を作る）。
enum SoundEcho {
    /// 余韻の長さ（秒）。元の音の後ろにこれだけ足す
    static let tailSeconds = 1.4

    /// モノラルの音（-1〜1）にエコーと残響をかけた音を返す。長さは元の音 + 余韻。
    /// 最後はなめらかに 0 まで下げるので、プツッと切れない。大きさは元の音のいちばん大きいところを超えない
    static func apply(_ input: [Float], rate: Double) -> [Float] {
        guard !input.isEmpty, rate > 0 else { return input }
        let count = input.count + Int(rate * tailSeconds)
        var dry = [Float](repeating: 0, count: count)
        for i in input.indices { dry[i] = input[i] }

        // 1. エコー: 0.15 秒ごとに繰り返し、繰り返すたびに小さく、こもった音にする
        let delay = Int(rate * 0.15)
        var line = [Float](repeating: 0, count: count)
        var echo = [Float](repeating: 0, count: count)
        var low: Float = 0
        for i in 0..<count {
            let delayed = i >= delay ? line[i - delay] : 0
            low += 0.45 * (delayed - low)
            echo[i] = low
            line[i] = dry[i] + low * 0.42
        }

        // 2. 残響: 部屋で鳴らしたような響き（4 本の櫛形フィルターと 2 本のオールパス）
        let scale = rate / 44_100
        let preDelay = Int(rate * 0.02)
        var reverb = [Float](repeating: 0, count: count)
        for length in [1116, 1188, 1277, 1356].map({ max(1, Int(Double($0) * scale)) }) {
            var buffer = [Float](repeating: 0, count: length)
            var index = 0
            var filtered: Float = 0
            for i in 0..<count {
                let source = i >= preDelay ? dry[i - preDelay] : 0
                let out = buffer[index]
                filtered = out * 0.7 + filtered * 0.3
                buffer[index] = source + filtered * 0.8
                index = (index + 1) % length
                reverb[i] += out / 4
            }
        }
        for length in [556, 441].map({ max(1, Int(Double($0) * scale)) }) {
            var buffer = [Float](repeating: 0, count: length)
            var index = 0
            for i in 0..<count {
                let incoming = reverb[i]
                let stored = buffer[index]
                reverb[i] = -incoming + stored
                buffer[index] = incoming + stored * 0.5
                index = (index + 1) % length
            }
        }

        var output = [Float](repeating: 0, count: count)
        for i in 0..<count { output[i] = dry[i] + echo[i] * 0.5 + reverb[i] * 0.35 }

        // 最後の 0.3 秒で 0 まで下げる
        let fade = min(count, Int(rate * 0.3))
        for k in 0..<fade {
            output[count - fade + k] *= Float(fade - k) / Float(fade)
        }
        // 元の音より大きくならないようにする（音割れを防ぐ）
        let inputPeak = input.map { abs($0) }.max() ?? 0
        let outputPeak = output.map { abs($0) }.max() ?? 0
        if outputPeak > inputPeak, outputPeak > 0 {
            let gain = inputPeak / outputPeak
            for i in 0..<count { output[i] *= gain }
        }
        return output
    }

    /// 音のファイルを読んで、モノラルの音（-1〜1）とサンプリングレートを返す。読めなければ nil
    static func loadMono(_ url: URL) -> (samples: [Float], rate: Double)? {
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false),
              file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil,
              let channels = buffer.floatChannelData else { return nil }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frames > 0, channelCount > 0 else { return nil }
        var mono = [Float](repeating: 0, count: frames)
        for c in 0..<channelCount {
            for i in 0..<frames { mono[i] += channels[c][i] / Float(channelCount) }
        }
        return (mono, file.processingFormat.sampleRate)
    }

    /// モノラル・16 ビットの WAV にする
    static func wav(_ samples: [Float], rate: Double) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * Float(Int16.max)))
        }
        return data
    }
}
