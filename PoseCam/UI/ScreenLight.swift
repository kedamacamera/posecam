import SwiftUI
import UIKit

/// 女優ライト（画面ライト）。インカメで撮るとき、プレビューの周りの画面を一色に光らせ、
/// 画面をリングライト代わりにして顔を明るく・好きな色味に照らす。
///
/// 調べて分かったこと（2026-11-30）:
/// - BeautyCam の「女優ライト」は「iPhoneカメラ → 夜間撮影」にあり、ライトの色を選べる。
///   公式の発表ではブルベ向けに「クール白肌」、イエベ向けに「パープル」を用意。明るさも調整できる。
///   利用者の声では「紫系の色が夜に使える」。
/// - 画面の光り方（全体か縁か、プレビューの大きさ）は公式に書かれておらず、確かめられなかった。
///   ここでは「プレビューを小さくして、周りを全部光らせる」形にした（光る面積が広いほど顔が明るくなる）。
/// 色は薄い色にしている。濃い色は暗くなり、顔を照らす力が弱くなるため。
enum ScreenLightColor: String, CaseIterable, Identifiable {
    case white, coolWhite, pink, purple, peach

    static let storageKey = "screenLightColor"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .white: return "白"
        case .coolWhite: return "クール白"
        case .pink: return "ピンク"
        case .purple: return "パープル"
        case .peach: return "ピーチ"
        }
    }

    /// 光の色（sRGB）
    var color: Color {
        switch self {
        case .white: return Color(red: 1, green: 1, blue: 1)
        case .coolWhite: return Color(red: 0.90, green: 0.95, blue: 1)
        case .pink: return Color(red: 1, green: 0.82, blue: 0.88)
        case .purple: return Color(red: 0.88, green: 0.80, blue: 1)
        case .peach: return Color(red: 1, green: 0.87, blue: 0.76)
        }
    }
}

/// 女優ライトの間、画面の明るさを最大にする。消したとき・アプリが前面でなくなったときは元に戻す
/// （iOS はアプリが変えた明るさを、アプリを閉じても画面をロックするまで残すため）
struct ScreenLightBrightness: ViewModifier {
    let on: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var saved: CGFloat?

    func body(content: Content) -> some View {
        content
            .onAppear { apply() }
            .onChange(of: on) { apply() }
            .onChange(of: scenePhase) { apply() }
            .onDisappear { restore() }
    }

    private func apply() {
        if on && scenePhase == .active {
            let screen = UIScreen.main
            if saved == nil { saved = screen.brightness }
            screen.brightness = 1
        } else {
            restore()
        }
    }

    private func restore() {
        if let saved {
            UIScreen.main.brightness = saved
            self.saved = nil
        }
    }
}

/// 女優ライトの色と明るさを選ぶ段（ライトを点けている間、パネルの切り替えボタンの上に出す）
struct ScreenLightBar: View {
    @Binding var color: ScreenLightColor
    @Binding var strength: Double

    var body: some View {
        HStack(spacing: 10) {
            ForEach(ScreenLightColor.allCases) { item in
                Button {
                    color = item
                } label: {
                    VStack(spacing: 3) {
                        Circle()
                            .fill(item.color)
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.black.opacity(0.25), lineWidth: 1))
                            .overlay(Circle().stroke(Color.black.opacity(color == item ? 0.85 : 0), lineWidth: 2)
                                .padding(-4))
                        Text(item.label)
                            .font(.system(size: 9, weight: color == item ? .bold : .medium))
                            .foregroundStyle(Color.black.opacity(0.8))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .frame(minWidth: 34, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 4) {
                Image(systemName: "sun.min")
                Slider(value: $strength, in: 0.3...1)
                Image(systemName: "sun.max.fill")
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.black.opacity(0.7))
            .tint(Color.black.opacity(0.6))
            .frame(minWidth: 80)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.white.opacity(0.55)))
        .padding(.horizontal, 10)
    }
}
