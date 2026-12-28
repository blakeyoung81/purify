import AppKit
import Foundation
import Photos

/// Reads the Photos app's library through Apple's own interface, and only after you allow it.
public enum PhotosLibrary {
    public static let scheme = "photos-library:"

    public static func requestAccess() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    public static func find(cancel: CancelFlag = CancelFlag(), progress: ((Double) -> Void)? = nil) -> [PhotoSet] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: .image, options: o).enumerateObjects { a, _, _ in if a.creationDate != nil { assets.append(a) } }
        // Only shots with a neighbour close in time can be part of a set.
        let near = assets.indices.filter { i in
            let t = assets[i].creationDate!
            return (i > 0 && t.timeIntervalSince(assets[i - 1].creationDate!) <= 120) || (i + 1 < assets.count && assets[i + 1].creationDate!.timeIntervalSince(t) <= 120)
        }.map { assets[$0] }
        var looks: [SimilarPhotos.Look] = []
        for (n, a) in near.enumerated() {
            if cancel.isCancelled { return [] }
            if n % 25 == 0 { progress?(Double(n) / Double(near.count)) }
            autoreleasepool {
                guard let image = thumbnail(a, side: 128), let bits = SimilarPhotos.fingerprint(image) else { return }
                let size = PHAssetResource.assetResources(for: a).first.flatMap { $0.value(forKey: "fileSize") as? Int64 } ?? 0
                looks.append(.init(bits: bits, aspect: Double(a.pixelWidth) / Double(max(1, a.pixelHeight)),
                                   shot: .init(path: scheme + a.localIdentifier, bytes: size, width: a.pixelWidth, height: a.pixelHeight, taken: a.creationDate!, bits: [bits.0, bits.1, bits.2, bits.3])))
            }
        }
        return SimilarPhotos.group(looks)
    }

    public static func thumbnail(path: String, side: CGFloat) -> CGImage? {
        PHAsset.fetchAssets(withLocalIdentifiers: [String(path.dropFirst(scheme.count))], options: nil).firstObject.flatMap { thumbnail($0, side: side) }
    }
    static func thumbnail(_ a: PHAsset, side: CGFloat) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true; o.isNetworkAccessAllowed = false; o.deliveryMode = .highQualityFormat; o.resizeMode = .fast
        var out: CGImage?
        PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: o) { i, _ in
            out = i?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return out
    }

    /// Photos shows its own confirmation, then keeps the photos in Recently Deleted for 30 days.
    public static func delete(_ paths: [String]) async throws {
        let ids = paths.map { String($0.dropFirst(scheme.count)) }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
        }
    }
}
