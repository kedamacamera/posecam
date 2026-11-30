// 録画の停止音にエコーをかけた音を Mac で作り、聞き比べ用の WAV を書き出す。
// GitHub Actions の sound-preview ワークフローから実行する（アプリと同じ SoundEcho のコードを使う）。
//
// 使い方: sound-preview <出力フォルダ> <音のファイル>...
// 音のファイルごとに <名前>_before.wav（元の音）と <名前>_after.wav（エコー付き）を書き出す。
// 音のファイルを渡さなければ、iOS の音が読めないときに使う電子音（アプリと同じもの）で作る。

import Foundation

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "out", isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func write(_ name: String, _ samples: [Float], _ rate: Double) {
    let url = outDir.appendingPathComponent(name)
    try! SoundEcho.wav(samples, rate: rate).write(to: url)
    print("書き出し: \(url.path)（\(String(format: "%.2f", Double(samples.count) / rate)) 秒）")
}

var sources: [(name: String, samples: [Float], rate: Double)] = []
for path in args.dropFirst(2) {
    guard let loaded = SoundEcho.loadMono(URL(fileURLWithPath: path)) else {
        print("読めない: \(path)")
        exit(1)
    }
    let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    sources.append((name, loaded.samples, loaded.rate))
}
// アプリの電子音（Sounds.synthesized の停止音と同じ）
let rate = 44_100.0
var beep: [Float] = []
for (frequency, seconds) in [(1568.0, 0.07), (0, 0.03), (1046.5, 0.09)] {
    let count = Int(rate * seconds)
    for i in 0..<count {
        let edge = min(1, min(Double(i), Double(count - i)) / (rate * 0.006))
        beep.append(frequency > 0 ? Float(sin(2 * .pi * frequency * Double(i) / rate) * 0.35 * edge) : 0)
    }
}
sources.append(("synth_stop", beep, rate))

for source in sources {
    write("\(source.name)_before.wav", source.samples, source.rate)
    write("\(source.name)_after.wav", SoundEcho.apply(source.samples, rate: source.rate), source.rate)
}
