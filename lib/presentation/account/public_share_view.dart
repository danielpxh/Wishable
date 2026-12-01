/// [PublicShareView] — what a friend sees when they open a share link
/// (sharing spec).
///
/// Lists the published items and lets the visitor reserve one so nobody else
/// buys the same thing. No account is needed: the token in the link is the
/// access. A device that reserved an item can undo it; everyone else sees who
/// reserved it. When the list's owner opens their own link, reserve actions
/// are hidden and a banner explains that reservations are kept from them.
///
/// Presentation layer only: watches [publicShareControllerProvider] and never
/// imports the backend SDK.
library wishable.presentation.account.public_share_view;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/account/account.dart';
import '../../data/account/sharing_service.dart';
import '../../domain/account/accounts.dart';
import '../../domain/priority.dart';
import '../../theme/app_theme.dart';
import '../brand/wishable_logo.dart';

/// Maximum width of the item column on wide screens (logical pixels).
const double _kMaxContentWidth = 640;

/// The visitor page for the list behind [token].
class PublicShareView extends ConsumerWidget {
  const PublicShareView({required this.token, super.key});

  /// The capability token from the link.
  final ShareToken token;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<PublicShareState> state =
        ref.watch(publicShareControllerProvider(token));
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            WishableLogo(size: 28),
            SizedBox(width: AppSpacing.sm),
            Text('Wishable'),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref
                .read(publicShareControllerProvider(token).notifier)
                .refresh(),
          ),
        ],
      ),
      body: switch (state) {
        AsyncData<PublicShareState>(:final PublicShareState value) =>
          _ShareBody(token: token, state: value),
        AsyncError<PublicShareState>(:final Object error) when !state.isLoading =>
          _ShareError(
            error: error,
            onRetry: () => ref.invalidate(publicShareControllerProvider(token)),
          ),
        _ when state.hasValue =>
          _ShareBody(token: token, state: state.requireValue),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _ShareBody extends ConsumerWidget {
  const _ShareBody({required this.token, required this.state});

  final ShareToken token;
  final PublicShareState state;

  Future<void> _reserve(
    BuildContext context,
    WidgetRef ref,
    SharedItem item,
  ) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _ClaimerNameDialog(
        itemTitle: item.item.title,
        initialName: state.claimerName ?? '',
      ),
    );
    if (name == null || !context.mounted) {
      return;
    }
    final ReservationResult result = await ref
        .read(publicShareControllerProvider(token).notifier)
        .reserve(item.id, claimerName: name);
    if (!context.mounted) return;
    _announce(context, switch (result) {
      ReservationDone() =>
        'Reserved. Only this device can undo it, so nobody doubles up.',
      ReservationConflict() =>
        'Someone else reserved this a moment ago. The list is up to date now.',
      ReservationFailed(:final String message) => message,
    });
  }

  Future<void> _unreserve(
    BuildContext context,
    WidgetRef ref,
    String claimId,
  ) async {
    final ReservationResult result = await ref
        .read(publicShareControllerProvider(token).notifier)
        .unreserve(claimId);
    if (!context.mounted) return;
    _announce(context, switch (result) {
      ReservationDone() => 'Reservation removed.',
      ReservationConflict() => 'That reservation changed. Refreshed the list.',
      ReservationFailed(:final String message) => message,
    });
  }

  void _announce(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final PublicShare share = state.share;
    final int open = share.items
        .where((SharedItem i) => state.availabilityFor(i) is Available)
        .length;

    return RefreshIndicator(
      onRefresh: () =>
          ref.read(publicShareControllerProvider(token).notifier).refresh(),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double side = (constraints.maxWidth - _kMaxContentWidth) / 2;
          final double inset = side > AppSpacing.md ? side : AppSpacing.md;
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding:
                EdgeInsets.fromLTRB(inset, AppSpacing.md, inset, AppSpacing.xl),
            children: <Widget>[
              Text(share.title, style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                share.viewerIsOwner
                    ? '${_plural(share.items.length, 'wish', 'wishes')} on '
                        'your list'
                    : '${_plural(open, 'wish', 'wishes')} still open. '
                        'Reserve one so nobody else gets the same thing.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              if (share.viewerIsOwner) ...<Widget>[
                const _OwnerBanner(),
                const SizedBox(height: AppSpacing.md),
              ],
              if (share.items.isEmpty)
                const _EmptyShare()
              else
                for (final SharedItem item in share.items) ...<Widget>[
                  _ItemCard(
                    item: item,
                    availability: state.availabilityFor(item),
                    canReserve: !share.viewerIsOwner,
                    onReserve: () => _reserve(context, ref, item),
                    onUnreserve: (String claimId) =>
                        _unreserve(context, ref, claimId),
                  ),
                  const SizedBox(height: AppSpacing.md - 4),
                ],
            ],
          );
        },
      ),
    );
  }

  static String _plural(int n, String one, String many) =>
      '$n ${n == 1 ? one : many}';
}

/// One published item and its reserve state.
class _ItemCard extends StatelessWidget {
  const _ItemCard({
    required this.item,
    required this.availability,
    required this.canReserve,
    required this.onReserve,
    required this.onUnreserve,
  });

  final SharedItem item;
  final ItemAvailability availability;
  final bool canReserve;
  final VoidCallback onReserve;
  final ValueChanged<String> onUnreserve;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final PublishedItem published = item.item;
    final bool settled = availability is! Available;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    published.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: settled && canReserve
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                    ),
                  ),
                ),
                if (published.priority == Priority.high)
                  const _Tag(label: 'Top pick', icon: Icons.favorite_outline),
              ],
            ),
            if (published.description != null) ...<Widget>[
              const SizedBox(height: AppSpacing.xs),
              Text(
                published.description!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md - 4),
            switch (availability) {
              Fulfilled() =>
                const _Tag(label: 'Already fulfilled', icon: Icons.check_circle),
              _ when !canReserve => const SizedBox.shrink(),
              Available() => Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: onReserve,
                    icon: const Icon(Icons.card_giftcard_outlined),
                    label: const Text("I'll get this"),
                  ),
                ),
              ReservedByMe(:final String claimId) => Row(
                  children: <Widget>[
                    const _Tag(
                      label: 'You reserved this',
                      icon: Icons.bookmark_added_outlined,
                      emphasis: true,
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => onUnreserve(claimId),
                      child: const Text('Undo'),
                    ),
                  ],
                ),
              ReservedByOther(:final String claimerName) => _Tag(
                  label: 'Reserved by $claimerName',
                  icon: Icons.lock_outline,
                ),
            },
          ],
        ),
      ),
    );
  }
}

/// A small rounded label with an icon.
class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.icon, this.emphasis = false});

  final String label;
  final IconData icon;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color fg =
        emphasis ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: emphasis
            ? theme.colorScheme.primary.withValues(alpha: 0.12)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: fg, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _OwnerBanner extends StatelessWidget {
  const _OwnerBanner();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppTheme.brandAccent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.visibility_off_outlined),
          const SizedBox(width: AppSpacing.md - 4),
          Expanded(
            child: Text(
              'This is your list. Reservations are hidden from you so '
              'gifts stay a surprise.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyShare extends StatelessWidget {
  const _EmptyShare();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
      child: Text(
        'Nothing on this list yet.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyLarge
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _ShareError extends StatelessWidget {
  const _ShareError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final (String title, String body) = switch (error) {
      ShareNotFound() => (
          'This list isn’t available',
          'The link may be incomplete, or the owner stopped sharing it.',
        ),
      SharingNotConfigured() => (
          'Sharing isn’t set up',
          'This version of Wishable is not connected to a server.',
        ),
      SharingException(:final String message) => (
          'Couldn’t load this list',
          message,
        ),
      _ => ('Couldn’t load this list', 'Something went wrong. Try again.'),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const WishableLogo(size: 56),
              const SizedBox(height: AppSpacing.lg),
              Text(title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              Text(
                body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              if (error is! ShareNotFound && error is! SharingNotConfigured)
                ...<Widget>[
                const SizedBox(height: AppSpacing.lg),
                OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks the visitor for the name to reserve under. Pops the normalized name,
/// or `null` when cancelled.
class _ClaimerNameDialog extends StatefulWidget {
  const _ClaimerNameDialog({required this.itemTitle, required this.initialName});

  final String itemTitle;
  final String initialName;

  @override
  State<_ClaimerNameDialog> createState() => _ClaimerNameDialogState();
}

class _ClaimerNameDialogState extends State<_ClaimerNameDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final String? invalid = validateClaimerName(_name.text);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    Navigator.of(context).pop(normalizeClaimerName(_name.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Reserve "${widget.itemTitle}"?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Other friends will see your name so they pick something else. '
            'The list owner won’t.',
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: kMaxClaimerNameLength,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Your name',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Reserve')),
      ],
    );
  }
}
