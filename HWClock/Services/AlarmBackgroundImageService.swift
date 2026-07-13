//
//  AlarmBackgroundImageService.swift
//  HWClock
//

import Foundation
import UIKit

enum AlarmBackgroundImageService {
    private static let maxPixelSize: CGFloat = 2048
    private static let jpegQuality: CGFloat = 0.82

    static func fileURL(forFileName fileName: String) -> URL {
        backgroundsDirectory().appendingPathComponent(fileName)
    }

    static func loadImage(fileName: String?) -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let url = fileURL(forFileName: fileName)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else {
            return nil
        }
        return image
    }

    /// 压缩并保存背景图，返回文件名；失败返回 nil。
    @discardableResult
    static func save(image: UIImage, for reminderID: UUID, replacing oldFileName: String?) -> String? {
        clear(fileName: oldFileName)

        guard let prepared = downsizedImage(image),
              let data = prepared.jpegData(compressionQuality: jpegQuality) else {
            return nil
        }

        let dir = backgroundsDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fileName = "bg_\(reminderID.uuidString.lowercased()).jpg"
        let url = fileURL(forFileName: fileName)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }

        do {
            try data.write(to: url, options: .atomic)
            return fileName
        } catch {
            return nil
        }
    }

    static func clear(fileName: String?) {
        guard let fileName, !fileName.isEmpty else { return }
        let url = fileURL(forFileName: fileName)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func clear(for reminderID: UUID, fileName: String?) {
        clear(fileName: fileName)
        // 兼容仅按 reminderID 命名的旧文件
        let fallback = "bg_\(reminderID.uuidString.lowercased()).jpg"
        if fileName != fallback {
            clear(fileName: fallback)
        }
    }

    private static func backgroundsDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("AlarmBackgrounds", isDirectory: true)
    }

    private static func downsizedImage(_ image: UIImage) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let longest = max(size.width, size.height)
        guard longest > maxPixelSize else { return image }

        let scale = maxPixelSize / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
