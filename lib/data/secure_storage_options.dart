/// Hardened `flutter_secure_storage` platform options shared by every secure
/// store in the app (the app-lock verifier, the account session token, and
/// gift-reservation claim secrets).
///
/// Centralised so the three stores cannot drift apart on their protection
/// level. Lives in the data layer — the only layer permitted to reference the
/// secure-storage plugin.
///
/// Rationale:
///   - Android: `EncryptedSharedPreferences` so values are encrypted at rest
///     with a Keystore-backed key.
///   - iOS/macOS: `KeychainAccessibility.first_unlock_this_device`. The
///     `*_this_device` variant keeps the Keychain item OUT of iCloud/device
///     backups, so an app-lock secret, session token, or claim secret can
///     never leave the device in a backup. `first_unlock` (vs `unlocked`)
///     lets background work after the first unlock still read the value.
library wishable.data.secure_storage_options;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Android: Keystore-backed encrypted shared preferences.
const AndroidOptions kSecureAndroidOptions =
    AndroidOptions(encryptedSharedPreferences: true);

/// iOS: device-only Keychain item, excluded from backups.
const IOSOptions kSecureIosOptions = IOSOptions(
  accessibility: KeychainAccessibility.first_unlock_this_device,
);

/// macOS: device-only Keychain item, excluded from backups.
const MacOsOptions kSecureMacOptions = MacOsOptions(
  accessibility: KeychainAccessibility.first_unlock_this_device,
);

/// A [FlutterSecureStorage] configured with the hardened options above.
FlutterSecureStorage hardenedSecureStorage() => const FlutterSecureStorage(
      aOptions: kSecureAndroidOptions,
      iOptions: kSecureIosOptions,
      mOptions: kSecureMacOptions,
    );
