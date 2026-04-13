import 'package:flutter/material.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';
import '../widgets/category_dialog.dart';

class CategoryManagementPage extends StatefulWidget {
  const CategoryManagementPage({super.key});

  @override
  State<CategoryManagementPage> createState() => _CategoryManagementPageState();
}

class _CategoryManagementPageState extends State<CategoryManagementPage> {
  int _tabIndex = 0; // 0=收入, 1=支出, 2=移轉

  static const _directions = ['income', 'expense', 'transfer'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final store = AppData.of(context);
    final direction = _directions[_tabIndex];
    final categories = store.categoriesForDirection(direction);

    return Scaffold(
      appBar: AppBar(title: const Text('分類管理')),
      body: Column(
        children: [
          // Tab bar
          _UnderlineTabBar(
            labels: const ['收入', '支出', '移轉'],
            selected: _tabIndex,
            onChanged: (i) => setState(() => _tabIndex = i),
            isDark: isDark,
            theme: theme,
          ),
          // Category list
          Expanded(
            child: categories.isEmpty
                ? Center(
                    child: Text('尚無分類', style: theme.textTheme.bodySmall),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: categories.length,
                    itemBuilder: (context, index) {
                      final cat = categories[index];
                      return _CategoryTile(
                        category: cat,
                        isDark: isDark,
                        theme: theme,
                        onTap: () => _showCategoryDialog(
                          context,
                          store,
                          direction,
                          isDark,
                          theme,
                          existing: cat,
                        ),
                        onDelete: cat.isDefault
                            ? null
                            : () => store.deleteCategory(cat.id),
                        onConfirmDelete: cat.isDefault
                            ? null
                            : () => _confirmDelete(context, store, cat, isDark, theme),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showCategoryDialog(
          context,
          store,
          direction,
          isDark,
          theme,
        ),
        backgroundColor: isDark ? AppColors.primaryLight : AppColors.primary,
        foregroundColor: isDark ? AppColors.darkBackground : Colors.white,
        child: const Icon(Icons.add),
      ),
    );
  }

  void _showCategoryDialog(
    BuildContext context,
    AppDataStore store,
    String direction,
    bool isDark,
    ThemeData theme, {
    AppCategory? existing,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => CategoryDialog(
        isDark: isDark,
        theme: theme,
        initialName: existing?.name ?? '',
        initialIcon: existing?.icon ?? 'label',
        initialColor: existing?.color ?? 'FF9E9E9E',
        onSave: (name, icon, color) async {
          if (existing != null) {
            await store.updateCategoryInfo(
              categoryId: existing.id,
              name: name,
              icon: icon,
              color: color,
            );
          } else {
            await store.createCategory(
              name: name,
              icon: icon,
              color: color,
              direction: direction,
            );
          }
        },
      ),
    );
  }

  void _confirmDelete(
    BuildContext context,
    AppDataStore store,
    AppCategory cat,
    bool isDark,
    ThemeData theme,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除分類'),
        content: Text('確定要刪除「${cat.name}」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              store.deleteCategory(cat.id);
            },
            child: const Text('刪除'),
          ),
        ],
      ),
    );
  }
}

// ---------- Underline Tab Bar ----------

class _UnderlineTabBar extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final bool isDark;
  final ThemeData theme;

  const _UnderlineTabBar({
    required this.labels,
    required this.selected,
    required this.onChanged,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
      ),
      child: Row(
        children: List.generate(labels.length, (i) {
          final isActive = selected == i;
          final activeColor =
              isDark ? AppColors.primaryLight : AppColors.primary;
          final inactiveColor =
              isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
          return GestureDetector(
            onTap: () => onChanged(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: isActive ? activeColor : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Text(
                labels[i],
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                  color: isActive ? activeColor : inactiveColor,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

// ---------- Category Tile ----------

class _CategoryTile extends StatelessWidget {
  final AppCategory category;
  final bool isDark;
  final ThemeData theme;
  final VoidCallback onTap;
  final VoidCallback? onDelete;
  final VoidCallback? onConfirmDelete;

  const _CategoryTile({
    required this.category,
    required this.isDark,
    required this.theme,
    required this.onTap,
    this.onDelete,
    this.onConfirmDelete,
  });

  @override
  Widget build(BuildContext context) {
    final tile = GestureDetector(
      onTap: onTap,
      onLongPress: onConfirmDelete,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: Color(int.tryParse(category.color, radix: 16) ?? 0xFF9E9E9E)
                    .withValues(alpha: isDark ? 0.15 : 0.1),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                categoryIconFromName(category.icon),
                color: Color(int.tryParse(category.color, radix: 16) ?? 0xFF9E9E9E),
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                category.name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                  fontSize: 14,
                ),
              ),
            ),
            if (category.isDefault)
              Icon(
                Icons.lock_outline,
                size: 14,
                color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
              ),
            if (onConfirmDelete != null)
              IconButton(
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                ),
                onPressed: onConfirmDelete,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
          ],
        ),
      ),
    );

    // Swipe to delete for non-default categories
    if (onDelete != null) {
      return Dismissible(
        key: ValueKey(category.id),
        direction: DismissDirection.endToStart,
        background: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.only(right: 20),
          decoration: BoxDecoration(
            color: AppColors.expense,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.centerRight,
          child: const Icon(Icons.delete_outline, color: Colors.white, size: 20),
        ),
        confirmDismiss: (_) async {
          return await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('刪除分類'),
              content: Text('確定要刪除「${category.name}」？'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('刪除'),
                ),
              ],
            ),
          );
        },
        onDismissed: (_) => onDelete!(),
        child: tile,
      );
    }

    return tile;
  }
}

