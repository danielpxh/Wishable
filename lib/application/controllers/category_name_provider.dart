/// Category display-name lookup shared by the list and detail views.
///
/// A [Wish] stores only its [Wish.categoryId]; screens that show the category
/// need the human name. This provider resolves that id against the one-shot
/// category snapshot from the Drift-free [CategoryRepository] interface
/// (R14.3) and caches the result per id, so a list of many cards in the same
/// category queries once rather than once per card.
library wishable.application.controllers.category_name_provider;

import 'package:riverpod/riverpod.dart';

import '../../data/repositories/category_repository.dart';
import '../../domain/category.dart';
import '../../domain/ids.dart';
import '../providers.dart';

/// Resolves the display name for a category id, or `null` when no category
/// with that id exists (R9.5).
final FutureProviderFamily<String?, CategoryId> categoryNameProvider =
    FutureProvider.family<String?, CategoryId>(
  (Ref ref, CategoryId id) async {
    final CategoryRepository repository = ref.watch(categoryRepositoryProvider);
    final List<Category> categories = await repository.getAll();
    for (final Category category in categories) {
      if (category.id == id) {
        return category.name;
      }
    }
    return null;
  },
  name: 'categoryNameProvider',
);
