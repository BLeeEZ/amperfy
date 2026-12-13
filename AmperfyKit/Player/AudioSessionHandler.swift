//
//  AudioSessionHandler.swift
//  AmperfyKit
//
//  Created by Maximilian Bauer on 23.11.21.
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

import Foundation
import AVFoundation
import MediaPlayer
import os.log

@MainActor
public class AudioSessionHandler {
  var musicPlayer: AudioPlayer?
  var eventLogger: EventLogger?
  private var wasPlayingBeforeInterruption = false
  private var routeRestartTask: Task<Void, Never>?

  func configureObserverForAudioSessionInterruption() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioSessionInterruption),
      name: AVAudioSession.interruptionNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleRouteChange),
      name: AVAudioSession.routeChangeNotification,
      object: nil
    )
  }

  @objc
  private func handleAudioSessionInterruption(notification: NSNotification) {
    guard let interruptionTypeRaw: NSNumber = notification
      .userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
      let interruptionType = AVAudioSession
      .InterruptionType(rawValue: interruptionTypeRaw.uintValue) else {
      os_log(.error, "Audio Session: Audio interruption type invalid")
      return
    }

    switch interruptionType {
    case AVAudioSession.InterruptionType.began:
      // Audio has stopped, already inactive
      // Change state of UI, etc., to reflect non-playing state
      let outs = AVAudioSession.sharedInstance().currentRoute.outputs
      wasPlayingBeforeInterruption = musicPlayer?.isPlaying ?? false
      os_log(.default, "Audio Session: interruption began wasPlaying=%{public}@ outputs=%{public}@", wasPlayingBeforeInterruption.description, outs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ","))
      // Never pause here: during HomePod transfer the interruption can fire
      // before the route switches to AirPlay, and pausing (nowPlaying=.paused)
      // makes HomePod reject intermittently. System already silenced audio;
      // keep player/nowPlaying in playing state and resume on ended.
    case AVAudioSession.InterruptionType.ended:
      // Make session active
      // Update user interface
      // AVAudioSessionInterruptionOptionShouldResume option
      os_log(.info, "Audio Session: Audio interruption ended")
      if notification.userInfo?[AVAudioSessionInterruptionOptionKey] == nil,
         wasPlayingBeforeInterruption,
         AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { $0.portType == .airPlay }) {
        musicPlayer?.play()
        wasPlayingBeforeInterruption = false
      }
      if let interruptionOptionRaw: NSNumber = notification
        .userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber {
        let interruptionOption = AVAudioSession
          .InterruptionOptions(rawValue: interruptionOptionRaw.uintValue)
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        let onAirPlay = outs.contains(where: { $0.portType == .airPlay })
        os_log(.default, "Audio Session: interruption ended shouldResume=%{public}@ wasPlaying=%{public}@ airPlay=%{public}@ outputs=%{public}@", (interruptionOption == .shouldResume).description, wasPlayingBeforeInterruption.description, onAirPlay.description, outs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ","))
        if interruptionOption == AVAudioSession.InterruptionOptions.shouldResume
          || (wasPlayingBeforeInterruption && onAirPlay) {
          musicPlayer?.play()
        }
        wasPlayingBeforeInterruption = false
      }
    default: break
    }
  }

  @objc
  private func handleRouteChange(notification: NSNotification) {
    os_log(.info, "Audio Session: route changed")
    guard let userInfo = notification.userInfo,
          let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
          let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
      return
    }

    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    os_log(.default, "Audio Session: route reason=%{public}d outputs=%{public}@", reason.rawValue, outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ","))
    // Do not pause/re-activate during AirPlay/HomePod transfer: system owns
    // route switch. But once the AirPlay route has settled, restart the
    // output hardware on it (see BackendAudioPlayer.restartOutputAfterRouteChange):
    // transferred-but-silent is the manual-rendering output unit still bound
    // to the pre-transfer route. Delayed + re-checked so the handshake and
    // trigger are never disturbed.
    if outputs.contains(where: { $0.portType == .airPlay }), musicPlayer?.isPlaying == true {
      // scheduleOutputRestartAfterRouteSettles() disabled: broke playback
    }
    switch reason {
    case .newDeviceAvailable:
      let session = AVAudioSession.sharedInstance()
      for output in session.currentRoute.outputs where
        output.portType == AVAudioSession.Port.headphones ||
        output.portType == AVAudioSession.Port.bluetoothA2DP {
        os_log(.info, "Audio Session: headphones connected")
        Task { @MainActor in
          self.musicPlayer?.play()
        }
        break
      }
    case .oldDeviceUnavailable:
      if let previousRoute =
        userInfo[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription {
        for output in previousRoute.outputs where
          output.portType == AVAudioSession.Port.headphones ||
          output.portType == AVAudioSession.Port.bluetoothA2DP {
          os_log(.info, "Audio Session: headphones disconnected")
          Task { @MainActor in
            self.musicPlayer?.pause()
          }
          break
        }
      }
    default: break
    }
  }

  private func scheduleOutputRestartAfterRouteSettles() {
    routeRestartTask?.cancel()
    routeRestartTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      guard !Task.isCancelled else { return }
      let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
      guard outputs.contains(where: { $0.portType == .airPlay }),
            self.musicPlayer?.isPlaying == true else {
        os_log(.default, "Audio Session: output restart skipped, route/play state changed")
        return
      }
      os_log(.default, "Audio Session: restarting output on settled AirPlay route")
      self.musicPlayer?.restartOutputAfterRouteChange()
    }
  }

  func configureBackgroundPlayback() {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
      try session.setActive(true)
      os_log(.default, "Audio Session: sampleRate=%{public}f ioBuffer=%{public}f outputs=%{public}@", session.sampleRate, session.ioBufferDuration, session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ","))
    } catch {
      eventLogger?.report(topic: "Audio Session", error: error)
    }
  }
}

