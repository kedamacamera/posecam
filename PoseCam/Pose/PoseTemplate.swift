import CoreGraphics
import Foundation

/// 画面に重ねる「ポーズの型」。座標は PoseSpace の等方座標。
struct PoseTemplate: Identifiable, Codable, Hashable {
    /// 写真から登録したポーズのカテゴリ
    static let userCategory = "マイポーズ"
    /// 人ではなく料理・ドリンクの構図の型のカテゴリ。人の判定（一致度・自動撮影）は使わない
    static let objectCategories: Set<String> = ["フード", "ドリンク"]

    let id: String
    var name: String
    var category: String
    var points: [String: CGPoint]
    var isUserCreated: Bool
    /// このポーズを撮るときにおすすめの倍率（0.5 / 1 / 2 など）。nil なら表示しない
    var recommendedZoom: Double?
    /// 写真の人物から取った輪郭（等方座標の閉じた多角形）。あれば骨格の代わりにこれを描く
    var outline: [CGPoint]?
    /// 2 人以上のポーズで、ほかの人の輪郭（等方座標）
    var extraOutlines: [[CGPoint]]?
    /// 組み込みポーズの見本写真（アプリに同梱した JPEG の名前）。サムネイルに使う
    var imageName: String?
    /// 顔のパーツ（等方座標）。顔の位置・大きさ・傾きの一致度と、型の顔の表示に使う
    var face: FaceShape?
    /// 料理・ドリンクの型のテーブルの縁（等方座標の開いた線）
    var lines: [[CGPoint]]?
    /// 2 人以上のポーズの、2 人目以降の骨格と顔（等方座標）
    var extraPeople: [PersonShape]?
    /// 型を取った写真の範囲（等方座標）。人が写真の端で切れていると、輪郭が写真の端に沿って走る。
    /// その部分は人の形ではないので、線を描かない（PoseDrawing.drawContour）。nil なら輪郭を全部描く
    var photoBounds: CGRect?

    /// 型の人全員（1 人目は points と face）
    var people: [PersonShape] {
        [PersonShape(points: points, face: face)] + (extraPeople ?? [])
    }

    init(id: String = UUID().uuidString, name: String, category: String,
         joints: [Joint: CGPoint], isUserCreated: Bool, recommendedZoom: Double? = nil,
         outline: [CGPoint]? = nil, imageName: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.points = Dictionary(uniqueKeysWithValues: joints.map { ($0.key.rawValue, $0.value) })
        self.isUserCreated = isUserCreated
        self.recommendedZoom = recommendedZoom
        self.outline = outline
        self.imageName = imageName
    }

    /// 料理・ドリンクの構図の型か
    var isObject: Bool { Self.objectCategories.contains(category) }

    var joints: [Joint: CGPoint] {
        Dictionary(uniqueKeysWithValues: points.compactMap { key, value in
            Joint(rawValue: key).map { ($0, value) }
        })
    }

    /// 左右反転した型。
    func mirrored() -> PoseTemplate {
        let flipped = Dictionary(uniqueKeysWithValues: joints.map {
            ($0.key.mirrored, CGPoint(x: -$0.value.x, y: $0.value.y))
        })
        let mirroredTemplate = PoseTemplate(id: id + "#mirror", name: name, category: category,
                            joints: flipped, isUserCreated: isUserCreated, recommendedZoom: recommendedZoom,
                            outline: outline?.map { CGPoint(x: -$0.x, y: $0.y) }, imageName: imageName)
        var result = mirroredTemplate
        result.extraOutlines = extraOutlines?.map { $0.map { CGPoint(x: -$0.x, y: $0.y) } }
        result.face = face?.mirrored()
        result.lines = lines?.map { $0.map { CGPoint(x: -$0.x, y: $0.y) } }
        result.photoBounds = photoBounds.map { CGRect(x: -$0.maxX, y: $0.minY, width: $0.width, height: $0.height) }
        result.extraPeople = extraPeople?.map { person in
            PersonShape(joints: Dictionary(uniqueKeysWithValues: person.joints.map {
                ($0.key.mirrored, CGPoint(x: -$0.value.x, y: $0.value.y))
            }), face: person.face?.mirrored())
        }
        return result
    }

    /// 縦長の比率（9:16・フル）でも、3:4 のときと同じ大きさで画面に出す型。
    /// 型は 3:4 の枠で作ってあり、等方座標は枠の高さが基準なので、そのままだと縦長の枠では高さに合わせて
    /// 拡大されていた。画面の幅から決まる 3:4 の高さとの比で縮め、枠の上下の中央に置く。
    /// 一致度もこの型で求めるので、表示と判定はずれない。aspect は枠の縦横比（横 / 縦）
    func fitted(toFrameAspect aspect: CGFloat) -> PoseTemplate {
        let k = min(1, aspect * 4 / 3)
        guard k < 0.999 else { return self }
        let f = { (p: CGPoint) in CGPoint(x: p.x * k, y: 0.5 + (p.y - 0.5) * k) }
        var result = PoseTemplate(id: id + "@\(Int((k * 1000).rounded()))", name: name, category: category,
                                  joints: joints.mapValues(f), isUserCreated: isUserCreated,
                                  recommendedZoom: recommendedZoom, outline: outline?.map(f), imageName: imageName)
        result.extraOutlines = extraOutlines?.map { $0.map(f) }
        if var shape = face?.map(f) {
            shape.height *= k
            result.face = shape
        }
        result.lines = lines?.map { $0.map(f) }
        result.photoBounds = photoBounds.map {
            let a = f(CGPoint(x: $0.minX, y: $0.minY)), b = f(CGPoint(x: $0.maxX, y: $0.maxY))
            return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        }
        result.extraPeople = extraPeople?.map { person in
            var mapped = person.map(f)
            mapped.face?.height *= k
            return mapped
        }
        return result
    }

    /// 描く輪郭すべて
    var allOutlines: [[CGPoint]] {
        (outline.map { [$0] } ?? []) + (extraOutlines ?? [])
    }

    static func == (lhs: PoseTemplate, rhs: PoseTemplate) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
