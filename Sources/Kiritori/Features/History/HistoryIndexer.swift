import AppKit
import Combine
import KiritoriCore

/// 裏の索引づけ。`ocrText` が nil の件を新しい順に 1 件ずつ読み、`Library.update` で書き戻す。
/// 新しく撮った件（`Library.shared.$items` の変化）も拾う。
@MainActor
final class HistoryIndexer {
    static let shared = HistoryIndexer()

    /// 1 件ごとの間隔。CPU を使い続けないための休み。
    private let pause: UInt64 = 600_000_000

    private var cancellable: AnyCancellable?
    private var running = false
    /// 今回の起動で試した件（読めなくても空文字を入れるので、本来は要らないが、書き戻せなかった件の無限ループ避け）。
    private var attempted: Set<String> = []

    func start() {
        guard cancellable == nil else { return }
        // `$items` は値が入る前に流れてくるので、読み直しは次の周回に回す。
        cancellable = Library.shared.$items.sink { [weak self] _ in
            Task { @MainActor in self?.kick() }
        }
        kick()
    }

    private func kick() {
        guard !running else { return }
        running = true
        Task(priority: .background) { @MainActor in
            await self.drain()
            self.running = false
        }
    }

    /// 検証用：索引づけを走らせ、まだ読んでいない件が無くなる（または `seconds` 経つ）まで待つ。
    func runForProbe(seconds: Double) async {
        start()
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if !running && next() == nil { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    private func next() -> ShotRecord? {
        Library.shared.items.first { $0.ocrText == nil && !attempted.contains($0.id) }
    }

    private func drain() async {
        while let item = next() {
            attempted.insert(item.id)
            await Library.shared.waitUntilSaved(item.id)
            // 画像は裏で読む（`Library.image(for:)` はメインで読み、キャッシュも押し出す）。
            let url = Library.shared.store.displayURL(item.id)
            let text: String
            if let image = await ImageLoading.loadFull(url) {
                text = await OCRService.recognize(image)
            } else {
                text = ""  // 読めない画像は空文字を入れて、やり直さない
            }
            // 待っている間に名前・タグ・お気に入りが変わっているかもしれないので、読み直して OCR の文字だけを足す。
            if var current = Library.shared.item(item.id) {
                if current.ocrText == nil {
                    current.ocrText = text
                    Library.shared.update(current)
                }
            } else {
                // 待っている間に消された。⌘Z で戻ったとき、また読めるようにしておく。
                attempted.remove(item.id)
            }
            try? await Task.sleep(nanoseconds: pause)
        }
    }
}
