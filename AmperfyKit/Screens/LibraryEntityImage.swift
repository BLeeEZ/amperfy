//
//  LibraryEntityImage.swift
//  AmperfyKit
//
//  Created by Maximilian Bauer on 10.06.21.
//  Copyright (c) 2021 Maximilian Bauer. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

import CoreData
import ImageIO
import UIKit

extension LibraryEntityImage {
  // Cache should not be used between different instances -> iOS and Carplay
  static public func getImageToDisplayImmediately(
    libraryEntity: AbstractLibraryEntity,
    themePreference: ThemePreference,
    artworkDisplayPreference: ArtworkDisplayPreference,
    useCache: Bool
  )
    -> UIImage {
    if let artworkImagePath = libraryEntity.imagePath(
      setting: artworkDisplayPreference
    ) {
      if useCache, let cachedImg = Self.cachedImage(forPath: artworkImagePath) {
        return cachedImg
      } else if let directlyLoadedImage = UIImage(named: artworkImagePath) {
        return directlyLoadedImage
      }
    }
    return UIImage.getGeneratedArtwork(
      theme: themePreference,
      artworkType: libraryEntity.getDefaultArtworkType()
    )
  }
}

// MARK: - LibraryEntityImage

@MainActor
public class LibraryEntityImage: RoundedImage {
  static private let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 80 * 1024 * 1024
    cache.countLimit = 400
    return cache
  }()

  static private var cacheKeysByPath = [String: [Int: String]]()
  static private var inFlightLoads = [String: Task<UIImage?, Never>]()

  static private let thumbnailPixelSizeBucket: CGFloat = 64
  static private let defaultThumbnailPixelSize: CGFloat = 512
  static private let minimumThumbnailPixelSize: CGFloat = 64

  private let appDelegate: AmperKit

  private var entity: AbstractLibraryEntity?
  private var backupArtworkType: ArtworkType?
  private var accountNotificationHandler: AccountNotificationHandler?
  private var currentImagePath: String?
  private var currentCacheKey: String?
  private var imageLoadTask: Task<(), Never>?

  required public init?(coder: NSCoder) {
    self.appDelegate = AmperKit.shared
    super.init(coder: coder)
    registerForDownloadNotifications()
  }

  override public init(frame: CGRect) {
    self.appDelegate = AmperKit.shared
    super.init(frame: .zero)
    registerForDownloadNotifications()
  }

  private func registerForDownloadNotifications() {
    accountNotificationHandler = AccountNotificationHandler(
      storage: appDelegate.storage,
      notificationHandler: appDelegate.notificationHandler
    )
    accountNotificationHandler?.registerCallbackForAllAccounts { [weak self] accountInfo in
      guard let self else { return }
      appDelegate.notificationHandler.register(
        self,
        selector: #selector(downloadFinishedSuccessful(notification:)),
        name: .downloadFinishedSuccess,
        object: appDelegate.getMeta(accountInfo).artworkDownloadManager
      )
      appDelegate.notificationHandler.register(
        self,
        selector: #selector(downloadFinishedSuccessful(notification:)),
        name: .downloadFinishedSuccess,
        object: appDelegate.getMeta(accountInfo).playableDownloadManager
      )
    }
  }

  public func display(entity: AbstractLibraryEntity) {
    self.entity = entity
    backupArtworkType = entity.getDefaultArtworkType()
    refresh()
  }

  public func displayAndUpdate(entity: AbstractLibraryEntity) {
    guard self.entity != entity else { return }

    display(entity: entity)
    if let artwork = entity.artwork,
       let accountInfo = entity.account?.info,
       !artwork.isCached {
      appDelegate.getMeta(accountInfo).artworkDownloadManager.download(object: artwork)
    }
  }

  internal func display(image: UIImage) {
    cancelCurrentImageLoad()
    self.image = image
    entity = nil
    currentImagePath = nil
    currentCacheKey = nil
  }

  public func display(artworkType: ArtworkType) {
    backupArtworkType = artworkType
    entity = nil
    refresh()
  }

  private var placeholderImage: UIImage {
    var theme = appDelegate.storage.settings.accounts.activeSetting.read.themePreference
    if let accountInfo = entity?.account?.info {
      theme = appDelegate.storage.settings.accounts.getSetting(accountInfo).read.themePreference
    }
    return UIImage.getGeneratedArtwork(
      theme: theme,
      artworkType: backupArtworkType ?? .song
    )
  }

  private var entityImagePathToDisplay: String? {
    var artworkDisplayPreference = appDelegate.storage.settings.accounts.activeSetting.read
      .artworkDisplayPreference
    if let accountInfo = entity?.account?.info {
      artworkDisplayPreference = appDelegate.storage.settings.accounts.getSetting(accountInfo).read
        .artworkDisplayPreference
    }
    return entity?.imagePath(
      setting: artworkDisplayPreference
    )
  }

  private func cancelCurrentImageLoad() {
    imageLoadTask?.cancel()
    imageLoadTask = nil
  }

  private func targetThumbnailPixelSize() -> Int {
    let scale = traitCollection.displayScale > 0
      ? traitCollection.displayScale
      : (window?.windowScene?.screen.scale ?? 2.0)
    let renderedMaxDimension = max(bounds.width, bounds.height) * scale
    let requestedPixelSize = renderedMaxDimension > 0
      ? renderedMaxDimension
      : Self.defaultThumbnailPixelSize
    let bucketSize = Self.thumbnailPixelSizeBucket
    let roundedPixelSize = ceil(requestedPixelSize / bucketSize) * bucketSize
    return max(Int(Self.minimumThumbnailPixelSize), Int(roundedPixelSize))
  }

  private func refresh() {
    cancelCurrentImageLoad()
    let imagePathToDisplay = entityImagePathToDisplay
    currentImagePath = imagePathToDisplay
    currentCacheKey = nil

    guard let imagePathToDisplay else {
      image = placeholderImage
      return
    }

    let pixelSize = targetThumbnailPixelSize()
    let cacheKey = Self.cacheKey(imagePath: imagePathToDisplay, pixelSize: pixelSize)
    currentCacheKey = cacheKey
    if let cachedImg = Self.cache.object(forKey: cacheKey as NSString) {
      image = cachedImg
      return
    }

    image = placeholderImage
    let loadTask = Self.sharedLoadTask(
      imagePath: imagePathToDisplay,
      pixelSize: pixelSize,
      cacheKey: cacheKey
    )
    imageLoadTask = Task { @MainActor [weak self] in
      guard !Task.isCancelled else { return }
      let loadedImage = await loadTask.value
      guard !Task.isCancelled, let self, let loadedImage else { return }
      guard currentImagePath == imagePathToDisplay,
            currentCacheKey == cacheKey
      else { return }
      image = loadedImage
    }
  }

  private static func cacheKey(imagePath: String, pixelSize: Int) -> String {
    "\(imagePath)|\(pixelSize)"
  }

  private static func cachedImage(forPath imagePath: String) -> UIImage? {
    guard let keys = cacheKeysByPath[imagePath] else { return nil }
    for pixelSize in keys.keys.sorted(by: >) {
      guard let cacheKey = keys[pixelSize] else { continue }
      if let cachedImg = cache.object(forKey: cacheKey as NSString) {
        return cachedImg
      }
    }
    cacheKeysByPath[imagePath] = nil
    return nil
  }

  private static func sharedLoadTask(
    imagePath: String,
    pixelSize: Int,
    cacheKey: String
  )
    -> Task<UIImage?, Never> {
    if let existingLoad = inFlightLoads[cacheKey] {
      return existingLoad
    }
    let loadTask = Task.detached(priority: .high) {
      let loadedImage = await Self.decodeImage(imagePath: imagePath, pixelSize: pixelSize)
      await MainActor.run {
        if let loadedImage {
          Self.storeCachedImage(
            loadedImage,
            cacheKey: cacheKey,
            imagePath: imagePath,
            pixelSize: pixelSize
          )
        }
        Self.inFlightLoads[cacheKey] = nil
      }
      return loadedImage
    }
    inFlightLoads[cacheKey] = loadTask
    return loadTask
  }

  @concurrent
  private static func decodeImage(
    imagePath: String,
    pixelSize: Int
  ) async
    -> UIImage? {
    guard !Task.isCancelled else { return nil }
    let fileURL = URL(fileURLWithPath: imagePath)
    if let thumbnailImage = downsampledImage(url: fileURL, pixelSize: pixelSize) {
      return thumbnailImage
    }
    // Fallback for images ImageIO cannot thumbnail (e.g. animated GIFs or unsupported formats).
    let loadedImage = UIImage(contentsOfFile: imagePath)
    let readyImage = await loadedImage?.byPreparingForDisplay()
    guard !Task.isCancelled else { return nil }
    return readyImage
  }

  private nonisolated static func downsampledImage(url: URL, pixelSize: Int) -> UIImage? {
    guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
          CGImageSourceGetCount(imageSource) > 0
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: pixelSize,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
      imageSource,
      0,
      options as CFDictionary
    ) else { return nil }
    return UIImage(cgImage: cgImage)
  }

  private static func storeCachedImage(
    _ image: UIImage,
    cacheKey: String,
    imagePath: String,
    pixelSize: Int
  ) {
    let cost: Int
    if let cgImage = image.cgImage {
      cost = cgImage.bytesPerRow * cgImage.height
    } else {
      let width = Int(image.size.width * image.scale)
      let height = Int(image.size.height * image.scale)
      cost = width * height * 4
    }
    cache.setObject(image, forKey: cacheKey as NSString, cost: cost)
    cacheKeysByPath[imagePath, default: [:]][pixelSize] = cacheKey
  }

  private static func removeCachedImages(forPath imagePath: String) {
    guard let keys = cacheKeysByPath.removeValue(forKey: imagePath) else { return }
    for cacheKey in keys.values {
      cache.removeObject(forKey: cacheKey as NSString)
    }
  }

  @objc
  private func downloadFinishedSuccessful(notification: Notification) {
    guard let downloadNotification = DownloadNotification.fromNotification(notification)
    else { return }
    Task { @MainActor [weak self] in
      guard let self, let entity = entity else { return }
      var accountInfo: AccountInfo?
      if let playable = entity as? AbstractPlayable,
         playable.uniqueID == downloadNotification.id {
        accountInfo = playable.account?.info
      }
      if let artwork = entity.artwork,
         artwork.uniqueID == downloadNotification.id {
        accountInfo = artwork.account?.info
      }
      guard let accountInfo, let imagePath = entity.imagePath(
        setting: appDelegate.storage.settings.accounts.getSetting(accountInfo).read
          .artworkDisplayPreference
      ),
        imagePath == entityImagePathToDisplay
      else { return }
      Self.removeCachedImages(forPath: imagePath)
      refresh()
    }
  }
}
