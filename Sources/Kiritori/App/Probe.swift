import AppKit
import KiritoriCore

/// 検証用の入口。画面を出さずに撮影の経路だけを動かし、所要時間を標準出力へ書く。
///
///     Kiritori --probe display <出力.png>                 主画面を撮る（初回と 2 回目以降の時間を出す）
///     Kiritori --probe rect <x> <y> <w> <h> <出力.png>    主画面の左上原点 pt の矩形を撮る
///     Kiritori --probe windows                            ウィンドウの一覧を出す
///     Kiritori --probe window <出力.png>                  いちばん手前のウィンドウを撮る
///     Kiritori --probe scroll-stitch <出力.png>           合成した縦長のページを窓に切り分け、繋いで正解と比べる
enum Probe {
    static func run(_ args: [String]) {
        Task { @MainActor in
            do {
                try await dispatch(args)
                exit(0)
            } catch {
                print("probe failed: \(error)")
                exit(1)
            }
        }
    }

    @MainActor
    private static func dispatch(_ args: [String]) async throws {
        print("permission: \(ScreenCapturer.hasPermission)")
        guard let screen = NSScreen.main else { throw CaptureError.displayNotFound }
        switch args.first {
        case "display":
            let out = URL(fileURLWithPath: args[1])
            var t = Perf.now()
            try await ScreenCapturer.shared.refreshDisplays()
            print(String(format: "prewarm: %.1f ms", (Perf.now() - t) * 1000))
            var image: CGImage?
            for i in 0..<5 {
                t = Perf.now()
                image = try await ScreenCapturer.shared.captureDisplay(screen)
                print(String(format: "capture #%d: %.1f ms", i + 1, (Perf.now() - t) * 1000))
            }
            t = Perf.now()
            let all = try await ScreenCapturer.shared.captureAllDisplays()
            print(String(format: "all displays (%d): %.1f ms", all.count, (Perf.now() - t) * 1000))
            if let image {
                print("size: \(image.width)x\(image.height) screen: \(Int(screen.frame.width))x\(Int(screen.frame.height))pt scale: \(screen.backingScaleFactor)")
                t = Perf.now()
                try ImageCodec.write(image, to: out, scale: Double(screen.backingScaleFactor))
                print(String(format: "png encode: %.1f ms", (Perf.now() - t) * 1000))
            }
        case "rect":
            let v = args[1...4].compactMap(Double.init)
            let out = URL(fileURLWithPath: args[5])
            let image = try await ScreenCapturer.shared.captureDisplay(screen)
            let frozen = FrozenScreen(screen: screen, image: image)
            guard let cropped = CaptureCoordinator.crop(frozen, CGRect(x: v[0], y: v[1], width: v[2], height: v[3])) else {
                throw CaptureError.failed("crop")
            }
            print("size: \(cropped.width)x\(cropped.height)")
            try ImageCodec.write(cropped, to: out, scale: Double(frozen.scale))
        case "windows":
            for w in WindowList.onScreen() {
                print("\(w.id)\t\(w.appName ?? "-")\t\(w.title ?? "-")\t\(w.frame)")
            }
        case "window":
            let out = URL(fileURLWithPath: args[1])
            guard let first = WindowList.onScreen().first else { throw CaptureError.windowNotFound }
            for shadow in [true, false] {
                let t = Perf.now()
                let shot = try await ScreenCapturer.shared.captureWindow(first.id, shadow: shadow)
                print(String(
                    format: "window %@ shadow=%@: %dx%d scale=%.1f frame=%@ %.1f ms", first.appName ?? "-",
                    shadow ? "on" : "off", shot.image.width, shot.image.height, shot.scale,
                    "\(first.frame)", (Perf.now() - t) * 1000))
                let url = shadow ? out : out.deletingPathExtension().appendingPathExtension("noshadow.png")
                try ImageCodec.write(shot.image, to: url, scale: Double(shot.scale))
            }
        case "selection-sim":
            // 範囲選択のドラッグを、画面に出さずに本物と同じ処理へ流して、切り抜きの位置と大きさを確かめる。
            // 止めた画面の代わりに、ピクセルの色が自分の座標を表す画像（R=x の下位 8bit、G=y の下位 8bit、B=上位）を使う。
            let scale = Int(screen.backingScaleFactor)
            let w = Int(screen.frame.width) * scale
            let h = Int(screen.frame.height) * scale
            var pixels = [UInt8](repeating: 255, count: w * h * 4)
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    pixels[i] = UInt8(x & 0xFF)
                    pixels[i + 1] = UInt8(y & 0xFF)
                    pixels[i + 2] = UInt8(((x >> 8) & 0xF) << 4 | ((y >> 8) & 0xF))
                }
            }
            let provider = CGDataProvider(data: Data(pixels) as CFData)!
            let coded = CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            let frozen = FrozenScreen(screen: screen, image: coded)

            /// 切り抜いた画像の左上のピクセルが、元の画像のどこだったかを色から読む。
            func origin(of image: CGImage) -> (Int, Int) {
                let one = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                one.interpolationQuality = .none
                one.draw(image.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let px = one.data!.bindMemory(to: UInt8.self, capacity: 4)
                return (Int(px[0]) | Int(px[2] >> 4) << 8, Int(px[1]) | Int(px[2] & 0xF) << 8)
            }

            var failures = 0
            func check(_ name: String, from: CGPoint, to: CGPoint, flags: NSEvent.ModifierFlags, expect: CGRect) {
                var outcome: SelectionOutcome?
                let session = SelectionSession(frozen: [frozen], mode: .area, windows: [], hint: "") { outcome = $0 }
                session.start(headless: true)
                session.simulateDrag(from: from, to: to, flags: flags)
                guard case .area(let shot, let rect)? = outcome, let image = CaptureCoordinator.crop(shot, rect) else {
                    print("NG \(name): 範囲が確定しなかった")
                    failures += 1
                    session.cancel()
                    return
                }
                let (ox, oy) = origin(of: image)
                let ok =
                    rect == expect && image.width == Int(expect.width) * scale && image.height == Int(expect.height) * scale
                    && ox == Int(expect.minX) * scale && oy == Int(expect.minY) * scale
                if !ok { failures += 1 }
                print("\(ok ? "OK" : "NG") \(name): rect=\(rect) image=\(image.width)x\(image.height) 左上の元座標=(\(ox),\(oy)) 期待=\(expect)")
            }
            check("右下へドラッグ", from: CGPoint(x: 100, y: 200), to: CGPoint(x: 500, y: 450), flags: [], expect: CGRect(x: 100, y: 200, width: 400, height: 250))
            check("左上へドラッグ", from: CGPoint(x: 500, y: 450), to: CGPoint(x: 100, y: 200), flags: [], expect: CGRect(x: 100, y: 200, width: 400, height: 250))
            check("⇧ で正方形", from: CGPoint(x: 300, y: 300), to: CGPoint(x: 500, y: 380), flags: .shift, expect: CGRect(x: 300, y: 300, width: 200, height: 200))
            check("⌥ で中心から", from: CGPoint(x: 600, y: 400), to: CGPoint(x: 700, y: 450), flags: .option, expect: CGRect(x: 500, y: 350, width: 200, height: 100))
            check("画面の端で止まる", from: CGPoint(x: 50, y: 60), to: CGPoint(x: -400, y: -300), flags: [], expect: CGRect(x: 0, y: 0, width: 50, height: 60))

            // ショートカット（⌥⇧4）の指が残ったままドラッグしても、正方形・中心からにならない。離してから押し直せば効く。
            func heldCheck(_ name: String, released: Bool, expect: CGRect) {
                var outcome: SelectionOutcome?
                let session = SelectionSession(frozen: [frozen], mode: .area, windows: [], hint: "") { outcome = $0 }
                session.start(headless: true)
                session.simulateHeldModifiers([.option, .shift])
                if released { session.simulateModifiersChanged([]) }
                session.simulateDrag(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 500, y: 380), flags: [.option, .shift])
                var rect = CGRect.null
                if case .area(_, let r)? = outcome { rect = r }
                let ok = rect == expect
                if !ok { failures += 1 }
                print("\(ok ? "OK" : "NG") \(name): rect=\(rect) 期待=\(expect)")
                session.cancel()
            }
            heldCheck("ショートカットの ⌥⇧ を押したままのドラッグは普通の範囲", released: false, expect: CGRect(x: 300, y: 300, width: 200, height: 80))
            heldCheck("一度離してから ⌥⇧ を押すと、中心から正方形", released: true, expect: CGRect(x: 100, y: 100, width: 400, height: 400))

            // 小さすぎるドラッグは確定しない。
            var tiny: SelectionOutcome?
            let tinySession = SelectionSession(frozen: [frozen], mode: .area, windows: [], hint: "") { tiny = $0 }
            tinySession.start(headless: true)
            tinySession.simulateDrag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 11, y: 11))
            let tinyOK = tiny == nil
            if !tinyOK { failures += 1 }
            print("\(tinyOK ? "OK" : "NG") 2pt 未満のドラッグは確定しない")
            tinySession.cancel()

            // ウィンドウ選択：重なった 2 枚のうち、手前のものが選ばれる。
            let front = WindowInfo(id: 1, frame: CGRect(x: 200, y: 150, width: 400, height: 300), appName: "前", title: nil, pid: 1)
            let back = WindowInfo(id: 2, frame: CGRect(x: 100, y: 100, width: 800, height: 600), appName: "後ろ", title: nil, pid: 2)
            for (point, expected) in [(CGPoint(x: 300, y: 200), 1), (CGPoint(x: 150, y: 120), 2)] {
                var picked: SelectionOutcome?
                let session = SelectionSession(frozen: [frozen], mode: .window, windows: [front, back], hint: "") { picked = $0 }
                session.start(headless: true)
                session.simulateClick(at: point)
                var id: CGWindowID = 0
                if case .window(let info, _)? = picked { id = info.id }
                let ok = id == CGWindowID(expected)
                if !ok { failures += 1 }
                print("\(ok ? "OK" : "NG") ウィンドウ選択 \(point) → id \(id)（期待 \(expected)）")
                session.cancel()
            }
            print(failures == 0 ? "selection-sim: すべて OK" : "selection-sim: \(failures) 件 NG")
        if failures > 0 { exit(1) }
            if failures > 0 { exit(1) }
        case "idle":
            // しばらく撮らずに置いたあとの 1 枚が遅くなるか（温め直しが要るか）を見る。
            let seconds = Double(args[1]) ?? 60
            _ = try await ScreenCapturer.shared.captureDisplay(screen)
            _ = try await ScreenCapturer.shared.captureDisplay(screen)
            for wait in [0.0, seconds, seconds * 3] {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                let t = Perf.now()
                _ = try await ScreenCapturer.shared.captureDisplay(screen)
                print(String(format: "after %.0f s idle: %.1f ms", wait, (Perf.now() - t) * 1000))
            }
        case "library-race":
            // 保存の順序と失敗の扱いを確かめる（画面には何も出さない）。
            guard let root = ProcessInfo.processInfo.environment["KIRITORI_DATA_ROOT"], !root.isEmpty else {
                print("KIRITORI_DATA_ROOT を指定してください")
                exit(2)
            }
            Toast.headless = true
            let library = Library.shared
            func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ w: Int = 1600, _ h: Int = 1000) -> CGImage {
                let ctx = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                return ctx.makeImage()!
            }
            /// 画像の真ん中の画素の (R, G, B)。
            func center(_ image: CGImage?) -> [Int] {
                guard let image else { return [-1, -1, -1] }
                let one = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                one.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
                let px = one.data!.bindMemory(to: UInt8.self, capacity: 4)
                return [Int(px[0]), Int(px[1]), Int(px[2])]
            }
            var failures = 0
            func check(_ ok: Bool, _ name: String, _ detail: String = "") {
                if !ok { failures += 1 }
                print("\(ok ? "OK" : "NG") \(name)\(detail.isEmpty ? "" : "  \(detail)")")
            }
            let red = [255, 0, 0], green = [0, 255, 0], blue = [0, 0, 255]
            func isColor(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= 2 } }

            // 1) 撮った直後（原本を書いている最中）に注釈を保存する。
            let item = library.add(CaptureResult(image: solid(1, 0, 0), scale: 2, kind: .area))
            let json1 = Data("{\"probe\":1}".utf8)
            library.saveAnnotations(id: item.id, json: json1, rendered: solid(0, 1, 0))
            check(isColor(center(library.image(for: item.id)), green), "保存した直後から、見せる画像は焼き込んだほう")
            check(isColor(center(library.originalImage(for: item.id)), red), "原本は原本のまま")
            check(library.annotationsData(for: item.id) == json1, "保存した直後から、注釈は新しいほうが読める")
            await library.waitUntilSaved(item.id)
            check(isColor(center(library.image(for: item.id)), green), "原本を書き終えたあとも、焼き込んだ画像のまま（原本で上書きされない）")
            let store = library.store
            check(isColor(center(ImageCodec.load(store.renderedURL(item.id))), green), "待ったあとは、ディスクの rendered.png も新しい")
            check((try? Data(contentsOf: store.annotationsURL(item.id))) == json1, "待ったあとは、ディスクの annotations.json も新しい")
            check(isColor(center(ImageCodec.load(store.originalURL(item.id))), red), "ディスクの original.png は原本")

            // 2) 続けて 2 回保存する。最後に頼んだものが残る。
            let json2 = Data("{\"probe\":2}".utf8), json3 = Data("{\"probe\":3}".utf8)
            library.saveAnnotations(id: item.id, json: json2, rendered: solid(0, 0, 1))
            library.saveAnnotations(id: item.id, json: json3, rendered: solid(0, 1, 0))
            check(isColor(center(library.image(for: item.id)), green), "2 回続けて保存した直後は、後のほう")
            await library.waitUntilSaved(item.id)
            check(
                isColor(center(ImageCodec.load(store.renderedURL(item.id))), green)
                    && (try? Data(contentsOf: store.annotationsURL(item.id))) == json3, "書き終えたディスクも、後のほう")

            // 3) 書き込みに失敗する（フォルダを書き込み不可にする）。
            let dir = store.renderedURL(item.id).deletingLastPathComponent()
            let json4 = Data("{\"probe\":4}".utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
            var result: Bool?
            library.saveAnnotations(id: item.id, json: json4, rendered: solid(0, 0, 1)) { result = $0 }
            await library.waitUntilSaved(item.id)
            check(result == false, "書けなかったら、失敗が呼び出し元へ返る", "result=\(String(describing: result))")
            check(Toast.messages.contains { $0.contains("注釈を保存できませんでした") }, "書けなかったことを知らせる")
            check(
                isColor(center(ImageCodec.load(store.renderedURL(item.id))), green)
                    && (try? Data(contentsOf: store.annotationsURL(item.id))) == json3,
                "失敗しても、ディスクには前の JSON と前の画像の組が残る")
            let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.filter { $0.contains(".tmp.") } ?? []
            check(leftovers.isEmpty, "書きかけのファイルが残らない", "\(leftovers)")
            check(isColor(center(library.image(for: item.id)), blue), "失敗のあとも、見せる画像は新しいほう（ディスクの古いほうへ戻らない）")
            check(library.annotationsData(for: item.id) == json4, "失敗のあとも、注釈は新しいほうが読める（開き直しても編集が残る）")
            check(library.hasUnsavedData && library.hasMemoryOnlyState(item.id), "書けていないものがあることを覚えている（終了の前に確かめる）")
            let dragged = library.draggableFileURL(for: item.id)
            check(isColor(center(dragged.flatMap { ImageCodec.load($0) }), blue), "失敗のあとにドラッグで渡すファイルも、新しいほう")
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            // 書けるようになってから保存し直すと、ディスクも新しくなる。
            var retry: Bool?
            library.saveAnnotations(id: item.id, json: json4, rendered: solid(0, 0, 1)) { retry = $0 }
            await library.waitUntilSaved(item.id)
            check(
                retry == true && !library.hasMemoryOnlyState(item.id) && isColor(center(ImageCodec.load(store.renderedURL(item.id))), blue)
                    && (try? Data(contentsOf: store.annotationsURL(item.id))) == json4,
                "書けるようになってから保存し直すと、ディスクも新しくなる")

            // 3b) エディタが焼き込んでいる最中（まだライブラリに届いていない）でも、待ってから渡せば新しいほうになる。
            let slow = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    library.saveAnnotations(id: item.id, json: json2, rendered: solid(0, 1, 0)) { _ in c.resume() }
                }
            }
            library.noteSaving(item.id, slow)
            check(library.isSaving(item.id), "焼き込みの最中は、保存中と分かる")
            check(isColor(center(await library.settledImage(for: item.id)), green), "焼き込みの最中に頼んでも、待ってから渡す画像は新しいほう")
            check(!library.isSaving(item.id), "終わったら、保存中ではなくなる")

            // 4) 注釈を外すと原本に戻る。
            library.saveAnnotations(id: item.id, json: nil, rendered: nil)
            check(isColor(center(library.image(for: item.id)), red), "注釈を外した直後から、見せる画像は原本")
            check(library.annotationsData(for: item.id) == nil, "注釈を外した直後から、注釈は無い")
            await library.waitUntilSaved(item.id)
            check(
                !FileManager.default.fileExists(atPath: store.renderedURL(item.id).path) && library.item(item.id)?.hasAnnotations == false,
                "書き終えると rendered.png が消え、注釈なしになる")

            // 5) 原本の書き込みに失敗しても、動いている間は画像を使える。あとで注釈を保存するときに原本から書き直す。
            let rootURL = store.root.appendingPathComponent("items")
            try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: rootURL.path)
            let lost = library.add(CaptureResult(image: solid(0, 0, 1), scale: 2, kind: .area))
            await library.waitUntilSaved(lost.id)
            await library.flush()
            try await Task.sleep(nanoseconds: 100_000_000)
            check(Toast.messages.contains { $0.contains("ライブラリに保存できませんでした") }, "原本を書けなかったことを知らせる")
            check(isColor(center(library.image(for: lost.id)), blue), "原本を書けなくても、動いている間は画像を使える")
            var lostResult: Bool?
            library.saveAnnotations(id: lost.id, json: json1, rendered: solid(0, 1, 0)) { lostResult = $0 }
            await library.waitUntilSaved(lost.id)
            check(lostResult == false, "原本が無い件への注釈の保存は、書けたことにしない", "result=\(String(describing: lostResult))")
            check(isColor(center(library.image(for: lost.id)), green), "そのときも、見せる画像は注釈を付けたほう（原本へ戻らない）")
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rootURL.path)
            lostResult = nil
            library.saveAnnotations(id: lost.id, json: json1, rendered: solid(0, 1, 0)) { lostResult = $0 }
            await library.waitUntilSaved(lost.id)
            check(
                lostResult == true && isColor(center(ImageCodec.load(store.originalURL(lost.id))), blue)
                    && isColor(center(ImageCodec.load(store.renderedURL(lost.id))), green) && !library.hasUnsavedData,
                "書けるようになったら、原本から書き直して注釈も保存される")

            // 5b) 保存の付け替えの途中で止まった（強制終了など）あとの片づけ。
            let crash = library.add(CaptureResult(image: solid(1, 0, 0), scale: 2, kind: .area))
            library.saveAnnotations(id: crash.id, json: json1, rendered: solid(0, 1, 0))
            await library.waitUntilSaved(crash.id)
            let crashDir = store.renderedURL(crash.id).deletingLastPathComponent()
            func stage(marker: Bool) throws {
                try ImageCodec.write(solid(0, 0, 1), to: crashDir.appendingPathComponent("rendered.tmp.png"), format: .png, scale: 2)
                try json4.write(to: crashDir.appendingPathComponent("annotations.tmp.json"))
                try ImageCodec.write(solid(0, 0, 1, 64, 40), to: crashDir.appendingPathComponent("thumb.tmp.jpg"), format: .jpeg, quality: 0.8)
                if marker { try Data().write(to: crashDir.appendingPathComponent("annotations.commit")) }
            }
            func leftoverFiles() -> [String] {
                ((try? FileManager.default.contentsOfDirectory(atPath: crashDir.path)) ?? []).filter {
                    $0.contains(".tmp.") || $0.hasSuffix(".commit") || $0.hasSuffix(".remove")
                }
            }
            // 印が無い＝別名で書いている途中で止まった。書きかけを捨て、前の組を残す。
            try stage(marker: false)
            _ = store.loadAll()
            check(
                leftoverFiles().isEmpty && isColor(center(ImageCodec.load(store.renderedURL(crash.id))), green)
                    && (try? Data(contentsOf: store.annotationsURL(crash.id))) == json1,
                "書いている途中で止まっていたら、書きかけを捨てて前の組を残す", "\(leftoverFiles())")
            // 印がある＝付け替えの途中で止まった（画像だけ新しい）。残りを済ませて、新しい組にそろえる。
            try stage(marker: true)
            _ = try FileManager.default.replaceItemAt(store.renderedURL(crash.id), withItemAt: crashDir.appendingPathComponent("rendered.tmp.png"))
            _ = store.loadAll()
            check(
                leftoverFiles().isEmpty && isColor(center(ImageCodec.load(store.renderedURL(crash.id))), blue)
                    && (try? Data(contentsOf: store.annotationsURL(crash.id))) == json4,
                "付け替えの途中で止まっていたら、残りを済ませて新しい組にそろえる", "\(leftoverFiles())")

            // 5c) 付け替えの途中で止まったまま（起動し直さずに）保存し直しても、組がそろう。
            let json5 = Data("{\"probe\":5}".utf8)
            try stage(marker: true)
            _ = try FileManager.default.replaceItemAt(store.renderedURL(crash.id), withItemAt: crashDir.appendingPathComponent("rendered.tmp.png"))
            library.saveAnnotations(id: crash.id, json: json5, rendered: solid(1, 1, 0))
            await library.waitUntilSaved(crash.id)
            check(
                leftoverFiles().isEmpty && isColor(center(ImageCodec.load(store.renderedURL(crash.id))), [255, 255, 0])
                    && (try? Data(contentsOf: store.annotationsURL(crash.id))) == json5 && !library.hasMemoryOnlyState(crash.id),
                "途中で止まった組があっても、保存し直すと新しい組にそろう", "\(leftoverFiles())")
            // 5d) 途中で止まった組が残っていても、注釈を外したら、起動し直しても戻ってこない。
            try stage(marker: true)
            library.saveAnnotations(id: crash.id, json: nil, rendered: nil)
            await library.waitUntilSaved(crash.id)
            _ = store.loadAll()
            check(
                leftoverFiles().isEmpty && !FileManager.default.fileExists(atPath: store.renderedURL(crash.id).path)
                    && !FileManager.default.fileExists(atPath: store.annotationsURL(crash.id).path)
                    && store.item(crash.id)?.hasAnnotations == false,
                "注釈を外したあとは、途中で止まっていた組が起動し直しても戻らない", "\(leftoverFiles())")
            // 5d') 注釈を外している途中で止まった（画像だけ消えた）なら、起動し直したときに外した状態にそろえる。
            library.saveAnnotations(id: crash.id, json: json1, rendered: solid(0, 1, 0))
            await library.waitUntilSaved(crash.id)
            try Data().write(to: crashDir.appendingPathComponent("annotations.remove"))
            try FileManager.default.removeItem(at: store.renderedURL(crash.id))
            _ = store.loadAll()
            check(
                leftoverFiles().isEmpty && !FileManager.default.fileExists(atPath: store.annotationsURL(crash.id).path)
                    && store.item(crash.id)?.hasAnnotations == false && isColor(center(ImageCodec.load(store.displayURL(crash.id))), red),
                "注釈を外している途中で止まっていたら、外した状態にそろえる", "\(leftoverFiles())")

            // 5e) 注釈を外す保存が書けなかったとき、縮小画像も原本から作る（ディスクの古い注釈つきを出さない）。
            library.saveAnnotations(id: crash.id, json: json1, rendered: solid(0, 1, 0))
            await library.waitUntilSaved(crash.id)
            try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: crashDir.path)
            library.saveAnnotations(id: crash.id, json: nil, rendered: nil)
            await library.waitUntilSaved(crash.id)
            let removedThumb = library.thumbnail(for: crash.id)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            check(
                library.hasMemoryOnlyState(crash.id) && isColor(center(removedThumb), [255, 0, 0])
                    && isColor(center(library.image(for: crash.id)), [255, 0, 0]),
                "注釈を外す保存が書けなくても、見せる画像と縮小画像は原本のもの", "\(center(removedThumb))")
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: crashDir.path)
            library.saveAnnotations(id: crash.id, json: nil, rendered: nil)
            await library.waitUntilSaved(crash.id)
            check(!library.hasMemoryOnlyState(crash.id) && !FileManager.default.fileExists(atPath: store.renderedURL(crash.id).path), "書けるようになったら、注釈を外した状態がディスクに残る")

            // 6) モザイクを作れないときは、元の画素を残さない（範囲が画像の外へはみ出す・極端な値）。
            var doc = AnnotationDocument(canvasSize: CGSize(width: 200, height: 100))
            doc.items = [
                Annotation(shape: .pixelate(rect: CGRect(x: -50, y: -50, width: 120, height: 100), blockSize: .nan), color: .red, lineWidth: 1),
                Annotation(shape: .blur(rect: CGRect(x: 150, y: 40, width: 500, height: 500), radius: .infinity), color: .red, lineWidth: 1),
            ]
            let checker = CGContext(
                data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            for y in 0..<100 {
                for x in 0..<200 {
                    let on = (x + y) % 2 == 0
                    checker.setFillColor(CGColor(srgbRed: on ? 1 : 0, green: on ? 1 : 0, blue: on ? 1 : 0, alpha: 1))
                    checker.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            let baked = AnnotationRenderer.render(doc, base: checker.makeImage()!)
            // 市松模様（0 か 255）が残っていれば、隠れていない。隠れていれば中間の色になる。
            func hidden(_ x: Int, _ y: Int) -> Bool {
                guard let baked, let piece = baked.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return false }
                let c = center(piece)
                return c[0] > 40 && c[0] < 215
            }
            check(hidden(10, 10) && hidden(60, 40) && hidden(160, 50) && hidden(199, 99), "はみ出した範囲・極端な値でも、範囲の中の元の画素は残らない")
            check(!hidden(100, 80), "範囲の外はそのまま")

            print(failures == 0 ? "library-race: すべて OK" : "library-race: \(failures) 件 NG")
        if failures > 0 { exit(1) }
            if failures > 0 { exit(1) }
        case "contents-rect":
            // CALayer の contentsRect の y が画像の上下どちらを指すかを、小さな窓を実際に合成させて確かめる。
            // 上半分が赤・下半分が青の画像を作り、「画像の上から 1/4」を指定して何色が出るかを見る。
            let size = 64
            let ctx = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size / 2))  // CG は左下原点なので、これが下半分
            ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: size / 2, width: size, height: size / 2))
            let test = ctx.makeImage()!
            let window = NSWindow(
                contentRect: NSRect(x: 40, y: 40, width: 80, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
            view.wantsLayer = true
            view.layer = CALayer()
            let layer = CALayer()
            layer.frame = view.bounds
            layer.contents = test
            layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 0.25)
            view.layer?.addSublayer(layer)
            window.contentView = view
            window.orderFrontRegardless()
            try await Task.sleep(nanoseconds: 400_000_000)
            let shot = try await ScreenCapturer.shared.captureWindow(CGWindowID(window.windowNumber), shadow: false)
            window.orderOut(nil)
            let one = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let center = shot.image.cropping(to: CGRect(x: shot.image.width / 2, y: shot.image.height / 2, width: 1, height: 1))!
            one.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let px = one.data!.bindMemory(to: UInt8.self, capacity: 4)
            print("contentsRect y=0..0.25 shows: r=\(px[0]) g=\(px[1]) b=\(px[2])  → \(px[0] > px[2] ? "画像の上（y は上が原点）" : "画像の下（y は下が原点）")")
        case "scroll-stitch":
            guard args.count > 1 else {
                print("usage: --probe scroll-stitch <出力.png>")
                exit(2)
            }
            try scrollStitch(to: URL(fileURLWithPath: args[1]))
        default:
            // 各機能が持つ検証用の命令。
            if try await EditorProbe.run(args) { return }
            if try await QuickAccessProbe.run(args) { return }
            if try await HistoryProbe.run(args) { return }
            // 名前の打ち間違いを「通った」と読み違えないよう、知らない命令は失敗で終わる。
            print("知らない命令: \(args.first ?? "")\nusage: --probe display|rect|windows|window|contents-rect …")
            exit(2)
        }
    }

    /// 固定ヘッダ付きの縦長のページを文字で描き、画面を撮るときと同じように窓で切り出して繋ぎ、正解と比べる。画面には何も出さない。
    private static func scrollStitch(to out: URL) throws {
        let width = 1600
        let frameHeight = 2000
        let headerHeight = 120
        let bodyHeight = 7777
        let window = frameHeight - headerHeight
        let step = Int(Double(frameHeight) * 0.6)

        /// `draw` には左下が原点の座標で描く。
        func render(_ w: Int, _ h: Int, _ background: NSColor, _ draw: () -> Void) throws -> CGImage {
            guard
                let ctx = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw CaptureError.failed("context") }
            ctx.setFillColor(background.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            draw()
            NSGraphicsContext.restoreGraphicsState()
            guard let image = ctx.makeImage() else { throw CaptureError.failed("image") }
            return image
        }
        func text(_ string: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 28, color: NSColor = .black) {
            (string as NSString).draw(
                at: CGPoint(x: x, y: y),
                withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color])
        }

        let words = ["撮影", "範囲", "履歴", "注釈", "矢印", "保存", "共有", "検索", "設定", "固定表示", "画面", "文字"]
        let header = try render(width, headerHeight, NSColor(srgbRed: 0.12, green: 0.2, blue: 0.35, alpha: 1)) {
            text("固定ヘッダ — Kiritori スクロールキャプチャの確認", 48, 38, size: 40, color: .white)
        }
        let body = try render(width, bodyHeight, .white) {
            var top = 20
            var line = 1
            while top + 44 <= bodyHeight {
                let sentence = (0..<(4 + line * 7 % 9)).map { words[(line * 5 + $0 * (line % 7 + 1)) % words.count] }
                text(String(format: "%04d  ", line) + sentence.joined(separator: "・"), 48, CGFloat(bodyHeight - top - 40))
                // 段落の切れ目（余白）も混ぜる。
                top += line % 8 == 0 ? 120 : 48
                line += 1
            }
        }
        /// ヘッダの下に、本文の `offset` 行目から `rows` 行を置いた画像。
        func compose(offset: Int, rows: Int) throws -> CGImage {
            guard let part = body.cropping(to: CGRect(x: 0, y: offset, width: width, height: rows)) else {
                throw CaptureError.failed("crop")
            }
            return try render(width, headerHeight + rows, .white) {
                guard let ctx = NSGraphicsContext.current?.cgContext else { return }
                ctx.draw(header, in: CGRect(x: 0, y: rows, width: width, height: headerHeight))
                ctx.draw(part, in: CGRect(x: 0, y: 0, width: width, height: rows))
            }
        }

        /// 画面の同じ位置の数行を塗り替える（ホバーのような変化）。画素の完全一致が無くなるので、段 2 を通る。
        func tinted(_ image: CGImage) throws -> CGImage {
            var bytes = try rgba(image)
            for y in (headerHeight + 100)..<(headerHeight + 116) {
                for x in 0..<(image.width / 2) {
                    let i = (y * image.width + x) * 4
                    bytes[i] = 200
                    bytes[i + 1] = 40
                    bytes[i + 2] = 40
                }
            }
            guard
                let provider = CGDataProvider(data: Data(bytes) as CFData),
                let result = CGImage(
                    width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { throw CaptureError.failed("image") }
            return result
        }

        var offsets = Array(stride(from: 0, to: bodyHeight - window, by: step))
        offsets.append(bodyHeight - window)  // 最後は半端なずれ

        /// 全部のフレームを繋ぎ、1 枚ごとの段と時間を出す。ずれが全部正しかったかも返す。
        func stitch(_ label: String, perturb: Bool) throws -> (stitcher: ScrollStitcher, shiftsOK: Bool) {
            let stitcher = ScrollStitcher()
            var times: [Double] = []
            var shiftsOK = true
            for (index, offset) in offsets.enumerated() {
                var frame = try compose(offset: offset, rows: window)
                if perturb, index > 0 { frame = try tinted(frame) }
                let t = Perf.now()
                let result = stitcher.add(frame, expectedShift: index == 0 ? nil : step)
                let ms = (Perf.now() - t) * 1000
                let stage: String
                switch stitcher.lastStage {
                case .exact: stage = "段1"
                case .approximate: stage = "段2"
                case nil: stage = "-"
                }
                print(String(format: "%@ frame %d offset=%d: %@  %@  %.1f ms", label, index + 1, offset, "\(result)", stage, ms))
                if index > 0 {
                    times.append(ms)
                    if result != .appended(rows: offset - offsets[index - 1]) { shiftsOK = false }
                }
            }
            print(String(
                format: "%@ add (%dx%d、2 枚目以降): 平均 %.1f ms / 最大 %.1f ms  ずれ: %@", label, width, frameHeight,
                times.reduce(0, +) / Double(times.count), times.max() ?? 0, shiftsOK ? "すべて正しい" : "誤りあり"))
            return (stitcher, shiftsOK)
        }

        let (stitcher, exactOK) = try stitch("[完全一致]", perturb: false)
        guard let stitched = stitcher.makeImage() else { throw CaptureError.failed("makeImage") }
        let truth = try compose(offset: 0, rows: bodyHeight)
        try FileManager.default.createDirectory(
            at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ImageCodec.write(stitched, to: out)

        func rgba(_ image: CGImage) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard
                    let ctx = CGContext(
                        data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard ok else { throw CaptureError.failed("context") }
            return bytes
        }
        let a = try rgba(stitched)
        let b = try rgba(truth)
        let rowBytes = width * 4
        let matched = (0..<min(stitched.height, truth.height)).filter {
            a[($0 * rowBytes)..<(($0 + 1) * rowBytes)] == b[($0 * rowBytes)..<(($0 + 1) * rowBytes)]
        }.count
        let total = max(stitched.height, truth.height)
        print("size: \(stitched.width)x\(stitched.height)  正解: \(truth.width)x\(truth.height)")
        print(String(format: "一致した行: %d / %d (%.2f%%)", matched, total, Double(matched) / Double(total) * 100))
        print("出力: \(out.path)")
        let approximate = try stitch("[一部の行を変えた]", perturb: true)
        if matched != total || !exactOK || !approximate.shiftsOK { exit(1) }
    }
}
