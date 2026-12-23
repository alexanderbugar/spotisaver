import AppKit
import CoreGraphics
import Foundation
import QuartzCore

/// High-refresh, zero-idle-CPU mosaic canvas shared between `SpotiSaver.saver` and the live
/// preview in `SpotiSaver.app`.
@MainActor
public final class MosaicCanvasView: NSView {
    private final class TileNode {
        let containerLayer: CALayer
        let shadowLayer: CALayer
        let cardLayer: CALayer
        let imageLayer: CALayer
        let incomingLayer: CALayer
        let shadeLayer: CALayer
        let rimLayer: CALayer

        var currentRecordIndex: Int = -1
        var activeTransition: TileTransition?

        init() {
            containerLayer = CALayer()
            containerLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)

            shadowLayer = CALayer()
            shadowLayer.backgroundColor = NSColor.black.cgColor
            shadowLayer.shadowColor = NSColor.black.cgColor
            shadowLayer.shadowOpacity = 0
            shadowLayer.shadowRadius = 10
            shadowLayer.shadowOffset = CGSize(width: 0, height: -4)

            cardLayer = CALayer()
            cardLayer.masksToBounds = true
            cardLayer.cornerCurve = .continuous

            imageLayer = CALayer()
            imageLayer.contentsGravity = .resizeAspectFill
            imageLayer.masksToBounds = true

            incomingLayer = CALayer()
            incomingLayer.contentsGravity = .resizeAspectFill
            incomingLayer.masksToBounds = true
            incomingLayer.opacity = 0

            shadeLayer = CALayer()
            shadeLayer.backgroundColor = NSColor.black.cgColor
            shadeLayer.opacity = 0

            rimLayer = CALayer()
            rimLayer.cornerCurve = .continuous
            rimLayer.borderWidth = 0.5
            rimLayer.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor

            cardLayer.addSublayer(imageLayer)
            cardLayer.addSublayer(incomingLayer)
            cardLayer.addSublayer(shadeLayer)
            cardLayer.addSublayer(rimLayer)

            containerLayer.addSublayer(shadowLayer)
            containerLayer.addSublayer(cardLayer)
        }
    }

    private struct TileTransition {
        var startTime: CFTimeInterval
        let targetRecordIndex: Int
        let targetImage: CGImage
        let style: TileMotionStyle
        let direction: CGFloat // +1 or -1 for flip direction variety
        var swappedMidpoint: Bool = false
    }

    private var config: SpotiSaverConfig
    private var manifest: ArtworkManifest
    private var tiles: [TileNode] = []
    private var lastSwappedTileIndex: Int = -1
    private var gridColumns: Int = 0
    private var gridRows: Int = 0

    private let gridRootLayer = CALayer()
    private let emptyBannerLayer = CATextLayer()
    private var isAnimatingGrid = false

    private var swapTimer: Timer?
    private var displayLink: CADisplayLink?
    private let imageCache = NSCache<NSString, CGImage>()
    private var placeholderImages: [CGImage] = []
    private let decodeQueue = DispatchQueue(label: "local.bugar.spotisaver.decode", qos: .userInitiated)

    public var isPreviewSurface: Bool

    public init(frame: NSRect, config: SpotiSaverConfig = .load(), manifest: ArtworkManifest = .load(), isPreviewSurface: Bool = false) {
        self.config = config.sanitized()
        self.manifest = manifest
        self.isPreviewSurface = isPreviewSurface
        super.init(frame: frame)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        self.config = SpotiSaverConfig.load()
        self.manifest = ArtworkManifest.load()
        self.isPreviewSurface = false
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.masksToBounds = true
        imageCache.countLimit = 240

        // Do NOT apply perspective sublayerTransform on gridRootLayer: doing so causes any
        // zPosition change on flipping tiles to visibly pop/snap their scale. Perspective is
        // applied strictly in each tile's own local 3D transform around its center.
        layer?.addSublayer(gridRootLayer)

        configureEmptyBanner()
        applyBackgroundStyle()
        placeholderImages = Self.makeStudioPlaceholderTiles()
        rebuildGrid()
    }

    private func configureEmptyBanner() {
        emptyBannerLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        emptyBannerLayer.alignmentMode = .center
        emptyBannerLayer.isWrapped = true
        emptyBannerLayer.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        emptyBannerLayer.fontSize = 15
        emptyBannerLayer.foregroundColor = NSColor.white.withAlphaComponent(0.72).cgColor
        emptyBannerLayer.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        emptyBannerLayer.cornerRadius = 12
        emptyBannerLayer.cornerCurve = .continuous
        emptyBannerLayer.borderWidth = 0.5
        emptyBannerLayer.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        emptyBannerLayer.string = "Open SpotiSaver to connect Spotify and sync your album art"
        emptyBannerLayer.isHidden = true
        layer?.addSublayer(emptyBannerLayer)
    }

    public override func layout() {
        super.layout()
        guard bounds.width > 8, bounds.height > 8 else { return }
        MotionPreference.withoutAnimation {
            gridRootLayer.frame = bounds
            rebuildGrid()
            layoutEmptyBanner()
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        MotionPreference.withoutAnimation {
            layer?.contentsScale = scale
            gridRootLayer.contentsScale = scale
            emptyBannerLayer.contentsScale = scale
            for tile in tiles {
                tile.cardLayer.contentsScale = scale
                tile.imageLayer.contentsScale = scale
                tile.incomingLayer.contentsScale = scale
                tile.rimLayer.contentsScale = scale
            }
        }
    }

    public func update(config: SpotiSaverConfig, manifest: ArtworkManifest) {
        let sanitized = config.sanitized()
        let needsGridRebuild = sanitized.rows != self.config.rows
            || sanitized.tileStyle != self.config.tileStyle
            || abs(sanitized.tileGap - self.config.tileGap) > 0.25
            || abs(sanitized.cornerRadiusRatio - self.config.cornerRadiusRatio) > 0.002
            || sanitized.showSubtleBorder != self.config.showSubtleBorder
            || manifest.items.map(\.localFilename) != self.manifest.items.map(\.localFilename)

        let intervalChanged = abs(sanitized.swapInterval - self.config.swapInterval) > 0.05

        self.config = sanitized
        self.manifest = manifest

        applyBackgroundStyle()

        if needsGridRebuild {
            rebuildGrid()
        }
        if intervalChanged && isAnimatingGrid {
            rescheduleSwapTimer()
        }
    }

    public func reloadFromDisk() {
        update(config: SpotiSaverConfig.load(), manifest: ArtworkManifest.load())
    }

    public func startMotion() {
        guard !isAnimatingGrid else { return }
        isAnimatingGrid = true
        rescheduleSwapTimer()
    }

    public func stopMotion() {
        isAnimatingGrid = false
        swapTimer?.invalidate()
        swapTimer = nil
        stopDisplayLink()
    }

    /// Triggers one immediate tile swap (great for testing feel live in Settings).
    public func triggerSingleSwap() {
        performRandomSwap()
    }

    private func rescheduleSwapTimer() {
        swapTimer?.invalidate()
        let interval = max(1.5, config.swapInterval)
        swapTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.performRandomSwap()
            }
        }
        if let swapTimer {
            RunLoop.main.add(swapTimer, forMode: .common)
        }
    }

    private func applyBackgroundStyle() {
        let bg: NSColor
        switch config.backgroundStyle {
        case .pureBlack:
            bg = .black
        case .obsidian:
            bg = NSColor(srgbRed: 0.043, green: 0.045, blue: 0.055, alpha: 1)
        case .warmCharcoal:
            bg = NSColor(srgbRed: 0.075, green: 0.075, blue: 0.086, alpha: 1)
        }
        MotionPreference.withoutAnimation {
            layer?.backgroundColor = bg.cgColor
        }
    }

    private var availableItemCount: Int {
        manifest.items.isEmpty ? placeholderImages.count : manifest.items.count
    }

    private func rebuildGrid() {
        guard bounds.width > 12, bounds.height > 12 else { return }

        let rows = max(2, config.rows)
        let isSquircle = config.tileStyle == .appleMusicSquircle

        // Scale spacing proportionally on small previews so the proportions stay identical to fullscreen.
        let scaleFactor = min(1.0, bounds.height / 760.0)
        let gap: CGFloat = isSquircle ? max(3, CGFloat(config.tileGap) * scaleFactor) : 0
        let outerPadding: CGFloat = isSquircle ? gap : 0

        let usableHeight = max(20, bounds.height - outerPadding * 2 - gap * CGFloat(rows - 1))
        let tileSize = usableHeight / CGFloat(rows)
        guard tileSize > 4 else { return }

        let stride = tileSize + gap
        let cols: Int
        if isSquircle {
            cols = max(2, Int(ceil((bounds.width - outerPadding * 2 + gap) / stride)))
        } else {
            cols = max(2, Int(ceil(bounds.width / tileSize)))
        }

        let totalGridWidth = CGFloat(cols) * tileSize + CGFloat(max(0, cols - 1)) * gap
        let totalGridHeight = CGFloat(rows) * tileSize + CGFloat(max(0, rows - 1)) * gap
        let originX = (bounds.width - totalGridWidth) / 2
        let originY = (bounds.height - totalGridHeight) / 2

        let neededCount = rows * cols
        let cornerRadius: CGFloat = isSquircle ? tileSize * CGFloat(config.cornerRadiusRatio) : 0
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        MotionPreference.withoutAnimation {
            let countChanged = neededCount != tiles.count || cols != gridColumns || rows != gridRows
            gridColumns = cols
            gridRows = rows

            if countChanged {
                for tile in tiles {
                    tile.containerLayer.removeFromSuperlayer()
                }
                tiles.removeAll(keepingCapacity: true)

                let poolCount = availableItemCount
                var deck: [Int] = []
                if poolCount > 0 {
                    while deck.count < neededCount {
                        deck.append(contentsOf: Array(0..<poolCount).shuffled())
                    }
                }

                for i in 0..<neededCount {
                    let node = TileNode()
                    node.currentRecordIndex = poolCount > 0 ? deck[i] : -1
                    gridRootLayer.addSublayer(node.containerLayer)
                    tiles.append(node)
                }
            }

            let tileRect = CGRect(x: 0, y: 0, width: tileSize, height: tileSize)
            let shadowPath = isSquircle
                ? CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
                : nil

            for idx in 0..<tiles.count {
                let row = idx / cols
                let col = idx % cols
                let x = originX + CGFloat(col) * stride
                let y = originY + CGFloat(row) * stride
                let center = CGPoint(x: x + tileSize / 2, y: y + tileSize / 2)

                let tile = tiles[idx]
                tile.activeTransition = nil
                tile.containerLayer.transform = CATransform3DIdentity
                tile.containerLayer.bounds = tileRect
                tile.containerLayer.position = center
                tile.containerLayer.zPosition = 0

                tile.shadowLayer.frame = tileRect
                tile.shadowLayer.cornerRadius = cornerRadius
                tile.shadowLayer.cornerCurve = .continuous
                tile.shadowLayer.shadowPath = shadowPath
                tile.shadowLayer.shadowOpacity = isSquircle ? 0.34 : 0
                tile.shadowLayer.shadowRadius = isSquircle ? max(4, tileSize * 0.065) : 0
                tile.shadowLayer.shadowOffset = isSquircle ? CGSize(width: 0, height: -max(2, tileSize * 0.024)) : .zero
                tile.shadowLayer.isHidden = !isSquircle

                tile.cardLayer.frame = tileRect
                tile.cardLayer.cornerRadius = cornerRadius
                tile.cardLayer.contentsScale = backingScale

                tile.imageLayer.frame = tileRect
                tile.imageLayer.transform = CATransform3DIdentity
                tile.imageLayer.opacity = 1
                tile.imageLayer.contentsScale = backingScale

                tile.incomingLayer.frame = tileRect
                tile.incomingLayer.transform = CATransform3DIdentity
                tile.incomingLayer.opacity = 0
                tile.incomingLayer.contents = nil
                tile.incomingLayer.contentsScale = backingScale

                tile.shadeLayer.frame = tileRect
                tile.shadeLayer.opacity = 0

                tile.rimLayer.frame = tileRect
                tile.rimLayer.cornerRadius = cornerRadius
                tile.rimLayer.isHidden = !(isSquircle && config.showSubtleBorder)
                tile.rimLayer.contentsScale = backingScale

                if tile.currentRecordIndex >= 0 {
                    assignImage(recordIndex: tile.currentRecordIndex, toTileAt: idx)
                }
            }

            layoutEmptyBanner()
        }
    }

    private func layoutEmptyBanner() {
        let shouldShow = manifest.items.isEmpty && !isPreviewSurface && bounds.width > 360
        emptyBannerLayer.isHidden = !shouldShow
        guard shouldShow else { return }
        let width = min(bounds.width - 64, 460)
        let height: CGFloat = 44
        emptyBannerLayer.frame = CGRect(
            x: (bounds.width - width) / 2,
            y: 36,
            width: width,
            height: height
        )
    }

    private func assignImage(recordIndex: Int, toTileAt tileIndex: Int) {
        guard tiles.indices.contains(tileIndex) else { return }
        let tile = tiles[tileIndex]
        if manifest.items.isEmpty {
            guard !placeholderImages.isEmpty else { return }
            let img = placeholderImages[recordIndex % placeholderImages.count]
            tile.imageLayer.contents = img
            return
        }
        guard manifest.items.indices.contains(recordIndex) else { return }
        let record = manifest.items[recordIndex]
        let filename = record.localFilename
        if let cached = imageCache.object(forKey: filename as NSString) {
            tile.imageLayer.contents = cached
            return
        }
        let url = SpotiSaverStorage.artworkFileURL(forFilename: filename)
        decodeQueue.async { [weak self] in
            guard let cgImage = Self.decodeCGImage(at: url) else { return }
            Task { @MainActor in
                guard let self, self.tiles.indices.contains(tileIndex) else { return }
                let targetTile = self.tiles[tileIndex]
                self.imageCache.setObject(cgImage, forKey: filename as NSString)
                if targetTile.currentRecordIndex == recordIndex {
                    MotionPreference.withoutAnimation {
                        targetTile.imageLayer.contents = cgImage
                    }
                }
            }
        }
    }

    private func performRandomSwap() {
        guard !tiles.isEmpty else { return }
        let poolCount = availableItemCount
        guard poolCount > 1 else { return }

        // Pick a tile not currently animating and not identical to the last swapped tile.
        let candidates = tiles.indices.filter { idx in
            tiles[idx].activeTransition == nil && (tiles.count == 1 || idx != lastSwappedTileIndex)
        }
        guard let tileIndex = candidates.randomElement() else { return }

        // Prefer an artwork not currently visible on screen.
        let visibleSet = Set(tiles.map(\.currentRecordIndex))
        let unusedIndices = (0..<poolCount).filter { !visibleSet.contains($0) }
        let nextRecordIndex: Int
        if let pick = unusedIndices.randomElement() {
            nextRecordIndex = pick
        } else {
            let current = tiles[tileIndex].currentRecordIndex
            let others = (0..<poolCount).filter { $0 != current }
            guard let pick = others.randomElement() else { return }
            nextRecordIndex = pick
        }

        lastSwappedTileIndex = tileIndex
        let tile = tiles[tileIndex]

        if manifest.items.isEmpty {
            let img = placeholderImages[nextRecordIndex % placeholderImages.count]
            beginTransition(on: tile, to: nextRecordIndex, image: img)
            return
        }

        let record = manifest.items[nextRecordIndex]
        let filename = record.localFilename
        if let cached = imageCache.object(forKey: filename as NSString) {
            beginTransition(on: tile, to: nextRecordIndex, image: cached)
            return
        }

        let url = SpotiSaverStorage.artworkFileURL(forFilename: filename)
        decodeQueue.async { [weak self] in
            guard let cgImage = Self.decodeCGImage(at: url) else { return }
            Task { @MainActor in
                guard let self, self.tiles.indices.contains(tileIndex) else { return }
                let targetTile = self.tiles[tileIndex]
                guard targetTile.activeTransition == nil else { return }
                self.imageCache.setObject(cgImage, forKey: filename as NSString)
                self.beginTransition(on: targetTile, to: nextRecordIndex, image: cgImage)
            }
        }
    }

    private func beginTransition(on tile: TileNode, to recordIndex: Int, image: CGImage) {
        let effectiveStyle: TileMotionStyle = MotionPreference.reduced ? .crossfade : config.motionStyle
        let direction: CGFloat = Bool.random() ? 1.0 : -1.0
        tile.activeTransition = TileTransition(
            startTime: 0, // Initialized on first VSync tick so frame 0 always begins smoothly at t = 0
            targetRecordIndex: recordIndex,
            targetImage: image,
            style: effectiveStyle,
            direction: direction
        )

        MotionPreference.withoutAnimation {
            tile.containerLayer.zPosition = 10
            tile.shadeLayer.opacity = 0
            if effectiveStyle == .crossfade || effectiveStyle == .springScale {
                tile.incomingLayer.contents = image
                tile.incomingLayer.opacity = 0
                tile.incomingLayer.transform = effectiveStyle == .springScale
                    ? CATransform3DMakeScale(0.92, 0.92, 1)
                    : CATransform3DIdentity
            }
        }

        ensureDisplayLinkRunning()
    }

    private func ensureDisplayLinkRunning() {
        guard displayLink == nil else { return }
        let link = self.displayLink(target: self, selector: #selector(stepDisplayLink(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func stepDisplayLink(_ link: CADisplayLink) {
        let now = link.targetTimestamp > 0 ? link.targetTimestamp : CACurrentMediaTime()
        let speed = max(0.5, config.springEnergy)
        var anyActive = false

        MotionPreference.withoutAnimation {
            for tile in tiles {
                guard var transition = tile.activeTransition else { continue }
                if transition.startTime == 0 {
                    transition.startTime = now
                }
                let elapsed = max(0, (now - transition.startTime) * speed)
                let finished = applyTransitionFrame(tile: tile, transition: &transition, elapsed: elapsed)
                if finished {
                    finishTransition(tile: tile, transition: transition)
                } else {
                    tile.activeTransition = transition
                    anyActive = true
                }
            }
        }

        if !anyActive {
            stopDisplayLink()
        }
    }

    private func applyTransitionFrame(tile: TileNode, transition: inout TileTransition, elapsed: Double) -> Bool {
        let isSquircle = config.tileStyle == .appleMusicSquircle

        switch transition.style {
        case .springFlip:
            let sample = SpringResponse.tileFlip.unitStep(at: elapsed)
            let p = sample.position

            // Swap cleanly at the 90° edge-on midpoint. Before midpoint: rotate 0 -> +π/2.
            // After midpoint: continue smoothly from -π/2 -> 0 so the resting state is naturally
            // angle = 0 (CATransform3DIdentity) with no back-face mirroring or end-of-flip snap.
            let localAngle: CGFloat
            if p < 0.5 {
                localAngle = CGFloat(p) * .pi * transition.direction
            } else {
                if !transition.swappedMidpoint {
                    transition.swappedMidpoint = true
                    tile.imageLayer.contents = transition.targetImage
                }
                localAngle = CGFloat(p - 1.0) * .pi * transition.direction
            }

            // C²-continuous lift & shading envelope: sin²(π * clamp(p, 0, 1)) has zero slope at
            // both p = 0 and p = 1, eliminating launch/landing velocity kinks.
            let clampedP = min(1.0, max(0.0, p))
            let s = sin(clampedP * .pi)
            let smoothBell = s * s

            let liftScale: CGFloat = isSquircle
                ? CGFloat(1.0 + 0.036 * smoothBell)
                : CGFloat(1.0 - 0.025 * smoothBell)

            var transform = CATransform3DIdentity
            transform.m34 = -1.0 / 1200.0
            transform = CATransform3DScale(transform, liftScale, liftScale, 1)
            transform = CATransform3DRotate(transform, localAngle, 0, 1, 0)
            tile.containerLayer.transform = transform

            // Subtle physical lighting falloff as the card turns edge-on.
            tile.shadeLayer.opacity = Float(0.32 * smoothBell)

            // Animate only shadowOpacity (free GPU alpha multiply; never re-rasterize shadowRadius at 120Hz).
            if isSquircle {
                tile.shadowLayer.shadowOpacity = Float(0.34 + 0.22 * smoothBell)
            }

            return SpringResponse.tileFlip.isSettled(at: elapsed, sample: sample)

        case .springScale:
            let sample = SpringResponse.tilePop.unitStep(at: elapsed)
            let p = sample.position
            let clampedOpacity = Float(min(1.0, max(0.0, p * 1.12)))
            let scale = CGFloat(0.92 + 0.08 * p)
            let outgoingScale = CGFloat(1.0 - 0.045 * min(1.0, max(0.0, p)))

            tile.incomingLayer.opacity = clampedOpacity
            tile.incomingLayer.transform = CATransform3DMakeScale(scale, scale, 1)
            tile.imageLayer.opacity = max(0, 1 - clampedOpacity)
            tile.imageLayer.transform = CATransform3DMakeScale(outgoingScale, outgoingScale, 1)

            return SpringResponse.tilePop.isSettled(at: elapsed, sample: sample)

        case .crossfade:
            let duration = MotionPreference.reduced ? 0.35 : 0.65
            let raw = min(1.0, elapsed / duration)
            let eased = raw * raw * (3.0 - 2.0 * raw)
            tile.incomingLayer.opacity = Float(eased)
            return raw >= 1.0
        }
    }

    private func finishTransition(tile: TileNode, transition: TileTransition) {
        tile.currentRecordIndex = transition.targetRecordIndex
        tile.activeTransition = nil
        tile.containerLayer.transform = CATransform3DIdentity
        tile.containerLayer.zPosition = 0
        tile.imageLayer.contents = transition.targetImage
        tile.imageLayer.transform = CATransform3DIdentity
        tile.imageLayer.opacity = 1
        tile.incomingLayer.opacity = 0
        tile.incomingLayer.contents = nil
        tile.incomingLayer.transform = CATransform3DIdentity
        tile.shadeLayer.opacity = 0
        if config.tileStyle == .appleMusicSquircle {
            tile.shadowLayer.shadowOpacity = 0.34
        }
    }

    private nonisolated static func decodeCGImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 640
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Tasteful studio-grade abstract covers displayed only before the user syncs their Spotify library,
    /// allowing immediate live customization of squircles, gaps, rows, and spring physics.
    private static func makeStudioPlaceholderTiles() -> [CGImage] {
        let palettes: [(NSColor, NSColor, NSColor)] = [
            (NSColor(srgbRed: 0.94, green: 0.30, blue: 0.38, alpha: 1), NSColor(srgbRed: 0.45, green: 0.12, blue: 0.34, alpha: 1), NSColor(srgbRed: 0.99, green: 0.72, blue: 0.45, alpha: 1)),
            (NSColor(srgbRed: 0.12, green: 0.56, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.08, green: 0.19, blue: 0.46, alpha: 1), NSColor(srgbRed: 0.45, green: 0.88, blue: 0.98, alpha: 1)),
            (NSColor(srgbRed: 0.15, green: 0.72, blue: 0.44, alpha: 1), NSColor(srgbRed: 0.06, green: 0.28, blue: 0.24, alpha: 1), NSColor(srgbRed: 0.62, green: 0.96, blue: 0.68, alpha: 1)),
            (NSColor(srgbRed: 0.96, green: 0.58, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.52, green: 0.16, blue: 0.14, alpha: 1), NSColor(srgbRed: 1.00, green: 0.88, blue: 0.48, alpha: 1)),
            (NSColor(srgbRed: 0.58, green: 0.32, blue: 0.94, alpha: 1), NSColor(srgbRed: 0.18, green: 0.10, blue: 0.40, alpha: 1), NSColor(srgbRed: 0.94, green: 0.54, blue: 0.86, alpha: 1)),
            (NSColor(srgbRed: 0.20, green: 0.24, blue: 0.30, alpha: 1), NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1), NSColor(srgbRed: 0.55, green: 0.64, blue: 0.74, alpha: 1)),
            (NSColor(srgbRed: 0.86, green: 0.24, blue: 0.56, alpha: 1), NSColor(srgbRed: 0.26, green: 0.09, blue: 0.28, alpha: 1), NSColor(srgbRed: 0.98, green: 0.66, blue: 0.78, alpha: 1)),
            (NSColor(srgbRed: 0.14, green: 0.66, blue: 0.68, alpha: 1), NSColor(srgbRed: 0.06, green: 0.24, blue: 0.32, alpha: 1), NSColor(srgbRed: 0.58, green: 0.94, blue: 0.86, alpha: 1)),
            (NSColor(srgbRed: 0.82, green: 0.64, blue: 0.32, alpha: 1), NSColor(srgbRed: 0.34, green: 0.22, blue: 0.12, alpha: 1), NSColor(srgbRed: 0.98, green: 0.90, blue: 0.64, alpha: 1)),
            (NSColor(srgbRed: 0.34, green: 0.40, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.12, green: 0.12, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.70, green: 0.74, blue: 1.00, alpha: 1)),
            (NSColor(srgbRed: 0.90, green: 0.38, blue: 0.24, alpha: 1), NSColor(srgbRed: 0.32, green: 0.12, blue: 0.16, alpha: 1), NSColor(srgbRed: 0.98, green: 0.76, blue: 0.56, alpha: 1)),
            (NSColor(srgbRed: 0.46, green: 0.72, blue: 0.28, alpha: 1), NSColor(srgbRed: 0.14, green: 0.28, blue: 0.16, alpha: 1), NSColor(srgbRed: 0.84, green: 0.96, blue: 0.54, alpha: 1)),
            (NSColor(srgbRed: 0.22, green: 0.50, blue: 0.72, alpha: 1), NSColor(srgbRed: 0.08, green: 0.16, blue: 0.28, alpha: 1), NSColor(srgbRed: 0.76, green: 0.88, blue: 0.96, alpha: 1)),
            (NSColor(srgbRed: 0.76, green: 0.24, blue: 0.30, alpha: 1), NSColor(srgbRed: 0.22, green: 0.07, blue: 0.11, alpha: 1), NSColor(srgbRed: 0.96, green: 0.62, blue: 0.58, alpha: 1)),
            (NSColor(srgbRed: 0.38, green: 0.26, blue: 0.58, alpha: 1), NSColor(srgbRed: 0.12, green: 0.08, blue: 0.20, alpha: 1), NSColor(srgbRed: 0.82, green: 0.72, blue: 0.98, alpha: 1)),
            (NSColor(srgbRed: 0.26, green: 0.62, blue: 0.54, alpha: 1), NSColor(srgbRed: 0.09, green: 0.20, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.74, green: 0.95, blue: 0.84, alpha: 1))
        ]

        let size = 320
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return palettes.enumerated().compactMap { index, colors in
            guard let ctx = CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }

            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            if let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [colors.0.cgColor, colors.1.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                let start = CGPoint(x: index % 2 == 0 ? 0 : CGFloat(size), y: CGFloat(size))
                let end = CGPoint(x: index % 2 == 0 ? CGFloat(size) : 0, y: 0)
                ctx.drawLinearGradient(gradient, start: start, end: end, options: [])
            }

            // Soft luminous orb for Apple Music editorial cover vibe
            if let orb = CGGradient(
                colorsSpace: colorSpace,
                colors: [colors.2.withAlphaComponent(0.65).cgColor, colors.2.withAlphaComponent(0.0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                let cx = CGFloat(size) * (0.28 + 0.44 * CGFloat((index * 37) % 10) / 10.0)
                let cy = CGFloat(size) * (0.30 + 0.42 * CGFloat((index * 53) % 10) / 10.0)
                ctx.drawRadialGradient(
                    orb,
                    startCenter: CGPoint(x: cx, y: cy),
                    startRadius: 8,
                    endCenter: CGPoint(x: cx, y: cy),
                    endRadius: CGFloat(size) * 0.58,
                    options: []
                )
            }

            // Subtle vinyl disc silhouette
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.14).cgColor)
            let ringRadius = CGFloat(size) * 0.24
            ctx.fillEllipse(in: CGRect(
                x: rect.midX - ringRadius,
                y: rect.midY - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            ))
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(
                x: rect.midX - ringRadius,
                y: rect.midY - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            ))

            return ctx.makeImage()
        }
    }
}
