/// The confirmation prompt shown before a Wish is deleted (R8.2, R8.3).
///
/// Every delete entry point (list swipe, list overflow menu, detail AppBar)
/// goes through [showDeleteWishDialog], so the wording and the
/// cancel-is-a-no-op behavior stay identical everywhere.
///
/// Presentation layer only; it performs no write itself. Callers act on the
/// returned boolean.
library wishable.presentation.views.delete_wish_dialog;

import 'package:flutter/material.dart';

/// Asks the user to confirm deleting the Wish titled [title].
///
/// Resolves to `true` only when the user taps Delete. Cancel, tapping the
/// barrier, or the back gesture all resolve to `false`, so the Wish is
/// retained (R8.3).
Future<bool> showDeleteWishDialog(BuildContext context, String title) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) {
      final ColorScheme scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        title: const Text('Delete wish?'),
        content: Text('Delete "$title"? This cannot be undone.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}
