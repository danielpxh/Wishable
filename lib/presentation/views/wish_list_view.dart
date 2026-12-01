/// Lifecycle list views (task 13.1) — the four browsing screens that back the
/// shell's lifecycle tabs plus the "all" tab (R9.1–R9.4), with tap-to-open
/// handoff to the Wish detail route (R9.5).
///
/// ## Shape
///
/// [WishListView] is a reusable [ConsumerWidget] parameterized by a
/// `StreamProvider<List<Wish>>` and a human [title]. It `watch`es the provider
/// and renders the resulting `AsyncValue<List<Wish>>` across its three states:
///
///   - loading  — a centered [CircularProgressIndicator];
///   - error    — a friendly, retry-less error panel (the stream self-heals
///                when the database recovers);
///   - data     — a column of Wish cards (High -> Low priority, already sorted
///                by [WishListController]); an empty list shows a friendly
///                empty-state message.
///
/// ## Card design
///
/// Each Wish renders as a [_WishCard]: a thumbnail (the cover image, or a
/// tinted status glyph), the title, quiet pills for category / priority /
/// status, and a progress ring. A completed Wish swaps the ring for a green
/// "Fulfilled" badge and mutes its title, so finished items visually settle.
/// The list is capped at [_kMaxContentWidth] and centered on wide screens so
/// cards never stretch edge to edge on a desktop monitor, while the scroll
/// area still spans the full pane (mouse-wheel scrolling works anywhere).
///
/// Tapping a card navigates to that Wish's detail route via
/// `context.goNamed(WishRoutes.detailName, pathParameters: {'id': wish.id})`
/// (R9.5), keeping the user within the current lifecycle branch. Delete is
/// reachable by swipe and by the overflow menu (swipe is not discoverable with
/// a mouse); both go through [showDeleteWishDialog] (R8.2).
///
/// The four concrete views ([AllWishesView], [ActiveWishesView],
/// [InProgressWishesView], [CompletedWishesView]) are thin wrappers that bind
/// [WishListView] to the matching provider from the wish-list controllers
/// (R9.1–R9.4). The router (task 12.1) returns these directly from its branch
/// builders.
///
/// ## Layering (design "Module boundaries")
///
/// Presentation-layer only. It depends on the application layer (the
/// `*WishesProvider`s, [categoryNameProvider], [wishCoverImageProvider]) and
/// the Drift-free domain models ([Wish], [Priority], [LifecycleStatus]); it
/// never imports Drift or `dart:io`.
library wishable.presentation.views.wish_list_view;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../application/application.dart';
import '../../domain/domain.dart';
import '../../theme/app_theme.dart';
import '../brand/wishable_logo.dart';
import '../router/app_router.dart';
import 'delete_wish_dialog.dart';

/// Maximum width of the card column on wide screens (logical pixels).
const double _kMaxContentWidth = 720;

/// Side length of a card's thumbnail (logical pixels).
const double _kThumbnailSize = 56;

/// A reusable lifecycle list screen bound to a [provider] yielding a
/// priority-sorted `List<Wish>`.
///
/// Renders loading / error / empty / data states and opens the detail route
/// on tap (R9.5). The four lifecycle tabs are built from this widget via the
/// wrappers below.
class WishListView extends ConsumerWidget {
  const WishListView({
    required this.title,
    required this.provider,
    required this.emptyMessage,
    super.key,
  });

  /// Title shown in the [AppBar].
  final String title;

  /// The wish-list controller stream this view renders (R9.1–R9.4).
  final ProviderListenable<AsyncValue<List<Wish>>> provider;

  /// Friendly message shown when the list is empty.
  final String emptyMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Wish>> wishes = ref.watch(provider);
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        title: Text(title, style: theme.textTheme.headlineMedium),
      ),
      body: wishes.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            _ErrorState(message: error.toString()),
        data: (List<Wish> list) {
          if (list.isEmpty) {
            return _EmptyState(message: emptyMessage);
          }
          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              // Center a capped-width column; the extra space becomes padding
              // so the scrollable itself still fills the whole pane.
              final double side = math.max(
                AppSpacing.md,
                (constraints.maxWidth - _kMaxContentWidth) / 2,
              );
              return ListView.separated(
                // Bottom padding leaves room so the FAB never covers the last
                // card.
                padding: EdgeInsets.fromLTRB(side, AppSpacing.sm, side, 104),
                itemCount: list.length,
                separatorBuilder: (BuildContext context, int index) =>
                    const SizedBox(height: AppSpacing.md - 4),
                itemBuilder: (BuildContext context, int index) {
                  final Wish wish = list[index];
                  return Dismissible(
                    key: ValueKey<String>(wish.id),
                    direction: DismissDirection.endToStart,
                    // Confirm before removing so a stray swipe never deletes
                    // (R8.2).
                    confirmDismiss: (_) =>
                        showDeleteWishDialog(context, wish.title),
                    onDismissed: (_) {
                      ref.read(wishActionControllerProvider).confirmDelete(
                            DeleteRequest(id: wish.id, title: wish.title),
                          );
                    },
                    background: const _DeleteSwipeBackground(),
                    child: _WishCard(wish: wish),
                  );
                },
              );
            },
          );
        },
      ),
      // Primary action: create a new Wish (R1). Every lifecycle list screen
      // exposes it so the "Tap + to add" empty-state hint is always actionable.
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.goNamed(WishRoutes.newWishName),
        icon: const Icon(Icons.add),
        label: const Text('New Wish'),
        tooltip: 'Create a new wish',
      ),
    );
  }
}

/// Actions offered by a card's overflow menu.
enum _WishAction { edit, delete }

/// A single Wish in a [WishListView], rendered as a minimal card.
///
/// Shows the thumbnail, title, category / priority / status pills, and either
/// a progress ring or (when completed) a "Fulfilled" badge. Tapping opens the
/// detail route (R9.5); the overflow menu offers Edit and Delete.
class _WishCard extends ConsumerWidget {
  const _WishCard({required this.wish});

  final Wish wish;

  Future<void> _confirmAndDelete(BuildContext context, WidgetRef ref) async {
    final bool confirmed = await showDeleteWishDialog(context, wish.title);
    if (confirmed) {
      await ref
          .read(wishActionControllerProvider)
          .confirmDelete(DeleteRequest(id: wish.id, title: wish.title));
    }
  }

  void _onAction(BuildContext context, WidgetRef ref, _WishAction action) {
    switch (action) {
      case _WishAction.edit:
        context.goNamed(
          WishRoutes.editName,
          pathParameters: <String, String>{'id': wish.id},
        );
      case _WishAction.delete:
        _confirmAndDelete(context, ref);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool completed = wish.status == LifecycleStatus.completed;
    final String? category =
        ref.watch(categoryNameProvider(wish.categoryId)).valueOrNull;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.goNamed(
          WishRoutes.detailName,
          pathParameters: <String, String>{'id': wish.id},
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md - 4,
            AppSpacing.md - 4,
            AppSpacing.xs,
            AppSpacing.md - 4,
          ),
          child: Row(
            children: <Widget>[
              _Thumbnail(wish: wish),
              const SizedBox(width: AppSpacing.md - 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      wish.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: completed
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm - 2),
                    Wrap(
                      spacing: AppSpacing.xs + 2,
                      runSpacing: AppSpacing.xs + 2,
                      children: <Widget>[
                        if (category != null) _Pill(label: category),
                        _Pill(
                          icon: _priorityIcon(wish.priority),
                          label: _priorityLabel(wish.priority),
                        ),
                        // Completed Wishes already say so via the badge.
                        if (!completed)
                          _Pill(
                            dotColor: _statusColor(wish.status, scheme),
                            label: _statusLabel(wish.status),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (completed)
                const _FulfilledBadge()
              else
                _ProgressRing(progress: wish.progress),
              PopupMenuButton<_WishAction>(
                tooltip: 'Actions',
                icon: Icon(Icons.more_vert, color: scheme.onSurfaceVariant),
                onSelected: (_WishAction action) =>
                    _onAction(context, ref, action),
                itemBuilder: (BuildContext context) =>
                    <PopupMenuEntry<_WishAction>>[
                  const PopupMenuItem<_WishAction>(
                    value: _WishAction.edit,
                    child: ListTile(
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Edit'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem<_WishAction>(
                    value: _WishAction.delete,
                    child: ListTile(
                      leading: Icon(Icons.delete_outline, color: scheme.error),
                      title: Text(
                        'Delete',
                        style: TextStyle(color: scheme.error),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Human-readable label for a lifecycle [status].
  static String _statusLabel(LifecycleStatus status) => switch (status) {
        LifecycleStatus.active => 'Active',
        LifecycleStatus.inProgress => 'In progress',
        LifecycleStatus.completed => 'Completed',
      };

  /// Accent color of the status dot for a lifecycle [status].
  static Color _statusColor(LifecycleStatus status, ColorScheme scheme) =>
      switch (status) {
        LifecycleStatus.active => scheme.outline,
        LifecycleStatus.inProgress => scheme.primary,
        LifecycleStatus.completed => AppTheme.brandSuccess,
      };

  /// Icon representing a [priority] ranking.
  static IconData _priorityIcon(Priority priority) => switch (priority) {
        Priority.high => Icons.keyboard_double_arrow_up,
        Priority.medium => Icons.drag_handle,
        Priority.low => Icons.keyboard_double_arrow_down,
      };

  /// Human-readable label for a [priority] ranking.
  static String _priorityLabel(Priority priority) => switch (priority) {
        Priority.high => 'High',
        Priority.medium => 'Medium',
        Priority.low => 'Low',
      };
}

/// The card's leading square: the Wish's cover image when it has one,
/// otherwise a softly tinted tile with the lifecycle status glyph.
class _Thumbnail extends ConsumerWidget {
  const _Thumbnail({required this.wish});

  final Wish wish;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final WishImage? cover =
        ref.watch(wishCoverImageProvider(wish.id)).valueOrNull;
    final BorderRadius radius = BorderRadius.circular(AppRadii.md);

    if (cover != null) {
      // Decode at display size rather than full resolution; a list of large
      // photos would otherwise hold every full-size bitmap in memory.
      final int cacheSize =
          (_kThumbnailSize * MediaQuery.devicePixelRatioOf(context)).round();
      return ClipRRect(
        borderRadius: radius,
        child: Image.memory(
          cover.bytes,
          width: _kThumbnailSize,
          height: _kThumbnailSize,
          cacheWidth: cacheSize,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          excludeFromSemantics: true,
        ),
      );
    }

    final (IconData icon, Color tint) = switch (wish.status) {
      LifecycleStatus.active => (AppIcons.active, scheme.primary),
      LifecycleStatus.inProgress => (AppIcons.inProgress, scheme.primary),
      LifecycleStatus.completed => (AppIcons.completed, AppTheme.brandSuccess),
    };
    return Container(
      width: _kThumbnailSize,
      height: _kThumbnailSize,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: radius,
      ),
      child: Icon(icon, color: tint, size: 26),
    );
  }
}

/// A quiet metadata pill: an optional leading [icon] or colored [dotColor]
/// followed by [label].
class _Pill extends StatelessWidget {
  const _Pill({required this.label, this.icon, this.dotColor});

  final String label;
  final IconData? icon;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color foreground = theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 3),
          ] else if (dotColor != null) ...<Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact circular progress indicator with the percentage in its center.
class _ProgressRing extends StatelessWidget {
  const _ProgressRing({required this.progress});

  final int progress;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int percent = progress.clamp(0, 100);
    return SizedBox.square(
      dimension: 46,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: percent / 100,
              strokeWidth: 4,
              strokeCap: StrokeCap.round,
              semanticsLabel: 'Progress',
              semanticsValue: '$percent%',
            ),
          ),
          // The indicator already announces the value; don't read it twice.
          ExcludeSemantics(
            child: Text(
              '$percent%',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Green "Fulfilled" badge shown in place of the progress ring once a Wish is
/// completed.
class _FulfilledBadge extends StatelessWidget {
  const _FulfilledBadge();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // The bright brand green is too light for small text on a light surface;
    // use the deeper shade there so the label stays readable.
    final Color foreground = theme.brightness == Brightness.dark
        ? AppTheme.brandSuccess
        : AppTheme.brandSuccessDeep;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.brandSuccess.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(AppIcons.completed, size: 15, color: foreground),
          const SizedBox(width: 4),
          Text(
            'Fulfilled',
            style: theme.textTheme.labelMedium?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Red "delete" background revealed when swiping a card from right to left.
class _DeleteSwipeBackground extends StatelessWidget {
  const _DeleteSwipeBackground();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.delete_outline, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: AppSpacing.sm),
          Text(
            'Delete',
            style: theme.textTheme.labelLarge
                ?.copyWith(color: theme.colorScheme.onErrorContainer),
          ),
        ],
      ),
    );
  }
}

/// Friendly empty-state shown when a lifecycle list has no Wishes.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const WishableLogo(size: 64),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Nothing here yet',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Error panel shown when a wish-list stream emits an error.
class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.error_outline,
              size: 48,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Something went wrong loading your wishes.',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// All Wishes regardless of lifecycle status (R9.1).
class AllWishesView extends StatelessWidget {
  const AllWishesView({super.key});

  @override
  Widget build(BuildContext context) {
    return WishListView(
      title: 'All Wishes',
      provider: allWishesProvider,
      emptyMessage: 'No wishes yet. Tap + to capture your first aspiration.',
    );
  }
}

/// Wishes with lifecycle status Active (R9.2).
class ActiveWishesView extends StatelessWidget {
  const ActiveWishesView({super.key});

  @override
  Widget build(BuildContext context) {
    return WishListView(
      title: 'Active Wishes',
      provider: activeWishesProvider,
      emptyMessage: 'No active wishes. New wishes start here.',
    );
  }
}

/// Wishes with lifecycle status In_Progress (R9.3).
class InProgressWishesView extends StatelessWidget {
  const InProgressWishesView({super.key});

  @override
  Widget build(BuildContext context) {
    return WishListView(
      title: 'In-progress Wishes',
      provider: inProgressWishesProvider,
      emptyMessage: 'Nothing in progress yet. Start a wish to see it here.',
    );
  }
}

/// Wishes with lifecycle status Completed (R9.4).
class CompletedWishesView extends StatelessWidget {
  const CompletedWishesView({super.key});

  @override
  Widget build(BuildContext context) {
    return WishListView(
      title: 'Completed Wishes',
      provider: completedWishesProvider,
      emptyMessage: 'No completed wishes yet. Fulfilled wishes land here.',
    );
  }
}
