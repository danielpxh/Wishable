/// Controllers for shared lists (sharing spec).
///
/// - [ShareController] is the owner's view: their lists, plus create, publish
///   and revoke.
/// - [PublicShareController] is a visitor's view of one list, keyed by the
///   token from the link, plus reserve and un-reserve.
///
/// Both depend only on the backend-agnostic [SharingService] and
/// [ClaimSecretStore] interfaces and on the pure planning code in the domain.
/// Neither imports the backend SDK.
library wishable.application.account.share_controller;

import 'package:riverpod/riverpod.dart';

import '../../data/account/claim_secret_store.dart';
import '../../data/account/sharing_service.dart';
import '../../domain/account/accounts.dart';
import '../../domain/category.dart';
import '../../domain/wish.dart';
import '../providers.dart';
import 'account_providers.dart';

/// Longest list title accepted, matching the server's field limit.
const int kMaxShareTitleLength = 80;

/// Returns why [raw] is not an acceptable list title, or `null` if it is.
String? validateShareTitle(String raw) {
  final String title = raw.trim();
  if (title.isEmpty) {
    return 'Give the list a name, like "Birthday 2026".';
  }
  if (title.length > kMaxShareTitleLength) {
    return 'Keep the name to $kMaxShareTitleLength characters or fewer.';
  }
  return null;
}

/// The owner's shared lists, newest first.
final AutoDisposeAsyncNotifierProvider<ShareController, List<Share>>
    shareControllerProvider =
    AsyncNotifierProvider.autoDispose<ShareController, List<Share>>(
  ShareController.new,
  name: 'account.shareControllerProvider',
);

/// Lists, publishes and revokes the signed-in owner's shared lists.
final class ShareController extends AutoDisposeAsyncNotifier<List<Share>> {
  SharingService get _sharing => ref.read(sharingServiceProvider);

  @override
  Future<List<Share>> build() async {
    final SharingService sharing = ref.watch(sharingServiceProvider);
    final bool signedIn = ref.watch(accountControllerProvider) is SignedIn;
    if (!sharing.isAvailable || !signedIn) {
      return const <Share>[];
    }
    return sharing.listMyShares();
  }

  /// Reloads the owner's lists.
  Future<void> refresh() async {
    state = const AsyncLoading<List<Share>>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  /// Creates a list titled [title] that publishes [categoryName] (or every
  /// Wish when `null`), publishes it straight away, and returns it with the
  /// number of Wishes now on it.
  Future<({Share share, int itemCount})> create({
    required String title,
    String? categoryName,
  }) async {
    final String? invalid = validateShareTitle(title);
    if (invalid != null) {
      throw SharingFailure(invalid);
    }
    final Share share = await _sharing.createShare(
      title: title.trim(),
      categoryName: categoryName,
    );
    final int count = await _publish(share);
    await refresh();
    return (share: share, itemCount: count);
  }

  /// Brings [share]'s published items in line with the local Wishes and
  /// returns how many items changed. Items that did not change keep their
  /// reservations.
  Future<int> publish(Share share) => _publish(share);

  /// Deletes [share]; the link stops working and its reservations are
  /// discarded.
  Future<void> revoke(Share share) async {
    await _sharing.revokeShare(share);
    await refresh();
  }

  Future<int> _publish(Share share) async {
    final List<Wish> wishes = wishesForShare(
      share,
      allWishes: await ref.read(wishRepositoryProvider).getAll(),
      categories: await ref.read(categoryRepositoryProvider).getAll(),
    );
    final PublishPlan plan = planPublish(
      desired: projectForShare(wishes),
      existing: await _sharing.listItems(share),
    );
    if (plan.isEmpty) {
      return 0;
    }
    await _sharing.applyPlan(share, plan);
    return plan.changeCount;
  }
}

/// The local Wishes that [share] publishes: every Wish, or only those in the
/// category named by [Share.categoryName].
///
/// A list whose category was since deleted or renamed publishes nothing,
/// rather than falling back to every Wish.
List<Wish> wishesForShare(
  Share share, {
  required List<Wish> allWishes,
  required List<Category> categories,
}) {
  final String? name = share.categoryName;
  if (name == null) {
    return allWishes;
  }
  final Set<String> ids = <String>{
    for (final Category c in categories)
      if (c.name == name) c.id,
  };
  return <Wish>[
    for (final Wish w in allWishes)
      if (ids.contains(w.categoryId)) w,
  ];
}

// --- Visitor ---------------------------------------------------------------

/// A visitor's view of one shared list.
final class PublicShareState {
  const PublicShareState({
    required this.share,
    required this.mySecrets,
    required this.claimerName,
  });

  final PublicShare share;

  /// Claim id -> secret for reservations this device made on the list.
  final Map<String, String> mySecrets;

  /// The name this device last reserved under, to prefill the prompt.
  final String? claimerName;

  /// How [item] looks to this visitor.
  ItemAvailability availabilityFor(SharedItem item) => availabilityOf(
        item,
        claim: share.claims[item.id],
        myClaimIds: mySecrets.keys.toSet(),
      );
}

/// One shared list, keyed by the token from its link.
final AutoDisposeAsyncNotifierProviderFamily<PublicShareController,
        PublicShareState, ShareToken> publicShareControllerProvider =
    AsyncNotifierProvider.autoDispose
        .family<PublicShareController, PublicShareState, ShareToken>(
  PublicShareController.new,
  name: 'account.publicShareControllerProvider',
);

/// Loads a shared list for a visitor and reserves or un-reserves its items.
final class PublicShareController
    extends AutoDisposeFamilyAsyncNotifier<PublicShareState, ShareToken> {
  SharingService get _sharing => ref.read(sharingServiceProvider);
  ClaimSecretStore get _secrets => ref.read(claimSecretStoreProvider);

  @override
  Future<PublicShareState> build(ShareToken token) => _load(token);

  Future<PublicShareState> _load(ShareToken token) async {
    final PublicShare share = await ref.read(sharingServiceProvider).openShare(
          token,
        );
    final ClaimSecretStore store = ref.read(claimSecretStoreProvider);
    final Map<String, String> stored = await store.secretsFor(token);

    // Forget secrets for reservations that no longer exist (un-reserved
    // elsewhere, item removed, or the owner fulfilled it).
    final Set<String> live = <String>{
      for (final Claim c in share.claims.values) c.id,
    };
    final Map<String, String> mine = <String, String>{};
    for (final MapEntry<String, String> e in stored.entries) {
      if (live.contains(e.key)) {
        mine[e.key] = e.value;
      } else if (!share.viewerIsOwner) {
        await store.removeSecret(token, e.key);
      }
    }
    return PublicShareState(
      share: share,
      mySecrets: mine,
      claimerName: await store.readClaimerName(),
    );
  }

  /// Reloads the list from the server.
  Future<void> refresh() async {
    state = const AsyncLoading<PublicShareState>().copyWithPrevious(state);
    state = await AsyncValue.guard(() => _load(arg));
  }

  /// Reserves [itemId] under [claimerName].
  ///
  /// The server's unique index decides races: when someone else reserved the
  /// item first this returns [ReservationConflict] and reloads the list so the
  /// visitor sees who did. The claim secret is saved before anything else, so
  /// a reservation this device made can always be undone from it.
  Future<ReservationResult> reserve(
    String itemId, {
    required String claimerName,
  }) async {
    final String? invalid = validateClaimerName(claimerName);
    if (invalid != null) {
      return ReservationFailed(invalid);
    }
    final String name = normalizeClaimerName(claimerName);
    final String secret = generateClaimSecret();
    try {
      final Claim claim = await _sharing.reserve(
        arg,
        itemId: itemId,
        claimerName: name,
        secret: secret,
      );
      await _secrets.saveSecret(arg, claim.id, secret);
      await _secrets.saveClaimerName(name);
      await refresh();
      return const ReservationDone();
    } on AlreadyReserved {
      await refresh();
      return const ReservationConflict();
    } on SharingException catch (e) {
      await refresh();
      return ReservationFailed(e.message);
    }
  }

  /// Removes this device's reservation [claimId].
  Future<ReservationResult> unreserve(String claimId) async {
    final PublicShareState? current = state.valueOrNull;
    final String? secret = current?.mySecrets[claimId];
    if (secret == null) {
      return const ReservationFailed(
        'Only the device that reserved this can undo it.',
      );
    }
    try {
      await _sharing.unreserve(arg, claimId: claimId, secret: secret);
      await _secrets.removeSecret(arg, claimId);
      await refresh();
      return const ReservationDone();
    } on SharingException catch (e) {
      return ReservationFailed(e.message);
    }
  }
}
