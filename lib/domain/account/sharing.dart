/// Shared lists and gift reservations (sharing spec).
///
/// An owner publishes some of their Wishes as a read-only list behind a
/// capability link. Anyone with the link can see the list and reserve
/// ("claim") an item, so two friends never buy the same gift. The owner never
/// sees reservations, which keeps the surprise.
///
/// This library holds the pure parts of that feature: the value types, the
/// projection from local Wishes to published items, the reconcile plan that
/// turns "what the server has" into "what the owner wants published", claimer
/// name rules, and how an item's availability is derived. Network access lives
/// behind `SharingService` in the data layer.
///
/// Pure Dart: no Flutter, no backend SDK.
library wishable.domain.account.sharing;

import 'dart:convert';
import 'dart:math';

import '../lifecycle_status.dart';
import '../priority.dart';
import '../wish.dart';

/// The capability token in a share link. Holding it grants read access to the
/// list and the right to reserve its items.
typedef ShareToken = String;

/// A published list owned by the signed-in user.
final class Share {
  const Share({
    required this.id,
    required this.token,
    required this.title,
    required this.categoryName,
    required this.createdAtUtc,
  });

  /// Backend record id.
  final String id;

  /// The capability token that goes in the share link.
  final ShareToken token;

  /// The list's display title, e.g. "Birthday 2026".
  final String title;

  /// The category this list publishes, or `null` to publish every Wish.
  final String? categoryName;

  /// When the share was created (UTC).
  final DateTime createdAtUtc;

  @override
  bool operator ==(Object other) =>
      other is Share &&
      other.id == id &&
      other.token == token &&
      other.title == title &&
      other.categoryName == categoryName &&
      other.createdAtUtc == createdAtUtc;

  @override
  int get hashCode => Object.hash(id, token, title, categoryName, createdAtUtc);

  @override
  String toString() => 'Share(id: $id, title: $title, category: $categoryName)';
}

/// The fields of a Wish that are published on a list.
///
/// Deliberately a subset: progress, timestamps, images, and the category id
/// stay private. Visitors read published items, never the owner's Wishes.
final class PublishedItem {
  const PublishedItem({
    required this.wishId,
    required this.title,
    required this.description,
    required this.priority,
    required this.status,
    required this.position,
  });

  /// The local Wish this item was published from.
  final String wishId;
  final String title;
  final String? description;
  final Priority priority;
  final LifecycleStatus status;

  /// Display order on the list, starting at 0.
  final int position;

  @override
  bool operator ==(Object other) =>
      other is PublishedItem &&
      other.wishId == wishId &&
      other.title == title &&
      other.description == description &&
      other.priority == priority &&
      other.status == status &&
      other.position == position;

  @override
  int get hashCode =>
      Object.hash(wishId, title, description, priority, status, position);

  @override
  String toString() =>
      'PublishedItem($wishId, "$title", $priority, $status, #$position)';
}

/// An item as stored on the server: a [PublishedItem] plus its record id.
final class SharedItem {
  const SharedItem({required this.id, required this.item});

  /// Backend record id. Reservations reference this.
  final String id;

  /// The published fields.
  final PublishedItem item;

  @override
  bool operator ==(Object other) =>
      other is SharedItem && other.id == id && other.item == item;

  @override
  int get hashCode => Object.hash(id, item);

  @override
  String toString() => 'SharedItem($id, $item)';
}

/// A reservation of one item.
final class Claim {
  const Claim({
    required this.id,
    required this.itemId,
    required this.claimerName,
    required this.createdAtUtc,
  });

  /// Backend record id.
  final String id;

  /// The [SharedItem.id] this reservation is for.
  final String itemId;

  /// The name the visitor gave, shown to other visitors.
  final String claimerName;

  final DateTime createdAtUtc;

  @override
  bool operator ==(Object other) =>
      other is Claim &&
      other.id == id &&
      other.itemId == itemId &&
      other.claimerName == claimerName &&
      other.createdAtUtc == createdAtUtc;

  @override
  int get hashCode => Object.hash(id, itemId, claimerName, createdAtUtc);
}

/// What a visitor's link resolves to.
final class PublicShare {
  const PublicShare({
    required this.title,
    required this.items,
    required this.claims,
    required this.viewerIsOwner,
  });

  final String title;

  /// Items in display order.
  final List<SharedItem> items;

  /// Reservations keyed by [SharedItem.id]. Always empty for the owner, whom
  /// the server does not show reservations to.
  final Map<String, Claim> claims;

  /// Whether the signed-in user owns this list. The UI then hides reserve
  /// actions and explains that reservations are hidden.
  final bool viewerIsOwner;
}

// --- Projection ------------------------------------------------------------

/// Projects [wishes] to the items a list should publish.
///
/// Items are ordered High -> Low priority, then oldest first, then by id so
/// the order is deterministic, and numbered from 0 in that order.
List<PublishedItem> projectForShare(List<Wish> wishes) {
  final List<Wish> ordered = List<Wish>.of(wishes)
    ..sort((Wish a, Wish b) {
      final int byPriority = b.priority.index.compareTo(a.priority.index);
      if (byPriority != 0) return byPriority;
      final int byAge = a.createdAtUtc.compareTo(b.createdAtUtc);
      if (byAge != 0) return byAge;
      return a.id.compareTo(b.id);
    });
  return <PublishedItem>[
    for (int i = 0; i < ordered.length; i++)
      PublishedItem(
        wishId: ordered[i].id,
        title: ordered[i].title,
        description: _blankToNull(ordered[i].description),
        priority: ordered[i].priority,
        status: ordered[i].status,
        position: i,
      ),
  ];
}

String? _blankToNull(String? s) => (s == null || s.trim().isEmpty) ? null : s;

// --- Reconcile -------------------------------------------------------------

/// The changes that turn the server's items into the desired items.
final class PublishPlan {
  const PublishPlan({
    required this.creates,
    required this.updates,
    required this.deletes,
  });

  /// Items to add to the list.
  final List<PublishedItem> creates;

  /// Existing items whose published fields changed, keyed by record id.
  final Map<String, PublishedItem> updates;

  /// Record ids of items that are no longer published. Deleting an item also
  /// removes its reservation on the server.
  final List<String> deletes;

  /// Whether the list is already up to date.
  bool get isEmpty => creates.isEmpty && updates.isEmpty && deletes.isEmpty;

  /// Total number of server writes this plan makes.
  int get changeCount => creates.length + updates.length + deletes.length;
}

/// Plans how to make [existing] match [desired], matching items by Wish id.
///
/// Unchanged items are left alone, so republishing an up-to-date list writes
/// nothing and keeps existing reservations attached. If [existing] somehow
/// holds two records for one Wish, the extra one is deleted.
PublishPlan planPublish({
  required List<PublishedItem> desired,
  required List<SharedItem> existing,
}) {
  final Map<String, SharedItem> byWish = <String, SharedItem>{};
  final List<String> deletes = <String>[];
  for (final SharedItem s in existing) {
    if (byWish.containsKey(s.item.wishId)) {
      deletes.add(s.id);
    } else {
      byWish[s.item.wishId] = s;
    }
  }

  final List<PublishedItem> creates = <PublishedItem>[];
  final Map<String, PublishedItem> updates = <String, PublishedItem>{};
  final Set<String> wanted = <String>{};
  for (final PublishedItem item in desired) {
    wanted.add(item.wishId);
    final SharedItem? current = byWish[item.wishId];
    if (current == null) {
      creates.add(item);
    } else if (current.item != item) {
      updates[current.id] = item;
    }
  }
  for (final SharedItem s in byWish.values) {
    if (!wanted.contains(s.item.wishId)) {
      deletes.add(s.id);
    }
  }
  return PublishPlan(creates: creates, updates: updates, deletes: deletes);
}

// --- Visitors --------------------------------------------------------------

/// Longest claimer name accepted, matching the server's field limit.
const int kMaxClaimerNameLength = 40;

/// Trims [raw] and collapses inner runs of whitespace to single spaces.
String normalizeClaimerName(String raw) =>
    raw.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Returns why [raw] is not an acceptable claimer name, or `null` if it is.
/// Validates the normalized form.
String? validateClaimerName(String raw) {
  final String name = normalizeClaimerName(raw);
  if (name.isEmpty) {
    return 'Enter your name so others know this is taken.';
  }
  if (name.length > kMaxClaimerNameLength) {
    return 'Keep your name to $kMaxClaimerNameLength characters or fewer.';
  }
  return null;
}

/// Generates the secret that lets this device un-reserve a claim later.
///
/// 32 random bytes from a cryptographically secure source, base64url-encoded
/// without padding (43 characters). The server stores it in a field the API
/// never returns.
String generateClaimSecret({Random? random}) {
  final Random rng = random ?? Random.secure();
  final List<int> bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// How an item looks to a visitor.
sealed class ItemAvailability {
  const ItemAvailability();
}

/// Nobody has reserved the item yet.
final class Available extends ItemAvailability {
  const Available();
}

/// This device reserved the item and can undo it.
final class ReservedByMe extends ItemAvailability {
  const ReservedByMe(this.claimId);
  final String claimId;
}

/// Someone else reserved the item.
final class ReservedByOther extends ItemAvailability {
  const ReservedByOther(this.claimerName);
  final String claimerName;
}

/// The owner marked the item fulfilled, so it can no longer be reserved.
final class Fulfilled extends ItemAvailability {
  const Fulfilled();
}

/// Derives how [item] looks to a visitor, given its reservation [claim] (if
/// any) and the claim ids this device holds secrets for.
///
/// Fulfilled wins over reserved: once the owner has the item, who reserved it
/// no longer matters.
ItemAvailability availabilityOf(
  SharedItem item, {
  required Claim? claim,
  required Set<String> myClaimIds,
}) {
  if (item.item.status == LifecycleStatus.completed) {
    return const Fulfilled();
  }
  if (claim == null) {
    return const Available();
  }
  if (myClaimIds.contains(claim.id)) {
    return ReservedByMe(claim.id);
  }
  return ReservedByOther(claim.claimerName);
}

/// The outcome of a reserve or un-reserve attempt.
sealed class ReservationResult {
  const ReservationResult();
}

/// The reservation (or its removal) went through.
final class ReservationDone extends ReservationResult {
  const ReservationDone();
}

/// Someone else reserved the item first. The list has been refreshed.
final class ReservationConflict extends ReservationResult {
  const ReservationConflict();
}

/// The attempt failed; [message] is safe to show the user.
final class ReservationFailed extends ReservationResult {
  const ReservationFailed(this.message);
  final String message;
}
