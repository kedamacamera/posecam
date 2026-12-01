import PhotosUI
import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var library = PoseLibrary()
    @Environment(\.scenePhase) private var scenePhase

    @State private var panel: ControlPanel?
    /// 美肌・スタイルで選んでいる項目（パネルを閉じても覚えておく。脚長のときは伸ばす範囲の線を出す）
    @State private var beautyItem: BeautyItem = .smoothing
    /// 選んだポーズの見本写真を左下に出すか
    @AppStorage("showPoseSample") private var showPoseSample = true
    @State private var selectedPose: PoseTemplate?
    @State private var mirrorPose = false
    @State private var poseOpacity = 0.85
    @State private var showLibrary = false
    @State private var showAlbum = false
    /// 設定の画面（リモートモニター・ライセンスはこの中で横に送って開く）
    @State private var showSettings = false
    /// 撮影後にプレビューを表示する（設定。覚えておく）
    @AppStorage(CameraManager.capturePreviewKey) private var capturePreview = false
    /// タッチシャッター（設定。初めはオフ。覚えておく）。オンならタップで撮る、オフならタップでピント・露出を合わせる
    @AppStorage("touchShutter") private var touchShutter = false
    /// 最後に知ったモニターのつながり（つながった瞬間だけ設定を閉じるため）
    @State private var knownMonitor: String?
    /// プレビューの大きさ（モニターからのピントの印をこの画面に出すため）
    @State private var previewViewSize: CGSize = .zero
    /// 連続撮影の終わりをライトで知らせる（設定。初めはオン。覚えておく）
    @AppStorage(CameraManager.burstEndLightKey) private var burstEndLight = true
    /// いま表示している撮影後のプレビュー
    @State private var shownCapture: CapturedPhoto?
    /// 前回、画面が固まったまま終わっていたら、記録をコピーしたことを知らせる
    @State private var showHangNotice = Diagnostics.previousHang
    /// この端末をモニターにした全画面（設定の画面の上に重ねて出す）
    @State private var showMonitor = false
    /// 構図のガイドの線
    @AppStorage("gridStyle") private var gridStyle: GridStyle = .off
    /// 水平器
    @AppStorage("showLevel") private var showLevel = true
    @State private var zoomAtGestureStart: CGFloat?
    /// タップしてピント・露出を合わせた所（プレビューの中の位置）。nil なら枠を出さない
    @State private var focusPoint: CGPoint?
    @State private var focusDimmed = false
    @State private var focusDimTask: Task<Void, Never>?
    @State private var biasAtPanStart: Float?
    /// 本体のボタンを押し続けたときの短い動画
    @State private var hardwareHoldTask: Task<Void, Never>?
    @State private var hardwareQuickVideo = false
    /// 倍率ボタンの帯の位置（画面の座標。持ち上げる前）
    @State private var lensBarFrame: CGRect?
    /// パネルを下へなぞっている途中
    @State private var panelFlicking = false
    /// 写真の保存に時間がかかっている（0.7 秒たっても終わらない）ときだけ「保存中」を出す
    @State private var showsSaving = false
    @State private var crashReport: CrashReport? = Diagnostics.previousCrash
    /// パネル・シャッター・撮影モードの範囲の上端（画面の座標）
    @State private var controlsTop: CGFloat = .infinity
    /// シャッターの段・撮影モードの段の上端（画面の座標）。プレビューに重なっているかを決めるのに使う
    @State private var shutterRowTop: CGFloat = 0
    @State private var modeRowTop: CGFloat = 0
    /// 実際に表示しているプレビューの下端（画面の座標）。計算した値ではなく、表示された位置を測る
    @State private var measuredPreviewBottom: CGFloat?
    /// ブラウザのモニターで見ている人の数（増えた瞬間を知るため）
    @State private var knownWebViewers = 0
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .system
    /// 女優ライト（インカメのとき、プレビューの周りの画面を一色に光らせる）。点けたか・色・明るさを覚えておく
    @AppStorage("screenLightOn") private var screenLightOn = false
    @AppStorage(ScreenLightColor.storageKey) private var screenLightColor: ScreenLightColor = .white
    @AppStorage("screenLightStrength") private var screenLightStrength = 1.0
    /// シミュレーター（カメラがない）で女優ライトの見た目を確かめる（Debug ビルドの起動引数 -demoScreenLight）
    @State private var demoScreenLight = false
    @Environment(\.colorScheme) private var colorScheme

    /// 上のバーの高さ。iPad はボタンを大きくし、少し下げる（押しにくかった）
    private let topBarHeight: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 66 : 50

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let screen = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                                height: geo.size.height + insets.top + insets.bottom)

            ZStack(alignment: .top) {
                if screenLightActive {
                    // 女優ライト: 画面の地を選んだ色で光らせる（明るさは黒に重ねる濃さで下げる）
                    ZStack {
                        Color.black
                        screenLightColor.color.opacity(screenLightStrength)
                    }
                    .animation(.easeOut(duration: 0.2), value: screenLightColor)
                } else {
                    Color.chromeBackground
                }

                if camera.cameraAuthorized {
                    preview(screen: screen, topInset: insets.top)

                    VStack(spacing: 0) {
                        topBar
                            .frame(height: topBarHeight)
                            .padding(.top, insets.top)
                            // フルの比率では上のバーも映像の上に重なるので、外観の設定によらず白い文字にする
                            .environment(\.colorScheme, screenLightActive ? .light
                                         : camera.aspect == .full ? .dark : colorScheme)
                        statusRow
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                        Spacer(minLength: 0)
                        bottomControls(previewBottom: measuredPreviewBottom
                                           ?? previewBottom(screen: screen, topInset: insets.top),
                                       // iPad はホームバーのすぐ上に撮影モードがあると、押したつもりで
                                       // アプリの切り替えになるので、少し上げる
                                       bottomPadding: max(insets.bottom, 12)
                                           + (UIDevice.current.userInterfaceIdiom == .pad ? 18 : 0))
                    }

                    if camera.template != nil {
                        poseSideBar
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                            .padding(.trailing, 10)
                            .offset(y: -40)
                    }

                    if let timeline = camera.burstTimeline {
                        BurstRing(timeline: timeline)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    // 女優ライトのときは、撮った瞬間に画面を暗くしない（光が消えて顔が暗く写るため）
                    if !screenLightActive {
                        ShutterBlackout(trigger: camera.shutterCount)
                    }

                    // ダイレクトフラッシュの注意は、上の「保存中」と並べず、撮影画面のまん中より少し上に出す
                    // （並べると「保存中」が出たときに左へずれて読みにくかった）
                    // 熱でフラッシュ・ライトが使えないときは、ダイレクトフラッシュの注意より優先して同じ場所に出す
                    if heatBlocksFlash {
                        HeatWarning()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .offset(y: -screen.height * 0.18)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    } else if let notice = directFlashNotice {
                        Badge(text: notice, color: Color.orange.opacity(0.9))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .offset(y: -screen.height * 0.18)
                            .allowsHitTesting(false)
                            .animation(.easeOut(duration: 0.15), value: notice)
                    }

                    if let countdown = camera.countdown {
                        Text("\(countdown)")
                            .font(.system(size: 120, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }
                } else {
                    PermissionView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // モニターで見ている間は、撮る側の画面を黒くして明るさを下げ、プレビューの描画を止める（発熱対策）
                if camera.cameraAuthorized {
                    MonitorPowerSaveCover(remote: camera.remote) { camera.setPreviewPaused($0) }
                }

                if let capture = shownCapture {
                    CapturePreviewOverlay(image: capture.image) {
                        withAnimation(.easeIn(duration: 0.15)) { shownCapture = nil }
                    }
                }

                if let message = camera.statusMessage {
                    Badge(text: message, color: .black.opacity(0.8))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }

                if let report = crashReport {
                    CrashReportView(report: report) { disableEffects in
                        if disableEffects {
                            camera.settings.smoothing = 0
                            camera.settings.brightening = 0
                        }
                        crashReport = nil
                        camera.start()
                    }
                }
            }
            .frame(width: screen.width, height: screen.height)
            .ignoresSafeArea()
            // 端末の「ボタンの形」「文字を太くする」「文字の大きさ」で撮影画面が崩れないようにする
            .cameraChromeLayout()
            .onAppear { camera.setScreenAspect(screen.width / screen.height) }
            .onChange(of: screen) { camera.setScreenAspect(screen.width / screen.height) }
        }
        .onAppear { appearance.applyToWindows() }
        // 女優ライトの間は画面の明るさを最大にする
        .modifier(ScreenLightBrightness(on: screenLightActive))
        .onChange(of: appearance) { appearance.applyToWindows() }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            // 前回カメラ起動中に落ちていたら、記録を見せるまでカメラは起動しない
            if crashReport == nil { camera.start() }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demoScreenLight") {
                demoScreenLight = true
                screenLightOn = true
                screenLightColor = .pink
            }
            // モニター側の女優ライトの見た目（設定 → モニターになる を開く）
            if ProcessInfo.processInfo.arguments.contains("-demoMonitorLight") {
                UserDefaults.standard.set(true, forKey: "monitorScreenLight")
                screenLightColor = .purple
                showSettings = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { showMonitor = true }
            }
            if ProcessInfo.processInfo.arguments.contains("-demoHeatWarning") {
                camera.flashOn = true
                camera.showHeatWarningForPreview()
            }
            #endif
            camera.remote.onCommand = { handleRemote($0) }
            // モニターでタップした所にピント・露出を合わせ、この画面にもピントの印を出す
            camera.remote.onFocus = { focus in
                let p = CGPoint(x: focus.x, y: focus.y)
                camera.focus(at: p, in: CGSize(width: 1, height: 1), lock: focus.lock)
                if previewViewSize.width > 0 {
                    showFocus(at: CGPoint(x: p.x * previewViewSize.width, y: p.y * previewViewSize.height))
                }
            }
        }
        // モニターに送るガイドの絵と状態（見ているモニターがあるときだけ作る）
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                updateRemote()
            }
        }
        // この iPhone をモニターにしている間は、カメラを止める（撮る側としての送信もやめる）
        .onChange(of: showMonitor) {
            if showMonitor {
                camera.remote.disconnectMonitor()
                camera.remote.stopWeb()
                camera.suspend()
            } else if crashReport == nil {
                camera.resume()
            }
        }
        // モニターとつながったら、設定の画面を閉じて撮影画面に戻る（撮る側はすぐ構えられるように）。
        // 「つながっていない → つながった」に変わった 1 回だけ閉じる。以前は画面を作り直すたびに今の値が届き、
        // つながっている間は設定を開いた瞬間に閉じてしまい、設定が開けなかった
        .onReceive(camera.remote.$connectedMonitor) { name in
            let wasConnected = knownMonitor != nil
            knownMonitor = name
            if name != nil, !wasConnected, showSettings, !showMonitor { showSettings = false }
        }
        // ブラウザのモニターでも同じく、見る人が 0 人 → 1 人以上になったときに撮影画面に戻る
        .onReceive(camera.remote.$webViewers) { count in
            let had = knownWebViewers
            knownWebViewers = count
            if count > 0, had == 0, showSettings, !showMonitor { showSettings = false }
        }
        .onChange(of: selectedPose) { updateTemplate() }
        // 撮影後のプレビュー: 撮れた写真を 1.5 秒表示する（次の写真が来たら差し替える）
        .onChange(of: camera.lastCapture) {
            guard capturePreview, let capture = camera.lastCapture else { return }
            withAnimation(.easeOut(duration: 0.15)) { shownCapture = capture }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if shownCapture == capture { withAnimation(.easeIn(duration: 0.2)) { shownCapture = nil } }
            }
        }
        // アルバム（写真の表示・編集）を開いている間はカメラを止める（裏で動き続けて熱くなり、電池が減っていた）
        .onChange(of: showAlbum) {
            if showAlbum {
                camera.suspend()
            } else if crashReport == nil {
                camera.resume()
            }
        }
        .onChange(of: camera.focusResetCount) { focusPoint = nil }
        // インカメで女優ライトを点けているときは、iPhone のフラッシュ（撮る瞬間に画面が白く光る）は使わない
        .onChange(of: camera.position) {
            if camera.position == .front && screenLightOn { camera.flashOn = false }
        }
        .onChange(of: camera.savingPhotos) {
            if camera.savingPhotos == 0 {
                showsSaving = false
            } else if !showsSaving {
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    if camera.savingPhotos > 0 { showsSaving = true }
                }
            }
        }
        .onChange(of: showsLegRange) { camera.showsLegRange = showsLegRange }
        .onChange(of: mirrorPose) { updateTemplate() }
        // 比率を変えても、ポーズの型は同じ大きさのまま（縦長の比率で拡大しない）
        .onChange(of: camera.frameAspect) { updateTemplate() }
        .onChange(of: scenePhase) {
            if scenePhase != .active {
                camera.stopRecordingIfNeeded()
                // 起動直後に閉じられただけのときに「落ちた」と判定しないようにする
                Diagnostics.markHealthy()
            }
        }
        .sheet(isPresented: $showLibrary) {
            PoseLibraryView(library: library, selection: $selectedPose)
        }
        // 設定は撮影画面とは別の全画面にする（BeautyCam のように）。半分の高さのシートで開くと、
        // 後ろの撮影画面の位置が変わって倍率ボタンの帯の作り直しが止まらなくなるきっかけにもなっていた
        .fullScreenCover(isPresented: $showSettings) {
            settingsSheet
        }
        .alert("前回、画面が固まりました", isPresented: $showHangNotice) {
            Button("記録をコピー") {
                UIPasteboard.general.string = (["iOS \(UIDevice.current.systemVersion)"] + Diagnostics.events)
                    .joined(separator: "\n")
            }
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("どこで止まったかの記録を残しました。「記録をコピー」を押して、その中身を送ってください。")
        }
        .fullScreenCover(isPresented: $showAlbum) {
            AlbumView()
        }
        .sheet(item: $camera.snapClip) { clip in
            SnapPickerView(clip: clip) { image in camera.setThumbnail(image) }
        }
    }

    // MARK: - プレビュー

    /// 3:4・9:16 は上のバーのすぐ下から、フルは画面全体に表示する。
    private func preview(screen: CGSize, topInset: CGFloat) -> some View {
        let size = previewSize(screen: screen, topInset: topInset)
        let height = size.height
        let top = previewTop(topInset: topInset)

        return ZStack {
            CameraPreview(renderer: camera.renderer)
            Group {
                if let template = camera.template {
                    TemplateLayer(feed: camera.poseFeed, template: template, opacity: poseOpacity)
                }
                if camera.showSkeleton {
                    SkeletonLayer(feed: camera.poseFeed,
                                  template: camera.template?.isObject == true ? nil : camera.template)
                }
                if gridStyle != .off {
                    GridOverlay(style: gridStyle)
                }
                if showLevel {
                    LevelView()
                }
            }
            .allowsHitTesting(false)
            // タップ（ピント・露出）・長押し（AE/AF ロック）・上下（露出）・つまむ（ズーム）・本体のボタン（シャッター）
            CameraGestureView(hardwareShutterEnabled: hardwareShutterEnabled,
                              ignoreBelow: touchFloor - top,
                              // フルの比率では上のバーも映像に重なるので、その範囲の指も受け取らない
                              ignoreAbove: camera.aspect == .full ? topInset + topBarHeight - top : 0,
                              onTap: { point, size in handleTap(point, size) },
                              onLongPress: { point, size in handleLongPress(point, size) },
                              onVerticalPan: { dy in handlePan(dy) },
                              onPinch: { scale in
                                  guard let scale else { zoomAtGestureStart = nil; return }
                                  let start = zoomAtGestureStart ?? camera.displayZoom
                                  zoomAtGestureStart = start
                                  camera.setDisplayZoom(start * scale)
                              },
                              onHardwareButton: { pressed in hardwareButton(pressed) })
            if let focusPoint {
                FocusIndicator(point: focusPoint, locked: camera.isFocusLocked, bias: camera.exposureBias,
                               dimmed: focusDimmed)
            }
            if camera.isFocusLocked {
                Text("AE/AF ロック")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.yellow))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 50)
                    .allowsHitTesting(false)
            }
            if showsLegRange {
                LegRangeOverlay(feed: camera.poseFeed, settings: $camera.settings)
            }
        }
        .frame(width: size.width, height: height)
        // 女優ライトのときは、光る地の上に浮かぶ小さな窓にする（角を丸める）
        .clipShape(RoundedRectangle(cornerRadius: screenLightActive ? 18 : 0))
        // ピントの印の位置に使う、映像の部分の大きさ（iPad の 9:16 などで左右に余白をつける前）
        .onGeometryChange(for: CGSize.self) { $0.size } action: { previewViewSize = $0 }
        // iPad の 9:16 など、高さに合わせて幅が画面より狭くなるときは中央に置く
        .frame(width: screen.width)
        // 倍率ボタンの帯がプレビューの下端にかからないよう、表示されたプレビューの下端を測っておく
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { measuredPreviewBottom = $0 }
        .padding(.top, top)
    }

    /// 美肌・スタイルのパネルで脚長を選んでいる
    private var showsLegRange: Bool { panel == .beauty && beautyItem == .legLength }

    // MARK: - ピント・露出・本体のボタン

    /// アルバム・編集などの画面を開いている間は、音量ボタンをふつうの音量ボタンに戻す
    private var hardwareShutterEnabled: Bool {
        camera.cameraAuthorized && !showAlbum && !showLibrary && !showMonitor && !showSettings
            && camera.snapClip == nil && crashReport == nil
    }

    /// タップ: パネルが開いていれば閉じる。閉じていれば、その所にピントと露出を合わせる
    private func handleTap(_ point: CGPoint, _ size: CGSize) {
        if panel != nil {
            withAnimation(.easeOut(duration: 0.18)) { panel = nil }
            return
        }
        camera.focus(at: point, in: size, lock: false)
        showFocus(at: point)
        // タッチシャッター: タップした所にピントを合わせてから撮る（合うのを少し待つ）
        if touchShutter, !camera.isRecording, !camera.isSequenceRunning, camera.countdown == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { camera.shutterPressed() }
        }
    }

    /// 長押し: ピントと露出を合わせて固定する（AE/AF ロック）
    private func handleLongPress(_ point: CGPoint, _ size: CGSize) {
        if panel != nil {
            withAnimation(.easeOut(duration: 0.18)) { panel = nil }
            return
        }
        camera.focus(at: point, in: size, lock: true)
        showFocus(at: point)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// 枠が出ている間、上下になぞると露出を補正する（上で明るく。120 ポイントで 1 段）
    private func handlePan(_ dy: CGFloat?) {
        guard focusPoint != nil else { return }
        guard let dy else {
            biasAtPanStart = nil
            scheduleFocusDim()
            return
        }
        let start = biasAtPanStart ?? camera.exposureBias
        biasAtPanStart = start
        focusDimTask?.cancel()
        focusDimmed = false
        camera.setExposureBias(start - Float(dy / 120))
    }

    private func showFocus(at point: CGPoint) {
        focusPoint = point
        focusDimmed = false
        scheduleFocusDim()
    }

    private func scheduleFocusDim() {
        focusDimTask?.cancel()
        focusDimTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            focusDimmed = true
        }
    }

    /// 本体のボタン（音量・イヤホン・リモコン・AirPods）。離したらシャッター。
    /// 写真モードで押し続けると、画面のシャッターの長押しと同じく短い動画を撮り、離すと止める
    private func hardwareButton(_ pressed: Bool) {
        if pressed {
            hardwareHoldTask?.cancel()
            hardwareQuickVideo = false
            guard camera.mode == .photo, !camera.isSequenceRunning, !camera.isRecording else { return }
            hardwareHoldTask = Task {
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                hardwareQuickVideo = true
                camera.startQuickVideo()
            }
            return
        }
        hardwareHoldTask?.cancel()
        hardwareHoldTask = nil
        if hardwareQuickVideo {
            hardwareQuickVideo = false
            camera.stopQuickVideo()
        } else if !(camera.isRecording && camera.isQuickVideo) {
            camera.shutterPressed()
        }
    }

    // MARK: - 上部

    private var topBar: some View {
        HStack {
            // どのボタンも同じ幅にして、文字の長さ（グリッドの種類など）でほかのボタンの位置がずれないようにする
            AspectMenu(aspect: $camera.aspect)
                .disabled(camera.isRecording)
                .frame(width: Self.topItemWidth)
            Spacer()
            GridMenu(style: $gridStyle)
                .frame(width: Self.topItemWidth)
            Spacer()
            LabeledIconButton(systemImage: "timer",
                              label: camera.timerSeconds == 0 ? "タイマー" : "\(camera.timerSeconds)秒",
                              active: camera.timerSeconds > 0) {
                camera.timerSeconds = next(after: camera.timerSeconds, in: [0, 3, 6, 10])
            }
            .frame(width: Self.topItemWidth)
            Spacer()
            LabeledIconButton(systemImage: "square.stack.3d.down.right",
                              label: camera.burstCount == 1 ? "連続撮影" : "\(camera.burstCount)枚",
                              active: camera.burstCount > 1) {
                // ダイレクトフラッシュのときは 3 枚まで（1 枚の加工が重く、続けて撮ると保存できないことがあった）
                camera.burstCount = next(after: camera.burstCount,
                                         in: camera.flashOn && camera.directFlash ? [1, 3] : [1, 3, 5, 10, 20, 30])
            }
            .disabled(camera.mode != .photo)
            .opacity(camera.mode == .photo ? 1 : 0.4)
            .frame(width: Self.topItemWidth)
            Spacer()
            // 以前はメニュー（Menu）にしていたが、メニューからシートを出すと、iPhone では表示されないまま
            // 画面の操作を一切受け付けなくなった（メニューが閉じるのを 0.35 秒待っても直らなかった）。
            // 設定はシートにし、そこから開く画面は、設定のシートが閉じ切ってから（onDismiss で）出す
            Button {
                showSettings = true
            } label: {
                LabeledIcon(systemImage: camera.muteShutter ? "speaker.slash" : "ellipsis.circle", label: "設定")
            }
            .buttonStyle(.plain)
            .frame(width: Self.topItemWidth)
        }
        .padding(.horizontal, 10)
        // iPad はボタンを少し下げる（画面の上端に近すぎて押しにくかった）
        .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 10 : 0)
    }

    /// 設定の画面のいちばん下に出す版の情報。例: 「バージョン 0.1.0（ビルド 152）\nab12cd3・2026-11-10 09:30」
    private static let versionText: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let commit = (info["PoseCamCommit"] as? String) ?? ""
        let date = (info["PoseCamBuildDate"] as? String) ?? ""
        let detail = [commit, date].filter { !$0.isEmpty }.joined(separator: "・")
        return "バージョン \(version)（ビルド \(build)）" + (detail.isEmpty ? "" : "\n\(detail)")
    }()

    /// 設定の画面（全画面）の中身
    private var settingsSheet: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(camera.canMuteShutter ? "ミュート" : "ミュート（画質が落ちます）", isOn: $camera.muteShutter)
                    Toggle("タッチシャッター", isOn: $touchShutter)
                    Toggle("撮影後にプレビューを表示", isOn: $capturePreview)
                    Toggle("連続撮影の終わりをライトで知らせる", isOn: $burstEndLight)
                } header: {
                    Text("撮影")
                } footer: {
                    Text("タッチシャッター: オンにすると、映像をタップした所にピントを合わせて撮ります。"
                         + "オフのときは、タップでピント・露出を合わせます。長押しはどちらも AE/AF ロックです。\n"
                         + "撮影後のプレビュー: 写真を撮ったあと、撮れた写真を少しのあいだ大きく表示します（タップで閉じる）。"
                         + "モニター（アプリ）につないでいるときは、モニターにも表示します。\n"
                         + "連続撮影の終わり: 背面カメラで連続撮影が終わったとき、ライトを 2 回点滅させて知らせます。")
                }
                Section("表示") {
                    Toggle("骨格を表示", isOn: $camera.showSkeleton)
                    Toggle("水平器", isOn: $showLevel)
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    } label: {
                        Label("外観（ダーク・ライト）", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.menu)
                }
                // リモートモニター・ライセンスは、この画面の中で横に送って開く。
                // 閉じてから別のシートで出すと、iPhone（iOS 27.2）ではそのシートが見えないまま固まった
                Section {
                    NavigationLink {
                        RemoteSheet(remote: camera.remote) { showMonitor = true }
                    } label: {
                        Label("リモートモニター", systemImage: "rectangle.on.rectangle")
                    }
                } header: {
                    Text("リモートモニター")
                } footer: {
                    Text("もう 1 台の iPhone・iPad やブラウザに撮影画面を映し、そこからシャッターを押せます。")
                }
                Section {
                    Button {
                        UIPasteboard.general.string = ([
                            "iOS \(UIDevice.current.systemVersion)",
                        ] + Diagnostics.events).joined(separator: "\n")
                        showSettings = false
                    } label: {
                        Label("動作の記録をコピー", systemImage: "doc.on.doc")
                    }
                    NavigationLink {
                        LicensesView()
                    } label: {
                        Label("ライセンス", systemImage: "doc.text")
                    }
                } header: {
                    Text("その他")
                } footer: {
                    // どのビルドを入れているか（ビルド番号は GitHub Actions の通し番号）
                    Text(Self.versionText)
                        .font(.footnote.monospacedDigit())
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                        .textSelection(.enabled)
                }
            }
            // 見出しは大文字にしない
            .textCase(nil)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .accessibilityLabel("撮影画面に戻る")
                }
            }
        }
        // この端末をモニターにした全画面は、設定の画面の上に重ねて出す（閉じてから出さない）
        .fullScreenCover(isPresented: $showMonitor) {
            RemoteMonitorView { showMonitor = false }
        }
        .onAppear { Diagnostics.log("設定: 画面が開いた") }
    }

    /// 本体が熱くなって、いま使おうとしているフラッシュ（写真）・ライト（動画・スナップ）が止められている
    private var heatBlocksFlash: Bool {
        guard camera.flashOn else { return false }
        return camera.mode == .photo ? camera.isFlashBlocked : camera.isTorchBlocked
    }

    /// ダイレクトフラッシュの注意。撮っている間（ライトが光り始めてから）は「動かないで」、
    /// 撮る前に動いているときは「止まってから」
    private var directFlashNotice: String? {
        guard camera.flashOn && camera.directFlash && camera.mode == .photo else { return nil }
        if camera.isFlashShooting { return "撮影中は動かないでください" }
        if camera.isMovingTooMuch { return "動いています。止まってから撮ってください" }
        return nil
    }

    /// 一致度・録画時間・連続撮影の進み具合。
    private var statusRow: some View {
        HStack {
            if let template = camera.template, !template.isObject {
                MatchBadge(feed: camera.poseFeed)
            }
            Spacer()
            RemoteStatusBadge(remote: camera.remote)
            if let progress = camera.burstProgress {
                Badge(text: progress)
            }
            if showsSaving {
                Badge(text: camera.savingPhotos > 1 ? "写真を保存中（\(camera.savingPhotos) 枚）・アプリを閉じないでください"
                                                    : "写真を保存中・アプリを閉じないでください")
            }
            if camera.savingVideos > 0 {
                Badge(text: camera.savingVideos > 1 ? "動画を保存中（\(camera.savingVideos) 本）" : "動画を保存中")
            }
            if camera.isRecording {
                let seconds = camera.recordingSeconds
                Badge(text: camera.mode == .snap
                      ? "スナップ \(seconds)/\(CameraManager.snapMaxSeconds)秒"
                      : String(format: "%02d:%02d", seconds / 60, seconds % 60),
                      dot: .red)
            }
        }
        .frame(height: 32)
    }

    private var poseSideBar: some View {
        PoseSideBar(opacity: $poseOpacity,
                    mirrored: $mirrorPose,
                    autoShutter: $camera.autoShutter,
                    recommendedZoom: camera.template?.recommendedZoom,
                    canAutoShutter: camera.mode == .photo && camera.template?.isObject != true,
                    onClear: { selectedPose = nil },
                    onApplyZoom: { camera.setDisplayZoom(CGFloat($0), animated: true) })
    }

    // MARK: - 下部

    /// プレビューの大きさ。ふつうは画面の幅に合わせる。iPad の 9:16 のように、幅に合わせると上のバーの下に
    /// 入りきらないときは、高さに合わせて幅を狭める（以前は高さだけ削っていたので、映像の比率が崩れ、
    /// 画面より高くなった分で上のバーが画面の外へ押し出されていた）
    private func previewSize(screen: CGSize, topInset: CGFloat) -> CGSize {
        let full: CGSize = {
            guard camera.aspect != .full, let ratio = camera.aspect.ratio else { return screen }
            let available = screen.height - topInset - topBarHeight
            let height = screen.width / ratio
            if height <= available { return CGSize(width: screen.width, height: height) }
            return CGSize(width: (available * ratio).rounded(), height: available)
        }()
        guard screenLightActive else { return full }
        // 女優ライト: プレビューを小さくして、周りの光る面を広くする（光る面積が広いほど顔が明るくなる）
        return CGSize(width: (full.width * Self.screenLightPreviewScale).rounded(),
                      height: (full.height * Self.screenLightPreviewScale).rounded())
    }

    /// 女優ライトのときのプレビューの大きさ（ふだんの何倍か）
    private static let screenLightPreviewScale: CGFloat = 0.62

    /// プレビューの上端（画面の上端からの位置）。フルは画面の上端から。女優ライトのときは上のバーの下から
    private func previewTop(topInset: CGFloat) -> CGFloat {
        camera.aspect == .full && !screenLightActive ? 0 : topInset + topBarHeight + (screenLightActive ? 8 : 0)
    }

    /// プレビューの下端（画面の上端からの位置）
    private func previewBottom(screen: CGSize, topInset: CGFloat) -> CGFloat {
        guard camera.aspect != .full || screenLightActive else { return screen.height }
        return previewTop(topInset: topInset) + previewSize(screen: screen, topInset: topInset).height
    }

    /// 女優ライトを光らせている（インカメのときだけ。アルバム・設定・モニターの画面を開いている間は消す）
    private var screenLightActive: Bool {
        screenLightOn && (camera.position == .front || demoScreenLight)
            && camera.cameraAuthorized && !showAlbum && !showSettings && !showMonitor
    }

    /// シャッター・撮影モードの段の外観。女優ライトの明るい地の上では黒い文字、映像に重なる所は白い文字
    private func controlScheme(rowTop: CGFloat, previewBottom: CGFloat) -> ColorScheme {
        if screenLightActive { return .light }
        return rowTop < previewBottom - 1 ? .dark : colorScheme
    }

    /// 倍率ボタンの帯（丸い黒い地を含む）がプレビューの下端にかかる・近すぎるときに動かす量。
    /// 以前は「下端をまたいでいるか」を計算上のプレビューの位置で決めていて、実際の表示と数ポイント食い違うと
    /// 動かさず、帯の黒い地の上側が映像に少しかかって見えていた。
    /// 表示されたプレビューの下端を測り、帯との間を必ず gap 以上空ける。まずプレビューの外（下）へ下げ、
    /// 下のボタンとの間が足りないときだけ映像の上へ上げる
    private func lensBarShift(previewBottom: CGFloat) -> CGFloat {
        guard let frame = lensBarFrame else { return 0 }
        let gap: CGFloat = 6
        guard frame.maxY > previewBottom - gap, frame.minY < previewBottom + gap else { return 0 }
        let down = previewBottom + gap - frame.minY
        if frame.maxY + down <= controlsTop - 2 { return down }
        return previewBottom - gap - frame.maxY
    }

    /// これより下（画面の上端からの位置）の指は、プレビューの操作面（ピント・ズーム）で受け取らない。
    /// 倍率ボタンの帯も含める（以前はパネル・シャッターの範囲だけで、倍率ボタンを押した指を操作面が取り、
    /// ボタンの反応が悪かった）
    private var touchFloor: CGFloat {
        guard camera.lensOptions.count > 1, let frame = lensBarFrame else { return controlsTop }
        let shift = lensBarShift(previewBottom: measuredPreviewBottom ?? .greatestFiniteMagnitude)
        return min(controlsTop, frame.minY + shift - 8)
    }

    private func bottomControls(previewBottom: CGFloat, bottomPadding: CGFloat) -> some View {
        VStack(spacing: 10) {
            // 選んだポーズの見本写真（左下）。タップで隠す・出す
            if let name = selectedPose?.imageName {
                PoseSampleCard(imageName: name, mirrored: mirrorPose, shown: $showPoseSample)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12)
            }
            if camera.lensOptions.count > 1 {
                LensBar(options: camera.lensOptions, zoom: camera.displayZoom,
                        minZoom: camera.minDisplayZoom, maxZoom: camera.maxDisplayZoom,
                        activeLens: camera.activeLensName,
                        onSelect: { camera.setDisplayZoom($0, animated: true) },
                        onZoom: { camera.setDisplayZoom($0) })
                    // 帯がプレビューの下端にまたがって、半分だけ映像の上にはみ出して見えないようにする
                    // ずらす（offset）より外側で測る。内側で測ると、ずらした後の位置を読んでしまい、
                    // 「かかる → ずらす → かからない → 戻す → かかる…」と作り直しが止まらなくなった
                    // （iPhone で設定を開くと、画面が固まったまま戻らなかった原因）
                    .offset(y: lensBarShift(previewBottom: previewBottom))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lensBarFrame = $0 }
            }

            // パネル・シャッター・撮影モードの範囲。フルの比率ではこの下にもプレビュー（ピント・露出の操作面）があり、
            // ボタンを押したつもりの指を操作面が取ってしまい、撮影モードが切り替わらずにピントの枠が出ていた。
            // この範囲より下の指は、操作面では受け取らない
            VStack(spacing: 10) {
                if panel != nil {
                    // パネルを開いている間は、下のパネルの切り替えボタンを隠して画面を広くし、代わりに閉じる印を出す
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { panel = nil }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 22)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                    }
                    .transition(.opacity)
                }

                if let panel {
                    Group {
                        switch panel {
                        case .pose:
                            PoseStrip(library: library, selection: $selectedPose,
                                      frameAspect: camera.frameAspect) { showLibrary = true }
                        case .filter:
                            FilterStrip(selection: $camera.settings.filter, strength: $camera.settings.filterStrength)
                        case .beauty:
                            BeautyPanel(settings: $camera.settings, showOriginal: $camera.showOriginal,
                                        selected: $beautyItem)
                        }
                    }
                    // 美肌・スタイルはスライダーが多いので少し高くする（はみ出した分はスクロール）
                    .frame(height: panel == .beauty ? 120 : panel == .pose ? 140 : 134)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.6)))
                    .padding(.horizontal, 8)
                    // パネルは下へフリックしても閉じられる（横のスクロールとは向きで区別する）
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { value in
                                // 下へなぞり始めたら、指を離したときに下のポーズ・フィルターが選ばれないようにする
                                let down = value.translation.height
                                if down > 12, down > abs(value.translation.width) { panelFlicking = true }
                            }
                            .onEnded { value in
                                let down = value.translation.height
                                if down > 40, down > abs(value.translation.width) * 1.2 {
                                    withAnimation(.easeOut(duration: 0.18)) { self.panel = nil }
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { panelFlicking = false }
                            }
                    )
                    .environment(\.suppressPanelTaps, panelFlicking)
                // パネルは映像の上に重なるので、外観の設定によらず暗い表示
                .environment(\.colorScheme, .dark)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if panel == nil {
                    if screenLightActive {
                        ScreenLightBar(color: $screenLightColor, strength: $screenLightStrength)
                            .transition(.opacity)
                    }
                    PanelChips(panel: $panel)
                        .transition(.opacity)
                }

                HStack {
                    flashButton
                    Spacer()
                    ShutterButton(mode: camera.mode,
                                  isRecording: camera.isRecording,
                                  isBusy: camera.isCapturing || camera.isSequenceRunning,
                                  progress: Double(camera.recordingSeconds) / Double(CameraManager.snapMaxSeconds),
                                  action: { camera.shutterPressed() },
                                  onLongPressStart: { camera.startQuickVideo() },
                                  onLongPressEnd: { camera.stopQuickVideo() })
                    Spacer()
                    Group {
                    if camera.isRecording && !camera.isQuickVideo {
                        // 録画中は、カメラの切り替えの代わりに静止画のシャッター（録画中のコマを写真にする）
                        Button {
                            camera.captureStillWhileRecording()
                        } label: {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 38, height: 38)
                                .overlay(Circle().stroke(Color.white, lineWidth: 2).padding(-4))
                                .frame(width: 48, height: 48)
                        }
                    } else {
                        Button {
                            camera.flipCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.title2)
                                .foregroundStyle(Color.chromeText)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(Color.chromeText.opacity(0.18)))
                        }
                        .disabled(camera.isRecording || camera.isSequenceRunning)
                    }
                    }
                    .frame(width: Self.sideButtonWidth)
                }
                .padding(.horizontal, 22)
                // 映像の上に重なる段は、外観の設定によらず白い文字（9:16 ではシャッターの段が映像に重なる）
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { shutterRowTop = $0 }
                .environment(\.colorScheme, controlScheme(rowTop: shutterRowTop, previewBottom: previewBottom))

                // 一番下はアルバムと撮影モード。画面を閉じるときの上スワイプでシャッターに触れないよう、
                // シャッターは一段上に置く
                // 撮影モードはまん中、アルバムは左。幅の狭い画面（iPhone SE・拡大表示など）では
                // 「アルバム」の文字が撮影モードに重なっていたので、入る形を順に選ぶ:
                // まん中にそろえる → 撮影モードを少し右に寄せる → 「アルバム」の文字を外す
                ViewThatFits(in: .horizontal) {
                    modeRow(showsAlbumLabel: true, centered: true)
                    modeRow(showsAlbumLabel: true, centered: false)
                    modeRow(showsAlbumLabel: false, centered: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { modeRowTop = $0 }
                .environment(\.colorScheme, controlScheme(rowTop: modeRowTop, previewBottom: previewBottom))
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { controlsTop = $0 }
        }
        .padding(.top, 14)
        .padding(.bottom, bottomPadding)
        .background(
            // 下端（ホームバーの所）まで暗くする。以前は一番下の帯だけ暗くならず、映像がそのまま見えていた
            // ライトの外観で、下の段が映像に重なっていないときは、明るい帯を暗くしない
            // 女優ライトのときは暗くしない（光が弱くなるため）
            LinearGradient(colors: [.clear, .black.opacity(screenLightActive ? 0
                                                         : colorScheme == .dark || shutterRowTop < previewBottom - 1
                                                         || modeRowTop < previewBottom - 1 ? 0.6 : 0)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        )
    }

    /// 一番下の段（左にアルバム、まん中に撮影モード）。撮影モードがまん中に来るよう、右にもアルバムと同じ幅の空きを置く。
    /// 重ねずに横に並べるので、入りきらないときは ViewThatFits が次の形（文字なし）を選ぶ
    private func modeRow(showsAlbumLabel: Bool, centered: Bool) -> some View {
        let album = ThumbnailButton(image: camera.lastThumbnail, busy: showsSaving, showsLabel: showsAlbumLabel) {
            showAlbum = true
        }
        return HStack(spacing: 8) {
            album.fixedSize()
            Spacer(minLength: 0)
            ModePicker(mode: camera.mode, isLocked: camera.isRecording || camera.isSequenceRunning) {
                camera.setMode($0)
            }
            .fixedSize()
            Spacer(minLength: 0)
            // 右側の空き（アルバムと同じ幅。押せない）
            if centered {
                album.fixedSize().hidden().allowsHitTesting(false)
            }
        }
    }

    /// 写真: オフ → オン → ダイレクト 1 → ダイレクト 2 → オフ。動画・スナップはライトのオン・オフ。
    /// ダイレクト 1 はフラッシュの届いた所（狭い部屋なら壁も）が明るく写る。
    /// ダイレクト 2 は人物の周りの背景を暗く落とし、人だけが浮かび上がる
    private var flashButton: some View {
        Group {
            if camera.position == .front || demoScreenLight {
                frontLightButton
            } else {
                backFlashButton
            }
        }
        // 「ダイレクト1」「ダイレクト2」が切れない幅。右のカメラの切り替えと同じ幅にして、シャッターを真ん中に保つ
        // （文字に合わせて幅を変えると、ダイレクトにしたときにシャッターが横にずれていた）
        .frame(width: Self.sideButtonWidth, height: 48)
    }

    /// インカメ: オフ → 女優ライト → フラッシュ（撮る瞬間だけ画面が白く光る、iPhone のもの）→ オフ
    private var frontLightButton: some View {
        LabeledIconButton(systemImage: screenLightOn ? "sun.max.fill" : camera.flashOn ? "bolt.fill" : "bolt.slash",
                          label: screenLightOn ? "女優ライト" : camera.flashOn ? "フラッシュ" : "ライト",
                          active: screenLightOn || camera.flashOn) {
            withAnimation(.easeOut(duration: 0.2)) {
                if screenLightOn {
                    screenLightOn = false
                    camera.directFlash = false
                    camera.directFlashDark = false
                    camera.flashOn = camera.mode == .photo
                } else if camera.flashOn {
                    camera.flashOn = false
                    camera.directFlash = false
                    camera.directFlashDark = false
                } else {
                    screenLightOn = true
                }
            }
        }
    }

    private var backFlashButton: some View {
        let direct = camera.flashOn && camera.directFlash && camera.mode == .photo
        return LabeledIconButton(systemImage: camera.flashOn ? (direct ? "bolt.circle.fill" : "bolt.fill") : "bolt.slash",
                                 label: camera.mode != .photo ? "ライト"
                                     : direct ? (camera.directFlashDark ? "ダイレクト2" : "ダイレクト1") : "フラッシュ",
                                 active: camera.flashOn) {
            if camera.mode != .photo {
                camera.flashOn.toggle()
            } else if !camera.flashOn {
                camera.directFlash = false
                camera.directFlashDark = false
                camera.flashOn = true
            } else if !camera.directFlash {
                camera.directFlash = true
                camera.directFlashDark = false
            } else if !camera.directFlashDark {
                camera.directFlashDark = true
            } else {
                camera.flashOn = false
                camera.directFlash = false
                camera.directFlashDark = false
            }
        }
    }

    /// 上のバーのボタンの幅（iPad は大きく）
    private static let topItemWidth: CGFloat = 64 * LabeledIcon.scale

    /// シャッターの左右のボタン（フラッシュ・カメラの切り替え）の幅
    private static let sideButtonWidth: CGFloat = 72

    private func next(after value: Int, in values: [Int]) -> Int {
        guard let index = values.firstIndex(of: value) else { return values[0] }
        return values[(index + 1) % values.count]
    }

    // MARK: - リモートモニター

    /// モニター（アプリ・ブラウザ）から届いた操作
    private func handleRemote(_ command: RemoteCommand) {
        switch command {
        case .shutter:
            if !(camera.isRecording && camera.isQuickVideo) { camera.shutterPressed() }
        case .flip:
            if !camera.isRecording && !camera.isSequenceRunning { camera.flipCamera() }
        case .timer:
            camera.timerSeconds = next(after: camera.timerSeconds, in: [0, 3, 6, 10])
        case .burst:
            // 画面の連続撮影ボタンと同じ（写真のときだけ。ダイレクトフラッシュでは 3 枚まで）
            guard camera.mode == .photo, !camera.isSequenceRunning else { return }
            camera.burstCount = next(after: camera.burstCount,
                                     in: camera.flashOn && camera.directFlash ? [1, 3] : [1, 3, 5, 10, 20, 30])
        }
    }

    /// 連続撮影の途中なら、撮り終えた枚数と全部の枚数（撮影画面の円と同じ時間割で数える）
    private var burstProgress: (shot: Int, total: Int)? {
        guard let t = camera.burstTimeline else { return nil }
        let elapsed = Date().timeIntervalSince(t.firstShot)
        let taken = elapsed < 0 ? 0 : min(t.total, Int(elapsed / max(t.interval, 0.01)) + 1)
        return (taken, t.total)
    }

    /// 1 秒に 10 回: モニターへ送る状態と、映像に重ねるガイド（型・骨格・グリッド）の絵を作る
    private func updateRemote() {
        let remote = camera.remote
        guard remote.isStreaming else { return }
        let showsScore = camera.template.map { !$0.isObject } ?? false
        let score = camera.poseFeed.score ?? 0
        remote.updateState(RemoteState(
            score: showsScore ? Int(score) : nil,
            matched: showsScore && score >= CameraManager.matchThreshold,
            countdown: camera.countdown,
            recording: camera.isRecording,
            recordingSeconds: camera.recordingSeconds,
            busy: camera.isCapturing || camera.isSequenceRunning,
            timerSeconds: camera.timerSeconds,
            mode: camera.mode.rawValue,
            canFlip: !camera.isRecording && !camera.isSequenceRunning,
            burstCount: camera.mode == .photo ? camera.burstCount : 1,
            sample: selectedPose?.imageName,
            sampleMirrored: mirrorPose,
            burstShot: burstProgress?.shot,
            burstTotal: burstProgress?.total))

        let size = remote.frameSizeBox.value
        let template = camera.template
        guard size.width > 0, template != nil || camera.showSkeleton || gridStyle != .off else {
            remote.setOverlay(nil)
            return
        }
        // この画面と同じ線の太さに見えるよう、画面の幅で描いてからコマの大きさに拡大する
        let width: CGFloat = 390
        let overlay = ZStack {
            if let template {
                PoseTemplateOverlay(template: template,
                                    matched: score >= CameraManager.matchThreshold,
                                    opacity: poseOpacity)
            }
            if camera.showSkeleton {
                SkeletonLayer(feed: camera.poseFeed, template: template?.isObject == true ? nil : template)
            }
            if gridStyle != .off {
                GridOverlay(style: gridStyle)
            }
        }
        .frame(width: width, height: width * size.height / size.width)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: overlay)
        renderer.scale = size.width / width
        renderer.isOpaque = false
        remote.setOverlay(renderer.cgImage)
    }

    private func updateTemplate() {
        camera.template = selectedPose.map { (mirrorPose ? $0.mirrored() : $0).fitted(toFrameAspect: camera.frameAspect) }
    }
}
