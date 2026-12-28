//
//  LibraryElementDetailTableHeaderView.swift
//  Amperfy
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

import AmperfyKit
import UIKit

typealias GetInfoCallback = () -> String

// MARK: - PlayShuffleInfoConfiguration

struct PlayShuffleInfoConfiguration {
  var infoCB: GetInfoCallback?
  var playContextCb: GetPlayContextCallback?
  var player: PlayerFacade
  let isInfoAlwaysHidden: Bool
  var customPlayName: String?
  var isShuffleHidden = false
  var isShuffleOnContextNeccessary: Bool = true
  var shuffleContextCb: GetPlayContextCallback?
  var isEmbeddedInOtherView: Bool = false
  /// When it returns true, tapping Shuffle asks whether to shuffle songs or albums
  var isShuffleAlbumsAvailableCb: (() -> Bool)?
  /// The context is already shuffled by album and is played in order
  var shuffleAlbumsCb: GetPlayContextCallback?
}

// MARK: - LibraryElementDetailTableHeaderView

class LibraryElementDetailTableHeaderView: UIView {
  @IBOutlet
  weak var playAllButton: UIButton!
  @IBOutlet
  weak var playShuffledButton: UIButton!
  @IBOutlet
  weak var infoContainerView: UIView!
  @IBOutlet
  weak var infoLabel: UILabel!

  static let frameHeight: CGFloat = 40.0 + margin.top + margin.bottom
  static let margin = UIView.defaultMarginMiddleElement

  private var config: PlayShuffleInfoConfiguration?

  required init?(coder aDecoder: NSCoder) {
    super.init(coder: aDecoder)
    self.layoutMargins = UIEdgeInsets(
      top: 0.0,
      left: UIView.defaultMarginX,
      bottom: 0.0,
      right: UIView.defaultMarginX
    )

    registerForTraitChanges(
      [UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self],
      handler: { (self: Self, previousTraitCollection: UITraitCollection) in
        self.refresh()
      }
    )
  }

  public static func createTableHeader(
    rootView: BasicTableViewController,
    configuration: PlayShuffleInfoConfiguration
  )
    -> LibraryElementDetailTableHeaderView? {
    rootView.tableView.tableHeaderView = UIView(frame: CGRect(
      x: 0,
      y: 0,
      width: rootView.view.bounds.size.width,
      height: Self.frameHeight
    ))
    let genericDetailTableHeaderView = ViewCreator<LibraryElementDetailTableHeaderView>
      .createFromNib(withinFixedFrame: CGRect(
        x: 0,
        y: 0,
        width: rootView.view.bounds.size.width,
        height: Self.frameHeight
      ))!
    genericDetailTableHeaderView.prepare(configuration: configuration)
    rootView.tableView.tableHeaderView?.addSubview(genericDetailTableHeaderView)
    return genericDetailTableHeaderView
  }

  func refresh() {
    guard let config = config else { return }
    if config.isEmbeddedInOtherView {
      layoutMargins = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0)
    } else {
      if traitCollection.horizontalSizeClass == .compact {
        layoutMargins = UIEdgeInsets(
          top: 0.0,
          left: UIView.defaultMarginCellX,
          bottom: 0.0,
          right: UIView.defaultMarginCellX
        )
      } else {
        layoutMargins = UIEdgeInsets(
          top: 0.0,
          left: UIView.defaultMarginX,
          bottom: 0.0,
          right: UIView.defaultMarginX
        )
      }
    }
    infoContainerView.isHidden = config
      .isInfoAlwaysHidden || (traitCollection.horizontalSizeClass == .compact)
    infoLabel.text = config.infoCB?() ?? ""
    // the albums can change after a sync
    setupShuffleChoiceMenu()
  }

  @IBAction
  func playAllButtonPressed(_ sender: Any) {
    Haptics.success.vibrate(isHapticsEnabled: appDelegate.storage.settings.user.isHapticsEnabled)
    play(isShuffled: false)
  }

  @IBAction
  func addAllShuffledButtonPressed(_ sender: Any) {
    Haptics.success.vibrate(isHapticsEnabled: appDelegate.storage.settings.user.isHapticsEnabled)
    shuffle()
  }

  /// Shuffle button: let the user pick between shuffling songs and shuffling albums
  private func setupShuffleChoiceMenu() {
    guard config?.isShuffleAlbumsAvailableCb?() == true else {
      playShuffledButton.menu = nil
      playShuffledButton.showsMenuAsPrimaryAction = false
      return
    }
    let shuffleSongs = UIAction(
      title: "Shuffle Songs",
      subtitle: "Mix all songs",
      image: .shuffle
    ) { [weak self] _ in
      self?.addAllShuffledButtonPressed(self as Any)
    }
    let shuffleAlbums = UIAction(
      title: "Shuffle Albums",
      subtitle: "Keep each album in track order",
      image: Self.shuffleAlbumsImage
    ) { [weak self] _ in
      guard let self, let config = config,
            let playContext = config.shuffleAlbumsCb?() else { return }
      Haptics.success.vibrate(isHapticsEnabled: appDelegate.storage.settings.user.isHapticsEnabled)
      // the context is already shuffled by album: play in order to keep the albums together
      config.player.play(context: playContext)
    }
    playShuffledButton.menu = UIMenu(children: [shuffleSongs, shuffleAlbums])
    playShuffledButton.showsMenuAsPrimaryAction = true
  }

  /// One symbol: shuffle with a small album stack badge on its lower right corner
  static let shuffleAlbumsImage: UIImage? = {
    guard let shuffle = UIImage(
      systemName: "shuffle",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
    )?.withTintColor(.black),
      let album = UIImage(
        systemName: "square.stack.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
      )?.withTintColor(.black) else { return nil }
    // the badge sticks out a bit to the right and bottom of the shuffle symbol
    let size = CGSize(
      width: shuffle.size.width + album.size.width * 0.35,
      height: shuffle.size.height + album.size.height * 0.3
    )
    let albumRect = CGRect(
      x: size.width - album.size.width,
      y: size.height - album.size.height,
      width: album.size.width,
      height: album.size.height
    )
    let image = UIGraphicsImageRenderer(size: size).image { context in
      shuffle.draw(at: .zero)
      // knock out the shuffle arrows behind the badge so both glyphs stay readable
      context.cgContext.setBlendMode(.clear)
      UIBezierPath(roundedRect: albumRect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 3).fill()
      context.cgContext.setBlendMode(.normal)
      album.draw(in: albumRect)
    }
    return image.withRenderingMode(.alwaysTemplate)
  }()

  private func play(isShuffled: Bool) {
    guard let playContext = config?.playContextCb?(), let player = config?.player else { return }
    isShuffled ? player.playShuffled(context: playContext) : player.play(context: playContext)
  }

  private func shuffle() {
    guard let player = config?.player else { return }
    if let shuffleContext = config?.shuffleContextCb?() {
      if config?.isShuffleOnContextNeccessary ?? true {
        player.playShuffled(context: shuffleContext)
      } else {
        player.play(context: shuffleContext)
      }
    } else {
      play(isShuffled: true)
    }
  }

  /// isShuffleOnContextNeccessary: In AlbumsVC the albums are shuffled, keep the order when shuffle button is pressed
  func prepare(configuration: PlayShuffleInfoConfiguration) {
    config = configuration
    playAllButton.setTitle(config?.customPlayName ?? "Play", for: .normal)
    playAllButton.layer.cornerRadius = 10.0
    playShuffledButton.setTitle(
      configuration.isShuffleOnContextNeccessary ? "Shuffle" : "Random",
      for: .normal
    )
    playShuffledButton.layer.cornerRadius = 10.0
    playShuffledButton.isHidden = configuration.isShuffleHidden
    setupShuffleChoiceMenu()
    activate()
    registerForTraitChanges(
      [UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self],
      handler: { (self: Self, previousTraitCollection: UITraitCollection) in
        self.refresh()
      }
    )
  }

  func activate() {
    playAllButton.isEnabled = true
    playShuffledButton.isEnabled = !(config?.isShuffleOnContextNeccessary ?? true) || appDelegate
      .storage.settings.user.isPlayerShuffleButtonEnabled
  }

  func deactivate() {
    playAllButton.isEnabled = false
    playShuffledButton.isEnabled = false
  }
}
