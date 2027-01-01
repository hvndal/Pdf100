import AVFoundation
import CoreImage
import ImageIO
import Observation
import UIKit
import Vision

/// Finds the outline of a sheet of paper in a picture.
enum PageFinder {
    /// The outline in fractions of the picture as given, origin at the top left. Nil if there is no clear sheet.
    static func quad(in handler: VNImageRequestHandler) -> ScanQuad? {
        let request = VNDetectDocumentSegmentationRequest()
        if (try? handler.perform([request])) != nil, let page = request.results?.first, page.confidence > 0.6, let q = quad(page) { return q }
        // The simulator and some lighting leave the first detector without an answer. Plain rectangles often still work.
        let plain = VNDetectRectanglesRequest()
        plain.minimumConfidence = 0.7
        plain.minimumAspectRatio = 0.3
        plain.minimumSize = 0.25
        plain.quadratureTolerance = 25
        guard (try? handler.perform([plain])) != nil, let page = plain.results?.first else { return nil }
        return quad(page)
    }
    private static func quad(_ r: VNRectangleObservation) -> ScanQuad? {
        // Vision counts from the bottom left.
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: 1 - p.y) }
        let q = ScanQuad(corners: [flip(r.topLeft), flip(r.topRight), flip(r.bottomRight), flip(r.bottomLeft)])
        guard let q, q.isConvex, q.area > 0.08 else { return nil }
        return q
    }
}

/// Runs the camera away from the main thread: a live picture to find the page in, and sharp photos.
final class CameraWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.pdf100.camera")
    private let photos = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var isReady = false
    private var lastLook = 0.0
    /// The outline in the camera's own coordinates, and when it was seen. Called on the main thread.
    var onQuad: (@MainActor (ScanQuad?, Double) -> Void)?
    private var onPhoto: (@MainActor (Data?) -> Void)?

    /// Whether this device can photograph paper at all. The simulator can't.
    static var exists: Bool { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil }

    /// Calls back with false if the camera can't be used.
    func start(_ done: @escaping @MainActor (Bool) -> Void) {
        queue.async { [self] in
            if !isReady { isReady = configure() }
            if isReady, !session.isRunning { session.startRunning() }
            let ok = isReady
            Task { @MainActor in done(ok) }
        }
    }
    func stop() { queue.async { [self] in if session.isRunning { session.stopRunning() } } }

    private func configure() -> Bool {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(photos), session.canAddOutput(frames) else { return false }
        session.addOutput(photos)
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(frames)
        device = camera
        if (try? camera.lockForConfiguration()) != nil {
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
            camera.unlockForConfiguration()
        }
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
        // Ten looks a second are smooth enough, and keep the phone cool.
        guard time - lastLook > 0.1, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        lastLook = time
        let found = PageFinder.quad(in: VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up))
        let tell = onQuad
        Task { @MainActor in tell?(found, time) }
    }

    func takePhoto(flash: Bool, _ done: @escaping @MainActor (Data?) -> Void) {
        queue.async { [self] in
            guard isReady, session.isRunning, onPhoto == nil else { Task { @MainActor in done(nil) }; return }
            onPhoto = done
            // Phones are held upright here, so the picture is turned to match.
            if let c = photos.connection(with: .video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            let settings = AVCapturePhotoSettings()
            settings.flashMode = flash && photos.supportedFlashModes.contains(.on) ? .on : .off
            photos.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            let tell = onPhoto
            onPhoto = nil
            Task { @MainActor in tell?(data) }
        }
    }
    var hasFlash: Bool { device?.hasFlash ?? false }
}

/// A photographed page. The whole photo is kept until the scan is finished, so the corners can still be changed.
struct ScanPage: Identifiable, Equatable, Sendable {
    let id: UUID
    let original: URL
    var quad: ScanQuad
    var result: URL
    var preview: UIImage
    /// Quarter turns clockwise, for a page that was photographed lying on its side.
    var turns = 0
}

/// Straightens photos of paper. Works on files, one at a time, so a stack of pages never fills the memory.
enum ScanDesk {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Saves a photo and cuts out the page. `hint` is used when no outline is found in the photo itself.
    static func page(from data: Data, hint: ScanQuad?, in folder: URL) -> ScanPage? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]), image.extent.width > 1, image.extent.height > 1 else { return nil }
        let id = UUID(), original = folder.appending(path: "photo-\(id.uuidString).jpg")
        let upright = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        guard write(upright, to: original) else { return nil }
        let quad = PageFinder.quad(in: VNImageRequestHandler(ciImage: upright)) ?? hint ?? .full
        return cut(ScanPage(id: id, original: original, quad: quad, result: original, preview: UIImage()), quad: quad, in: folder)
    }
    /// Cuts the page out again with other corners, or turned another way.
    static func cut(_ page: ScanPage, quad: ScanQuad, in folder: URL) -> ScanPage? {
        guard let image = CIImage(contentsOf: page.original) else { return nil }
        let w = image.extent.width, h = image.extent.height
        func corner(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: (1 - p.y) * h) }
        let flat = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": corner(quad.topLeft), "inputTopRight": corner(quad.topRight), "inputBottomRight": corner(quad.bottomRight), "inputBottomLeft": corner(quad.bottomLeft),
        ])
        guard flat.extent.width > 8, flat.extent.height > 8, !flat.extent.isInfinite else { return nil }
        let sides: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let result = folder.appending(path: "page-\(page.id.uuidString)-\(UUID().uuidString.prefix(4)).jpg")
        guard write(flat.oriented(sides[page.turns & 3]), to: result), let preview = thumbnail(result) else { return nil }
        if page.result != page.original { try? FileManager.default.removeItem(at: page.result) }
        var out = page
        out.quad = quad; out.result = result; out.preview = preview
        return out
    }
    private static func write(_ image: CIImage, to url: URL) -> Bool {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.88]
        return (try? context.writeJPEGRepresentation(of: image, to: url, colorSpace: space, options: quality)) != nil
    }
    static func thumbnail(_ url: URL, longest: Int = 900) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// Everything the scan screen shows and does.
@MainActor @Observable final class ScanModel {
    enum Access { case unknown, denied, ready, missing }
    let worker = CameraWorker()
    private(set) var access: Access
    private(set) var isLive = false
    private(set) var failed = false
    /// The outline in the camera's own coordinates.
    private(set) var quad: ScanQuad?
    private(set) var step = SteadyHand.Step.searching
    private var isCutting = false
    /// Which of the picked photos is being loaded.
    private(set) var loading: (number: Int, count: Int)?
    /// Finishing has to wait for a photo that is on its way, and for all photos that were picked together.
    var isBusy: Bool { isCutting || loading != nil }
    private(set) var pages: [ScanPage] = []
    var isAuto = true
    var usesFlash = false
    /// The page to take again. The next photo replaces it.
    var retaking: UUID?
    var problem: String?
    /// Something covers the camera: the photos, a question or the pages to check. Nothing may be taken by itself behind it.
    var isPaused = false
    @ObservationIgnored private var hand = SteadyHand()
    @ObservationIgnored private var batch: Task<Void, Never>?
    @ObservationIgnored private var isThrownAway = false
    let folder: URL

    init() {
        folder = FileManager.default.temporaryDirectory.appending(path: "Scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        if !CameraWorker.exists { access = .missing } else {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: access = .ready
            case .notDetermined: access = .unknown
            default: access = .denied
            }
        }
    }

    func ask() async {
        let ok = await AVCaptureDevice.requestAccess(for: .video)
        access = ok ? .ready : .denied
    }
    /// The person may have changed the setting while the app was in the background.
    func recheck() {
        guard access == .denied, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        access = .ready
    }

    func start() {
        guard access == .ready else { return }
        worker.onQuad = { [weak self] q, time in self?.saw(q, at: time) }
        worker.start { [weak self] ok in self?.isLive = ok; self?.failed = !ok }
    }
    func stop() { worker.stop(); isLive = false; quad = nil }

    private func saw(_ found: ScanQuad?, at time: Double) {
        guard isLive else { return }
        if let found, let now = quad, found.distance(to: now) < 0.15 { quad = now.mixed(with: found, 0.5) } else { quad = found }
        guard !isBusy else { return }
        if isPaused { hand.rest(); step = .searching; return }
        let next = hand.see(found, at: time)
        step = isAuto ? next : .searching
        if isAuto, next == .capture { capture() } else if !isAuto { hand.forget() }
    }
    func capture() {
        guard isLive, !isBusy else { return }
        isCutting = true
        hand.took(quad)
        Haptics.tap()
        // The live picture lies on its side. The photo is upright, a quarter turn clockwise.
        let hint = quad?.turned
        worker.takePhoto(flash: usesFlash) { [weak self] data in
            guard let self else { return }
            guard let data else { self.isCutting = false; self.problem = "That photo didn't work. Try again."; return }
            Task { await self.keep(data, hint: hint) }
        }
    }
    /// Straightens a photo and puts it with the others.
    private func keep(_ data: Data, hint: ScanQuad?) async {
        // A photo that arrives after everything was thrown away must not make the folder again.
        guard !isThrownAway else { return }
        isCutting = true
        defer { isCutting = false }
        let folder = self.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let page = await Task.detached(priority: .userInitiated) { ScanDesk.page(from: data, hint: hint, in: folder) }.value
        guard !isThrownAway else { return }
        guard let page else { problem = "That photo couldn't be saved. Free up some space and try again."; Haptics.warning(); return }
        problem = nil
        if let old = retaking, let i = pages.firstIndex(where: { $0.id == old }) { discard(pages[i]); pages[i] = page; retaking = nil } else { pages.append(page) }
        UIAccessibility.post(notification: .announcement, argument: "Page \(pages.count) captured")
    }
    /// Photos picked instead of taken go through the same steps, one after another. Each one is loaded when its turn comes, which takes a while if it is only in iCloud.
    func add(_ photos: [() async -> Data?]) {
        guard loading == nil, !photos.isEmpty else { return }
        problem = nil
        loading = (1, photos.count)
        batch = Task {
            var missed = 0
            for (i, load) in photos.enumerated() {
                loading = (i + 1, photos.count)
                let data = await load()
                guard !Task.isCancelled else { return }
                if let data { await keep(data, hint: nil) } else { missed += 1 }
            }
            loading = nil
            if missed > 0 { problem = missed == 1 ? "One picture couldn't be loaded." : "\(missed) pictures couldn't be loaded." }
        }
    }
    func recut(_ id: UUID, to quad: ScanQuad) async { await cut(id, problem: "Those corners don't work. Try moving them a little.") { $0.quad = quad } }
    /// A quarter turn clockwise.
    func turn(_ id: UUID) async { await cut(id, problem: "This page couldn't be turned. Free up some space and try again.") { $0.turns = ($0.turns + 1) % 4 } }
    private func cut(_ id: UUID, problem text: String, _ edit: (inout ScanPage) -> Void) async {
        guard !isBusy, var page = pages.first(where: { $0.id == id }) else { return }
        edit(&page)
        isCutting = true
        let folder = self.folder, wanted = page
        let new = await Task.detached(priority: .userInitiated) { ScanDesk.cut(wanted, quad: wanted.quad, in: folder) }.value
        isCutting = false
        if let new, let i = pages.firstIndex(where: { $0.id == id }) { pages[i] = new; problem = nil } else { problem = text }
    }
    func delete(_ id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        discard(pages.remove(at: i))
        if retaking == id { retaking = nil }
        Haptics.thud()
    }
    private func discard(_ p: ScanPage) { for url in [p.original, p.result] { try? FileManager.default.removeItem(at: url) } }

    /// Gives the pages names in order and lets go of the photos they were cut from.
    func finished() -> [URL] {
        var out: [URL] = []
        for (i, p) in pages.enumerated() {
            let to = folder.appending(path: "Scan \(i + 1).jpg")
            do { try FileManager.default.moveItem(at: p.result, to: to); out.append(to) } catch { out.append(p.result) }
            if p.original != p.result { try? FileManager.default.removeItem(at: p.original) }
        }
        return out
    }
    func throwAway() { isThrownAway = true; batch?.cancel(); try? FileManager.default.removeItem(at: folder) }
}
