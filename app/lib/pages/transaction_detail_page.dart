import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';
import '../widgets/category_dialog.dart';

class TransactionDetailPage extends StatefulWidget {
  final AppTransaction txn;
  final String accountName;

  const TransactionDetailPage({
    super.key,
    required this.txn,
    required this.accountName,
  });

  @override
  State<TransactionDetailPage> createState() => _TransactionDetailPageState();
}

class _TransactionDetailPageState extends State<TransactionDetailPage> {
  // Refreshed from store on each build so category changes reflect immediately
  late AppTransaction txn;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final store = AppData.of(context);
    txn = store.allItems
            .where((t) => t.id == widget.txn.id)
            .firstOrNull ??
        widget.txn;
    final isExpense = txn.amount < 0;
    final headerColor = isExpense ? AppColors.expense : AppColors.income;
    final formatted = txn.amount
        .abs()
        .toStringAsFixed(0)
        .replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
          (m) => '${m[1]},',
        );

    return Scaffold(
      body: Column(
        children: [
          // ---------- Colored header ----------
          Container(
            color: headerColor,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 28),
                child: Column(
                  children: [
                    // AppBar row
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.arrow_back,
                              color: Colors.white,
                            ),
                            onPressed: () => Navigator.pop(context),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.white,
                            ),
                            onPressed: () => _confirmDelete(context, store),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Category icon
                    GestureDetector(
                      onTap: () => _showCategoryPicker(context, store),
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _iconFromName(txn.categoryIcon ?? 'label'),
                          color: headerColor,
                          size: 28,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Category name
                    Text(
                      txn.categoryName ?? '未分類',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Amount
                    Text(
                      '\$ $formatted',
                      style: GoogleFonts.firaCode(
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ---------- Info rows ----------
          Expanded(
            child: Container(
              color: isDark ? AppColors.darkBackground : AppColors.lightBackground,
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _InfoRow(
                    icon: Icons.account_balance,
                    label: '帳戶',
                    value: widget.accountName,
                    isDark: isDark,
                    theme: theme,
                  ),
                  _InfoRow(
                    icon: Icons.calendar_today,
                    label: '日期',
                    value: txn.date,
                    isDark: isDark,
                    theme: theme,
                  ),
                  _InfoRow(
                    icon: Icons.notes,
                    label: '描述',
                    value: txn.description,
                    isDark: isDark,
                    theme: theme,
                  ),
                  if (txn.cardLastFour != null &&
                      txn.cardLastFour!.isNotEmpty)
                    _InfoRow(
                      icon: Icons.credit_card,
                      label: '卡號',
                      value: '**** ${txn.cardLastFour}',
                      isDark: isDark,
                      theme: theme,
                    ),
                  _InfoRow(
                    icon: Icons.sticky_note_2_outlined,
                    label: '備註',
                    value: '無',
                    isDark: isDark,
                    theme: theme,
                    valueMuted: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context, AppDataStore store) {
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除交易'),
        content: const Text('確定要刪除這筆交易嗎？刪除後不會再同步回來'),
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
    ).then((confirmed) {
      if (confirmed == true && context.mounted) {
        store.excludeTransaction(txn.id);
        Navigator.pop(context, true);
      }
    });
  }

  void _showCategoryPicker(BuildContext context, AppDataStore store) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final defaultDirection = txn.amount < 0 ? 'expense' : 'income';
    final defaultTab = defaultDirection == 'income' ? 0 : defaultDirection == 'expense' ? 1 : 2;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return _CategoryPickerSheet(
          isDark: isDark,
          theme: theme,
          store: store,
          txn: txn,
          initialTab: defaultTab,
          parentContext: context,
          onClearCategory: () {
            Navigator.pop(ctx);
            if (txn.categoryId == null) return;
            final isBill = txn.type == '信用卡';
            if (isBill) {
              store.updateBillCategory(
                txn.id.replaceFirst('cc_', ''),
                null,
              );
            } else {
              store.updateTransactionCategory(txn.id, null);
            }
          },
          onSelectCategory: (cat) async {
            Navigator.pop(ctx);
            if (txn.categoryId == cat.id) return;
            final futureMatchScope =
                await _showFutureCategoryScopeSheet(
                  context,
                  store,
                  categoryName: cat.name,
                );
            if (futureMatchScope == null) return;
            final isBill = txn.type == '信用卡';
            if (isBill) {
              store.updateBillCategory(
                txn.id.replaceFirst('cc_', ''),
                cat.id,
                futureMatchScope: futureMatchScope,
              );
            } else {
              store.updateTransactionCategory(
                txn.id,
                cat.id,
                futureMatchScope: futureMatchScope,
              );
            }
          },
        );
      },
    );
  }

  Future<String?> _showFutureCategoryScopeSheet(
    BuildContext context,
    AppDataStore store, {
    required String categoryName,
  }) {
    final scopeTheme = Theme.of(context);
    final scopeIsDark = scopeTheme.brightness == Brightness.dark;
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          margin: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scopeIsDark ? AppColors.darkSurface : AppColors.lightSurface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: scopeIsDark
                            ? AppColors.darkBorder
                            : AppColors.lightBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '套用分類方式',
                    style: scopeTheme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '「${txn.description}」要不要在未來自動套用成「$categoryName」？',
                    style: scopeTheme.textTheme.bodySmall?.copyWith(
                      color: scopeIsDark
                          ? AppColors.darkTextMuted
                          : AppColors.lightTextMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ScopeOption(
                    title: '只改這筆',
                    subtitle: '只更新目前這筆明細',
                    isDark: scopeIsDark,
                    theme: scopeTheme,
                    onTap: () => Navigator.pop(ctx, 'none'),
                  ),
                  _ScopeOption(
                    title: '未來同樣明細',
                    subtitle: '未來描述完全相同時，自動套用這個分類',
                    isDark: scopeIsDark,
                    theme: scopeTheme,
                    onTap: () => Navigator.pop(ctx, 'exact'),
                  ),
                  _ScopeOption(
                    title: '未來相似明細',
                    subtitle: '未來描述包含這段文字時，自動套用這個分類',
                    isDark: scopeIsDark,
                    theme: scopeTheme,
                    onTap: () => Navigator.pop(ctx, 'similar'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------- Info Row ----------

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool isDark;
  final ThemeData theme;
  final bool valueMuted;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.isDark,
    required this.theme,
    this.valueMuted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        border: Border(
          bottom: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
          const SizedBox(width: 14),
          SizedBox(
            width: 48,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 14,
                color: valueMuted
                    ? (isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted)
                    : (isDark ? AppColors.darkText : AppColors.lightText),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- Scope Option ----------

class _ScopeOption extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool isDark;
  final ThemeData theme;
  final VoidCallback onTap;

  const _ScopeOption({
    required this.title,
    required this.subtitle,
    required this.isDark,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Helpers ----------

IconData _iconFromName(String name) => categoryIconFromName(name);

class _CategoryPickerSheet extends StatefulWidget {
  final bool isDark;
  final ThemeData theme;
  final AppDataStore store;
  final AppTransaction txn;
  final int initialTab;
  final BuildContext parentContext;
  final VoidCallback onClearCategory;
  final Future<void> Function(AppCategory) onSelectCategory;

  const _CategoryPickerSheet({
    required this.isDark,
    required this.theme,
    required this.store,
    required this.txn,
    required this.initialTab,
    required this.parentContext,
    required this.onClearCategory,
    required this.onSelectCategory,
  });

  @override
  State<_CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends State<_CategoryPickerSheet> {
  late int _tabIndex;
  static const _directions = ['income', 'expense', 'transfer'];
  static const _labels = ['收入', '支出', '移轉'];

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
  }

  void _showCreateCategoryDialog(BuildContext context) {
    final direction = _directions[_tabIndex];
    showDialog(
      context: context,
      builder: (ctx) => CategoryDialog(
        isDark: widget.isDark,
        theme: widget.theme,
        initialName: '',
        initialIcon: 'label',
        initialColor: 'FF9E9E9E',
        onSave: (name, icon, color) async {
          await widget.store.createCategory(
            name: name,
            icon: icon,
            color: color,
            direction: direction,
          );
          setState(() {});
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cats = widget.store.categoriesForDirection(_directions[_tabIndex]);
    final activeColor = widget.isDark ? AppColors.primaryLight : AppColors.primary;
    final inactiveColor = widget.isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

    return Container(
      margin: const EdgeInsets.all(12),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      decoration: BoxDecoration(
        color: widget.isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '選擇分類',
              style: widget.theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          // Direction tabs
          Row(
            children: List.generate(_labels.length, (i) {
              final isActive = _tabIndex == i;
              return GestureDetector(
                onTap: () => setState(() => _tabIndex = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: isActive ? activeColor : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    _labels[i],
                    style: widget.theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                      color: isActive ? activeColor : inactiveColor,
                    ),
                  ),
                ),
              );
            }),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.label_off_outlined, size: 20),
                  title: Text('未分類', style: widget.theme.textTheme.bodyMedium),
                  selected: widget.txn.categoryId == null,
                  onTap: widget.onClearCategory,
                ),
                ...cats.map(
                  (cat) => ListTile(
                    leading: Icon(_iconFromName(cat.icon), size: 20),
                    title: Text(
                      cat.name,
                      style: widget.theme.textTheme.bodyMedium,
                    ),
                    selected: widget.txn.categoryId == cat.id,
                    onTap: () => widget.onSelectCategory(cat),
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.add_circle_outline, size: 20, color: activeColor),
                  title: Text('新增分類', style: widget.theme.textTheme.bodyMedium?.copyWith(color: activeColor)),
                  onTap: () => _showCreateCategoryDialog(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
