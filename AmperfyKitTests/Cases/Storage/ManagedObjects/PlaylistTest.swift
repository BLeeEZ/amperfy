//
//  PlaylistTest.swift
//  AmperfyKitTests
//
//  Created by Maximilian Bauer on 30.12.19.
//  Copyright (c) 2019 Maximilian Bauer. All rights reserved.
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

@testable import AmperfyKit
import CoreData
import XCTest

// MARK: - PlaylistTest

@MainActor
class PlaylistTest: XCTestCase {
  var cdHelper: CoreDataHelper!
  var library: LibraryStorage!
  var account: Account!
  var testPlaylist: Playlist!
  var defaultPlaylist: Playlist!
  var playlistThreeCached: Playlist!
  var playlistNoCached: Playlist!

  override func setUp() async throws {
    cdHelper = CoreDataHelper()
    library = cdHelper.createSeededStorage()
    account = library.getAccount(info: TestAccountInfo.create1())
    guard let playlist = library.getPlaylist(for: account, id: cdHelper.seeder.playlists[0].id)
    else { XCTFail(); return }
    defaultPlaylist = playlist
    guard let playlistCached = library.getPlaylist(
      for: account,
      id: cdHelper.seeder.playlists[1].id
    )
    else { XCTFail(); return }
    playlistThreeCached = playlistCached
    guard let playlistZeroCached = library.getPlaylist(
      for: account,
      id: cdHelper.seeder.playlists[2].id
    )
    else { XCTFail(); return }
    playlistNoCached = playlistZeroCached
    testPlaylist = library.createPlaylist(account: account)
    resetTestPlaylist()
  }

  override func tearDown() {}

  func resetTestPlaylist() {
    testPlaylist.removeAllItems()
    for i in 0 ... 4 {
      guard let song = library.getSong(for: account, id: cdHelper.seeder.songs[i].id)
      else { XCTFail(); return }
      testPlaylist.append(playable: song)
    }
  }

  func checkTestPlaylistNoChange() {
    for i in 0 ... 4 {
      checkPlaylistIndexEqualSeedIndex(playlistIndex: i, seedIndex: i)
    }
  }

  func checkPlaylistIndexEqualSeedIndex(playlistIndex: Int, seedIndex: Int) {
    guard let song = library.getSong(for: account, id: cdHelper.seeder.songs[seedIndex].id)
    else { XCTFail(); return }
    XCTAssertEqual(testPlaylist.playables[playlistIndex].id, song.id)
  }

  func testCreation() {
    let playlist = library.createPlaylist(account: account)
    XCTAssertEqual(playlist.account?.serverHash, TestAccountInfo.test1ServerHash)
    XCTAssertEqual(playlist.account?.userHash, TestAccountInfo.test1UserHash)
    XCTAssertEqual(playlist.items.count, 0)
    XCTAssertEqual(playlist.id, "")
    XCTAssertEqual(playlist.lastPlayableIndex, 0)
    XCTAssertFalse(playlist.playables.hasCachedItems)

    let name = "Test 234"
    playlist.name = name
    XCTAssertEqual(playlist.name, name)

    let id = "12345"
    playlist.id = id
    XCTAssertEqual(playlist.id, id)
  }

  func testFetch() {
    let playlist = library.createPlaylist(account: account)
    XCTAssertEqual(playlist.account?.serverHash, TestAccountInfo.test1ServerHash)
    XCTAssertEqual(playlist.account?.userHash, TestAccountInfo.test1UserHash)
    let id = "12345"
    let name = "Test 234"
    let testAccount = library.getAccount(info: TestAccountInfo.create2())
    playlist.account = testAccount
    playlist.name = name
    playlist.id = id
    guard let playlistFetched = library.getPlaylist(for: testAccount, id: id)
    else { XCTFail(); return }
    XCTAssertEqual(playlistFetched.name, name)
    XCTAssertEqual(playlistFetched.id, id)
    XCTAssertEqual(playlistFetched.account?.serverHash, TestAccountInfo.test2ServerHash)
    XCTAssertEqual(playlistFetched.account?.userHash, TestAccountInfo.test2UserHash)
  }

  func testSongAppend() {
    let playlist = library.createPlaylist(account: account)
    XCTAssertEqual(playlist.items.count, 0)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    playlist.append(playable: song1)
    XCTAssertEqual(playlist.items.count, 1)
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    playlist.append(playable: song2)
    XCTAssertEqual(playlist.items.count, 2)
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    playlist.append(playable: song3)
    XCTAssertEqual(playlist.items.count, 3)

    for (index, entry) in playlist.items.enumerated() {
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsertInvalidIndexes() {
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    resetTestPlaylist()
    testPlaylist.insert(playables: [song1, song2], index: -1)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [song1, song2], index: -5)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [], index: -1)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [], index: -5)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [song1, song2], index: 6)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [], index: 6)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [song1, song2], index: 100)
    checkTestPlaylistNoChange()
    testPlaylist.insert(playables: [], index: 100)
    checkTestPlaylistNoChange()
  }

  func testSongInsert() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    guard let song4 = library.getSong(for: account, id: cdHelper.seeder.songs[3].id)
    else { XCTFail(); return }
    guard let song5 = library.getSong(for: account, id: cdHelper.seeder.songs[4].id)
    else { XCTFail(); return }
    XCTAssertEqual(playlist.items.count, 0)
    playlist.insert(playables: [song5])
    XCTAssertEqual(playlist.items.count, 1)
    playlist.insert(playables: [song4])
    XCTAssertEqual(playlist.items.count, 2)
    playlist.insert(playables: [song1, song2, song3])
    XCTAssertEqual(playlist.items.count, 5)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsert1() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    guard let song4 = library.getSong(for: account, id: cdHelper.seeder.songs[3].id)
    else { XCTFail(); return }
    guard let song5 = library.getSong(for: account, id: cdHelper.seeder.songs[4].id)
    else { XCTFail(); return }
    XCTAssertEqual(playlist.items.count, 0)
    playlist.insert(playables: [song5], index: 0)
    playlist.insert(playables: [song4], index: 0)
    XCTAssertEqual(playlist.items.count, 2)
    playlist.insert(playables: [song1, song2, song3], index: 0)
    XCTAssertEqual(playlist.items.count, 5)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsertCustomIndex() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    guard let song4 = library.getSong(for: account, id: cdHelper.seeder.songs[3].id)
    else { XCTFail(); return }
    guard let song5 = library.getSong(for: account, id: cdHelper.seeder.songs[4].id)
    else { XCTFail(); return }
    playlist.insert(playables: [song5], index: 0)
    playlist.insert(playables: [song4], index: 0)
    playlist.insert(playables: [song2], index: 0)
    playlist.insert(playables: [song1], index: 0)
    playlist.insert(playables: [song3], index: 2)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsertCustomIndex2() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    guard let song4 = library.getSong(for: account, id: cdHelper.seeder.songs[3].id)
    else { XCTFail(); return }
    guard let song5 = library.getSong(for: account, id: cdHelper.seeder.songs[4].id)
    else { XCTFail(); return }
    playlist.insert(playables: [song4], index: 0)
    playlist.insert(playables: [song3], index: 0)
    playlist.insert(playables: [song2], index: 0)
    playlist.insert(playables: [song1], index: 0)
    playlist.insert(playables: [song5], index: 4)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsertCustomIndex3() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    playlist.insert(playables: [song1], index: 0)
    playlist.insert(playables: [song2], index: 1)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsertCustomIndex4() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    guard let song4 = library.getSong(for: account, id: cdHelper.seeder.songs[3].id)
    else { XCTFail(); return }
    guard let song5 = library.getSong(for: account, id: cdHelper.seeder.songs[4].id)
    else { XCTFail(); return }
    playlist.insert(playables: [song5], index: 0)
    playlist.insert(playables: [song1], index: 0)

    playlist.insert(playables: [song2, song3, song4], index: 1)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testSongInsertEmpty() {
    let playlist = library.createPlaylist(account: account)
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[0].id)
    else { XCTFail(); return }
    guard let song2 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let song3 = library.getSong(for: account, id: cdHelper.seeder.songs[2].id)
    else { XCTFail(); return }
    XCTAssertEqual(playlist.items.count, 0)
    playlist.insert(playables: [])
    XCTAssertEqual(playlist.items.count, 0)
    playlist.insert(playables: [song1, song2, song3])
    XCTAssertEqual(playlist.items.count, 3)
    playlist.insert(playables: [])
    XCTAssertEqual(playlist.items.count, 3)

    for (index, entry) in playlist.items.enumerated() {
      if index > 0 {
        XCTAssert(playlist.items[index - 1].order < entry.order)
      }
      XCTAssertEqual(entry.playable.id, cdHelper.seeder.songs[index].id)
      XCTAssertEqual(entry.account?.serverHash, TestAccountInfo.test1ServerHash)
      XCTAssertEqual(entry.account?.userHash, TestAccountInfo.test1UserHash)
    }
  }

  func testDefaultPlaylist() {
    XCTAssertTrue(defaultPlaylist.playables.hasCachedItems)
    XCTAssertEqual(defaultPlaylist.playables.count, 5)
    XCTAssertEqual(defaultPlaylist.items.count, 5)
    XCTAssertEqual(defaultPlaylist.lastPlayableIndex, 4)
    XCTAssertEqual(defaultPlaylist.playables[0].id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[0].order, Int(PlaylistItemMO.orderDistance) * 1)
    XCTAssertEqual(defaultPlaylist.items[0].account?.serverHash, TestAccountInfo.test1ServerHash)
    XCTAssertEqual(defaultPlaylist.items[0].account?.userHash, TestAccountInfo.test1UserHash)
    XCTAssertEqual(defaultPlaylist.playables[1].id, cdHelper.seeder.songs[1].id)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[1].id)
    XCTAssertEqual(defaultPlaylist.items[1].order, Int(PlaylistItemMO.orderDistance) * 2)
    XCTAssertEqual(defaultPlaylist.playables[2].id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[2].playable.id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[2].order, Int(PlaylistItemMO.orderDistance) * 3)
    XCTAssertEqual(defaultPlaylist.playables[3].id, cdHelper.seeder.songs[4].id)
    XCTAssertEqual(defaultPlaylist.items[3].playable.id, cdHelper.seeder.songs[4].id)
    XCTAssertEqual(defaultPlaylist.items[3].order, Int(PlaylistItemMO.orderDistance) * 4)
    XCTAssertEqual(defaultPlaylist.playables[4].id, cdHelper.seeder.songs[3].id)
    XCTAssertEqual(defaultPlaylist.items[4].playable.id, cdHelper.seeder.songs[3].id)
    XCTAssertEqual(defaultPlaylist.items[4].order, Int(PlaylistItemMO.orderDistance) * 5)
    XCTAssertEqual(defaultPlaylist.items[4].account?.serverHash, TestAccountInfo.test1ServerHash)
    XCTAssertEqual(defaultPlaylist.items[4].account?.userHash, TestAccountInfo.test1UserHash)
  }

  func testReorderLastToFirst() {
    defaultPlaylist.movePlaylistItem(fromIndex: 2, to: 0)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[2].playable.id, cdHelper.seeder.songs[1].id)
  }

  func testReorderSecondToLast() {
    defaultPlaylist.movePlaylistItem(fromIndex: 1, to: 2)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[2].playable.id, cdHelper.seeder.songs[1].id)
  }

  func testReorderNoChange() {
    defaultPlaylist.movePlaylistItem(fromIndex: 1, to: 1)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[1].id)
    XCTAssertEqual(defaultPlaylist.items[2].playable.id, cdHelper.seeder.songs[2].id)
  }

  func testEntryRemoval() {
    defaultPlaylist.remove(at: 1)
    XCTAssertEqual(defaultPlaylist.items.count, cdHelper.seeder.playlists[0].songIds.count - 1)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[0].order, Int(PlaylistItemMO.orderDistance) * 1)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[1].order, Int(PlaylistItemMO.orderDistance) * 3)
  }

  func testRemoveFirstOccurrenceOfSong_Success() {
    guard let song1 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    defaultPlaylist.append(playable: song1)
    defaultPlaylist.remove(firstOccurrenceOfPlayable: song1)
    XCTAssertEqual(defaultPlaylist.items.count, cdHelper.seeder.playlists[0].songIds.count)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[0].order, Int(PlaylistItemMO.orderDistance) * 1)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[1].order, Int(PlaylistItemMO.orderDistance) * 3)
    XCTAssertEqual(defaultPlaylist.items[4].playable.id, song1.id)

    defaultPlaylist.remove(firstOccurrenceOfPlayable: song1)
    XCTAssertEqual(defaultPlaylist.items.count, cdHelper.seeder.playlists[0].songIds.count - 1)
    XCTAssertEqual(defaultPlaylist.items[0].playable.id, cdHelper.seeder.songs[0].id)
    XCTAssertEqual(defaultPlaylist.items[0].order, Int(PlaylistItemMO.orderDistance) * 1)
    XCTAssertEqual(defaultPlaylist.items[1].playable.id, cdHelper.seeder.songs[2].id)
    XCTAssertEqual(defaultPlaylist.items[1].order, Int(PlaylistItemMO.orderDistance) * 3)
    XCTAssertEqual(defaultPlaylist.items[3].playable.id, cdHelper.seeder.songs[3].id)
    XCTAssertEqual(defaultPlaylist.items[3].order, Int(PlaylistItemMO.orderDistance) * 5)
  }

  func testRemoveFirstOccurrenceOfSong_NoChange() {
    guard let song6 = library.getSong(for: account, id: cdHelper.seeder.songs[6].id)
    else { XCTFail(); return }
    defaultPlaylist.remove(firstOccurrenceOfPlayable: song6)
    testDefaultPlaylist()
  }

  func testRemovalAll() {
    defaultPlaylist.removeAllItems()
    XCTAssertEqual(defaultPlaylist.items.count, 0)
  }

  func testGetFirstIndex() {
    guard let song0 = library.getSong(for: account, id: cdHelper.seeder.songs[1].id)
    else { XCTFail(); return }
    guard let foundSongIndex0 = defaultPlaylist.getFirstIndex(playable: song0)
    else { XCTFail(); return }
    XCTAssertEqual(foundSongIndex0, 1)
    XCTAssertEqual(defaultPlaylist.items[foundSongIndex0].playable.id, song0.id)
    defaultPlaylist.append(playable: song0)
    guard let foundSongIndex1 = defaultPlaylist.getFirstIndex(playable: song0)
    else { XCTFail(); return }
    XCTAssertEqual(foundSongIndex1, 1)
    XCTAssertEqual(defaultPlaylist.items[foundSongIndex1].playable.id, song0.id)
    defaultPlaylist.remove(firstOccurrenceOfPlayable: song0)
    guard let foundSongIndex2 = defaultPlaylist.getFirstIndex(playable: song0)
    else { XCTFail(); return }
    XCTAssertEqual(foundSongIndex2, 4)
    XCTAssertEqual(defaultPlaylist.items[foundSongIndex2].playable.id, song0.id)
    defaultPlaylist.remove(firstOccurrenceOfPlayable: song0)
    XCTAssertEqual(defaultPlaylist.getFirstIndex(playable: song0), nil)
  }

  func testhasCachedSongs() {
    XCTAssertFalse(playlistNoCached.playables.hasCachedItems)
    XCTAssertTrue(defaultPlaylist.playables.hasCachedItems)
    XCTAssertTrue(playlistThreeCached.playables.hasCachedItems)
  }

  func testIndexedLookupTracksMutationsAndPersistentOrder() throws {
    let songs = try (0 ..< 3).map { index in
      try XCTUnwrap(library.getSong(for: account, id: cdHelper.seeder.songs[index].id))
    }
    let playlist = library.createPlaylist(account: account)
    XCTAssertNil(playlist.getPlayable(at: 0))
    XCTAssertTrue(playlist.getPlayables(from: 0).isEmpty)
    playlist.shuffle()
    XCTAssertEqual(playlist.items.count, 0)
    playlist.append(playables: [songs[0], songs[1], songs[0], songs[2]])
    XCTAssertNil(playlist.getPlayable(at: -1))
    XCTAssertNil(playlist.getPlayable(at: 4))
    XCTAssertEqual(playlist.getPlayable(at: 2)?.id, songs[0].id)

    playlist.movePlaylistItem(fromIndex: 3, to: 0)
    playlist.insert(playables: [songs[1]], index: 2)
    playlist.remove(at: 3)
    let expectedIDs = [songs[2].id, songs[0].id, songs[1].id, songs[0].id]
    XCTAssertEqual(playlist.getPlayables(from: 0).map { $0.id }, expectedIDs)
    XCTAssertEqual(
      playlist.getPlayables(from: 1, to: 2).map { $0.id },
      Array(expectedIDs[1 ... 2])
    )
    XCTAssertTrue(playlist.getPlayables(from: -1).isEmpty)
    XCTAssertTrue(playlist.getPlayables(from: 3, to: 2).isEmpty)
    XCTAssertTrue(playlist.getPlayables(from: 0, to: 4).isEmpty)

    let objectID = playlist.managedObject.objectID
    let context = cdHelper.persistentContainer.viewContext
    context.reset()
    let reloaded = Playlist(
      library: library,
      managedObject: try XCTUnwrap(context.existingObject(with: objectID) as? PlaylistMO)
    )
    for (index, expectedID) in expectedIDs.enumerated() {
      XCTAssertEqual(reloaded.getPlayable(at: index)?.id, expectedID)
    }
    XCTAssertEqual(reloaded.getPlayables(from: 0).map { $0.id }, expectedIDs)
  }

  func testRepeatedShufflePreservesDuplicateEntriesWithoutCreatingRows() throws {
    let songs = try (0 ..< 3).map { index in
      try XCTUnwrap(library.getSong(for: account, id: cdHelper.seeder.songs[index].id))
    }
    songs[0].artwork = library.createArtwork(account: account)
    let playables = (0 ..< 700).map { songs[$0 % songs.count] }
    let playlist = library.createPlaylist(account: account)
    playlist.append(playables: playables)
    let expectedSongIDs = playables.map { $0.id }.sorted()
    let entryIDs = Set(playlist.items.map { $0.objectID })
    let artworkIDs = playlist.artworkItems.map { $0.objectID }
    XCTAssertFalse(artworkIDs.isEmpty)
    let rowCount = library.getAllPlaylistItems().count
    let originalDuration = playlist.duration

    let context = cdHelper.persistentContainer.viewContext
    let fetchRequest = PlaylistItemMO.playlistOrderSortedFetchRequest
    fetchRequest.predicate = NSPredicate(format: "playlist == %@", playlist.managedObject)
    let results = NSFetchedResultsController(
      fetchRequest: fetchRequest,
      managedObjectContext: context,
      sectionNameKeyPath: nil,
      cacheName: nil
    )
    let changes = PlaylistChangeRecorder()
    results.delegate = changes
    try results.performFetch()

    for _ in 0 ..< 3 {
      let previousOrder = playlist.items.map { $0.objectID }
      changes.didChange = false
      playlist.shuffle()
      context.processPendingChanges()
      XCTAssertEqual(playlist.getPlayables(from: 0).map { $0.id }.sorted(), expectedSongIDs)
      XCTAssertEqual(Set(playlist.items.map { $0.objectID }), entryIDs)
      XCTAssertEqual(library.getAllPlaylistItems().count, rowCount)
      XCTAssertEqual(playlist.songCount, 700)
      XCTAssertEqual(playlist.duration, originalDuration)
      let items = playlist.items
      XCTAssertEqual(
        library.getPlaylistItems(playlist: playlist).map { $0.objectID },
        items.map { $0.objectID }
      )
      XCTAssertEqual(results.fetchedObjects?.map { $0.objectID }, items.map { $0.objectID })
      if previousOrder != items.map({ $0.objectID }) {
        XCTAssertTrue(changes.didChange)
      }
      for (index, item) in items.enumerated() {
        XCTAssertEqual(item.order, (index + 1) * Int(PlaylistItemMO.orderDistance))
        XCTAssertEqual(item.managedObject.playlist, playlist.managedObject)
      }
      XCTAssertEqual(playlist.artworkItems.map { $0.objectID }, artworkIDs)
    }

    let beforeEdits = playlist.items.map { $0.objectID }
    playlist.insert(playables: [songs[1]], index: 0)
    XCTAssertEqual(playlist.getPlayable(at: 0)?.id, songs[1].id)
    playlist.remove(at: 0)
    XCTAssertEqual(playlist.items.map { $0.objectID }, beforeEdits)
    playlist.movePlaylistItem(fromIndex: 699, to: 0)
    XCTAssertEqual(
      playlist.items.map { $0.objectID },
      [beforeEdits[699]] + Array(beforeEdits[0 ..< 699])
    )

    let orderedIDs = playlist.items.map { $0.objectID }
    let objectID = playlist.managedObject.objectID
    results.delegate = nil
    context.reset()
    let reloaded = Playlist(
      library: library,
      managedObject: try XCTUnwrap(context.existingObject(with: objectID) as? PlaylistMO)
    )
    XCTAssertEqual(reloaded.items.map { $0.objectID }, orderedIDs)
    XCTAssertEqual(reloaded.getPlayables(from: 0).map { $0.id }.sorted(), expectedSongIDs)
    XCTAssertEqual(library.getAllPlaylistItems().count, rowCount)
  }

  func testMovePlaylistSong_InvalidValues() {
    resetTestPlaylist()

    testPlaylist.movePlaylistItem(fromIndex: 0, to: 5)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 0, to: 20)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 5, to: 0)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 20, to: 0)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: -1, to: 2)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: -9, to: 1)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 1, to: -1)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 1, to: -20)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 1, to: 1)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 4, to: 4)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: -5, to: 30)
    checkTestPlaylistNoChange()
    testPlaylist.movePlaylistItem(fromIndex: 30, to: -9)
    checkTestPlaylistNoChange()
  }

  func testMovePlaylistSong() {
    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 1, to: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 1)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 2, to: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 4)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 2, to: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 2)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 0, to: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 4)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 4, to: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 3)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 4, to: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 3)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 3, to: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 4)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 4, to: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 3)
  }

  func checkTestPlaylistOrdersStrictlyIncreasing() {
    for index in 1 ..< testPlaylist.items.count {
      XCTAssertLessThan(testPlaylist.items[index - 1].order, testPlaylist.items[index].order)
    }
  }

  /// The persisted `order` decides the position after a reload. Moving an item towards the end
  /// must therefore keep the orders consistent with the item array.
  func testMovePlaylistSong_OrderMatchesIndexAfterMovingDown() {
    for (from, to) in [(0, 1), (0, 2), (1, 3), (2, 3), (1, 4), (0, 4)] {
      resetTestPlaylist()
      let movedId = testPlaylist.playables[from].id
      testPlaylist.movePlaylistItem(fromIndex: from, to: to)
      XCTAssertEqual(testPlaylist.playables[to].id, movedId)
      checkTestPlaylistOrdersStrictlyIncreasing()
    }
  }

  func testMovePlaylistSong_OrderMatchesIndexAfterMovingUp() {
    for (from, to) in [(1, 0), (2, 0), (3, 1), (3, 2), (4, 1), (4, 0)] {
      resetTestPlaylist()
      let movedId = testPlaylist.playables[from].id
      testPlaylist.movePlaylistItem(fromIndex: from, to: to)
      XCTAssertEqual(testPlaylist.playables[to].id, movedId)
      checkTestPlaylistOrdersStrictlyIncreasing()
    }
  }

  func testMovePlaylistSongToStart() {
    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 1, to: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 4)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 2, to: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 4)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 4, to: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 3)
  }

  func testMovePlaylistSongToEnd() {
    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 0, to: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 2)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 0)

    resetTestPlaylist()
    testPlaylist.movePlaylistItem(fromIndex: 2, to: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 0, seedIndex: 0)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 1, seedIndex: 1)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 2, seedIndex: 3)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 3, seedIndex: 4)
    checkPlaylistIndexEqualSeedIndex(playlistIndex: 4, seedIndex: 2)
  }

  func testArtworkItemsAndOrdersTrackBatchMutations() throws {
    let songs = try (0 ..< 5).map { index in
      try XCTUnwrap(library.getSong(for: account, id: cdHelper.seeder.songs[index].id))
    }
    songs[1].artwork = library.createArtwork(account: account)
    songs[3].artwork = library.createArtwork(account: account)
    let playlist = library.createPlaylist(account: account)
    playlist.append(playables: [songs[0], songs[1], songs[2], songs[3], songs[4]])
    XCTAssertEqual(playlist.items.map { $0.order }, (1 ... 5).map {
      $0 * Int(PlaylistItemMO.orderDistance)
    })
    XCTAssertEqual(playlist.artworkItems.map { $0.playable.id }, [songs[1].id, songs[3].id])

    playlist.movePlaylistItem(fromIndex: 1, to: 4)
    XCTAssertEqual(playlist.playables.map { $0.id }, [
      songs[0].id, songs[2].id, songs[3].id, songs[4].id, songs[1].id,
    ])
    checkTestPlaylistOrdersStrictlyIncreasing(playlist)
    XCTAssertEqual(playlist.artworkItems.map { $0.playable.id }, [songs[3].id, songs[1].id])

    playlist.insert(playables: [songs[1]], index: 0)
    XCTAssertEqual(playlist.artworkItems.map { $0.playable.id }, [
      songs[1].id, songs[3].id, songs[1].id,
    ])
    XCTAssertEqual(playlist.items.first?.playable.id, songs[1].id)
    checkTestPlaylistOrdersStrictlyIncreasing(playlist)

    playlist.remove(at: 3)
    XCTAssertEqual(playlist.playables.map { $0.id }, [
      songs[1].id, songs[0].id, songs[2].id, songs[4].id, songs[1].id,
    ])
    XCTAssertEqual(playlist.artworkItems.map { $0.playable.id }, [songs[1].id, songs[1].id])
    playlist.remove(firstOccurrenceOfPlayable: songs[1])
    XCTAssertEqual(playlist.artworkItems.map { $0.playable.id }, [songs[1].id])
  }

  func testRemoveFirstBatch() throws {
    let songs = try (0 ..< 4).map { index in
      try XCTUnwrap(library.getSong(for: account, id: cdHelper.seeder.songs[index].id))
    }
    songs[0].artwork = library.createArtwork(account: account)
    songs[2].artwork = library.createArtwork(account: account)
    let playlist = library.createPlaylist(account: account)
    playlist.append(playables: [songs[0], songs[1], songs[0], songs[2], songs[3]])
    let originalDuration = playlist.duration
    let removedItems = playlist.items.prefix(3)
    let removedDuration = removedItems.reduce(0) { $0 + $1.playable.duration }
    let remainingIDs = [songs[2].id, songs[3].id]

    playlist.removeFirst(0)
    XCTAssertEqual(playlist.playables.map { $0.id }, [
      songs[0].id, songs[1].id, songs[0].id, songs[2].id, songs[3].id,
    ])
    playlist.removeFirst(3)
    XCTAssertEqual(playlist.playables.map { $0.id }, remainingIDs)
    XCTAssertEqual(
      playlist.items.map { $0.order },
      [4, 5].map { $0 * Int(PlaylistItemMO.orderDistance) }
    )
    XCTAssertEqual(playlist.duration, originalDuration - removedDuration)
    XCTAssertEqual(playlist.songCount, 2)
    XCTAssertEqual(library.getPlaylistItems(playlist: playlist).count, 2)
    XCTAssertEqual(playlist.artworkItems.map { $0.playable.id }, [songs[2].id])

    playlist.removeFirst(10)
    XCTAssertEqual(playlist.items.count, 0)
    XCTAssertEqual(playlist.duration, 0)
    XCTAssertEqual(playlist.songCount, 0)
    XCTAssertEqual(library.getPlaylistItems(playlist: playlist).count, 0)
    XCTAssertTrue(playlist.artworkItems.isEmpty)
  }

  private func checkTestPlaylistOrdersStrictlyIncreasing(_ playlist: Playlist) {
    for index in 1 ..< playlist.items.count {
      XCTAssertLessThan(playlist.items[index - 1].order, playlist.items[index].order)
    }
  }

  func testAppendedSongsReachTheItemListWithResolvableIDs() {
    let context = cdHelper.persistentContainer.viewContext
    let itemsController = PlaylistItemsFetchedResultsController(
      forPlaylist: testPlaylist,
      coreDataCompanion: CoreDataCompanion(context: context),
      isGroupedInAlphabeticSections: false
    )
    let snapshotRecorder = SnapshotRecorder()
    itemsController.delegate = snapshotRecorder
    itemsController.fetch()
    guard let song = library.getSong(for: account, id: cdHelper.seeder.songs[5].id)
    else { XCTFail(); return }
    testPlaylist.append(playables: [song])
    XCTAssertEqual(snapshotRecorder.itemIDs.count, 6)
    for itemID in snapshotRecorder.itemIDs {
      XCTAssertNotNil(try? context.existingObject(with: itemID))
    }
  }
}

// MARK: - SnapshotRecorder

@MainActor
private final class SnapshotRecorder: NSObject, @preconcurrency NSFetchedResultsControllerDelegate {
  var itemIDs = [NSManagedObjectID]()

  func controller(
    _ controller: NSFetchedResultsController<NSFetchRequestResult>,
    didChangeContentWith snapshot: NSDiffableDataSourceSnapshotReference
  ) {
    itemIDs = snapshot.itemIdentifiers.compactMap { $0 as? NSManagedObjectID }
  }
}

// MARK: - PlaylistChangeRecorder

@MainActor
private final class PlaylistChangeRecorder: NSObject,
  @preconcurrency NSFetchedResultsControllerDelegate {
  var didChange = false

  func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>) {
    didChange = true
  }
}
