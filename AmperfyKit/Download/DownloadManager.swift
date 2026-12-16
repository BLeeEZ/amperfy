//
//  DownloadManager.swift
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

import CoreData
import Foundation
import os.log

public typealias VoidAsyncClosure = @MainActor () async -> ()
public typealias PreDownloadIsValidCB = @Sendable (_ downloadInfos: [DownloadElementInfo]) async
  -> [DownloadElementInfo]

// MARK: - DownloadOperation

class DownloadOperation: AsyncOperation, @unchecked Sendable {
  private let lock = NSLock()

  public init(completeBlock: @escaping VoidAsyncClosure) {
    self.completeBlock = completeBlock
  }

  override public func main() {
    Task {
      await withCheckedContinuation { conti in
        Task {
          var continueExecution = true
          lock.withLock {
            if isCancelled {
              continueExecution = false
              conti.resume()
            } else {
              continuation = conti
            }
          }
          guard continueExecution else { return }
          await self.completeBlock()
        }
      }
      finish()
    }
  }

  override open func cancel() {
    super.cancel()

    complete()
  }

  public func complete() {
    lock.withLock {
      continuation?.resume()
      continuation = nil
    }
  }

  private let completeBlock: VoidAsyncClosure
  private var continuation: CheckedContinuation<(), Never>?
}

// MARK: - DownloadManager

actor DownloadManager: NSObject, DownloadManageable {
  internal var urlSession: URLSession?
  internal var tasks = [URLSessionTask: DownloadTaskInfo]()
  internal let log: OSLog
  internal let taskQueue: OperationQueue
  internal let fileManager = CacheFileManager.shared

  private let name: String
  private let networkMonitor: NetworkMonitorFacade
  private let storage: AsyncCoreDataAccessWrapper
  private let requestManager: DownloadRequestManager
  private let getDownloadDelegateCB: GetDownloadManagerDelegateCB
  private let notificationHandler: EventNotificationHandler
  private let eventLogger: EventLogger
  private let settings: AmperfySettings
  private let urlCleanser: URLCleanser
  // Account ident used to resolve the client certificate to present on mTLS challenges.
  // Immutable and Sendable, so it is safe to read from the nonisolated URLSession delegate.
  internal let clientCertificateAccountIdent: String?

  private var isRunning = false
  private var taskOperations = [DownloadRequest: DownloadOperation]()
  private var backgroundFetchCompletionHandler: CompleteHandlerBlock?
  private var isFailWithPopupError: Bool = true
  private var preDownloadIsValidCheck: PreDownloadIsValidCB?
  @MainActor
  private var isCheckForCachedNeeded: Bool = true
  @MainActor
  private var inFlightDownloadInfos = Set<DownloadElementInfo>()
  private var isCacheSizeLimited: Bool
  @MainActor
  private var _urlSessionIdentifier: String?

  init(
    name: String,
    storage: AsyncCoreDataAccessWrapper,
    requestManager: DownloadRequestManager,
    getDownloadDelegateCB: @escaping GetDownloadManagerDelegateCB,
    eventLogger: EventLogger,
    settings: AmperfySettings,
    networkMonitor: NetworkMonitorFacade,
    notificationHandler: EventNotificationHandler,
    urlCleanser: URLCleanser,
    limitCacheSize: Bool,
    isFailWithPopupError: Bool,
    clientCertificateAccountIdent: String? = nil
  ) {
    self.name = name
    self.log = OSLog(subsystem: "Amperfy", category: name)
    self.storage = storage
    self.requestManager = requestManager
    self.getDownloadDelegateCB = getDownloadDelegateCB
    self.eventLogger = eventLogger
    self.settings = settings
    self.networkMonitor = networkMonitor
    self.notificationHandler = notificationHandler
    self.urlCleanser = urlCleanser
    self.isCacheSizeLimited = limitCacheSize
    self.isFailWithPopupError = isFailWithPopupError
    self.clientCertificateAccountIdent = clientCertificateAccountIdent
    self.taskQueue = OperationQueue()

    super.init()
  }

  @MainActor
  public func initialize(
    urlSession: URLSession,
    isCheckForCachedNeeded: Bool,
    validationCB: PreDownloadIsValidCB?
  ) {
    taskQueue.maxConcurrentOperationCount = getDownloadDelegateCB().parallelDownloadsCount

    notificationHandler.register(
      self,
      selector: #selector(networkStatusChanged(notification:)),
      name: .offlineModeChanged,
      object: nil
    )
    notificationHandler.register(
      self,
      selector: #selector(networkStatusChanged(notification:)),
      name: .networkStatusChanged,
      object: nil
    )
    Task {
      await _initialize(
        urlSession: urlSession,
        isCheckForCachedNeeded: isCheckForCachedNeeded,
        validationCB: validationCB
      )
    }
  }

  @MainActor
  public var urlSessionIdentifier: String? {
    _urlSessionIdentifier
  }

  private func _initialize(
    urlSession: URLSession,
    isCheckForCachedNeeded: Bool,
    validationCB: PreDownloadIsValidCB?
  ) {
    self.urlSession = urlSession
    let ident = self.urlSession?.configuration.identifier
    preDownloadIsValidCheck = validationCB
    Task { @MainActor in
      self.isCheckForCachedNeeded = isCheckForCachedNeeded
      _urlSessionIdentifier = ident
    }
  }

  nonisolated func getBackgroundFetchCompletionHandler() async -> CompleteHandlerBlock? {
    await Task {
      await backgroundFetchCompletionHandler
    }.value
  }

  nonisolated func setBackgroundFetchCompletionHandler(_ newValue: CompleteHandlerBlock?) {
    Task {
      await _setBackgroundFetchCompletionHandler(newValue)
    }
  }

  private func _setBackgroundFetchCompletionHandler(_ newValue: CompleteHandlerBlock?) {
    backgroundFetchCompletionHandler = newValue
  }

  @MainActor
  private func trackInFlightDownload(_ downloadInfo: DownloadElementInfo) -> Bool {
    inFlightDownloadInfos.insert(downloadInfo).inserted
  }

  @MainActor
  private func untrackInFlightDownload(_ downloadInfo: DownloadElementInfo) {
    inFlightDownloadInfos.remove(downloadInfo)
  }

  @MainActor
  private func untrackInFlightDownloads(_ downloadInfos: [DownloadElementInfo]) {
    inFlightDownloadInfos.subtract(downloadInfos)
  }

  @MainActor
  private func untrackAllInFlightDownloads() {
    inFlightDownloadInfos.removeAll()
  }

  @MainActor
  func download(object: Downloadable) {
    guard !isCheckForCachedNeeded || !object.isCached,
          let downloadInfo = object.threadSafeInfo,
          trackInFlightDownload(downloadInfo)
    else { return }

    Task.detached {
      let isStorageExceeded = await self.storageExceedsCacheLimit()
      guard await !self.isCacheSizeLimited || !isStorageExceeded else {
        await self.untrackInFlightDownload(downloadInfo)
        return
      }

      var validDls = [downloadInfo]
      if let isValidCheck = await self.preDownloadIsValidCheck {
        validDls = await isValidCheck(validDls)
        guard !validDls.isEmpty else {
          await self.untrackInFlightDownload(downloadInfo)
          return
        }
      }

      guard let request = await self.requestManager.add(downloadInfo: downloadInfo) else {
        await self.untrackInFlightDownload(downloadInfo)
        return
      }
      guard await self.isAllowedToTriggerDownload else {
        await self.untrackInFlightDownload(downloadInfo)
        return
      }
      await self.addDownloadTaskOperation(downloadRequest: request)
    }
  }

  @MainActor
  func download(objects: [Downloadable]) {
    var seenInfos = Set<DownloadElementInfo>()
    var downloadObjects = [DownloadElementInfo]()
    for object in objects {
      guard !isCheckForCachedNeeded || !object.isCached,
            let downloadInfo = object.threadSafeInfo,
            !inFlightDownloadInfos.contains(downloadInfo),
            seenInfos.insert(downloadInfo).inserted
      else { continue }
      downloadObjects.append(downloadInfo)
    }
    guard !downloadObjects.isEmpty else { return }
    inFlightDownloadInfos.formUnion(downloadObjects)

    Task.detached {
      let isStorageExceeded = await self.storageExceedsCacheLimit()
      guard await !self.isCacheSizeLimited || !isStorageExceeded else {
        await self.untrackInFlightDownloads(downloadObjects)
        return
      }

      var validDls = downloadObjects
      if let isValidCheck = await self.preDownloadIsValidCheck {
        validDls = await isValidCheck(validDls)
      }

      guard !validDls.isEmpty else {
        await self.untrackInFlightDownloads(downloadObjects)
        return
      }
      let requests = await self.requestManager.add(downloadInfos: validDls)
      let requestedInfos = Set(requests.map(\.info))
      let notRequestedInfos = downloadObjects.filter { !requestedInfos.contains($0) }
      if !notRequestedInfos.isEmpty {
        await self.untrackInFlightDownloads(notRequestedInfos)
      }
      guard !requests.isEmpty else { return }
      guard await self.isAllowedToTriggerDownload else {
        await self.untrackInFlightDownloads(downloadObjects)
        return
      }
      for request in requests {
        await self.addDownloadTaskOperation(downloadRequest: request)
      }
    }
  }

  @MainActor
  func removeFinishedDownload(for object: Downloadable) {
    Task {
      await requestManager.removeFinishedDownload(for: object.uniqueID)
    }
  }

  @MainActor
  func removeFinishedDownload(for objects: [Downloadable]) {
    Task {
      await requestManager.removeFinishedDownload(for: objects.compactMap { $0.uniqueID })
    }
  }

  nonisolated func start() {
    Task {
      await _start()
    }
  }

  func _start() async {
    isRunning = true
    await setupDownloadQueue()
  }

  nonisolated func stop() {
    Task {
      await self._stop()
    }
  }

  private func _stop() async {
    isRunning = false
    await _cancelDownloads()
  }

  nonisolated func cancelDownloads() {
    Task {
      await self._cancelDownloads()
    }
  }

  private func _cancelDownloads() async {
    tasks.removeAll()
    taskQueue.cancelAllOperations()
    taskOperations.removeAll()
    await requestManager.cancelDownloads()
    await untrackAllInFlightDownloads()
    guard let urlSessionTasks = await urlSession?.allTasks else { return }
    for task in urlSessionTasks {
      task.cancel()
    }
  }

  nonisolated func suspendDownloads() {
    Task {
      await self._suspendDownloads()
    }
  }

  private func _suspendDownloads() async {
    os_log("Suspend active downloads", log: self.log, type: .info)
    tasks.removeAll()
    let activeDownloadInfos = taskOperations.keys.map(\.info)
    let objectIDs = taskOperations.compactMap { $0.key.objectID }
    try? await storage.perform { asyncCompanion in
      for objectID in objectIDs {
        let download = Download(
          managedObject: asyncCompanion.context
            .object(with: objectID) as! DownloadMO
        )
        download.suspend()
      }
      asyncCompanion.saveContext()
    }

    taskOperations.removeAll()
    taskQueue.cancelAllOperations()
    await untrackInFlightDownloads(activeDownloadInfos)
    guard let urlSessionTasks = await urlSession?.allTasks else { return }
    for task in urlSessionTasks {
      task.cancel()
    }
  }

  nonisolated func clearFinishedDownloads() {
    Task {
      await _clearFinishedDownloads()
    }
  }

  private func _clearFinishedDownloads() async {
    await requestManager.clearFinishedDownloads()
  }

  nonisolated func resetFailedDownloads() {
    Task {
      await _resetFailedDownloads()
    }
  }

  func _resetFailedDownloads() async {
    let failedRequests = await requestManager.getAndResetFailedDownloads()
    guard isAllowedToTriggerDownload else {
      await untrackInFlightDownloads(failedRequests.map(\.info))
      return
    }
    for failedRequest in failedRequests {
      await addDownloadTaskOperation(downloadRequest: failedRequest)
    }
  }

  func storageExceedsCacheLimit() -> Bool {
    guard settings.user.cacheLimit != 0 else { return false }
    return fileManager.completePlayableCacheSize > settings.user.cacheLimit
  }

  private func setupDownloadQueue() async {
    guard isAllowedToTriggerDownload else { return }
    let activeObjectIDs = Set(taskOperations.keys.map { $0.objectID })
    let downloadRequests = await requestManager
      .getRequestedDownloads(excluding: activeObjectIDs)
    for downloadRequest in downloadRequests {
      await addDownloadTaskOperation(downloadRequest: downloadRequest)
    }
  }

  private func addDownloadTaskOperation(downloadRequest: DownloadRequest) async {
    let existingOperation = taskOperations[downloadRequest]
    // The operation must be unique. An existing equivalent operation owns the
    // in-flight entry and untracks it on completion/cancel/suspend, so keep it
    // tracked here to avoid opening a duplicate-request window.
    guard existingOperation == nil else { return }
    let asyncOperation = DownloadOperation {
      await self.manageDownload(downloadRequest: downloadRequest)
    }
    taskOperations[downloadRequest] = asyncOperation
    taskQueue.addOperation(asyncOperation)
  }

  private func manageDownload(downloadRequest: DownloadRequest) async {
    guard isAllowedToTriggerDownload else {
      taskOperations[downloadRequest]?.complete()
      taskOperations.removeValue(forKey: downloadRequest)
      await untrackInFlightDownload(downloadRequest.info)
      return
    }
    try? await storage.perform { asyncCompanion in
      let download = Download(
        managedObject: asyncCompanion.context
          .object(with: downloadRequest.objectID) as! DownloadMO
      )
      download.reset()
      download.isDownloading = true
      asyncCompanion.saveContext()
    }
    os_log("Fetching %s ...", log: self.log, type: .info, downloadRequest.title)

    do {
      let url = try await getDownloadDelegateCB().prepareDownload(
        downloadInfo: downloadRequest.info,
        storage: storage
      )
      let httpHeaders = await getDownloadDelegateCB().httpHeaders
      let downloadTaskInfo = DownloadTaskInfo(
        request: downloadRequest,
        url: url,
        httpHeaders: httpHeaders
      )
      fetch(downloadTaskInfo: downloadTaskInfo)
    } catch {
      if let fetchError = error as? DownloadError {
        await finishDownload(downloadRequest: downloadRequest, task: nil, error: fetchError)
      } else {
        await finishDownload(downloadRequest: downloadRequest, task: nil, error: .fetchFailed)
      }
    }
  }

  /// Detects an HTTP error or a text response (e.g. an HTML error page) that must not be
  /// cached as a playable. Large text responses are accepted because some servers label
  /// audio files as text/plain.
  static func validatePlayableResponse(
    statusCode: Int?,
    mimeType: String?,
    fileSize: Int64?,
    cleansedURL: CleansedURL?
  )
    -> ResponseError? {
    guard let statusCode else { return nil }
    let mimeType = mimeType?.lowercased() ?? ""
    let isErrorStatus = !(200 ... 299).contains(statusCode)
    let isApiResponse = mimeType == "application/xml" || mimeType == "application/json"
    let isSmallTextResponse = mimeType.hasPrefix("text/") && (fileSize ?? 0) < 100_000
    guard isErrorStatus || isApiResponse || isSmallTextResponse else { return nil }
    let mimeTypeDescription = mimeType.isEmpty ? "none" : mimeType
    return ResponseError(
      type: .api,
      statusCode: statusCode,
      message: "Download response is not a playable file " +
        "(status code: \(statusCode), MIME type: \(mimeTypeDescription))",
      cleansedURL: cleansedURL
    )
  }

  func finishDownload(
    downloadRequest: DownloadRequest,
    task: URLSessionTask?,
    error: DownloadError
  ) async {
    let isCanceled = try? await storage.performAndGet { asyncCompanion in
      let download = Download(
        managedObject: asyncCompanion.context
          .object(with: downloadRequest.objectID) as! DownloadMO
      )
      if !download.isCanceled {
        download.error = error
      }
      download.isDownloading = false
      asyncCompanion.library.saveContext()
      return download.isCanceled
    }
    if let isCanceled, !isCanceled {
      await getDownloadDelegateCB().failedDownload(
        downloadInfo: downloadRequest.info,
        storage: storage
      )
    }
    if let isCanceled, !isCanceled, error != .apiErrorResponse, error != .alreadyDownloaded {
      os_log(
        "Fetching %s FAILED: %s",
        log: self.log,
        type: .info,
        downloadRequest.title,
        error.description
      )
      let shortMessage =
        "Error \"\(error.description)\" occurred while downloading object \"\(downloadRequest.title)\"."
      let responseError = ResponseError(
        type: .api,
        message: shortMessage,
        cleansedURL: task?.originalRequest?.url?.asCleansedURL(cleanser: urlCleanser)
      )
      await eventLogger.report(
        topic: "Download Error",
        error: responseError,
        displayPopup: isFailWithPopupError
      )
    }

    if let task { tasks.removeValue(forKey: task) }
    taskOperations[downloadRequest]?.complete()
    taskOperations.removeValue(forKey: downloadRequest)
    await untrackInFlightDownload(downloadRequest.info)
  }

  func finishDownload(
    downloadRequest: DownloadRequest,
    task: URLSessionTask,
    fileURL: URL,
    fileMimeType: String?,
    statusCode: Int?
  ) async {
    var responseError = await getDownloadDelegateCB().validateDownloadedData(
      fileURL: fileURL,
      downloadURL: task.originalRequest?.url
    )
    if responseError == nil, downloadRequest.info.type == .playable {
      responseError = Self.validatePlayableResponse(
        statusCode: statusCode,
        mimeType: fileMimeType,
        fileSize: fileManager.getFileSize(url: fileURL),
        cleansedURL: task.originalRequest?.url?.asCleansedURL(cleanser: urlCleanser)
      )
    }

    if let responseError {
      os_log(
        "Fetching %s API-ERROR StatusCode: %d, Message: %s",
        log: log,
        type: .error,
        downloadRequest.title,
        responseError.statusCode,
        responseError.message
      )
      await eventLogger.report(
        topic: "Download",
        error: responseError,
        displayPopup: isFailWithPopupError
      )
      await finishDownload(downloadRequest: downloadRequest, task: task, error: .apiErrorResponse)
      return
    }

    os_log(
      "Fetching %s SUCCESS (%{iec-bytes}d) (%s)",
      log: self.log,
      type: .info,
      downloadRequest.title,
      fileManager.getFileSize(url: fileURL) ?? 0,
      fileMimeType ?? "no MIME type"
    )
    await getDownloadDelegateCB().completedDownload(
      downloadInfo: downloadRequest.info,
      fileURL: fileURL,
      fileMimeType: fileMimeType,
      storage: storage
    )

    let downloadElementUniqueId = try? await storage.performAndGet { asyncCompanion in
      let download = Download(
        managedObject: asyncCompanion.context
          .object(with: downloadRequest.objectID) as! DownloadMO
      )
      download.isDownloading = false
      asyncCompanion.saveContext()
      return download.element?.uniqueID
    }
    if let downloadElementUniqueId {
      await notificationHandler.post(
        name: .downloadFinishedSuccess,
        object: self,
        userInfo: DownloadNotification(id: downloadElementUniqueId).asNotificationUserInfo
      )
    }
    if isCacheSizeLimited, storageExceedsCacheLimit() {
      await requestManager.cancelDownloads()
    }
    tasks.removeValue(forKey: task)
    taskOperations[downloadRequest]?.complete()
    taskOperations.removeValue(forKey: downloadRequest)
    await untrackInFlightDownload(downloadRequest.info)
  }

  private var isAllowedToTriggerDownload: Bool {
    isRunning &&
      settings.user.isOnlineMode &&
      networkMonitor.isConnectedToNetwork &&
      (!isCacheSizeLimited || !storageExceedsCacheLimit())
  }

  @objc
  nonisolated private func networkStatusChanged(notification: Notification) {
    Task {
      guard await isRunning else { return }
      if await isAllowedToTriggerDownload {
        os_log(
          "Download Manager (%s): Online Mode | Internet; setup download queue",
          log: self.log,
          type: .info,
          self.name
        )
        await setupDownloadQueue()
      } else {
        os_log(
          "Download Manager (%s): Offline Mode | No Internet; suspend downloads",
          log: self.log,
          type: .info,
          self.name
        )
        suspendDownloads()
      }
    }
  }
}
