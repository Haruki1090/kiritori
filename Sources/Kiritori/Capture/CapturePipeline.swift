import AppKit
import AudioToolbox
import KiritoriCore

/// 撮ったあとの流れ。ライブラリに入れ、設定（または指定の action）に従って次の動作をする。
@MainActor
final class CapturePipeline {
    static let shared = CapturePipeline()

    /// シャッター音。起動時に読み込んでおき、鳴らすときはメインスレッドを待たせない。
    private var shutterSound: SystemSoundID = 0

    func prepare() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        AudioServicesCreateSystemSoundID(URL(fileURLWithPath: path) as CFURL, &shutterSound)
    }

    func process(_ result: CaptureResult, action: PostCaptureAction?) {
        let t0 = Perf.now()
        if Preferences.playSound, shutterSound != 0 {
            AudioServicesPlaySystemSound(shutterSound)
        }
        let t1 = Perf.now()
        let item = Library.shared.add(result)
        let t2 = Perf.now()
        var t3 = t2

        switch action {
        case .none:
            if Preferences.copyAfterCapture {
                Clipboard.copy(image: result.image, scale: result.scale)
            }
            t3 = Perf.now()
            if Preferences.showOverlayAfterCapture {
                QuickAccessController.shared.present(itemID: item.id)
            }
            if Preferences.saveAfterCapture {
                save(item.id, announce: !Preferences.showOverlayAfterCapture)
            }
        case .copy:
            Clipboard.copy(image: result.image, scale: result.scale)
            Toast.show("コピーしました", symbol: "doc.on.clipboard.fill")
        case .save:
            save(item.id, announce: true)
        case .annotate:
            EditorController.shared.open(itemID: item.id)
        case .pin:
            PinController.shared.pin(itemID: item.id)
        }
        Perf.log("deliver", [("sound", t1 - t0), ("library", t2 - t1), ("clipboard", t3 - t2), ("rest", Perf.now() - t3)])
    }

    private func save(_ id: String, announce: Bool) {
        Task { @MainActor in
            let url = await Library.shared.export(id)
            guard announce else { return }
            if let url {
                Toast.show("\(url.lastPathComponent) を保存しました", symbol: "square.and.arrow.down.fill")
            } else {
                Toast.show("保存できませんでした", symbol: "exclamationmark.triangle.fill")
            }
        }
    }
}
