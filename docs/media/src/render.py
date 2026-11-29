#!/usr/bin/env python3
"""README の使い方クリップを GIF に書き出す。

  uv run --with playwright --with pillow python docs/media/src/render.py            # 全部
  uv run --with playwright --with pillow python docs/media/src/render.py capture-area editor-draw
  uv run --with playwright --with pillow python docs/media/src/render.py capture-area --stills 1,2.5,4

描画は player.html?clip=<名前>（clips/<名前>.js）。ブラウザはインストール済みの Google Chrome を使う。
出力は docs/media/<名前>.gif。--stills のときは docs/media/src/out/ に静止画の一覧を置く。
"""
import argparse, base64, glob, json, os, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
MEDIA = os.path.dirname(HERE)


def open_page(pw, clip, w, fps):
    b = pw.chromium.launch(channel="chrome", args=["--force-color-profile=srgb"])
    pg = b.new_page(viewport={"width": 1280, "height": 800})
    errs = []
    pg.on("pageerror", lambda e: errs.append(str(e)))
    pg.on("console", lambda m: errs.append(m.text) if m.type == "error" else None)
    pg.goto(f"file://{HERE}/player.html?clip={clip}&w={w}&fps={fps}#capture")
    pg.wait_for_function("window.READY===true", timeout=30000)
    return b, pg, errs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("clips", nargs="*")
    ap.add_argument("--fps", type=int, default=25)       # GIF のコマ間隔は 1/100 秒単位。25 か 50 にする
    ap.add_argument("--width", type=int, default=960)    # GIF の幅
    ap.add_argument("--stills", default="")
    a = ap.parse_args()
    clips = a.clips or sorted(os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(HERE, "clips", "*.js")))
    from playwright.sync_api import sync_playwright
    report = {}
    with sync_playwright() as pw:
        for clip in clips:
            if a.stills:
                b, pg, errs = open_page(pw, clip, a.width * 2, a.fps)
                from PIL import Image, ImageDraw
                out = os.path.join(HERE, "out"); os.makedirs(out, exist_ok=True)
                ts = [float(s) for s in a.stills.split(",")]
                ims = []
                for s in ts:
                    data = base64.b64decode(pg.evaluate(f"grab({int(round(s * a.fps))},'image/jpeg',.9)").split(",")[1])
                    p = os.path.join(out, f"{clip}_{s:05.2f}.jpg"); open(p, "wb").write(data); ims.append((s, Image.open(p)))
                tw = 640; th = int(tw * ims[0][1].height / ims[0][1].width); cols = 3; rows = (len(ims) + cols - 1) // cols
                sheet = Image.new("RGB", (cols * tw, rows * (th + 22)), "white"); d = ImageDraw.Draw(sheet)
                for i, (s, im) in enumerate(ims):
                    x, y = (i % cols) * tw, (i // cols) * (th + 22)
                    sheet.paste(im.convert("RGB").resize((tw, th), Image.LANCZOS), (x, y + 22)); d.text((x + 6, y + 5), f"{clip} {s:.2f}s", fill="black")
                sp = os.path.join(out, f"sheet_{clip}.jpg"); sheet.save(sp, quality=88)
                report[clip] = {"sheet": sp, "errors": errs[:5]}
                b.close()
                continue
            b, pg, errs = open_page(pw, clip, a.width * 2, a.fps)
            meta = pg.evaluate("window.META")
            n = int(round(meta["dur"] * a.fps))
            gif = os.path.join(MEDIA, f"{clip}.gif")
            vf = (f"scale={a.width}:-1:flags=lanczos,split[a][b];"
                  "[a]palettegen=max_colors=256:stats_mode=diff[p];"
                  "[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle")
            ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "image2pipe", "-framerate", str(a.fps), "-c:v", "png", "-i", "-",
                                   "-vf", vf, "-loop", "0", gif], stdin=subprocess.PIPE)
            t0 = time.time()
            for fr in range(n):
                ff.stdin.write(base64.b64decode(pg.evaluate(f"grab({fr})").split(",")[1]))
            ff.stdin.close(); ff.wait(); b.close()
            if ff.returncode:
                sys.exit(f"ffmpeg が失敗: {clip}")
            report[clip] = {"gif": os.path.relpath(gif, os.path.dirname(MEDIA)), "frames": n, "sec": meta["dur"], "mb": round(os.path.getsize(gif) / 1e6, 2),
                            "render_s": round(time.time() - t0), "errors": errs[:5]}
            print(json.dumps({clip: report[clip]}, ensure_ascii=False), flush=True)
    print(json.dumps(report, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
