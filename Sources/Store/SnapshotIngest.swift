import Foundation
import Photos
import UIKit

/// 相册自动采集：扫描专属相册里快捷指令截的电池页，
/// OCR 出各 App 占比，成功后立刻删除原图，让相册保持干净。
///
/// 设计约束：
/// - 全部在设备本地完成，不联网。
/// - 识别失败的图不删除，留在相册里让用户自己判断，避免误删。
/// - 失败的图用 localIdentifier 记账，下次不会重复识别。
enum SnapshotIngest {

    static let albumTitle = "HeatCheck"
    private static let skipKey = "hotcheck.ocr.skipped"

    // MARK: - 主入口

    /// 扫描并尝试生成一条快照。没有新图、没有权限、识别失败都返回 nil。
    static func scanAndIngest() async -> BatterySnapshot? {
        let status = await requestAuth()
        guard status == .authorized || status == .limited else { return nil }

        guard let album = findAlbum() else { return nil }
        guard let asset = newestUnprocessedAsset(in: album) else { return nil }
        guard let data = await fetchData(asset), let image = UIImage(data: data) else {
            markSkipped(asset)
            return nil
        }

        let items = await BatteryOCR.recognize(image: image)
        guard !items.isEmpty else {
            markSkipped(asset)
            return nil
        }

        let snapshot = BatterySnapshot(
            takenAt: asset.creationDate ?? Date(),
            items: items,
            source: "shortcut"
        )

        // 解析成功才删除原图
        try? await removeAsset(asset)
        return snapshot
    }

    // MARK: - 系统截图通道（零配置）

    /// 扫描系统「截图」相簿里近 6 小时的新截图。
    /// 能识别出至少 3 个「App 名 + 百分比」才判定为电池页；原图保留不删。
    static func scanScreenshots() async -> BatterySnapshot? {
        let status = await requestAuth()
        guard status == .authorized || status == .limited else { return nil }

        let collections = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum,
            subtype: .smartAlbumScreenshots,
            options: nil
        )
        guard let album = collections.firstObject else { return nil }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 30

        let assets = PHAsset.fetchAssets(in: album, options: options)
        let skipped = skippedIdentifiers()
        let cutoff = Date().addingTimeInterval(-6 * 3600)

        var target: PHAsset?
        assets.enumerateObjects { asset, _, stop in
            guard let created = asset.creationDate, created >= cutoff else { return }
            guard !skipped.contains(asset.localIdentifier) else { return }
            target = asset
            stop.pointee = true
        }
        guard let asset = target else { return nil }

        guard let data = await fetchData(asset), let image = UIImage(data: data) else {
            markSkipped(asset)
            return nil
        }

        let items = await BatteryOCR.recognize(image: image)
        // 普通截图很难同时出现 3 个以上「App 名 + 百分比」，用这个兜住误判
        guard items.count >= 3 else {
            markSkipped(asset)
            return nil
        }

        return BatterySnapshot(
            takenAt: asset.creationDate ?? Date(),
            items: items,
            source: "screenshot"
        )
    }

    // MARK: - 权限

    private static func requestAuth() async -> PHAuthorizationStatus {
        await withCheckedContinuation { cont in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                cont.resume(returning: status)
            }
        }
    }

    // MARK: - 相册

    /// 查找名为 HeatCheck 的相册
    static func findAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localizedTitle == %@", albumTitle)
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumRegular,
            options: options
        )
        return collections.firstObject
    }

    /// 相册不存在时由 App 主动创建，省掉用户一步
    @discardableResult
    static func ensureAlbum() async -> PHAssetCollection? {
        if let existing = findAlbum() { return existing }

        var placeholder: PHObjectPlaceholder?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCollectionChangeRequest
                    .creationRequestForAssetCollection(withTitle: albumTitle)
                placeholder = request.placeholderForCreatedAssetCollection
            }
        } catch {
            return nil
        }

        guard let placeholder else { return nil }
        let result = PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [placeholder.localIdentifier],
            options: nil
        )
        return result.firstObject
    }

    /// 相册里最新一张、尚未被跳过的图
    private static func newestUnprocessedAsset(in album: PHAssetCollection) -> PHAsset? {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 12

        let assets = PHAsset.fetchAssets(in: album, options: options)
        let skipped = skippedIdentifiers()

        var result: PHAsset?
        assets.enumerateObjects { asset, _, stop in
            if !skipped.contains(asset.localIdentifier) {
                result = asset
                stop.pointee = true
            }
        }
        return result
    }

    // MARK: - 读取

    private static func fetchData(_ asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = true
                options.deliveryMode = .highQualityFormat
                options.version = .current
                options.isSynchronous = true

                var payload: Data?
                PHImageManager.default()
                    .requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                        payload = data
                    }
                cont.resume(returning: payload)
            }
        }
    }

    // MARK: - 删除

    private static func removeAsset(_ asset: PHAsset) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
    }

    // MARK: - 失败记账

    private static func skippedIdentifiers() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: skipKey) ?? [])
    }

    private static func markSkipped(_ asset: PHAsset) {
        var list = UserDefaults.standard.stringArray(forKey: skipKey) ?? []
        guard !list.contains(asset.localIdentifier) else { return }
        list.append(asset.localIdentifier)
        // 只留最近 40 条，避免无限增长
        if list.count > 40 { list = Array(list.suffix(40)) }
        UserDefaults.standard.set(list, forKey: skipKey)
    }

    /// 用户在设置里换过相册权限时，清掉跳过记录重新扫一遍
    static func resetSkipped() {
        UserDefaults.standard.removeObject(forKey: skipKey)
    }
}
