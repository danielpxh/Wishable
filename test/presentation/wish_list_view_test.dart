// Feature: wishable — widget tests for the card-based lifecycle list.
//
// Covers three contracts of [WishListView] (via [AllWishesView]):
//
//   1. **Cards render each Wish (R9.1):** one card per Wish with its title,
//      resolved category name, and priority. An unfinished Wish shows its
//      progress percentage in a ring; a completed Wish shows a "Fulfilled"
//      badge instead.
//   2. **Tap opens detail (R9.5):** tapping a card navigates to that Wish's
//      detail route.
//   3. **Delete is confirmation-gated (R8.2, R8.3):** choosing Delete from the
//      overflow menu prompts first; Cancel never writes, Delete does.
//
// No Drift database is opened. The list stream, category-name lookup, and
// cover-image lookup are overridden, and the repository is a recording fake.
library wishable.test.presentation.wish_list_view_test;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wishable/application/application.dart';
import 'package:wishable/data/repositories/wish_repository.dart';
import 'package:wishable/domain/ids.dart';
import 'package:wishable/domain/lifecycle_status.dart';
import 'package:wishable/domain/priority.dart';
import 'package:wishable/domain/wish.dart';
import 'package:wishable/domain/wish_image.dart';
import 'package:wishable/presentation/router/app_router.dart';
import 'package:wishable/presentation/views/wish_list_view.dart';

void main() {
  const CategoryId travelId = 'cat-travel';
  final DateTime t = DateTime.utc(2024, 1, 1);

  final Wish inProgress = Wish(
    id: 'wish-fuji',
    title: 'Climb Mount Fuji',
    description: null,
    categoryId: travelId,
    priority: Priority.high,
    status: LifecycleStatus.inProgress,
    progress: 40,
    createdAtUtc: t,
    updatedAtUtc: t,
  );
  final Wish completed = Wish(
    id: 'wish-book',
    title: 'Read 12 books',
    description: null,
    categoryId: travelId,
    priority: Priority.low,
    status: LifecycleStatus.completed,
    progress: 100,
    createdAtUtc: t,
    updatedAtUtc: t,
  );

  /// Pumps [AllWishesView] in a minimal router with every data seam faked.
  /// Returns the recording repository so tests can observe deletes.
  Future<_RecordingWishRepository> pumpList(WidgetTester tester) async {
    final _RecordingWishRepository repo = _RecordingWishRepository();
    final List<Wish> wishes = <Wish>[inProgress, completed];
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        allWishesProvider
            .overrideWith((Ref ref) => Stream<List<Wish>>.value(wishes)),
        wishRepositoryProvider.overrideWithValue(repo),
        categoryNameProvider(travelId).overrideWith((Ref ref) async => 'Travel'),
        for (final Wish w in wishes)
          wishCoverImageProvider(w.id)
              .overrideWith((Ref ref) => Stream<WishImage?>.value(null)),
      ],
    );
    addTearDown(container.dispose);

    final GoRouter router = GoRouter(
      initialLocation: WishRoutes.all,
      routes: <RouteBase>[
        GoRoute(
          path: WishRoutes.all,
          name: WishRoutes.allName,
          builder: (BuildContext context, GoRouterState state) =>
              const AllWishesView(),
          routes: <RouteBase>[
            GoRoute(
              path: 'wish/:id',
              name: WishRoutes.detailName,
              builder: (BuildContext context, GoRouterState state) =>
                  Scaffold(
                body: Text('detail:${state.pathParameters['id']}'),
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets(
    'renders a card per Wish with title, category, priority, a progress ring '
    'for unfinished Wishes and a Fulfilled badge for completed ones (R9.1)',
    (WidgetTester tester) async {
      await pumpList(tester);

      expect(find.byType(Card), findsNWidgets(2));
      expect(find.text('Climb Mount Fuji'), findsOneWidget);
      expect(find.text('Read 12 books'), findsOneWidget);
      expect(find.text('Travel'), findsNWidgets(2),
          reason: 'cards show the resolved category name, not the raw id');
      expect(find.text(travelId), findsNothing);
      expect(find.text('High'), findsOneWidget);
      expect(find.text('Low'), findsOneWidget);

      // Unfinished: progress ring with its percentage and a status pill.
      expect(find.text('40%'), findsOneWidget);
      expect(find.text('In progress'), findsOneWidget);

      // Completed: badge replaces the ring; no "100%" ring is drawn.
      expect(find.text('Fulfilled'), findsOneWidget);
      expect(find.text('100%'), findsNothing);
    },
  );

  testWidgets('tapping a card opens that Wish\'s detail route (R9.5)',
      (WidgetTester tester) async {
    await pumpList(tester);

    await tester.tap(find.text('Climb Mount Fuji'));
    await tester.pumpAndSettle();

    expect(find.text('detail:wish-fuji'), findsOneWidget);
  });

  testWidgets(
    'overflow Delete asks first: Cancel never writes, Delete does '
    '(R8.2, R8.3)',
    (WidgetTester tester) async {
      final _RecordingWishRepository repo = await pumpList(tester);

      Future<void> openDeletePrompt() async {
        await tester.tap(find.byTooltip('Actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
      }

      await openDeletePrompt();
      expect(find.text('Delete wish?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(repo.deleteCalls, isEmpty,
          reason: 'cancelling must not touch storage (R8.3)');

      await openDeletePrompt();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(repo.deleteCalls, <WishId>['wish-fuji'],
          reason: 'confirming deletes exactly the chosen Wish (R8.1)');
    },
  );
}

/// A [WishRepository] that records [delete] calls. Every other member is
/// unused by these tests and falls through to [noSuchMethod], which throws.
class _RecordingWishRepository implements WishRepository {
  final List<WishId> deleteCalls = <WishId>[];

  @override
  Future<void> delete(WishId id) async => deleteCalls.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
        '${invocation.memberName} is not exercised by this test',
      );
}
