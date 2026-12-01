/// [PocketbaseSharingService] — the PocketBase [SharingService] adapter
/// (sharing spec).
///
/// Talks to three collections created by
/// `pocketbase/pb_migrations/*_created_sharing.js`:
///
///   - `shares`       one record per list; `token` is server-generated.
///   - `share_items`  the published copy of each Wish on a list.
///   - `claims`       reservations; a unique index on `item` allows one each.
///
/// Visitors prove access with the share token in an `X-Share-Token` header
/// and, to un-reserve, the claim secret in `X-Claim-Secret`. Headers keep the
/// tokens out of URLs and server access logs. The collection API rules check
/// both, and `scripts/verify-sharing-rules.ps1` tests those rules against a
/// real server.
library wishable.data.account.remote.pocketbase_sharing_service;

import 'package:pocketbase/pocketbase.dart';

import '../../../domain/account/sharing.dart';
import '../sharing_service.dart';
import 'pocketbase_codec.dart';

/// Header carrying the share token. Rules read it as
/// `@request.headers.x_share_token`.
const String kShareTokenHeader = 'X-Share-Token';

/// Header carrying a reservation's secret. Rules read it as
/// `@request.headers.x_claim_secret`.
const String kClaimSecretHeader = 'X-Claim-Secret';

/// PocketBase-backed shared lists and reservations.
final class PocketbaseSharingService implements SharingService {
  PocketbaseSharingService(this._pb);

  final PocketBase _pb;

  RecordService get _shares => _pb.collection('shares');
  RecordService get _items => _pb.collection('share_items');
  RecordService get _claims => _pb.collection('claims');

  String? get _userId {
    final RecordModel? record = _pb.authStore.record;
    return (_pb.authStore.isValid && record != null) ? record.id : null;
  }

  String get _requireUserId {
    final String? id = _userId;
    if (id == null) {
      throw const SharingFailure('Sign in to manage shared lists.');
    }
    return id;
  }

  @override
  bool get isAvailable => true;

  // --- Owner ---------------------------------------------------------------

  @override
  Future<List<Share>> listMyShares() => _guard(() async {
        final List<RecordModel> records = await _shares.getFullList(
          filter: _pb.filter('owner = {:owner}', <String, dynamic>{
            'owner': _requireUserId,
          }),
          sort: '-created',
        );
        return records.map(_toShare).toList(growable: false);
      });

  @override
  Future<Share> createShare({
    required String title,
    String? categoryName,
  }) =>
      _guard(() async {
        final RecordModel record = await _shares.create(
          body: <String, dynamic>{
            'owner': _requireUserId,
            'title': title,
            'categoryName': categoryName ?? '',
          },
        );
        return _toShare(record);
      });

  @override
  Future<List<SharedItem>> listItems(Share share) => _guard(() async {
        final List<RecordModel> records = await _items.getFullList(
          filter: _pb.filter('share = {:share}', <String, dynamic>{
            'share': share.id,
          }),
          sort: 'position',
        );
        return records.map(_toSharedItem).toList(growable: false);
      });

  @override
  Future<void> applyPlan(Share share, PublishPlan plan) => _guard(() async {
        // Deletes first, so a create never collides with a stale record on
        // the unique (share, wishId) index.
        for (final String id in plan.deletes) {
          await _items.delete(id);
        }
        for (final MapEntry<String, PublishedItem> e in plan.updates.entries) {
          await _items.update(e.key, body: _itemBody(e.value));
        }
        for (final PublishedItem item in plan.creates) {
          await _items.create(
            body: <String, dynamic>{'share': share.id, ..._itemBody(item)},
          );
        }
      });

  @override
  Future<void> revokeShare(Share share) => _guard(() async {
        await _shares.delete(share.id);
      });

  // --- Visitor -------------------------------------------------------------

  @override
  Future<PublicShare> openShare(ShareToken token) => _guard(() async {
        final Map<String, String> headers = <String, String>{
          kShareTokenHeader: token,
        };
        // The list rule only returns the share whose token matches the
        // header, so no filter on the token itself is needed (or wanted: it
        // would put the token in the URL).
        final ResultList<RecordModel> found = await _shares.getList(
          perPage: 1,
          skipTotal: true,
          headers: headers,
        );
        if (found.items.isEmpty) {
          throw const ShareNotFound();
        }
        final RecordModel share = found.items.first;
        final bool viewerIsOwner =
            _userId != null && asString(share.data['owner']) == _userId;

        final List<RecordModel> items = await _items.getFullList(
          filter: _pb.filter('share = {:share}', <String, dynamic>{
            'share': share.id,
          }),
          sort: 'position',
          headers: headers,
        );

        // The server shows the owner no reservations anyway; skipping the
        // request avoids even asking.
        final Map<String, Claim> claims = <String, Claim>{};
        if (!viewerIsOwner) {
          final List<RecordModel> records = await _claims.getFullList(
            filter: _pb.filter('item.share = {:share}', <String, dynamic>{
              'share': share.id,
            }),
            headers: headers,
          );
          for (final RecordModel r in records) {
            final Claim claim = _toClaim(r);
            claims[claim.itemId] = claim;
          }
        }

        return PublicShare(
          title: asString(share.data['title']) ?? '',
          items: items.map(_toSharedItem).toList(growable: false),
          claims: claims,
          viewerIsOwner: viewerIsOwner,
        );
      });

  @override
  Future<Claim> reserve(
    ShareToken token, {
    required String itemId,
    required String claimerName,
    required String secret,
  }) =>
      _guard(() async {
        final RecordModel record = await _claims.create(
          body: <String, dynamic>{'item': itemId, 'claimerName': claimerName},
          headers: <String, String>{
            kShareTokenHeader: token,
            kClaimSecretHeader: secret,
          },
        );
        return _toClaim(record);
      });

  @override
  Future<void> unreserve(
    ShareToken token, {
    required String claimId,
    required String secret,
  }) =>
      _guard(() async {
        try {
          await _claims.delete(
            claimId,
            headers: <String, String>{
              kShareTokenHeader: token,
              kClaimSecretHeader: secret,
            },
          );
        } on ClientException catch (e) {
          // Already gone: the owner revoked the list, fulfilled the item, or
          // this device un-reserved from another tab.
          if (e.statusCode != 404) rethrow;
        }
      });

  // --- Mapping -------------------------------------------------------------

  Map<String, dynamic> _itemBody(PublishedItem item) => <String, dynamic>{
        'wishId': item.wishId,
        'title': item.title,
        'description': item.description ?? '',
        'priority': priorityToken(item.priority),
        'status': statusToken(item.status),
        'position': item.position,
      };

  Share _toShare(RecordModel r) {
    final String category = asString(r.data['categoryName']) ?? '';
    return Share(
      id: r.id,
      token: asString(r.data['token']) ?? '',
      title: asString(r.data['title']) ?? '',
      categoryName: category.isEmpty ? null : category,
      createdAtUtc:
          parsePbDateTime(r.data['created']) ?? DateTime.now().toUtc(),
    );
  }

  SharedItem _toSharedItem(RecordModel r) {
    final String description = asString(r.data['description']) ?? '';
    return SharedItem(
      id: r.id,
      item: PublishedItem(
        wishId: asString(r.data['wishId']) ?? '',
        title: asString(r.data['title']) ?? '',
        description: description.isEmpty ? null : description,
        priority: priorityFromToken(asString(r.data['priority'])),
        status: statusFromToken(asString(r.data['status'])),
        position: (r.data['position'] as num?)?.toInt() ?? 0,
      ),
    );
  }

  Claim _toClaim(RecordModel r) => Claim(
        id: r.id,
        itemId: asString(r.data['item']) ?? '',
        claimerName: asString(r.data['claimerName']) ?? '',
        createdAtUtc:
            parsePbDateTime(r.data['created']) ?? DateTime.now().toUtc(),
      );

  /// Runs [body], translating SDK errors into [SharingException]s.
  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on SharingException {
      rethrow;
    } catch (error) {
      throw mapSharingError(error);
    }
  }
}

/// Translates a PocketBase SDK error into a [SharingException].
///
/// - Status 0: the request never reached the server ([SharingOffline]).
/// - 400 with `validation_not_unique` on `item`: the unique index on
///   `claims.item` rejected a second reservation ([AlreadyReserved]).
/// - Any other 400 on a claim: the create rule refused it, e.g. a fulfilled
///   item or the owner reserving their own item ([ReservationRejected]).
/// - 404: the record is not visible with this token ([ShareNotFound]).
SharingException mapSharingError(Object error) {
  if (error is! ClientException) {
    return const SharingFailure('Something went wrong. Please try again.');
  }
  if (error.statusCode == 0) {
    return const SharingOffline();
  }
  final Object? data = error.response['data'];
  if (error.statusCode == 400 && data is Map<String, dynamic>) {
    final Object? item = data['item'];
    if (item is Map<String, dynamic> && item['code'] == 'validation_not_unique') {
      return const AlreadyReserved();
    }
    if (error.url?.path.contains('/collections/claims/') ?? false) {
      return const ReservationRejected();
    }
  }
  if (error.statusCode == 404) {
    return const ShareNotFound();
  }
  final Object? message = error.response['message'];
  return SharingFailure(
    message is String && message.isNotEmpty
        ? message
        : 'Something went wrong. Please try again.',
  );
}
