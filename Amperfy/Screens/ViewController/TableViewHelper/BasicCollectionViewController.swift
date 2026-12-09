//
//  BasicCollectionViewController.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 27.09.22.
//  Copyright (c) 2022 Maximilian Bauer. All rights reserved.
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
import CoreData
import UIKit

// MARK: - BasicCollectionViewController

class BasicCollectionViewController: UICollectionViewController {
  let searchController = UISearchController(searchResultsController: nil)
  private let searchResultsUpdaterProxy = DebouncedSearchResultsUpdater()

  var containableAtIndexPathCallback: ContainableAtIndexPathCallback?
  var playContextAtIndexPathCallback: PlayContextAtIndexPathCallback?
  var isIndexTitelsHidden = false
  var refreshControl: UIRefreshControl?

  override func viewDidLoad() {
    super.viewDidLoad()
    collectionView.keyboardDismissMode = .onDrag
    appDelegate.notificationHandler.register(
      self,
      selector: #selector(refreshOfflineMode),
      name: .offlineModeChanged,
      object: nil
    )

    guard let sceneTitle else { return }
    setNavBarTitle(title: sceneTitle)
  }

  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    applyOfflineMode()
  }

  /// The account of the listed items (each list returns its own; the base falls back to the
  /// active one): the lists of an account that is resynced or logged out don't follow a switch
  var listAccountInfo: AccountInfo? {
    appDelegate.storage.settings.accounts.active
  }

  @objc
  private func refreshOfflineMode() {
    // a hidden list applies it in viewIsAppearing
    guard viewIfLoaded?.window != nil, appDelegate.isAccountStarted(listAccountInfo)
    else { return }
    applyOfflineMode()
  }

  /// Offline mode lists only cached items
  func applyOfflineMode() {
    if searchController.searchBar.scopeButtonTitles?.count ?? 0 > 1,
       appDelegate.storage.settings.user.isOfflineMode {
      searchController.searchBar.selectedScopeButtonIndex = 1
    } else {
      searchController.searchBar.selectedScopeButtonIndex = 0
    }
    updateSearchResults(for: searchController)
  }

  func configureSearchController(
    placeholder: String?,
    scopeButtonTitles: [String]? = nil
  ) {
    searchResultsUpdaterProxy.target = self
    searchController.searchResultsUpdater = searchResultsUpdaterProxy
    searchController.searchBar.autocapitalizationType = .none
    #if !targetEnvironment(macCatalyst)
      // On mac catalyist scopeButtonTitle together with fullscreen will trigger the following exception:
      // FAULT: NSInternalInconsistencyException: titlebarViewController not supported for this window style;
      searchController.searchBar.scopeButtonTitles = scopeButtonTitles
    #endif
    searchController.searchBar.placeholder = placeholder

    navigationItem.searchController = searchController
    navigationItem.hidesSearchBarWhenScrolling = true
    #if targetEnvironment(macCatalyst)
      if #available(macCatalyst 26.0, *) {
        navigationItem.preferredSearchBarPlacement = .integrated
      } else {
        navigationItem.preferredSearchBarPlacement = .inline
      }
    #else
      navigationItem.preferredSearchBarPlacement = .automatic
    #endif

    searchController.delegate = self
    searchController.obscuresBackgroundDuringPresentation = false
    searchController.searchBar.delegate = self // Monitor when the search button is tapped.
    definesPresentationContext = true
  }

  override func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfigurationForItemAt indexPath: IndexPath,
    point: CGPoint
  )
    -> UIContextMenuConfiguration? {
    guard let containableCB = containableAtIndexPathCallback,
          let containable = containableCB(indexPath)
    else { return nil }

    var playContextCb: GetPlayContextCallback?
    if let playContextAtIndexPathCB = playContextAtIndexPathCallback {
      playContextCb = { playContextAtIndexPathCB(indexPath) }
    }
    return createEntityPreviewContextMenuConfiguration(
      for: containable,
      at: indexPath,
      account: containable.account,
      playContextCb: playContextCb
    )
  }

  override func collectionView(
    _ collectionView: UICollectionView,
    willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
    animator: UIContextMenuInteractionCommitAnimating
  ) {
    animator.addCompletion {
      self.performEntityPreviewTransition(for: configuration)
    }
  }
}

// MARK: UISearchResultsUpdating, UISearchBarDelegate, UISearchControllerDelegate

extension BasicCollectionViewController: UISearchResultsUpdating, UISearchBarDelegate,
  UISearchControllerDelegate {
  func updateSearchResults(for searchController: UISearchController) {}

  func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
    searchBar.resignFirstResponder()
  }

  func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
    updateSearchResults(for: searchController)
  }
}

// MARK: - SingleSnapshotFetchedResultsCollectionViewController

@MainActor
class SingleSnapshotFetchedResultsCollectionViewController<ResultType>:
  BasicCollectionViewController,
  @preconcurrency NSFetchedResultsControllerDelegate where ResultType: NSFetchRequestResult {
  var diffableDataSource: BasicUICollectionViewDiffableDataSource?
  var snapshotDidChange: (() -> ())?
  let account: Account
  override var listAccountInfo: AccountInfo? {
    account.info
  }

  init(collectionViewLayout: UICollectionViewLayout, account: Account) {
    self.account = account
    super.init(collectionViewLayout: collectionViewLayout)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    /// Store the data source in an instance property to make sure it's retained.
    diffableDataSource = createDiffableDataSource()
    /// Assign the data source to your collection view.
    collectionView.dataSource = diffableDataSource
  }

  /// need to be overriden in child class
  func createDiffableDataSource() -> BasicUICollectionViewDiffableDataSource {
    fatalError("Should have been overriden in child class")
  }

  /// This will override the NSFetchedResultsController handling of the super class -> Only use snapshots
  func controller(
    _ controller: NSFetchedResultsController<NSFetchRequestResult>,
    didChangeContentWith snapshot: NSDiffableDataSourceSnapshotReference
  ) {
    MainActor.assumeIsolated {
      guard let dataSource = collectionView?.dataSource as? UICollectionViewDiffableDataSource<
        Int,
        NSManagedObjectID
      > else {
        assertionFailure("The data source has not implemented snapshot support while it should")
        return
      }
      var snapshot = snapshot as NSDiffableDataSourceSnapshot<Int, NSManagedObjectID>
      let currentSnapshot = dataSource.snapshot() as NSDiffableDataSourceSnapshot<
        Int,
        NSManagedObjectID
      >

      let reloadIdentifiers: [NSManagedObjectID] = snapshot.itemIdentifiers
        .compactMap { itemIdentifier in
          guard let currentIndex = currentSnapshot.indexOfItem(itemIdentifier),
                let index = snapshot.indexOfItem(itemIdentifier), index == currentIndex else {
            return nil
          }
          guard let existingObject = try? controller.managedObjectContext
            .existingObject(with: itemIdentifier), existingObject.isUpdated else { return nil }
          return itemIdentifier
        }
      snapshot.reconfigureItems(reloadIdentifiers)

      dataSource.apply(
        snapshot as NSDiffableDataSourceSnapshot<Int, NSManagedObjectID>,
        animatingDifferences: false
      )
      self.snapshotDidChange?()
    }
  }
}
