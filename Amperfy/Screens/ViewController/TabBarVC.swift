//
//  TabBarVC.swift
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

// MARK: - TabBarVC

class TabBarVC: UITabBarController {
  private var libraryGroup: UITabGroup?
  private var searchTab: UISearchTab?
  private var homeTab: UITab?
  private let account: Account

  init(account: Account) {
    self.account = account
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private var welcomePopupPresenter = WelcomePopupPresenter()
  var miniPlayer: MiniPlayerView?

  override func viewDidLoad() {
    super.viewDidLoad()
    var fixTabs = [UITab]()

    searchTab = UISearchTab { _ in
      OfflineIndicatingNavigationController(
        rootViewController: TabNavigatorItem.search
          .getController(account: self.account)
      )
    }
    if #available(iOS 26.0, *) {
      searchTab!.automaticallyActivatesSearch = true
    }
    fixTabs.append(searchTab!)

    homeTab = UITab(
      title: TabNavigatorItem.home.title,
      image: TabNavigatorItem.home.icon,
      identifier: "Tabs.\(TabNavigatorItem.home.title)"
    ) { _ in
      OfflineIndicatingNavigationController(
        rootViewController: TabNavigatorItem.home
          .getController(account: self.account)
      )
    }
    fixTabs.append(homeTab!)

    // all library tabs in the order arranged by the user, the ones not in use are hidden
    let librarySettings = appDelegate.storage.settings.accounts
      .getSetting(account.info).read
      .libraryDisplaySettings
    let libraryTabs = librarySettings.order
      .compactMap { item in
        let tab = UITab(
          title: item.displayName,
          image: item.image,
          identifier: "Tabs.\(item.displayName)"
        ) { tab in
          item.controller(account: self.account, settings: self.appDelegate.storage.settings)
        }
        tab.allowsHiding = true
        tab.isHiddenByDefault = !librarySettings.isVisible(libraryType: item)
        return tab
      }

    libraryGroup = UITabGroup(
      title: "Library",
      image: .musicLibrary,
      identifier: "Tabs.Library",
      children: libraryTabs
    ) { tab in
      AppStoryboard.Main.segueToLibrary(account: self.account)
    }
    libraryGroup!.managingNavigationController = OfflineIndicatingNavigationController()
    libraryGroup!.allowsReordering = true
    fixTabs.append(libraryGroup!)

    delegate = self
    tabs = fixTabs

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleLibraryItemsChanged(notification:)),
      name: .LibraryItemsChanged,
      object: nil
    )

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAutoCollapseToolbarPlayer(notification:)),
      name: .autoCollapseToolbarPlayerChanged,
      object: nil
    )

    applyToolbarPlayerCollapseMode()

    miniPlayer = MiniPlayerView(player: appDelegate.player)
    miniPlayer!.configureForiOS()
    miniPlayer!.glassContainer.translatesAutoresizingMaskIntoConstraints = false

    if #available(iOS 26.0, *) {
      let accessory = UITabAccessory(contentView: miniPlayer!.glassContainer)
      bottomAccessory = accessory

      heightConstraint = miniPlayer!.glassContainer.heightAnchor.constraint(equalToConstant: 48.0)
      heightConstraint?.isActive = true
      compactWidthConstraint = miniPlayer!.glassContainer.widthAnchor
        .constraint(equalTo: miniPlayer!.glassContainer.superview!.widthAnchor)
    } else {
      // no tab accessory before iOS 26: the mini player floats above the tab bar
      view.addSubview(miniPlayer!.glassContainer)
    }

    miniPlayer!.tabAccessoryTraitChangeCB = configureTraitChangesForMiniPlayer
    configureTraitChangesForMiniPlayer()

    registerForTraitChanges(
      [UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self],
      handler: { (self: Self, previousTraitCollection: UITraitCollection) in
        self.miniPlayer?
          .refreshForTraitChange(horizontalSizeClass: self.traitCollection.horizontalSizeClass)
        self.configureTraitChangesForMiniPlayer()
      }
    )

    if appDelegate.storage.settings.user.isOfflineMode {
      appDelegate.eventLogger.info(topic: "Reminder", message: "Offline Mode is active.")
    }
  }

  private func mainContent() -> UIView {
    // Attempt to find the main content view controller's view if the sidebar is visible.
    // Fallback to self.view.safeAreaLayoutGuide.leadingAnchor otherwise.
    if traitCollection.horizontalSizeClass == .regular, let selectedViewController {
      return selectedViewController.view
    }
    return view
  }

  var centerConstraint: NSLayoutConstraint?
  var regularWidthConstraint: NSLayoutConstraint?
  var heightConstraint: NSLayoutConstraint?
  var compactWidthConstraint: NSLayoutConstraint?

  func configureTraitChangesForMiniPlayer() {
    guard let miniPlayer else { return }
    guard #available(iOS 26.0, *) else {
      layoutFloatingMiniPlayer()
      return
    }
    let isInline = miniPlayer.isInlineTabAccessory

    if traitCollection.horizontalSizeClass == .regular {
      centerConstraint = miniPlayer.glassContainer.safeAreaLayoutGuide.centerXAnchor.constraint(
        equalTo: mainContent().safeAreaLayoutGuide.centerXAnchor,
        constant: 0
      )
      let mainContentView = mainContent()
      var playerWidth = mainContentView.frame.width - mainContentView.safeAreaInsets
        .left - mainContentView.safeAreaInsets.right
      playerWidth = min(playerWidth, 600)
      compactWidthConstraint?.isActive = false
      regularWidthConstraint?.isActive = false
      regularWidthConstraint = miniPlayer.glassContainer.widthAnchor
        .constraint(equalToConstant: playerWidth)
      regularWidthConstraint?.isActive = true
      centerConstraint?.isActive = true
      heightConstraint?.constant = 60.0
    } else if isInline {
      heightConstraint?.constant = 48.0
      centerConstraint?.isActive = false
      regularWidthConstraint?.isActive = false
      compactWidthConstraint?.isActive = true
    } else {
      heightConstraint?.constant = 48.0
      centerConstraint?.isActive = false
      regularWidthConstraint?.isActive = false
      compactWidthConstraint?.isActive = true
    }

    miniPlayer.glassContainer.setNeedsLayout()
    miniPlayer.glassContainer.layoutIfNeeded()
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    configureTraitChangesForMiniPlayer()
  }

  // MARK: Floating mini player (iOS 18 - 25)

  private static let floatingMiniPlayerMargin: CGFloat = 8.0
  private var floatingMiniPlayerConstraints = [NSLayoutConstraint]()
  private var floatingMiniPlayerIsTabBarAtTop: Bool?

  /// Before iOS 26 there is no tab accessory. The mini player floats above the tab bar, or at the
  /// bottom of the screen when the tab bar is at the top (iPad in regular width; an iPhone in
  /// landscape can be regular width too, but keeps its tab bar at the bottom).
  /// The selected tab gets extra bottom safe area, so its content can scroll above the player.
  private func layoutFloatingMiniPlayer() {
    guard let container = miniPlayer?.glassContainer, container.superview == view else { return }
    let isTabBarAtTop = traitCollection.horizontalSizeClass == .regular &&
      traitCollection.userInterfaceIdiom == .pad
    let height: CGFloat = isTabBarAtTop ? 60.0 : 56.0
    let margin = Self.floatingMiniPlayerMargin

    if floatingMiniPlayerIsTabBarAtTop != isTabBarAtTop {
      floatingMiniPlayerIsTabBarAtTop = isTabBarAtTop
      NSLayoutConstraint.deactivate(floatingMiniPlayerConstraints)
      var constraints = [container.heightAnchor.constraint(equalToConstant: height)]
      if isTabBarAtTop {
        let width = container.widthAnchor.constraint(equalToConstant: 600)
        width.priority = .defaultHigh
        constraints += [
          width,
          container.widthAnchor.constraint(
            lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor,
            constant: -4 * margin
          ),
          container.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
          container.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: -margin
          ),
        ]
      } else {
        constraints += [
          container.leadingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.leadingAnchor,
            constant: margin
          ),
          container.trailingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.trailingAnchor,
            constant: -margin
          ),
          container.bottomAnchor.constraint(equalTo: tabBar.topAnchor, constant: -margin),
        ]
      }
      NSLayoutConstraint.activate(constraints)
      floatingMiniPlayerConstraints = constraints
      container.applyCornerRadius(height / 2)
      miniPlayer?.refreshForTraitChange(horizontalSizeClass: traitCollection.horizontalSizeClass)
    }

    view.bringSubviewToFront(container)
    let bottomInset = height + 2 * margin
    if let selectedViewController,
       selectedViewController.additionalSafeAreaInsets.bottom != bottomInset {
      selectedViewController.additionalSafeAreaInsets.bottom = bottomInset
    }
  }

  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    refresh()
    selectedTab = homeTab
    welcomePopupPresenter.displayInfoPopupsIfNeeded()
  }

  @objc
  func handleLibraryItemsChanged(notification: Notification) {
    refresh()
  }

  @objc
  func handleAutoCollapseToolbarPlayer(notification: Notification) {
    applyToolbarPlayerCollapseMode()
  }

  func applyToolbarPlayerCollapseMode() {
    guard #available(iOS 26.0, *) else { return }
    tabBarMinimizeBehavior = appDelegate.storage.settings.user
      .isToolbarPlayerAutoCollapse ? .onScrollDown : .never
  }

  func refresh() {
    guard let libraryGroup else { return }
    let config = appDelegate.storage.settings.accounts.getSetting(account.info).read
      .libraryDisplaySettings
    libraryGroup.displayOrderIdentifiers = config.order.compactMap { "Tabs.\($0.displayName)" }
    for tab in libraryGroup.displayOrder {
      guard let item = LibraryDisplayType.createByDisplayName(name: tab.title) else { continue }
      if let _ = config.inUse.first(where: { $0 == item }) {
        tab.isHidden = false
      } else {
        tab.isHidden = true
      }
    }
  }

  public func push(vc: UIViewController) {
    guard let libraryGroup else { return }
    // Select the library first: changing the selection rebuilds the managed navigation stack,
    // which would otherwise drop a view controller pushed beforehand (no back button).
    if selectedTab?.managingTabGroup !== libraryGroup, selectedTab !== libraryGroup {
      selectedTab = libraryGroup
    }
    libraryGroup.managingNavigationController?.pushViewController(vc, animated: true)
  }
}

// MARK: UITabBarControllerDelegate

extension TabBarVC: UITabBarControllerDelegate {
  func tabBarControllerDidEndEditing(_ tabBarController: UITabBarController) {
    var order = [LibraryDisplayType]()
    var visibleItems = Set<LibraryDisplayType>()
    guard let libraryGroup else { return }
    // display order contains the hidden tabs too -> keep their position
    for tab in libraryGroup.displayOrder {
      guard let item = LibraryDisplayType.createByDisplayName(name: tab.title) else { continue }
      order.append(item)
      if !tab.isHidden {
        visibleItems.insert(item)
      }
    }
    appDelegate.storage.settings.accounts
      .updateSetting(account.info) { accountSettings in
        accountSettings.libraryDisplaySettings = LibraryDisplaySettings(
          order: order,
          inUse: visibleItems
        )
      }
    NotificationCenter.default.post(name: .LibraryItemsChanged, object: nil, userInfo: nil)
  }
}

// MARK: MainSceneHostingViewController

extension TabBarVC: MainSceneHostingViewController {
  public func pushNavLibrary(vc: UIViewController) {
    push(vc: vc)
  }

  public func pushLibraryCategory(vc: UIViewController) {
    guard let libraryGroup else { return }
    libraryGroup.managingNavigationController?.popToRootViewController(animated: false)
    push(vc: vc)
  }

  func pushTabCategory(tabCategory: TabNavigatorItem) {
    switch tabCategory {
    case .home:
      selectedTab = homeTab
    case .search:
      selectedTab = searchTab
    }
    configureTraitChangesForMiniPlayer()
  }

  func displaySearch() {
    guard let searchTab else { return }
    visualizePopupPlayer(direction: .close, animated: true) {
      self.selectedTab = searchTab
      searchTab.viewController?.navigationController?.popToRootViewController(animated: false)
      Task {
        try? await Task.sleep(nanoseconds: 500_000_000)
        if let searchTabVC = searchTab.viewController?.navigationController?
          .topViewController as? SearchVC {
          searchTabVC.activateSearchBar()
        }
      }
    }
  }

  func getSafeAreaExtension() -> CGFloat {
    0.0
  }
}
