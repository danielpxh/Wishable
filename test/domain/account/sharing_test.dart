// Tests for the pure sharing domain (sharing spec): projection ordering,
// publish reconcile planning, item availability, claimer-name rules, and claim
// secret generation.
//
// Exercises lib/domain/account/sharing.dart directly — pure Dart, no backend,
// no database, no Flutter.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:wishable/domain/account/sharing.dart';
import 'package:wishable/domain/lifecycle_status.dart';
import 'package:wishable/domain/priority.dart';
import 'package:wishable/domain/wish.dart';

Wish _wish(
  String id, {
  String title = 'T',
  String? description,
  Priority priority = Priority.medium,
  LifecycleStatus status = LifecycleStatus.active,
  DateTime? created,
}) =>
    Wish(
      id: id,
      title: title,
      description: description,
      categoryId: 'cat',
      priority: priority,
      status: status,
      progress: 0,
      createdAtUtc: created ?? DateTime.utc(2026, 1, 1),
      updatedAtUtc: created ?? DateTime.utc(2026, 1, 1),
    );

SharedItem _shared(String recordId, PublishedItem item) =>
    SharedItem(id: recordId, item: item);

PublishedItem _item(
  String wishId, {
  String title = 'T',
  Priority priority = Priority.medium,
  LifecycleStatus status = LifecycleStatus.active,
  int position = 0,
  String? description,
}) =>
    PublishedItem(
      wishId: wishId,
      title: title,
      description: description,
      priority: priority,
      status: status,
      position: position,
    );

Claim _claim(String id, String itemId, {String name = 'Sam'}) => Claim(
      id: id,
      itemId: itemId,
      claimerName: name,
      createdAtUtc: DateTime.utc(2026, 1, 1),
    );

void main() {
  group('projectForShare', () {
    test('orders High -> Low priority, then oldest first, then by id, '
        'and numbers positions densely from 0', () {
      final List<Wish> wishes = <Wish>[
        _wish('c', priority: Priority.low, created: DateTime.utc(2026, 1, 1)),
        _wish('b', priority: Priority.high, created: DateTime.utc(2026, 1, 3)),
        _wish('a', priority: Priority.high, created: DateTime.utc(2026, 1, 2)),
        _wish('d', priority: Priority.medium, created: DateTime.utc(2026, 1, 1)),
      ];

      final List<PublishedItem> items = projectForShare(wishes);

      // High (a before b by age), then medium (d), then low (c).
      expect(items.map((PublishedItem i) => i.wishId), <String>['a', 'b', 'd', 'c']);
      // Positions are dense and start at 0.
      expect(items.map((PublishedItem i) => i.position), <int>[0, 1, 2, 3]);
    });

    test('breaks a full tie (same priority + age) deterministically by id', () {
      final DateTime t = DateTime.utc(2026, 5, 5);
      final List<PublishedItem> items = projectForShare(<Wish>[
        _wish('z', priority: Priority.medium, created: t),
        _wish('a', priority: Priority.medium, created: t),
      ]);
      expect(items.map((PublishedItem i) => i.wishId), <String>['a', 'z']);
    });

    test('blank/whitespace descriptions are published as null', () {
      final List<PublishedItem> items = projectForShare(<Wish>[
        _wish('a', description: '   '),
        _wish('b', description: 'real'),
        _wish('c'),
      ]);
      final Map<String, PublishedItem> byId = <String, PublishedItem>{
        for (final PublishedItem i in items) i.wishId: i,
      };
      expect(byId['a']!.description, isNull);
      expect(byId['b']!.description, 'real');
      expect(byId['c']!.description, isNull);
    });
  });

  group('planPublish', () {
    test('an up-to-date list produces an empty plan (no writes, '
        'reservations preserved)', () {
      final PublishedItem a = _item('a', position: 0);
      final PublishedItem b = _item('b', position: 1);
      final PublishPlan plan = planPublish(
        desired: <PublishedItem>[a, b],
        existing: <SharedItem>[_shared('r1', a), _shared('r2', b)],
      );
      expect(plan.isEmpty, isTrue);
      expect(plan.changeCount, 0);
    });

    test('new desired items are creates; vanished ones are deletes', () {
      final PublishedItem keep = _item('keep', position: 0);
      final PublishedItem add = _item('add', position: 1);
      final PublishPlan plan = planPublish(
        desired: <PublishedItem>[keep, add],
        existing: <SharedItem>[
          _shared('r-keep', keep),
          _shared('r-gone', _item('gone', position: 1)),
        ],
      );
      expect(plan.creates.map((PublishedItem i) => i.wishId), <String>['add']);
      expect(plan.deletes, <String>['r-gone']);
      expect(plan.updates, isEmpty);
    });

    test('a changed field becomes an update keyed by the existing record id', () {
      final PublishedItem before = _item('a', title: 'Old', position: 0);
      final PublishedItem after = _item('a', title: 'New', position: 0);
      final PublishPlan plan = planPublish(
        desired: <PublishedItem>[after],
        existing: <SharedItem>[_shared('rec-a', before)],
      );
      expect(plan.creates, isEmpty);
      expect(plan.deletes, isEmpty);
      expect(plan.updates, <String, PublishedItem>{'rec-a': after});
    });

    test('a duplicate record for one Wish is scheduled for deletion', () {
      final PublishedItem a = _item('a', position: 0);
      final PublishPlan plan = planPublish(
        desired: <PublishedItem>[a],
        existing: <SharedItem>[_shared('r1', a), _shared('r2', a)],
      );
      // One record stays, the extra is deleted; the kept one is unchanged.
      expect(plan.deletes, <String>['r2']);
      expect(plan.creates, isEmpty);
      expect(plan.updates, isEmpty);
    });
  });

  group('availabilityOf', () {
    test('a completed item is Fulfilled regardless of any claim', () {
      final SharedItem item = _shared(
        'r1',
        _item('a', status: LifecycleStatus.completed),
      );
      final ItemAvailability a = availabilityOf(
        item,
        claim: _claim('c1', 'r1'),
        myClaimIds: <String>{'c1'},
      );
      expect(a, isA<Fulfilled>());
    });

    test('no claim -> Available', () {
      final ItemAvailability a = availabilityOf(
        _shared('r1', _item('a')),
        claim: null,
        myClaimIds: const <String>{},
      );
      expect(a, isA<Available>());
    });

    test('a claim this device holds -> ReservedByMe', () {
      final ItemAvailability a = availabilityOf(
        _shared('r1', _item('a')),
        claim: _claim('c1', 'r1'),
        myClaimIds: <String>{'c1'},
      );
      expect(a, isA<ReservedByMe>());
      expect((a as ReservedByMe).claimId, 'c1');
    });

    test("another device's claim -> ReservedByOther with the claimer name", () {
      final ItemAvailability a = availabilityOf(
        _shared('r1', _item('a')),
        claim: _claim('c1', 'r1', name: 'Alex'),
        myClaimIds: const <String>{},
      );
      expect(a, isA<ReservedByOther>());
      expect((a as ReservedByOther).claimerName, 'Alex');
    });
  });

  group('claimer name', () {
    test('normalize trims and collapses internal whitespace', () {
      expect(normalizeClaimerName('  Jo   Ann  '), 'Jo Ann');
      expect(normalizeClaimerName('Sam\t\nLee'), 'Sam Lee');
    });

    test('empty (after normalization) is rejected', () {
      expect(validateClaimerName('   '), isNotNull);
      expect(validateClaimerName(''), isNotNull);
    });

    test('a name at the length cap is accepted; one over is rejected', () {
      final String atCap = 'a' * kMaxClaimerNameLength;
      final String overCap = 'a' * (kMaxClaimerNameLength + 1);
      expect(validateClaimerName(atCap), isNull);
      expect(validateClaimerName(overCap), isNotNull);
    });

    test('length is measured on the normalized form', () {
      // Surrounding whitespace should not count toward the cap.
      final String padded = '  ${'a' * kMaxClaimerNameLength}  ';
      expect(validateClaimerName(padded), isNull);
    });
  });

  group('generateClaimSecret', () {
    test('is 43 base64url chars with no padding', () {
      final String secret = generateClaimSecret(random: Random(1));
      expect(secret.length, 43);
      expect(secret.contains('='), isFalse);
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(secret), isTrue);
    });

    test('is deterministic given a seeded Random (for tests) and differs '
        'across draws', () {
      final String a = generateClaimSecret(random: Random(42));
      final String b = generateClaimSecret(random: Random(42));
      final Random seq = Random(7);
      final String c = generateClaimSecret(random: seq);
      final String d = generateClaimSecret(random: seq);
      expect(a, b); // same seed -> same secret
      expect(c, isNot(d)); // consecutive draws from one RNG differ
    });
  });
}
