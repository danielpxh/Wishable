/// Wire-format helpers shared by the PocketBase adapters.
///
/// The `priority` and `status` Select fields on the backend use fixed string
/// tokens, and PocketBase serializes datetimes as `yyyy-MM-dd HH:mm:ss.SSSZ`.
/// Both the sync adapter and the sharing adapter read and write these, so the
/// mapping lives here once.
library wishable.data.account.remote.pocketbase_codec;

import '../../../domain/lifecycle_status.dart';
import '../../../domain/priority.dart';

/// The backend token for [p].
String priorityToken(Priority p) => switch (p) {
      Priority.low => 'low',
      Priority.medium => 'medium',
      Priority.high => 'high',
    };

/// Parses a backend priority token. Unknown or missing values are `medium`,
/// the app's default priority.
Priority priorityFromToken(String? token) => switch (token) {
      'low' => Priority.low,
      'high' => Priority.high,
      _ => Priority.medium,
    };

/// The backend token for [s]. Note the space in "in progress": it differs
/// from the Dart enum name, which is why the mapping is explicit.
String statusToken(LifecycleStatus s) => switch (s) {
      LifecycleStatus.active => 'active',
      LifecycleStatus.inProgress => 'in progress',
      LifecycleStatus.completed => 'completed',
    };

/// Parses a backend status token. Unknown or missing values are `active`.
LifecycleStatus statusFromToken(String? token) => switch (token) {
      'in progress' => LifecycleStatus.inProgress,
      // Tolerate the legacy camelCase form in case older records exist.
      'inProgress' => LifecycleStatus.inProgress,
      'completed' => LifecycleStatus.completed,
      _ => LifecycleStatus.active,
    };

/// `toString` of [v], or null.
String? asString(Object? v) => v?.toString();

/// Parses a PocketBase datetime into UTC, or null when empty or unset.
///
/// PocketBase writes `yyyy-MM-dd HH:mm:ss.SSSZ` (space-separated); the app
/// writes ISO-8601 (`T`-separated). The space form is normalized to `T` so
/// [DateTime.tryParse] accepts both.
DateTime? parsePbDateTime(Object? raw) {
  final String? s = asString(raw);
  if (s == null || s.isEmpty) {
    return null;
  }
  final String normalized = s.contains('T') ? s : s.replaceFirst(' ', 'T');
  return DateTime.tryParse(normalized)?.toUtc();
}
