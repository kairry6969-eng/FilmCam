import AVFoundation
import CoreImage
import SwiftUI

final class Camera: NSObject, ObservableObject {
    @Published private(set) var ready = false
    @Published private(set) var recording = false
    @Published private(set) var busy = false
    @Published private(set) var denied = false
    @Published private(set) var status = "正在启动相机…"
    @Published private(set) var report = ""
    @Published private(set) var didStart = Date()
    let finder = Finder()

    private let session = AVCaptureSession()
    private let work = DispatchQueue(label: "shiguang.camera")
    private let frames = DispatchQueue(label: "shiguang.frames")
    private let photos = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private let movies = AVCaptureMovieFileOutput()
    private var camera: AVCaptureDevice?
    private var mic: AVCaptureDeviceInput?
    private var pending: (Look, Bool)?
    private var active = false

    func open() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            if !allowed {
                DispatchQueue.main.async {
                    self.denied = true
                    self.status = "请允许访问相机"
                }
                return
            }
            self.work.async {
                guard self.active else { return }
                if self.camera == nil {
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: device),
                          self.session.canAddInput(input) else {
                        self.finish("未找到后置相机")
                        return
                    }
                    self.session.addInput(input)
                    self.camera = device
                    self.video.alwaysDiscardsLateVideoFrames = true
                    self.video.setSampleBufferDelegate(self, queue: self.frames)
                    guard self.session.canAddOutput(self.video) else {
                        self.finish("当前配置无法取景")
                        self.session.removeInput(input)
                        self.camera = nil
                        return
                    }
                    self.session.addOutput(self.video)
                }
                if !self.session.outputs.contains(self.movies) && !self.setMode(movie: false) {
                    self.finish("无法配置照片输出")
                    return
                }
                if !self.session.isRunning { self.session.startRunning() }
                let started = self.session.isRunning
                self.diagnostics()
                DispatchQueue.main.async {
                    self.denied = false
                    self.ready = started
                    if !self.busy { self.status = started ? "长按画面查看原图" : "相机未启动，请重试" }
                }
            }
        }
    }

    func activate(_ enabled: Bool) {
        if !enabled { ready = false }
        work.async {
            self.active = enabled
            if !enabled {
                if self.movies.isRecording { self.movies.stopRecording() }
                if self.session.isRunning { self.session.stopRunning() }
            }
        }
        if enabled { open() }
    }

    private func setMode(movie: Bool) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let add: AVCaptureOutput = movie ? movies : photos
        let remove: AVCaptureOutput = movie ? photos : movies
        if session.outputs.contains(remove) { session.removeOutput(remove) }
        if !movie, let mic {
            session.removeInput(mic)
            self.mic = nil
        }
        let preset: AVCaptureSession.Preset = movie ? .hd1920x1080 : .photo
        guard session.canSetSessionPreset(preset) else { return false }
        session.sessionPreset = preset
        if movie && mic == nil {
            guard let audio = AVCaptureDevice.default(for: .audio),
                  let input = try? AVCaptureDeviceInput(device: audio), session.canAddInput(input) else { return false }
            session.addInput(input)
            mic = input
        }
        if !session.outputs.contains(add) {
            guard session.canAddOutput(add) else { return false }
            session.addOutput(add)
        }
        for output in [add, video] {
            if let connection = output.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
        if !movie, let device = camera {
            let sizes = device.activeFormat.supportedMaxPhotoDimensions
            let target = sizes.filter { Int($0.width)*Int($0.height) <= 13_000_000 }.max {
                $0.width < $1.width
            }
            if let target { photos.maxPhotoDimensions = target }
        }
        return true
    }

    private func diagnostics() {
        guard let device = camera else { return }
        let sizes = device.activeFormat.supportedMaxPhotoDimensions.map { "\($0.width)×\($0.height)" }
        let log = device.formats.contains { $0.supportedColorSpaces.contains(.appleLog) }
        let raw = photos.isAppleProRAWSupported
        let high = device.formats.contains { fmt in
            fmt.supportedMaxPhotoDimensions.contains { Int($0.width) * Int($0.height) >= 47_000_000 }
        }
        let info = [
            "拾光 0.2 · \(device.localizedName)",
            "当前格式照片尺寸 " + sizes.joined(separator: " / "),
            "当前配置 ProRAW \(raw ? "支持" : "不可用")",
            "主摄存在 48MP 格式 \(high ? "是" : "否")",
            "主摄存在 Log 格式 \(log ? "是" : "否")",
            Lab.shared.device?.name ?? "无 Metal 设备",
            "本版输出 SDR，能力探测结果不代表已经打开相应模式。"
        ].joined(separator: "\n")
        DispatchQueue.main.async { self.report = info }
    }

    func adjust(ev: Float, zoom: CGFloat, whiteLock: Bool) {
        work.async {
            guard let device = self.camera else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.setExposureTargetBias(max(device.minExposureTargetBias, min(device.maxExposureTargetBias, ev)),
                                             completionHandler: nil)
                device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, zoom))
                let mode: AVCaptureDevice.WhiteBalanceMode = whiteLock ? .locked : .continuousAutoWhiteBalance
                if device.isWhiteBalanceModeSupported(mode) { device.whiteBalanceMode = mode }
            } catch {
                DispatchQueue.main.async { self.status = error.localizedDescription }
            }
        }
    }

    func snap(movie: Bool, look: Look, keep: Bool) {
        guard ready, !busy else { return }
        busy = true
        status = movie ? "准备收音…" : "正在冲扫…"
        if movie {
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                guard allowed else { self.finish("请在系统设置中允许麦克风收音"); return }
                self.work.async {
                    guard self.active, self.setMode(movie: true),
                          self.movies.connection(with: .audio) != nil else {
                        _ = self.setMode(movie: false)
                        self.finish("无法启动带声音的录像")
                        return
                    }
                    self.pending = (look, keep)
                    self.movies.maxRecordedDuration = CMTime(seconds: 30, preferredTimescale: 600)
                    self.movies.startRecording(to: Storage.file("mov"), recordingDelegate: self)
                }
            }
        } else {
            work.async {
                guard self.active, self.photos.connection(with: .video)?.isActive == true else {
                    self.finish("相机暂时不可用")
                    return
                }
                self.pending = (look, keep)
                let hevc = self.photos.availablePhotoCodecTypes.contains(.hevc)
                let settings = hevc ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                                    : AVCapturePhotoSettings()
                settings.maxPhotoDimensions = self.photos.maxPhotoDimensions
                self.photos.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func stop() {
        guard recording else { return }
        recording = false
        status = "正在冲扫短片，请保持前台…"
        work.async { if self.movies.isRecording { self.movies.stopRecording() } }
    }

    private func finish(_ message: String) {
        DispatchQueue.main.async {
            self.recording = false
            self.busy = false
            self.status = message
        }
    }
}

extension Camera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) {
            finder.update(CIImage(cvPixelBuffer: pixel))
        }
    }
}

extension Camera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        work.async {
            guard let (look, keep) = self.pending else { return }
            self.pending = nil
            if let error { self.finish(error.localizedDescription); return }
            Storage.develop(photo, look: look, keep: keep, completion: self.finish)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let error {
            work.async {
                if self.pending != nil {
                    self.pending = nil
                    self.finish(error.localizedDescription)
                }
            }
        }
    }
}

extension Camera: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.didStart = Date()
            self.recording = true
            self.status = "最长 30 秒 · 点按停止"
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        work.async {
            let restored = self.setMode(movie: false)
            DispatchQueue.main.async {
                self.recording = false
                if !restored { self.ready = false }
                self.status = "正在冲扫短片，请保持前台…"
            }
            guard let (look, keep) = self.pending else { self.finish("录像已结束"); return }
            self.pending = nil
            if let error = error as NSError?,
               error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                self.finish(error.localizedDescription)
                return
            }
            Storage.developMovie(outputFileURL, look: look, keep: keep, completion: self.finish)
        }
    }
}
