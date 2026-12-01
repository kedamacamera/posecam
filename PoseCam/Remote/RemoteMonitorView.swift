import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

/// モニター側（A: アプリ同士）。近くの撮る側から見つけてもらい、届いた映像を表示して、シャッターなどを送り返す。
final class RemoteMonitorClient: NSObject, ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var state: RemoteState?
    /// つないでいる撮る側の名前
    @Published private(set) var cameraName: String?
    /// このモニターを開いている間に撮った写真（新しいものが先頭。アルバムで見る）
    @Published private(set) var photos: [MonitorPhoto] = []
    /// 撮る側が「撮影後にプレビューを表示」にしているとき、いま撮った写真
    @Published var incomingPreview: MonitorPhoto?

    /// 撮る側とのつながり（1 本だけ）。新しくつながってきたら、前のつながりは切って入れ替える
    /// （撮る側が試し直したとき、前のつながりが残っていて断ってしまうことがないように）。メインスレッドで変える
    private var link: PeerLink?
    /// 見つけてもらうための待ち受け（「モニターになる」を開いている間）
    private var listener: NWListener?
    private let decodeQueue = DispatchQueue(label: "posecam.monitor", qos: .userInitiated)

    func start() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: PeerLink.parameters())
            // サービスの名前は端末ごとに違うものにする（同じ「iPhone」が並んでも区別できるように）
            let txt = NWTXTRecord([RemoteWire.deviceIDKey: RemoteWire.deviceID,
                                   RemoteWire.nameKey: RemoteWire.deviceName])
            listener.service = NWListener.Service(name: RemoteWire.deviceID, type: RemoteWire.bonjourType,
                                                  domain: nil, txtRecord: txt)
            listener.newConnectionHandler = { [weak self] connection in
                DispatchQueue.main.async { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    Diagnostics.log("モニター: 待ち受け開始")
                case .failed(let error):
                    Diagnostics.log("モニター: 待ち受けできません \(error)")
                    // 開き直す
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        guard let self, let listener, listener === self.listener else { return }
                        listener.cancel()
                        self.listener = nil
                        self.start()
                    }
                default:
                    break
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            Diagnostics.log("モニター: 開始できません \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        link?.cancel()
        link = nil
        clearCamera()
    }

    func send(_ command: RemoteCommand) {
        guard let link, link.isReady, let json = try? JSONEncoder().encode(command) else { return }
        link.send(RemoteWire.pack(RemoteWire.command, json))
    }

    /// 撮る側にピント・露出を合わせてもらう（point は映像の中の位置 0...1、左上原点）
    func sendFocus(_ point: CGPoint, lock: Bool) {
        guard let link, link.isReady,
              let json = try? JSONEncoder().encode(RemoteFocus(x: point.x, y: point.y, lock: lock)) else { return }
        link.send(RemoteWire.pack(RemoteWire.focus, json))
    }

    private func clearCamera() {
        cameraName = nil
        image = nil
        state = nil
    }

    /// メインスレッドで呼ぶ
    private func accept(_ connection: NWConnection) {
        guard listener != nil else {
            connection.cancel()
            return
        }
        Diagnostics.log("モニター: つながってきた")
        link?.cancel()
        let link = PeerLink(connection: connection, role: .monitor)
        self.link = link
        link.onReady = { Diagnostics.log("モニター: つながった") }
        link.onMessage = { [weak self, weak link] data in
            guard let self, let link else { return }
            self.receive(data, from: link)
        }
        link.onClose = { [weak self, weak link] in
            DispatchQueue.main.async {
                guard let self, let link, link === self.link else { return }
                Diagnostics.log("モニター: 切れた")
                self.link = nil
                self.clearCamera()
            }
        }
        link.start()
    }
}

extension RemoteMonitorClient {
    /// 撮る側から届いた（つながりのキューで呼ばれる）
    fileprivate func receive(_ data: Data, from link: PeerLink) {
        guard let kind = data.first else { return }
        switch kind {
        case RemoteWire.hello:
            let name = String(decoding: data.dropFirst(), as: UTF8.self)
            DispatchQueue.main.async {
                guard link === self.link else { return }
                self.cameraName = name.isEmpty ? "iPhone" : name
            }
        case RemoteWire.frame:
            decodeQueue.async {
                // 表示できる形にしてから出す（メインスレッドで JPEG を開くと、ボタンの反応が遅れる）
                let image = UIImage(data: data.dropFirst())?.preparingForDisplay()
                DispatchQueue.main.async {
                    if let image { self.image = image }
                    // 表示したら次のコマを送ってもらう
                    link.send(Data([RemoteWire.ack]))
                }
            }
        case RemoteWire.state:
            if let state = try? JSONDecoder().decode(RemoteState.self, from: data.dropFirst()) {
                DispatchQueue.main.async { self.state = state }
            }
        case RemoteWire.photo:
            let body = data.dropFirst()
            guard let flag = body.first else { return }
            decodeQueue.async {
                guard let image = UIImage(data: body.dropFirst())?.preparingForDisplay() else { return }
                let photo = MonitorPhoto(image: image)
                DispatchQueue.main.async {
                    // 多くなりすぎないよう、新しい 60 枚まで
                    self.photos = Array(([photo] + self.photos).prefix(60))
                    if flag == 1 { self.incomingPreview = photo }
                }
            }
        default:
            break
        }
    }

}

/// モニターで受け取った写真
struct MonitorPhoto: Identifiable, Equatable {
    let id = UUID()
    let image: UIImage

    static func == (a: MonitorPhoto, b: MonitorPhoto) -> Bool { a.id == b.id }
}

/// この iPhone・iPad をモニターにする画面（全画面）。
/// ふだんは、上の帯（反転・プレビュー・名前・全画面・閉じる）と下の帯（写真・タイマー・シャッター・切り替え）を
/// 黒い余白に置き、そのあいだに映像を出す（以前はボタンが映像に重なって見づらかった）。
/// 全画面にすると映像だけになり、下から上へなぞるとボタンが出る（上から下へなぞると隠れる）
struct RemoteMonitorView: View {
    let onClose: () -> Void
    @StateObject private var client = RemoteMonitorClient()
    @Environment(\.scenePhase) private var scenePhase
    /// 映像を左右反転して見る（背面カメラで自分を撮るとき、鏡のように見るため）。初めはしない。覚えておく
    @AppStorage("monitorMirror") private var mirror = false
    /// 撮る側が撮影後のプレビューをオンにしているとき、このモニターでも表示する。覚えておく
    @AppStorage("monitorShowsPreview") private var showsPreview = true
    /// タッチシャッター。オンなら映像のタップで撮る側が撮る（ピントを合わせてから）。初めはオフ。覚えておく
    @AppStorage("monitorTouchShutter") private var touchShutter = false
    @State private var showSample = true
    @State private var showAlbum = false
    @State private var shownPreview: MonitorPhoto?
    /// 全画面（映像だけ）
    @State private var fullScreen = false
    /// 全画面のときにボタンを出しているか
    @State private var chromeShown = false
    /// タップしてピントを合わせた所（映像の中の 0...1）と、固定したか
    @State private var focusMark: (point: CGPoint, locked: Bool, id: UUID)?
    /// 長押しの待ち（0.6 秒触れたままなら、指を離す前に AE/AF ロックにする）
    @State private var holdTimer: DispatchWorkItem?
    @State private var holdStart: CGPoint?
    /// この触れ方で AE/AF ロックにした（指を離したときのタップを無視する）
    @State private var holdLocked = false
    /// 女優ライト: モニターの画面を一色に光らせ、モニターを見ている写る人の顔を正面から照らす。
    /// 色と明るさは撮影画面の女優ライトと同じ設定を使う（どちらで変えても同じ）
    @AppStorage("monitorScreenLight") private var lightOn = false
    @AppStorage(ScreenLightColor.storageKey) private var lightColor: ScreenLightColor = .white
    @AppStorage("screenLightStrength") private var lightStrength = 1.0

    /// 光らせている（全画面のときは映像を大きく見せるのが目的なので光らせない）
    private var lightActive: Bool { lightOn && !fullScreen }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if lightActive {
                lightColor.color.opacity(lightStrength)
                    .ignoresSafeArea()
                    .animation(.easeOut(duration: 0.2), value: lightColor)
            }
            if fullScreen {
                videoArea
                    .ignoresSafeArea()
                if chromeShown {
                    VStack(spacing: 0) {
                        topBar.background(Color.black.opacity(0.55))
                        Spacer()
                        controls.background(Color.black.opacity(0.55))
                    }
                    .transition(.opacity)
                } else {
                    // ボタンを隠しているときは、右上の角にボタンを出すためのボタン（下から上へなぞっても出る）
                    barButton(systemImage: "rectangle.bottomthird.inset.filled", label: "表示", active: false) {
                        withAnimation(.easeOut(duration: 0.2)) { chromeShown = true }
                    }
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.45)))
                    .padding(.top, 6)
                    .padding(.trailing, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
                }
            } else {
                VStack(spacing: 0) {
                    topBar
                    if lightActive {
                        // 映像を小さくして、周りの光る面を広くする
                        GeometryReader { g in
                            videoArea
                                .frame(width: g.size.width * 0.72, height: g.size.height * 0.86)
                                .background(Color.black)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        ScreenLightBar(color: $lightColor, strength: $lightStrength)
                            .padding(.top, 8)
                    } else {
                        videoArea
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    controls
                }
                // 明るい地の上では黒い文字にする
                .foregroundStyle(lightActive ? Color.black : Color.white)
                .environment(\.colorScheme, lightActive ? .light : .dark)
            }
        }
        // 全画面のとき: 下から上へなぞるとボタンを出し、上から下へなぞると隠す
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard fullScreen else { return }
                    let dy = value.translation.height
                    guard abs(dy) > abs(value.translation.width) else { return }
                    withAnimation(.easeOut(duration: 0.2)) { chromeShown = dy < 0 }
                }
        )
        .overlay {
            if let photo = shownPreview {
                CapturePreviewOverlay(image: photo.image) {
                    withAnimation(.easeIn(duration: 0.15)) { shownPreview = nil }
                }
            }
        }
        // 撮る側が撮影後のプレビューをオンにしていれば、撮れた写真を 2 秒大きく見せる
        .onChange(of: client.incomingPreview) {
            guard let photo = client.incomingPreview else { return }
            client.incomingPreview = nil
            guard showsPreview else { return }
            withAnimation(.easeOut(duration: 0.15)) { shownPreview = photo }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if shownPreview == photo { withAnimation(.easeIn(duration: 0.2)) { shownPreview = nil } }
            }
        }
        // 撮った写真は全画面で開く
        .fullScreenCover(isPresented: $showAlbum) {
            MonitorAlbumView(photos: client.photos)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        // 光らせている間は画面の明るさを最大にする（消す・アプリを離れると元に戻す）
        .modifier(ScreenLightBrightness(on: lightActive))
        .onAppear {
            client.start()
            // 見ている間は画面を消さない
            ScreenAwake.set(.monitor, true)
        }
        .onDisappear {
            client.stop()
            ScreenAwake.set(.monitor, false)
        }
        // アプリに戻ってきたときも、念のため掛け直す
        .onChange(of: scenePhase) {
            if scenePhase == .active { ScreenAwake.set(.monitor, true) }
        }
    }

    // MARK: - 上の帯

    private var topBar: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                // 左右反転（押すたびに切り替え。覚えておく）
                barButton(systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                          label: "左右反転", active: mirror) { mirror.toggle() }
                    .accessibilityLabel(mirror ? "左右反転をやめる" : "左右反転する")
                // 撮った写真をすぐ大きく見せるか（撮る側で撮影後のプレビューをオンにしているとき）
                barButton(systemImage: showsPreview ? "eye" : "eye.slash", label: "プレビュー",
                          active: showsPreview) { showsPreview.toggle() }
                    .accessibilityLabel(showsPreview ? "撮った写真の表示をやめる" : "撮った写真を表示する")
                // タッチシャッター（オンなら映像のタップで撮る。オフならタップでピント）
                barButton(systemImage: "hand.tap", label: "タッチ撮影", active: touchShutter) { touchShutter.toggle() }
                    .accessibilityLabel(touchShutter ? "タッチシャッターをやめる" : "タッチシャッターにする")
                // 女優ライト（モニターの画面を光らせる）。全画面のときは出さない（ボタンが並びきらないため）
                if !fullScreen {
                    barButton(systemImage: lightOn ? "sun.max.fill" : "sun.max", label: "女優ライト",
                              active: lightOn) {
                        withAnimation(.easeOut(duration: 0.2)) { lightOn.toggle() }
                    }
                    .accessibilityLabel(lightOn ? "女優ライトを消す" : "女優ライトを点ける")
                }
                Spacer()
                if fullScreen {
                    // 全画面でボタンを出しているとき: 隠す（上から下へなぞっても隠れる）
                    barButton(systemImage: "rectangle.bottomthird.inset.filled", label: "隠す", active: false) {
                        withAnimation(.easeOut(duration: 0.2)) { chromeShown = false }
                    }
                }
                barButton(systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left"
                                                  : "arrow.up.left.and.arrow.down.right",
                          label: fullScreen ? "戻す" : "全画面", active: false) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        fullScreen.toggle()
                        chromeShown = false
                    }
                }
                // 閉じるは右端
                barButton(systemImage: "xmark", label: "閉じる", active: false, action: onClose)
            }
            // 撮る側の名前は真ん中（ボタンの段の下）
            if let name = client.cameraName {
                Text(name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func barButton(systemImage: String, label: String, active: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(height: 22)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            // 女優ライトの明るい地の上では黒・オレンジにする
            .foregroundStyle(active ? (lightActive ? Color.orange : Color.yellow)
                                    : (lightActive ? Color.black : Color.white))
            .frame(width: 56, height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 映像

    /// 映像と、その上に重ねる一致度・見本写真・秒読み・ピントの印。タップでピント、長押しで固定
    private var videoArea: some View {
        GeometryReader { geo in
            ZStack {
                if let image = client.image {
                    let rect = Self.fittedRect(image.size, in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(x: mirror ? -1 : 1, y: 1)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        // 長押し: 0.6 秒触れたままにした時点で（指を離す前に）AE/AF ロックにして印を出す
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if holdStart == nil {
                                        holdStart = value.location
                                        holdLocked = false
                                        let item = DispatchWorkItem {
                                            holdLocked = true
                                            focus(at: value.startLocation, in: rect, lock: true)
                                        }
                                        holdTimer = item
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
                                    } else if let start = holdStart,
                                              hypot(value.location.x - start.x, value.location.y - start.y) > 12 {
                                        // 指が動いたら長押しではない（なぞる操作）
                                        holdTimer?.cancel()
                                    }
                                }
                                .onEnded { _ in
                                    holdTimer?.cancel()
                                    holdTimer = nil
                                    holdStart = nil
                                }
                        )
                        .simultaneousGesture(
                            SpatialTapGesture().onEnded { value in
                                // 長押しで固定したときは、指を離したときのタップでロックを外さない
                                if holdLocked {
                                    holdLocked = false
                                    return
                                }
                                focus(at: value.location, in: rect, lock: false)
                                // タッチシャッター: ピントを合わせてから撮る（合うのを少し待つ）
                                let state = client.state
                                if touchShutter, rect.contains(value.location), state?.recording != true,
                                   state?.busy != true, state?.countdown == nil {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { client.send(.shutter) }
                                }
                            }
                        )
                    if let mark = focusMark {
                        let p = CGPoint(x: rect.minX + mark.point.x * rect.width,
                                        y: rect.minY + mark.point.y * rect.height)
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.yellow, lineWidth: 1.5)
                            .frame(width: 70, height: 70)
                            .overlay(alignment: .top) {
                                if mark.locked {
                                    Text("AE/AF ロック")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 4)
                                        .background(Color.yellow)
                                        .offset(y: -18)
                                }
                            }
                            .position(p)
                            .allowsHitTesting(false)
                    }
                } else {
                    waiting
                }

                // 一致度・録画中の時間（映像の左上）と、見本写真（その下）
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if let score = client.state?.score {
                            Badge(text: "一致度 \(score)%",
                                  color: client.state?.matched == true ? .green : .black.opacity(0.55))
                        }
                        if client.state?.recording == true, let seconds = client.state?.recordingSeconds {
                            Badge(text: String(format: "%02d:%02d", seconds / 60, seconds % 60), dot: .red)
                        }
                        // 連続撮影の途中は、撮り終えた枚数
                        if let shot = client.state?.burstShot, let total = client.state?.burstTotal {
                            Badge(text: "連続撮影 \(shot) / \(total)枚", color: .black.opacity(0.55))
                        }
                    }
                    if let sample = client.state?.sample {
                        // モニターで左右反転して見ているときは、見本写真も一緒に反転する
                        PoseSampleCard(imageName: sample, mirrored: (client.state?.sampleMirrored ?? false) != mirror,
                                       shown: $showSample, width: Self.sampleWidth(for: geo.size))
                    }
                }
                .padding(10)
                .padding(.top, fullScreen && chromeShown ? 60 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if let countdown = client.state?.countdown {
                    Text("\(countdown)")
                        .font(.system(size: 120, weight: .bold, design: .rounded))
                        .shadow(color: .black.opacity(0.6), radius: 8)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var waiting: some View {
        VStack(spacing: 14) {
            ProgressView().tint(.white)
            Text(client.cameraName == nil ? "撮る側を待っています" : "映像を待っています")
                .font(.headline)
            Text("撮る側の iPhone・iPad で「設定」→「リモートモニター」を開き、\n「\(RemoteWire.deviceName)」を選んでください。\n"
                 + "Wi-Fi がなくても、2 台が近く（5 m くらいまで）にあればつながります。")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// モニターの見本写真の幅。撮影画面の iPhone の大きさ（92）より 1 割大きい 101 を、
    /// 幅 390 の画面（iPhone 15 など）での大きさにして、画面の短い辺に比例して大きくする。
    /// 小さい画面でも 101 より小さくはしない。映像の幅の 4 割までにする
    static func sampleWidth(for size: CGSize) -> CGFloat {
        let base: CGFloat = 92 * 1.1
        let short = min(size.width, size.height)
        guard short > 0 else { return base }
        let proportional = base * short / 390
        return min(max(base, proportional), max(base, size.width * 0.4))
    }

    /// 画像を枠の中に比率を保って収めたときの位置
    private static func fittedRect(_ image: CGSize, in box: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return CGRect(origin: .zero, size: box) }
        let scale = min(box.width / image.width, box.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// タップした所に撮る側でピント・露出を合わせる（映像の中の位置に直して送る。左右反転して見ていれば戻す）
    private func focus(at location: CGPoint, in rect: CGRect, lock: Bool) {
        guard client.cameraName != nil, rect.width > 0, rect.height > 0, rect.contains(location) else { return }
        let shown = CGPoint(x: (location.x - rect.minX) / rect.width, y: (location.y - rect.minY) / rect.height)
        let frame = CGPoint(x: mirror ? 1 - shown.x : shown.x, y: shown.y)
        client.sendFocus(frame, lock: lock)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let id = UUID()
        withAnimation(.easeOut(duration: 0.12)) { focusMark = (shown, lock, id) }
        if !lock {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if focusMark?.id == id { withAnimation(.easeIn(duration: 0.2)) { focusMark = nil } }
            }
        }
    }

    // MARK: - 下の帯

    private var controls: some View {
        let state = client.state ?? RemoteState()
        let mode = CaptureMode(rawValue: state.mode) ?? .photo
        return HStack {
            // このモニターを開いてから撮った写真
            Button {
                showAlbum = true
            } label: {
                Group {
                    if let last = client.photos.first {
                        Image(uiImage: last.image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo.on.rectangle").font(.system(size: 18))
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.6), lineWidth: 1))
            }
            .accessibilityLabel("撮った写真を見る")
            Spacer()
            LabeledIconButton(systemImage: "timer",
                              label: state.timerSeconds == 0 ? "タイマー" : "\(state.timerSeconds)秒",
                              active: state.timerSeconds > 0) { client.send(.timer) }
                .frame(width: 64)
            Spacer()
            ShutterButton(mode: mode, isRecording: state.recording, isBusy: state.busy, progress: 0,
                          action: {
                              UIImpactFeedbackGenerator(style: .light).impactOccurred()
                              client.send(.shutter)
                          })
            Spacer()
            Button {
                client.send(.flip)
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.title2)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.primary.opacity(0.18)))
            }
            .disabled(!state.canFlip)
            .frame(width: 64)
            // 左の写真のボタンと同じ幅の空きを置いて、シャッターを真ん中にする
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        // iPad はホームバーから離す
        .padding(.bottom, UIDevice.current.userInterfaceIdiom == .pad ? 28 : 12)
        .opacity(client.cameraName == nil ? 0.35 : 1)
        .disabled(client.cameraName == nil)
    }
}

/// 撮る側の「リモートモニター」の画面。設定の画面の中で横に送って開く（NavigationStack の中に置く）。
/// 以前は設定（メニュー・シート）を閉じてから別のシートで出していたが、iPhone（iOS 27.2）では
/// 閉じた直後に出したシートが見えないまま、画面の操作を一切受け付けなくなった
struct RemoteSheet: View {
    @ObservedObject var remote: RemoteHost
    /// 「この iPhone をモニターにする」
    let onBecomeMonitor: () -> Void

    /// 画面の文に使う、この端末の呼び名（iPad では「この iPad を〜」と出す）
    static let deviceWord = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"

    var body: some View {
            List {
                Section {
                    if let name = remote.connectedMonitor {
                        HStack {
                            Label("\(name) につながっています", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Spacer()
                            Button("切る", role: .destructive) { remote.disconnectMonitor() }
                        }
                    }
                    ForEach(remote.nearbyMonitors) { peer in
                        Button {
                            remote.invite(peer)
                        } label: {
                            HStack {
                                Image(systemName: "iphone")
                                Text(peer.name)
                                Spacer()
                                if remote.invitingMonitor?.id == peer.id {
                                    ProgressView()
                                    Text("つないでいます").font(.caption).foregroundStyle(.secondary)
                                } else if remote.connectedMonitor == peer.name {
                                    Text("表示中").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text("つなぐ").font(.caption.weight(.semibold))
                                }
                            }
                        }
                    }
                    if remote.nearbyMonitors.isEmpty && remote.connectedMonitor == nil {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("近くのモニターを探しています")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("アプリのモニターにつなぐ（iPhone・iPad）")
                        // 見出しは大文字にしない（iPhone が IPHONE になる）
                        .textCase(nil)
                } footer: {
                    Text("もう一台の iPhone・iPad でHameraを開き、「設定」→「リモートモニター」→「この iPhone（iPad）をモニターにする」を押すと、"
                         + "ここに出ます（1 台だけなら自動でつなぎます）。Wi-Fi がなくても、近く（5 m くらいまで）にあればつながり、途中で切れてもつなぎ直します。"
                         + "シャッターを押すと、この \(Self.deviceWord) のカメラで撮ります。")
                }

                Section {
                    Toggle("ブラウザのモニターを開く", isOn: Binding(
                        get: { remote.webURL != nil },
                        set: { $0 ? remote.startWeb() : remote.stopWeb() }))
                    if let url = remote.webURL {
                        VStack(spacing: 10) {
                            if let qr = Self.qrCode(url.absoluteString) {
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 200, height: 200)
                            }
                            Text(url.absoluteString)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                            Text(remote.webViewers > 0 ? "\(remote.webViewers) 台が見ています" : "まだ誰も見ていません")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    if let error = remote.webError {
                        Text(error).foregroundStyle(.orange)
                    }
                } header: {
                    Text("ブラウザで見る（Android・タブレットなど）")
                        .textCase(nil)
                } footer: {
                    Text("もう一台を同じ Wi-Fi か、この iPhone のテザリング（インターネット共有）につなぎ、カメラで QR コードを読みます。"
                         + "アプリを入れなくても使えます。QR コードの URL を知っている人だけが見られます。")
                }

                Section {
                    Button {
                        // 全画面は、設定の画面の上に重ねて出す（閉じてから出すと iPhone で固まる）
                        onBecomeMonitor()
                    } label: {
                        Label("この \(Self.deviceWord) をモニターにする", systemImage: "rectangle.on.rectangle")
                    }
                } footer: {
                    Text("撮る側の映像を映し、ここからシャッターを押せます。モニターにしている間、この \(Self.deviceWord) のカメラは止まります。")
                }
            }
            .navigationTitle("リモートモニター")
            .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            Diagnostics.log("リモート: 画面が開いた")
            remote.startBrowsing()
        }
        .onDisappear { remote.stopBrowsing() }
    }

    private static func qrCode(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// 撮る側の画面に出す「モニター中」の印
struct RemoteStatusBadge: View {
    @ObservedObject var remote: RemoteHost

    var body: some View {
        if remote.isStreaming {
            let count = (remote.connectedMonitor != nil ? 1 : 0) + remote.webViewers
            Badge(text: count > 1 ? "モニター \(count) 台" : "モニター中", color: Color.blue.opacity(0.8))
        }
    }
}
