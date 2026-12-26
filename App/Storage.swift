import AVFoundation
import CoreImage
import Photos

enum Storage {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func file(_ ext: String) -> URL {
        documents.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    static func save(_ urls: [URL], video: Bool, completion: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { state in
            guard state == .authorized || state == .limited else {
                completion("相册未授权，文件已留在「文件 → 我的 iPhone → 拾光相机」")
                return
            }
            PHPhotoLibrary.shared().performChanges {
                for url in urls {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: video ? .video : .photo, fileURL: url, options: nil)
                }
            } completionHandler: { ok, error in
                if ok {
                    for url in urls { try? FileManager.default.removeItem(at: url) }
                    completion(urls.count > 1 ? "成片和原片已存入相册" : "已存入相册")
                } else {
                    completion("已保留在「文件」中。" + (error?.localizedDescription ?? "相册写入失败"))
                }
            }
        }
    }

    static func develop(_ photo: AVCapturePhoto, look: Look, keep: Bool,
                        completion: @escaping (String) -> Void) {
        guard let data = photo.fileDataRepresentation() else { completion("未取得照片数据"); return }
        let original = file(data.count > 2 && data.first != 0xff ? "heic" : "jpg")
        do {
            try data.write(to: original, options: .atomic)
            guard let input = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
                completion("解码失败，原片已留在「文件」中")
                return
            }
            let output = file("heic")
            let image = Lab.shared.render(input, look: look, seed: Int.random(in: 0...9999))
            try Lab.shared.context.writeHEIFRepresentation(of: image, to: output, format: .RGBA8,
                                                         colorSpace: Lab.space)
            if !keep { try? FileManager.default.removeItem(at: original) }
            save(keep ? [output, original] : [output], video: false, completion: completion)
        } catch {
            completion("照片处理失败，检查「文件」和可用空间。" + error.localizedDescription)
        }
    }

    static func developMovie(_ url: URL, look: Look, keep: Bool,
                             completion: @escaping (String) -> Void) {
        let asset = AVURLAsset(url: url)
        let composition = AVVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let time = request.compositionTime.seconds
            let n = time.isFinite ? Int(time * 1000) : 0
            let frame = Lab.shared.render(request.sourceImage, look: look, seed: n)
            request.finish(with: frame, context: Lab.shared.context)
        })
        guard let job = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVCHighestQuality) else {
            completion("导出不可用，原片已留在「文件」中")
            return
        }
        let result = file("mov")
        job.outputURL = result
        job.outputFileType = .mov
        job.videoComposition = composition
        job.exportAsynchronously {
            if job.status == .completed {
                if !keep { try? FileManager.default.removeItem(at: url) }
                save(keep ? [result, url] : [result], video: true, completion: completion)
            } else {
                completion("原片已留在「文件」中。" + (job.error?.localizedDescription ?? "导出中断"))
            }
        }
    }
}
