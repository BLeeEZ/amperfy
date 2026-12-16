//
//  EmbeddedArtworkExtractor.swift
//  AmperfyKit
//
//  Created by Maximilian Bauer on 25.11.21.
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

@preconcurrency import ID3TagEditor
import ImageIO

final class EmbeddedArtworkExtractor: Sendable {
  private let id3TagEditor = ID3TagEditor()
  private let fileManager = CacheFileManager.shared

  func extractEmbeddedArtwork(
    playableInfo: AbstractPlayableInfo,
    storage: AsyncCoreDataAccessWrapper
  ) async throws {
    let absFilePath: URL? = try await storage.performAndGet { asyncCompanion in
      let playable = AbstractPlayable(
        managedObject: asyncCompanion.context
          .object(with: playableInfo.objectID) as! AbstractPlayableMO
      )
      guard let relFilePath = playable.relFilePath else { return nil }
      return self.fileManager.getAbsoluteAmperfyPath(relFilePath: relFilePath)
    }
    guard let absFilePath else { return }

    guard let id3Tag = try? id3TagEditor.read(from: absFilePath.path) else { return }
    let tagContentReader = ID3TagContentReader(id3Tag: id3Tag)
    let artworks = tagContentReader.attachedPictures()

    // if there is a valid frontCover artwork take this as embedded artwork
    let frontCoverData = artworks.lazy
      .filter { $0.type == .frontCover && self.isValidImageData($0.picture) }
      .first?.picture
    // take the first valid other available artwork
    let artworkData = frontCoverData
      ?? artworks.lazy.map(\.picture).first(where: { self.isValidImageData($0) })
    guard let artworkData else { return }

    try await storage.perform { asyncCompanion in
      let playable = AbstractPlayable(
        managedObject: asyncCompanion.context
          .object(with: playableInfo.objectID) as! AbstractPlayableMO
      )
      self.saveEmbeddedImageInLibrary(
        library: asyncCompanion.library,
        playable: playable,
        embeddedImageData: artworkData
      )
    }
  }

  private func isValidImageData(_ data: Data) -> Bool {
    guard !data.isEmpty,
          let imageSource = CGImageSourceCreateWithData(data as CFData, nil)
    else { return false }
    return CGImageSourceGetCount(imageSource) > 0
  }

  private func saveEmbeddedImageInLibrary(
    library: LibraryStorage,
    playable: AbstractPlayable,
    embeddedImageData: Data
  ) {
    guard let account = playable.account else { return }
    let embeddedArtwork = library.createEmbeddedArtwork(account: account)
    embeddedArtwork.owner = playable

    // Keep the .png cache path for compatibility: remote artwork downloads store
    // original encoded bytes under .png too and image loading sniffs the data format.
    guard let relFilePath = fileManager.createRelPath(for: embeddedArtwork),
          let absFilePath = fileManager.getAbsoluteAmperfyPath(relFilePath: relFilePath)
    else { return }

    do {
      try fileManager.writeDataExcludedFromBackup(
        data: embeddedImageData,
        to: absFilePath,
        accountInfo: account.info
      )
      embeddedArtwork.relFilePath = relFilePath
    } catch {
      embeddedArtwork.relFilePath = nil
    }
    library.saveContext()
  }
}
