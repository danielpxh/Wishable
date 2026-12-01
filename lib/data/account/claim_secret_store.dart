/// [ClaimSecretStore] — remembers which reservations this device made
/// (sharing spec).
///
/// Each reservation gets a random secret that only the reserving device
/// knows; presenting it is how that device later un-reserves. Secrets are
/// kept in `flutter_secure_storage` next to the account session token, never
/// in the Drift database. The store also remembers the visitor's name so they
/// type it once.
library wishable.data.account.claim_secret_store;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/account/sharing.dart';

/// Persists reservation secrets per share link, and the visitor's name.
abstract interface class ClaimSecretStore {
  /// Claim id -> secret for every reservation this device made on [token].
  Future<Map<String, String>> secretsFor(ShareToken token);

  Future<void> saveSecret(ShareToken token, String claimId, String secret);

  Future<void> removeSecret(ShareToken token, String claimId);

  /// The name this device last reserved under, if any.
  Future<String?> readClaimerName();

  Future<void> saveClaimerName(String name);
}

/// `flutter_secure_storage`-backed [ClaimSecretStore].
///
/// All secrets live under one key as JSON: `{token: {claimId: secret}}`.
/// A corrupt value is treated as empty rather than crashing the list.
final class SecureClaimSecretStore implements ClaimSecretStore {
  SecureClaimSecretStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  static const String _secretsKey = 'wishable.sharing.claims.v1';
  static const String _nameKey = 'wishable.sharing.claimer_name.v1';

  Future<Map<String, Map<String, String>>> _readAll() async {
    final String? raw = await _storage.read(key: _secretsKey);
    if (raw == null || raw.isEmpty) {
      return <String, Map<String, String>>{};
    }
    try {
      final Object? decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) {
        return <String, Map<String, String>>{};
      }
      return <String, Map<String, String>>{
        for (final MapEntry<String, dynamic> share in decoded.entries)
          if (share.value is Map<String, dynamic>)
            share.key: <String, String>{
              for (final MapEntry<String, dynamic> claim
                  in (share.value as Map<String, dynamic>).entries)
                if (claim.value is String) claim.key: claim.value as String,
            },
      };
    } on FormatException {
      return <String, Map<String, String>>{};
    }
  }

  Future<void> _writeAll(Map<String, Map<String, String>> all) async {
    all.removeWhere((String _, Map<String, String> v) => v.isEmpty);
    await _storage.write(key: _secretsKey, value: json.encode(all));
  }

  @override
  Future<Map<String, String>> secretsFor(ShareToken token) async =>
      (await _readAll())[token] ?? <String, String>{};

  @override
  Future<void> saveSecret(
    ShareToken token,
    String claimId,
    String secret,
  ) async {
    final Map<String, Map<String, String>> all = await _readAll();
    (all[token] ??= <String, String>{})[claimId] = secret;
    await _writeAll(all);
  }

  @override
  Future<void> removeSecret(ShareToken token, String claimId) async {
    final Map<String, Map<String, String>> all = await _readAll();
    all[token]?.remove(claimId);
    await _writeAll(all);
  }

  @override
  Future<String?> readClaimerName() => _storage.read(key: _nameKey);

  @override
  Future<void> saveClaimerName(String name) =>
      _storage.write(key: _nameKey, value: name);
}
