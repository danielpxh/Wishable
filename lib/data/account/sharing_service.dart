/// The [SharingService] abstract interface (sharing spec).
///
/// Backend-agnostic boundary for shared lists and reservations. The
/// application layer depends on this interface only; the PocketBase adapter
/// under `data/account/remote/` is the only implementation that talks to a
/// server, and an inert one is used when no backend is configured.
///
/// Owner operations require a signed-in account. Visitor operations need only
/// the share token from the link, so a friend can reserve a gift without an
/// account.
library wishable.data.account.sharing_service;

import '../../domain/account/sharing.dart';

/// Base type for sharing failures. Every subtype carries a [message] that is
/// safe to show the user.
sealed class SharingException implements Exception {
  const SharingException(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The link's token matches no list, or the owner revoked it.
final class ShareNotFound extends SharingException {
  const ShareNotFound()
      : super('This list is no longer shared, or the link is incomplete.');
}

/// Another visitor reserved the item first.
final class AlreadyReserved extends SharingException {
  const AlreadyReserved() : super('Someone else just reserved this.');
}

/// The server refused the reservation, e.g. because the item was fulfilled or
/// the viewer owns the list.
final class ReservationRejected extends SharingException {
  const ReservationRejected() : super('This item can no longer be reserved.');
}

/// The device could not reach the server.
final class SharingOffline extends SharingException {
  const SharingOffline()
      : super('You appear to be offline. Check your connection and try again.');
}

/// Sharing is not configured on this build.
final class SharingNotConfigured extends SharingException {
  const SharingNotConfigured()
      : super('Sharing is not set up on this version of Wishable.');
}

/// Any other failure.
final class SharingFailure extends SharingException {
  const SharingFailure(super.message);
}

/// Publishes lists and manages reservations. Methods throw
/// [SharingException] on failure.
abstract interface class SharingService {
  /// Whether a backend is configured. When false, every other method throws
  /// [SharingNotConfigured].
  bool get isAvailable;

  // --- Owner (signed in) ---------------------------------------------------

  /// The signed-in user's lists, newest first.
  Future<List<Share>> listMyShares();

  /// Creates an empty list. The server generates the token.
  /// [categoryName] `null` means the list publishes every Wish.
  Future<Share> createShare({required String title, String? categoryName});

  /// The items currently published on [share].
  Future<List<SharedItem>> listItems(Share share);

  /// Applies [plan] to [share]'s published items.
  Future<void> applyPlan(Share share, PublishPlan plan);

  /// Deletes [share]. Its items and reservations go with it, and the link
  /// stops working.
  Future<void> revokeShare(Share share);

  // --- Visitor (token from the link) ---------------------------------------

  /// Loads the list behind [token]. Throws [ShareNotFound] if none.
  Future<PublicShare> openShare(ShareToken token);

  /// Reserves item [itemId] on the list behind [token] for [claimerName].
  /// [secret] is what later proves this device may un-reserve it.
  /// Throws [AlreadyReserved] when someone else got there first.
  Future<Claim> reserve(
    ShareToken token, {
    required String itemId,
    required String claimerName,
    required String secret,
  });

  /// Removes reservation [claimId], proving ownership with [secret].
  /// Succeeds quietly if the reservation is already gone.
  Future<void> unreserve(
    ShareToken token, {
    required String claimId,
    required String secret,
  });
}
