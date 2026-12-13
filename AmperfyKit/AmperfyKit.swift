//
//  AmperfyKit.swift
//  AmperfyKit
//
//  Created by Maximilian Bauer on 09.03.19.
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

import AudioStreaming
import Foundation
import MediaPlayer
import os.log

@MainActor
public class AmperKit {
  static let name = "Amperfy"
  static var version: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
  }

  static var buildNumber: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
  }

  nonisolated public static let newestElementsFetchCount = 50
  public static let shared = AmperKit()

  public lazy var log = {
    OSLog(subsystem: "Amperfy", category: "AppDelegate")
  }()

  public lazy var networkMonitor: NetworkMonitorFacade = {
    let monitor = NetworkMonitor(notificationHandler: notificationHandler)
    monitor.start()
    return monitor
  }()

  private var metaManager = [AccountInfo: MetaManager]()
  public func getMeta(_ accountInfo: AccountInfo) -> MetaManager {
    if let manager = metaManager[accountInfo] {
      return manager
    } else {
      let account = storage.main.library.getAccount(info: accountInfo)
      let newManager = MetaManager(
        storage: storage,
        account: account,
        networkMonitor: networkMonitor,
        performanceMonitor: threadPerformanceMonitor,
        eventLogger: eventLogger,
        notificationHandler: notificationHandler,
        localNotificationManager: localNotificationManager
      )
      metaManager[accountInfo] = newManager
      return newManager
    }
  }

  public var allActiveMetas: [AccountInfo: MetaManager] {
    metaManager
  }

  public func resetMeta(_ accountInfo: AccountInfo) {
    metaManager[accountInfo] = nil
  }

  public lazy var threadPerformanceMonitor: ThreadPerformanceMonitor = {
    ThreadPerformanceObserver.shared
  }()

  public lazy var coreDataManager = {
    CoreDataPersistentManager()
  }()

  public lazy var storage = {
    PersistentStorage(coreDataManager: coreDataManager)
  }()

  public var settings: AmperfySettings {
    storage.settings
  }

  public var asyncStorage: AsyncCoreDataAccessWrapper {
    storage.async
  }

  @MainActor
  public lazy var eventLogger = {
    EventLogger(storage: storage)
  }()

  public lazy var notificationHandler: EventNotificationHandler = {
    EventNotificationHandler()
  }()

  @MainActor
  public lazy var player: PlayerFacade = {
    createPlayer()
  }()

  // internal player helper classes that interact only via player callbacks
  private var playerDownloadPreparationHandler: PlayerDownloadPreparationHandler?
  private var playerAudioSessionHandler: AudioSessionHandler?
  private var playerNowPlayingInfoCenterHandler: NowPlayingInfoCenterHandler?
  private var playerRemoteCommandCenterHandler: RemoteCommandCenterHandler?
  private var playerNotificationAdapter: PlayerNotificationAdapter?

  @MainActor
  private func createPlayer() -> PlayerFacade {
    playerAudioSessionHandler = AudioSessionHandler()
    let backendAudioPlayer = BackendAudioPlayer(
      createAudioStreamingPlayerCB: {
        AudioStreamingPlayer(
          // AirPlay/HomePod has multi-second latency and the default 10s
          // decompressed ring buffer underruns ~40s into a track once the
          // initial network burst is consumed. Buffer a full minute and
          // require more audio before resuming after an underrun.
          configuration: AudioPlayerConfiguration(
            flushQueueOnSeek: false,
            bufferSizeInSeconds: 60,
            secondsRequiredToStartPlaying: 2,
            gracePeriodAfterSeekInSeconds: 1,
            secondsRequiredToStartPlayingAfterBufferUnderrun: 10,
            enableLogs: false
          ),
          clientCertificateProvider: { _ in
            ClientCertificateManager.shared.activeStreamingCredential()
          }
        )
      },
      audioSessionHandler: playerAudioSessionHandler!,
      eventLogger: eventLogger,
      getBackendApiCB: { accountInfo in
        self.getMeta(accountInfo).backendApi
      },
      networkMonitor: networkMonitor,
      getPlayableDownloaderCB: { accountInfo in
        self.getMeta(accountInfo).playableDownloadManager
      },
      cacheProxy: storage.main.library,
      userStatistics: userStatistics
    )

    backendAudioPlayer.setStreamingMaxBitrates(to: StreamingMaxBitrates(
      wifi: storage.settings.user.streamingMaxBitrateWifiPreference,
      cellular: storage.settings.user.streamingMaxBitrateCellularPreference
    ))
    backendAudioPlayer.setStreamingTranscodings(to: StreamingTranscodings(
      wifi: storage.settings.user.streamingFormatWifiPreference,
      cellular: storage.settings.user.streamingFormatCellularPreference
    ))

    let playerData = storage.main.library.getPlayerData()
    let queueHandler = PlayQueueHandler(playerData: playerData)
    let curPlayer = AudioPlayer(
      coreData: playerData,
      queueHandler: queueHandler,
      backendAudioPlayer: backendAudioPlayer,
      settings: storage.settings,
      userStatistics: userStatistics
    )
    playerAudioSessionHandler!.musicPlayer = curPlayer
    playerAudioSessionHandler!.eventLogger = eventLogger
    playerAudioSessionHandler!.configureObserverForAudioSessionInterruption()
    backendAudioPlayer.triggerReinsertPlayableCB = curPlayer.play
    curPlayer.autoplayCB = { [weak self] song in
      guard let self, let accountInfo = song.account?.info else { return [] }
      return try await getMeta(accountInfo).librarySyncer.requestSimilarSongs(
        song: song,
        count: 99
      )
    }
    backendAudioPlayer.updateEqualizerEnabled(isEnabled: storage.settings.user.isEqualizerEnabled)
    backendAudioPlayer
      .updateEqualizerSetting(eqSetting: storage.settings.user.activeEqualizerSetting)
    backendAudioPlayer.updateReplayGainEnabled(isEnabled: storage.settings.user.isReplayGainEnabled)
    backendAudioPlayer.volume = storage.settings.user.playerVolume

    playerDownloadPreparationHandler = PlayerDownloadPreparationHandler(
      playerStatus: playerData,
      queueHandler: queueHandler,
      getPlayableDownloaderCB: { accountInfo in
        self.getMeta(accountInfo).playableDownloadManager
      }
    )
    curPlayer.addNotifier(notifier: playerDownloadPreparationHandler!)

    let facadeImpl = PlayerFacadeImpl(
      playerStatus: playerData,
      queueHandler: queueHandler,
      musicPlayer: curPlayer,
      library: storage.main.library,
      backendAudioPlayer: backendAudioPlayer,
      userStatistics: userStatistics
    )

    playerNowPlayingInfoCenterHandler = NowPlayingInfoCenterHandler(
      musicPlayer: curPlayer,
      backendAudioPlayer: backendAudioPlayer,
      nowPlayingInfoCenter: MPNowPlayingInfoCenter.default(),
      storage: storage, notificationHandler: notificationHandler,
      getArtworkDownloaderCB: { accountInfo in
        self.getMeta(accountInfo).artworkDownloadManager
      },
      getPlayableDownloaderCB: { accountInfo in
        self.getMeta(accountInfo).playableDownloadManager
      }
    )
    curPlayer.addNotifier(notifier: playerNowPlayingInfoCenterHandler!)
    playerRemoteCommandCenterHandler = RemoteCommandCenterHandler(
      musicPlayer: facadeImpl,
      backendAudioPlayer: backendAudioPlayer,
      getLibrarySyncerCB: { accountInfo in
        self.getMeta(accountInfo).librarySyncer
      },
      eventLogger: eventLogger,
      remoteCommandCenter: MPRemoteCommandCenter.shared()
    )
    playerRemoteCommandCenterHandler?.configureRemoteCommands()
    curPlayer.addNotifier(notifier: playerRemoteCommandCenterHandler!)
    playerNotificationAdapter = PlayerNotificationAdapter(
      notificationHandler: notificationHandler,
      player: facadeImpl,
      settings: storage.settings
    )
    curPlayer.addNotifier(notifier: playerNotificationAdapter!)

    return facadeImpl
  }

  @MainActor
  public lazy var libraryUpdater = {
    LibraryUpdater(storage: storage)
  }()

  public lazy var userStatistics = {
    storage.main.library.getUserStatistics(appVersion: Self.version)
  }()

  @MainActor
  public lazy var localNotificationManager = {
    LocalNotificationManager(userStatistics: userStatistics, storage: storage)
  }()
}
