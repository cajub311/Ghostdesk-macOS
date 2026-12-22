import AppKit
import WebKit

/// A mark is drawn in the web view itself. Snapshot only that part of the view.
enum InkCapture {
    private enum Problem: String, LocalizedError {
        case changed = "Keep the mark in view and try sending again."
        case picture = "The browser couldn't take a safe picture of that mark."
        var errorDescription: String? { rawValue }
    }

    /// Run in the same isolated world as the drawing. Only geometry crosses the bridge.
    private static let measure = """
    const mark = globalThis.gdeskInk('selection');
    const v = window.visualViewport;
    if (!mark || mark.id !== wanted || mark.stale || !mark.toolbar ||
        mark.viewport[0] !== innerWidth || mark.viewport[1] !== innerHeight ||
        (v && (v.scale !== 1 || v.offsetLeft || v.offsetTop))) return null;
    const [x,y,w,h] = mark.box;
    if (![x,y,w,h].every(Number.isFinite) || w < 0 || h < 0 ||
        x+w <= 0 || y+h <= 0 || x >= innerWidth || y >= innerHeight) return null;
    const masks = [mark.toolbar], roots = [document];
    // Frames are opaque to us. Black out their whole surface, and descend into open shadow trees.
    const fields = 'input, textarea, select, output, [contenteditable], [role=textbox i], [role=searchbox i], ' +
                   '[role=combobox i], [role=spinbutton i], [aria-label*="password" i], [data-private], ' +
                   '[data-sensitive], iframe, frame, object, embed';
    let remaining = 100000;
    for (const root of roots) {
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
        while (walker.nextNode()) {
            if (--remaining < 0) return null;
            const el = walker.currentNode;
            if (el.shadowRoot) roots.push(el.shadowRoot);
            if (!el.matches(fields)) continue;
            const rects = [...el.getClientRects()];
            if (el.matches('[data-private], [data-sensitive], [contenteditable]')) {
                const range = document.createRange();
                range.selectNodeContents(el);
                rects.push(range.getBoundingClientRect());
            }
            for (const r of rects) {
                if (r.width && r.height && r.bottom > 0 && r.top < innerHeight &&
                    r.right > 0 && r.left < innerWidth) masks.push([r.x,r.y,r.width,r.height]);
                if (masks.length > 256) return null;
            }
        }
    }
    return JSON.stringify({box:mark.box, masks, width:innerWidth, height:innerHeight,
                           scrollX, scrollY, page:performance.timeOrigin});
    """

    private struct Layout: Decodable, Equatable {
        let box: [CGFloat], masks: [[CGFloat]]
        let width, height, scrollX, scrollY, page: CGFloat

        func rect(_ a: [CGFloat], in size: CGSize, padding: CGFloat) -> CGRect? {
            guard a.count == 4, a.allSatisfy({ abs($0) < 1e9 }), a[2] >= 0, a[3] >= 0,
                  width > 0, height > 0 else { return nil }
            let r = CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
            return r.insetBy(dx: -padding, dy: -padding)
                .applying(CGAffineTransform(scaleX: size.width / width, y: size.height / height)).integral
        }
    }

    static func save(in view: WKWebView, world: WKContentWorld, markID: Int,
                     completion: @escaping (Result<String, Error>) -> Void) {
        let url = view.url, bounds = view.bounds
        var reply: ((Result<String, Error>) -> Void)? = completion
        func finish(_ result: Result<String, Error>) {
            let handler = reply
            reply = nil
            handler?(result)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(.failure(Problem.picture)) }
        func read(_ then: @escaping (Layout) -> Void) {
            view.callAsyncJavaScript(measure, arguments: ["wanted": markID], in: nil, in: world) { result in
                guard reply != nil else { return }
                guard view.window != nil, view.url == url, view.bounds == bounds, !bounds.isEmpty,
                      case .success(let raw) = result, let json = raw as? String,
                      let layout = try? JSONDecoder().decode(Layout.self, from: Data(json.utf8))
                else { finish(.failure(Problem.changed)); return }
                then(layout)
            }
        }
        read { before in
            guard let padded = before.rect(before.box, in: bounds.size, padding: 18)
            else { finish(.failure(Problem.changed)); return }
            let crop = padded.intersection(CGRect(origin: .zero, size: bounds.size))
            guard !crop.isEmpty else { finish(.failure(Problem.changed)); return }
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: bounds.minX + crop.minX,
                                 y: bounds.minY + (view.isFlipped ? crop.minY : bounds.height - crop.maxY),
                                 width: crop.width, height: crop.height)
            config.snapshotWidth = NSNumber(value: Double(crop.width * min(1, 1200 / max(crop.width, crop.height))))
            config.afterScreenUpdates = false // Covered windows can otherwise wait indefinitely.
            view.takeSnapshot(with: config) { image, error in
                guard reply != nil else { return }
                guard error == nil, let image else { finish(.failure(Problem.picture)); return }
                read { after in
                    guard before == after else { finish(.failure(Problem.changed)); return }
                    guard let data = maskedPNG(image, crop, bounds.size, before)
                    else { finish(.failure(Problem.picture)); return }
                    finish(Result { try WebPane.writePicture(data, prefix: "mark") })
                }
            }
        }
    }

    /// Paint opaque masks into a fresh bitmap before encoding. Core Graphics counts y from the bottom.
    private static func maskedPNG(_ image: NSImage, _ crop: CGRect, _ size: CGSize, _ layout: Layout) -> Data? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              source.width <= 4096, source.height <= 4096,
              let ctx = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = CGFloat(source.width), height = CGFloat(source.height)
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 0.15, alpha: 1)
        for field in layout.masks {
            guard let r = layout.rect(field, in: size, padding: 6) else { return nil }
            let hit = r.intersection(crop)
            if hit.isEmpty { continue }
            ctx.fill(CGRect(x: (hit.minX - crop.minX) * width / crop.width,
                            y: (crop.maxY - hit.maxY) * height / crop.height,
                            width: hit.width * width / crop.width, height: hit.height * height / crop.height).integral)
        }
        guard let masked = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: masked).representation(using: .png, properties: [:])
    }
}
