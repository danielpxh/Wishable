/// [SharedListsView] — the owner's shared lists (sharing spec). Opened from
/// Settings.
///
/// Each list publishes either every Wish or one category behind a link.
/// From here the owner creates a list, copies its link, republishes it after
/// editing Wishes, previews it as a visitor would, or stops sharing it.
///
/// Sharing needs a configured backend and a signed-in account; this screen
/// explains whichever is missing instead of failing.
///
/// Presentation layer only: depends on the application layer and pure domain
/// types, never on the backend SDK.
library wishable.presentation.account.shared_lists_view;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/account/account.dart';
import '../../application/providers.dart';
import '../../data/account/sharing_service.dart';
import '../../domain/account/accounts.dart';
import '../../domain/category.dart';
import '../../theme/app_theme.dart';
import 'account_view.dart';
import 'public_share_view.dart';

/// Categories offered when creating a list.
final AutoDisposeFutureProvider<List<Category>> _categoriesProvider =
    FutureProvider.autoDispose<List<Category>>(
  (Ref ref) => ref.watch(categoryRepositoryProvider).getAll(),
  name: 'sharedLists.categoriesProvider',
);

/// The web app address links are built from, or `null` when this build
/// cannot produce a link (a native build without `WISHABLE_WEB_URL`).
Uri? _webAppBase() => resolveWebAppBase(
      configured: kWebAppUrl,
      servedFrom: kIsWeb ? Uri.base : null,
    );

/// The owner's list of shared lists.
class SharedListsView extends ConsumerWidget {
  const SharedListsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool available = ref.watch(sharingServiceProvider).isAvailable;
    final bool signedIn = ref.watch(accountControllerProvider) is SignedIn;

    if (!available) {
      return const _Gate(
        icon: Icons.cloud_off_outlined,
        title: 'Sharing isn’t set up',
        body: 'This build of Wishable has no server configured. Your wishes '
            'stay on this device. See docs/pocketbase to enable sharing.',
      );
    }
    if (!signedIn) {
      return _Gate(
        icon: Icons.ios_share,
        title: 'Sign in to share a list',
        body: 'Shared lists live on your account, so friends can open them '
            'from any device and reserve a gift without spoiling the surprise.',
        action: FilledButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const AccountView()),
          ),
          child: const Text('Sign in'),
        ),
      );
    }

    final AsyncValue<List<Share>> shares = ref.watch(shareControllerProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shared lists'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () =>
                ref.read(shareControllerProvider.notifier).refresh(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add_link),
        label: const Text('Share a list'),
      ),
      body: switch (shares) {
        AsyncData<List<Share>>(:final List<Share> value) when value.isEmpty =>
          const _NoShares(),
        AsyncError<List<Share>>(:final Object error) => _Gate.inline(
            icon: Icons.error_outline,
            title: 'Couldn’t load your lists',
            body: error is SharingException
                ? error.message
                : 'Something went wrong. Try again.',
          ),
        _ when shares.hasValue => ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              104,
            ),
            children: <Widget>[
              for (final Share share in shares.requireValue) ...<Widget>[
                _ShareCard(share: share),
                const SizedBox(height: AppSpacing.md - 4),
              ],
            ],
          ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final ({String title, String? categoryName})? input =
        await showDialog<({String title, String? categoryName})>(
      context: context,
      builder: (_) => const _NewShareDialog(),
    );
    if (input == null || !context.mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final ({Share share, int itemCount}) created =
          await ref.read(shareControllerProvider.notifier).create(
                title: input.title,
                categoryName: input.categoryName,
              );
      final Uri? base = _webAppBase();
      if (base != null) {
        await Clipboard.setData(
          ClipboardData(text: shareLinkFor(base, created.share.token).toString()),
        );
      }
      messenger.showSnackBar(SnackBar(
        content: Text(
          'Shared ${created.itemCount} '
          '${created.itemCount == 1 ? 'wish' : 'wishes'}'
          '${base != null ? '. Link copied.' : '.'}',
        ),
      ));
    } on SharingException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// One shared list with its link and actions.
class _ShareCard extends ConsumerStatefulWidget {
  const _ShareCard({required this.share});

  final Share share;

  @override
  ConsumerState<_ShareCard> createState() => _ShareCardState();
}

enum _ShareAction { preview, stop }

class _ShareCardState extends ConsumerState<_ShareCard> {
  bool _busy = false;

  Share get _share => widget.share;

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(Uri link) async {
    await Clipboard.setData(ClipboardData(text: link.toString()));
    if (mounted) _say('Link copied.');
  }

  Future<void> _publish() async {
    setState(() => _busy = true);
    try {
      final int changed =
          await ref.read(shareControllerProvider.notifier).publish(_share);
      if (mounted) {
        _say(changed == 0
            ? 'Already up to date.'
            : 'Updated $changed ${changed == 1 ? 'item' : 'items'}.');
      }
    } on SharingException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    final bool confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('Stop sharing?'),
            content: Text(
              'The link to "${_share.title}" will stop working and its '
              'reservations will be discarded. Your wishes stay on this '
              'device.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Stop sharing'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await ref.read(shareControllerProvider.notifier).revoke(_share);
    } on SharingException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  void _onAction(_ShareAction action) {
    switch (action) {
      case _ShareAction.preview:
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => PublicShareView(token: _share.token),
        ));
      case _ShareAction.stop:
        _stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Uri? base = _webAppBase();
    final Uri? link = base == null ? null : shareLinkFor(base, _share.token);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _share.title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        _share.categoryName == null
                            ? 'All wishes'
                            : 'Category: ${_share.categoryName}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<_ShareAction>(
                  tooltip: 'More',
                  onSelected: _onAction,
                  itemBuilder: (BuildContext context) =>
                      <PopupMenuEntry<_ShareAction>>[
                    const PopupMenuItem<_ShareAction>(
                      value: _ShareAction.preview,
                      child: ListTile(
                        leading: Icon(Icons.visibility_outlined),
                        title: Text('Preview'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    PopupMenuItem<_ShareAction>(
                      value: _ShareAction.stop,
                      child: ListTile(
                        leading: Icon(Icons.link_off,
                            color: theme.colorScheme.error),
                        title: Text('Stop sharing',
                            style: TextStyle(color: theme.colorScheme.error)),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (link != null)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.sm),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md - 4,
                    vertical: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  child: SelectableText(
                    link.toString(),
                    maxLines: 1,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              )
            else
              Text(
                'Set WISHABLE_WEB_URL to build links on this platform.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            const SizedBox(height: AppSpacing.md - 4),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: <Widget>[
                if (link != null)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: () => _copy(link),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy link'),
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                  onPressed: _busy ? null : _publish,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync, size: 18),
                  label: const Text('Update list'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Collects a title and category for a new list. Pops the record, or `null`
/// when cancelled.
class _NewShareDialog extends ConsumerStatefulWidget {
  const _NewShareDialog();

  @override
  ConsumerState<_NewShareDialog> createState() => _NewShareDialogState();
}

class _NewShareDialogState extends ConsumerState<_NewShareDialog> {
  final TextEditingController _title = TextEditingController();
  String? _category;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _submit() {
    final String? invalid = validateShareTitle(_title.text);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    Navigator.of(context).pop(
      (title: _title.text.trim(), categoryName: _category),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Category> categories =
        ref.watch(_categoriesProvider).valueOrNull ?? const <Category>[];
    return AlertDialog(
      title: const Text('Share a list'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _title,
              autofocus: true,
              maxLength: kMaxShareTitleLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'List name',
                hintText: 'Birthday 2026',
                errorText: _error,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<String?>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Wishes to include'),
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('All wishes'),
                ),
                for (final Category c in categories)
                  DropdownMenuItem<String?>(value: c.name, child: Text(c.name)),
              ],
              onChanged: (String? value) => setState(() => _category = value),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Friends with the link can see these wishes and reserve one. '
              'You won’t see who reserved what.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Share')),
      ],
    );
  }
}

class _NoShares extends StatelessWidget {
  const _NoShares();

  @override
  Widget build(BuildContext context) => const _Gate.inline(
        icon: Icons.card_giftcard_outlined,
        title: 'No shared lists yet',
        body: 'Share a list with friends and family. They can reserve a gift '
            'so nobody doubles up, and you won’t see who picked what.',
      );
}

/// A centered explanation, as a full screen or inside one.
class _Gate extends StatelessWidget {
  const _Gate({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  }) : fullScreen = true;

  const _Gate.inline({
    required this.icon,
    required this.title,
    required this.body,
  })  : action = null,
        fullScreen = false;

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;
  final bool fullScreen;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Widget content = Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 48, color: theme.colorScheme.primary),
              const SizedBox(height: AppSpacing.md),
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
              if (action != null) ...<Widget>[
                const SizedBox(height: AppSpacing.lg),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
    if (!fullScreen) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('Shared lists')),
      body: content,
    );
  }
}
