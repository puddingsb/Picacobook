import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';
import '../widgets/sheet_picker.dart';
import 'transaction_detail_page.dart';

class TransactionsPage extends StatefulWidget {
  final String? initialAccountId;
  final String? initialEntryType;
  final VoidCallback? onFilterConsumed;

  const TransactionsPage({
    super.key,
    this.initialAccountId,
    this.initialEntryType,
    this.onFilterConsumed,
  });

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  String _selectedAccountId = 'all';
  String _selectedEntryType = 'all';
  int _selectedPeriod = 0; // 0=本月, 1=上月, 2=近三月, 3=全部

  @override
  void initState() {
    super.initState();
    if (widget.initialAccountId != null) {
      _selectedAccountId = widget.initialAccountId!;
    }
    if (widget.initialEntryType != null) {
      _selectedEntryType = widget.initialEntryType!;
    }
  }

  @override
  void didUpdateWidget(covariant TransactionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldApplyAccountFilter =
        widget.initialAccountId != null &&
        widget.initialAccountId != oldWidget.initialAccountId;
    final shouldApplyEntryTypeFilter =
        widget.initialEntryType != null &&
        widget.initialEntryType != oldWidget.initialEntryType;

    if (shouldApplyAccountFilter || shouldApplyEntryTypeFilter) {
      setState(() {
        if (shouldApplyAccountFilter) {
          _selectedAccountId = widget.initialAccountId!;
        }
        if (shouldApplyEntryTypeFilter) {
          _selectedEntryType = widget.initialEntryType!;
        }
      });
      widget.onFilterConsumed?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Period date range
    final now = DateTime.now();
    final periodStart = switch (_selectedPeriod) {
      0 => DateTime(now.year, now.month, 1),
      1 => DateTime(now.year, now.month - 1, 1),
      2 => DateTime(now.year, now.month - 2, 1),
      _ => null, // 全部
    };
    final periodEnd = switch (_selectedPeriod) {
      1 => DateTime(now.year, now.month, 1),
      _ => null,
    };

    // Merged transactions + credit card bills
    final allTxns = store.allItems;
    final filtered = allTxns.where((t) {
      if (!store.matchesVisibleAccountFilter(_selectedAccountId, t.accountId)) {
        return false;
      }
      if (_selectedEntryType == 'account' && t.type == '信用卡') {
        return false;
      }
      if (_selectedEntryType == 'credit_card' && t.type != '信用卡') {
        return false;
      }
      if (periodStart != null || periodEnd != null) {
        final parts = t.date.split('/');
        if (parts.length >= 3) {
          final d = DateTime.tryParse(
            '${parts[0]}-${parts[1].padLeft(2, '0')}-${parts[2].padLeft(2, '0')}',
          );
          if (d != null) {
            if (periodStart != null && d.isBefore(periodStart)) return false;
            if (periodEnd != null && !d.isBefore(periodEnd)) return false;
          }
        }
      }
      return true;
    }).toList();

    // Group by date
    final txnsByDate = <String, List<AppTransaction>>{};
    for (final t in filtered) {
      txnsByDate.putIfAbsent(t.date, () => []).add(t);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('交易明細')),
      body: Column(
        children: [
          // Account picker
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SheetPicker<String>(
              value: _selectedAccountId,
              items: [
                SheetPickerItem(
                  value: 'all',
                  label: '全部',
                  leading: Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 20,
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted,
                  ),
                ),
                ...store.visibleAccounts.map(
                  (a) => SheetPickerItem(
                    value: a.id,
                    label: store.accountName(a.id),
                    leading: _accountIcon(a, isDark),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _selectedAccountId = v),
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _EntryTypeSelector(
              selected: _selectedEntryType,
              onChanged: (value) => setState(() => _selectedEntryType = value),
              isDark: isDark,
              theme: theme,
            ),
          ),
          const SizedBox(height: 8),

          // Period selector
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _PeriodSelector(
              selected: _selectedPeriod,
              onChanged: (i) => setState(() => _selectedPeriod = i),
              isDark: isDark,
              theme: theme,
            ),
          ),
          const SizedBox(height: 8),

          // Summary bar
          _SummaryBar(
            txnCount: filtered.length,
            income: filtered
                .where((t) => t.amount > 0)
                .fold<double>(0, (s, t) => s + t.amount),
            expense: filtered
                .where((t) => t.amount < 0)
                .fold<double>(0, (s, t) => s + t.amount),
            isDark: isDark,
            theme: theme,
          ),
          const SizedBox(height: 8),

          // Content
          Expanded(
            child: txnsByDate.isEmpty
                ? Center(
                    child: Text('尚無交易紀錄', style: theme.textTheme.bodySmall),
                  )
                : ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      ...txnsByDate.entries.map(
                        (entry) => _DateGroup(
                          date: entry.key,
                          transactions: entry.value,
                          isDark: isDark,
                          theme: theme,
                          store: store,
                        ),
                      ),
                      const SizedBox(height: 80),
                    ],
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddTransaction(context, store),
        backgroundColor: isDark ? AppColors.primaryLight : AppColors.primary,
        foregroundColor: isDark ? AppColors.darkBackground : Colors.white,
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _accountIcon(AppAccount a, bool isDark) {
    if (a.assetPath != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.asset(
          a.assetPath!,
          width: 22,
          height: 22,
          fit: BoxFit.cover,
        ),
      );
    }
    return CircleAvatar(
      radius: 11,
      backgroundColor: a.color.withValues(alpha: 0.15),
      child: Text(
        a.name.substring(0, 1),
        style: TextStyle(
          fontSize: 11,
          color: a.color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  void _showAddTransaction(BuildContext context, AppDataStore store) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _AddTransactionSheet(
        store: store,
        preselectedAccountId: _selectedAccountId == 'all'
            ? null
            : store.accountById(_selectedAccountId)?.id,
      ),
    );
  }
}

class _EntryTypeSelector extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;
  final bool isDark;
  final ThemeData theme;

  const _EntryTypeSelector({
    required this.selected,
    required this.onChanged,
    required this.isDark,
    required this.theme,
  });

  static const _items = [
    ('all', '全部'),
    ('account', '帳戶'),
    ('credit_card', '信用卡'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightBorder,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: _items.map((item) {
          final isActive = selected == item.$1;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(item.$1),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: isActive
                      ? (isDark
                            ? AppColors.darkSurfaceLight
                            : AppColors.lightSurface)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Text(
                    item.$2,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                      color: isActive
                          ? (isDark ? AppColors.darkText : AppColors.lightText)
                          : (isDark
                                ? AppColors.darkTextMuted
                                : AppColors.lightTextMuted),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ---------- Bills Summary ----------

// ---------- Period Selector ----------

class _PeriodSelector extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onChanged;
  final bool isDark;
  final ThemeData theme;

  const _PeriodSelector({
    required this.selected,
    required this.onChanged,
    required this.isDark,
    required this.theme,
  });

  static const _labels = ['本月', '上月', '近三月', '全部'];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightBorder,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: List.generate(_labels.length, (i) {
          final isActive = selected == i;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(i),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: isActive
                      ? (isDark
                            ? AppColors.darkSurfaceLight
                            : AppColors.lightSurface)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Text(
                    _labels[i],
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                      color: isActive
                          ? (isDark ? AppColors.darkText : AppColors.lightText)
                          : (isDark
                                ? AppColors.darkTextMuted
                                : AppColors.lightTextMuted),
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

// ---------- Summary Bar ----------

class _SummaryBar extends StatelessWidget {
  final int txnCount;
  final double income;
  final double expense;
  final bool isDark;
  final ThemeData theme;

  const _SummaryBar({
    required this.txnCount,
    required this.income,
    required this.expense,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('$txnCount 筆交易', style: theme.textTheme.bodySmall),
          Row(
            children: [
              _MiniStat(
                label: '收入',
                amount: income,
                color: isDark ? AppColors.incomeLight : AppColors.income,
              ),
              const SizedBox(width: 16),
              _MiniStat(
                label: '支出',
                amount: expense,
                color: isDark ? AppColors.expenseLight : AppColors.expense,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final double amount;
  final Color color;
  const _MiniStat({
    required this.label,
    required this.amount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final formatted = amount
        .abs()
        .toStringAsFixed(0)
        .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
    return Row(
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: color)),
        const SizedBox(width: 4),
        Text(
          '${amount < 0 ? "-" : "+"}$formatted',
          style: GoogleFonts.firaCode(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

// ---------- Date Group ----------

class _DateGroup extends StatelessWidget {
  final String date;
  final List<AppTransaction> transactions;
  final bool isDark;
  final ThemeData theme;
  final AppDataStore store;

  const _DateGroup({
    required this.date,
    required this.transactions,
    required this.isDark,
    required this.theme,
    required this.store,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            date,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
        ),
        ...transactions.map(
          (t) => _TransactionTile(
            txn: t,
            isDark: isDark,
            theme: theme,
            store: store,
          ),
        ),
      ],
    );
  }
}

// ---------- Transaction Tile ----------

class _TransactionTile extends StatelessWidget {
  final AppTransaction txn;
  final bool isDark;
  final ThemeData theme;
  final AppDataStore store;

  const _TransactionTile({
    required this.txn,
    required this.isDark,
    required this.theme,
    required this.store,
  });

  @override
  Widget build(BuildContext context) {
    final isExpense = txn.amount < 0;
    final amountColor = isExpense
        ? (isDark ? AppColors.expenseLight : AppColors.expense)
        : (isDark ? AppColors.incomeLight : AppColors.income);
    final formatted = txn.amount
        .abs()
        .toStringAsFixed(0)
        .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
    final accountName = store.accountName(txn.accountId);

    return Dismissible(
      key: ValueKey(txn.id),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: const EdgeInsets.only(bottom: 6),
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
            title: const Text('刪除交易'),
            content: Text('確定要刪除「${txn.description}」？'),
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
      onDismissed: (_) => store.excludeTransaction(txn.id),
      child: GestureDetector(
        onTap: () async {
          final deleted = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (_) => TransactionDetailPage(
                txn: txn,
                accountName: store.accountName(txn.accountId),
              ),
            ),
          );
          if (deleted == true && context.mounted) {
            // Data already updated by excludeTransaction
          }
        },
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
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
                  color: amountColor.withValues(alpha: isDark ? 0.15 : 0.1),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  isExpense
                      ? Icons.arrow_outward_rounded
                      : Icons.arrow_downward_rounded,
                  color: amountColor,
                  size: 16,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      txn.description,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        fontSize: 13,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            txn.categoryName ??
                                (txn.type == '信用卡' ? '信用卡' : '未分類'),
                            style: TextStyle(
                              fontSize: 10,
                              color: isDark
                                  ? AppColors.darkTextMuted
                                  : AppColors.lightTextMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          accountName,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                          ),
                        ),
                        if (txn.cardLastFour != null &&
                            txn.cardLastFour!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Text(
                            '**** ${txn.cardLastFour}',
                            style: GoogleFonts.firaCode(
                              fontSize: 10,
                              color: isDark
                                  ? AppColors.darkTextMuted
                                  : AppColors.lightTextMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              Text(
                '${isExpense ? "-" : "+"}$formatted',
                style: GoogleFonts.firaCode(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: amountColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- Add Transaction Sheet ----------

class _AddTransactionSheet extends StatefulWidget {
  final AppDataStore store;
  final String? preselectedAccountId;
  const _AddTransactionSheet({required this.store, this.preselectedAccountId});

  @override
  State<_AddTransactionSheet> createState() => _AddTransactionSheetState();
}

class _AddTransactionSheetState extends State<_AddTransactionSheet> {
  late String? _accountId = widget.preselectedAccountId;
  String? _categoryId;
  final _descController = TextEditingController();
  final _amountController = TextEditingController();
  bool _isExpense = true;
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _descController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accounts = widget.store.manualAccounts;
    final categories = widget.store.categoriesForDirection(
      _isExpense ? 'expense' : 'income',
    );

    return Container(
      margin: const EdgeInsets.all(12),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.lightBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '新增交易',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),

              // Account selector
              Text('帳戶', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: accounts.map((a) {
                  final selected = _accountId == a.id;
                  return ChoiceChip(
                    label: Text(a.name),
                    selected: selected,
                    onSelected: (_) => setState(() => _accountId = a.id),
                    selectedColor:
                        (isDark ? AppColors.primaryLight : AppColors.primary)
                            .withValues(alpha: 0.2),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: selected
                          ? (isDark
                                ? AppColors.primaryLight
                                : AppColors.primary)
                          : (isDark ? AppColors.darkText : AppColors.lightText),
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                    side: BorderSide(
                      color: selected
                          ? (isDark
                                ? AppColors.primaryLight
                                : AppColors.primary)
                          : (isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder),
                    ),
                    showCheckmark: false,
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),

              // Income / Expense toggle
              Row(
                children: [
                  _ToggleBtn(
                    label: '支出',
                    active: _isExpense,
                    activeColor: AppColors.expense,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _isExpense = true;
                      _categoryId = null;
                    }),
                  ),
                  const SizedBox(width: 10),
                  _ToggleBtn(
                    label: '收入',
                    active: !_isExpense,
                    activeColor: AppColors.income,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _isExpense = false;
                      _categoryId = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              TextField(
                controller: _descController,
                decoration: InputDecoration(
                  labelText: '描述',
                  hintText: '例：午餐、薪資...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),

              TextField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: '金額',
                  hintText: '0',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                style: GoogleFonts.firaCode(fontSize: 16),
              ),
              const SizedBox(height: 12),

              GestureDetector(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) setState(() => _date = picked);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 16,
                        color: isDark
                            ? AppColors.darkTextMuted
                            : AppColors.lightTextMuted,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${_date.year}/${_date.month.toString().padLeft(2, '0')}/${_date.day.toString().padLeft(2, '0')}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Category selector
              Text('分類', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('未分類'),
                    selected: _categoryId == null,
                    onSelected: (_) => setState(() => _categoryId = null),
                    selectedColor:
                        (isDark ? AppColors.primaryLight : AppColors.primary)
                            .withValues(alpha: 0.2),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: _categoryId == null
                          ? (isDark
                                ? AppColors.primaryLight
                                : AppColors.primary)
                          : (isDark ? AppColors.darkText : AppColors.lightText),
                      fontWeight: _categoryId == null
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                    side: BorderSide(
                      color: _categoryId == null
                          ? (isDark
                                ? AppColors.primaryLight
                                : AppColors.primary)
                          : (isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder),
                    ),
                    showCheckmark: false,
                  ),
                  ...categories.map((cat) {
                    final selected = _categoryId == cat.id;
                    return ChoiceChip(
                      label: Text(cat.name),
                      selected: selected,
                      onSelected: (_) => setState(() => _categoryId = cat.id),
                      selectedColor:
                          (isDark ? AppColors.primaryLight : AppColors.primary)
                              .withValues(alpha: 0.2),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: selected
                            ? (isDark
                                  ? AppColors.primaryLight
                                  : AppColors.primary)
                            : (isDark
                                  ? AppColors.darkText
                                  : AppColors.lightText),
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                      side: BorderSide(
                        color: selected
                            ? (isDark
                                  ? AppColors.primaryLight
                                  : AppColors.primary)
                            : (isDark
                                  ? AppColors.darkBorder
                                  : AppColors.lightBorder),
                      ),
                      showCheckmark: false,
                    );
                  }),
                  ActionChip(
                    label: const Text('+ 新增'),
                    onPressed: () => _showAddCategory(context),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? AppColors.darkTextMuted
                          : AppColors.lightTextMuted,
                    ),
                    side: BorderSide(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                      style: BorderStyle.solid,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDark
                        ? AppColors.primaryLight
                        : AppColors.primary,
                    foregroundColor: isDark
                        ? AppColors.darkBackground
                        : Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    '新增',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _categoryIcons = {
    'restaurant': Icons.restaurant,
    'shopping_cart': Icons.shopping_cart,
    'directions_car': Icons.directions_car,
    'home': Icons.home,
    'checkroom': Icons.checkroom,
    'sports_esports': Icons.sports_esports,
    'local_hospital': Icons.local_hospital,
    'school': Icons.school,
    'subscriptions': Icons.subscriptions,
    'pets': Icons.pets,
    'flight': Icons.flight,
    'devices': Icons.devices,
    'spa': Icons.spa,
    'payments': Icons.payments,
    'savings': Icons.savings,
    'card_giftcard': Icons.card_giftcard,
    'receipt_long': Icons.receipt_long,
    'volunteer_activism': Icons.volunteer_activism,
    'label': Icons.label,
  };

  static const _categoryColors = [
    'FFEF4444', // red
    'FFF97316', // orange
    'FFF59E0B', // amber
    'FF10B981', // green
    'FF14B8A6', // teal
    'FF3B82F6', // blue
    'FF8B5CF6', // purple
    'FFEC4899', // pink
    'FF6B7280', // gray
  ];

  void _showAddCategory(BuildContext context) {
    final nameController = TextEditingController();
    final direction = _isExpense ? 'expense' : 'income';
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    String selectedIcon = 'label';
    String selectedColor = 'FF9E9E9E';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx2, setSheetState) {
            return Container(
              margin: const EdgeInsets.all(12),
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx2).viewInsets.bottom,
              ),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _isExpense ? '新增支出分類' : '新增收入分類',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: nameController,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: '分類名稱',
                          hintText: '例：餐飲、交通...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text('圖示', style: theme.textTheme.bodySmall),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _categoryIcons.entries.map((e) {
                          final isSelected = selectedIcon == e.key;
                          return GestureDetector(
                            onTap: () =>
                                setSheetState(() => selectedIcon = e.key),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Color(
                                        int.parse(selectedColor, radix: 16),
                                      ).withValues(alpha: 0.2)
                                    : (isDark
                                              ? AppColors.darkBorder
                                              : AppColors.lightBorder)
                                          .withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(8),
                                border: isSelected
                                    ? Border.all(
                                        color: Color(
                                          int.parse(selectedColor, radix: 16),
                                        ),
                                        width: 2,
                                      )
                                    : null,
                              ),
                              child: Icon(e.value, size: 18),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      Text('顏色', style: theme.textTheme.bodySmall),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        children: _categoryColors.map((c) {
                          final isSelected = selectedColor == c;
                          return GestureDetector(
                            onTap: () => setSheetState(() => selectedColor = c),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: Color(int.parse(c, radix: 16)),
                                shape: BoxShape.circle,
                                border: isSelected
                                    ? Border.all(color: Colors.white, width: 3)
                                    : null,
                              ),
                              child: isSelected
                                  ? const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                      size: 16,
                                    )
                                  : null,
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            final name = nameController.text.trim();
                            if (name.isEmpty) return;
                            Navigator.pop(ctx);
                            await widget.store.createCategory(
                              name: name,
                              icon: selectedIcon,
                              color: selectedColor,
                              direction: direction,
                            );
                            if (mounted) setState(() {});
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isDark
                                ? AppColors.primaryLight
                                : AppColors.primary,
                            foregroundColor: isDark
                                ? AppColors.darkBackground
                                : Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            '新增',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _submit() async {
    final desc = _descController.text.trim();
    final amountText = _amountController.text.trim();

    if (_accountId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('請選擇帳戶')));
      return;
    }
    if (desc.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('請輸入描述')));
      return;
    }
    if (amountText.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('請輸入金額')));
      return;
    }

    final amount = double.tryParse(amountText.replaceAll(',', ''));
    if (amount == null || amount <= 0) return;

    final dateStr =
        '${_date.year}/${_date.month.toString().padLeft(2, '0')}/${_date.day.toString().padLeft(2, '0')}';

    await widget.store.addTransaction(
      accountId: _accountId!,
      description: desc,
      amount: _isExpense ? -amount : amount,
      date: dateStr,
      categoryId: _categoryId,
    );
    if (context.mounted) Navigator.pop(context);
  }
}

class _ToggleBtn extends StatelessWidget {
  final String label;
  final bool active;
  final Color activeColor;
  final bool isDark;
  final VoidCallback onTap;

  const _ToggleBtn({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? activeColor.withValues(alpha: 0.1)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? activeColor
                  : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: active
                    ? activeColor
                    : (isDark
                          ? AppColors.darkTextMuted
                          : AppColors.lightTextMuted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
