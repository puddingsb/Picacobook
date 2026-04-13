import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';

class BillDetailPage extends StatefulWidget {
  final int initialTab;

  const BillDetailPage({super.key, this.initialTab = 0});

  @override
  State<BillDetailPage> createState() => _BillDetailPageState();
}

class _BillDetailPageState extends State<BillDetailPage> {
  late int _tabIndex;
  bool _showHistory = false;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final store = AppData.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('帳單'),
      ),
      body: Column(
        children: [
          _TabBar(
            labels: const ['待繳帳單', '繳費記錄'],
            selected: _tabIndex,
            onChanged: (i) => setState(() => _tabIndex = i),
            isDark: isDark,
            theme: theme,
          ),
          Expanded(
            child: _tabIndex == 0
                ? _UnpaidTab(
                    isDark: isDark,
                    theme: theme,
                    store: store,
                    showHistory: _showHistory,
                    onToggleHistory: () =>
                        setState(() => _showHistory = !_showHistory),
                  )
                : _PaymentHistoryTab(
                    isDark: isDark,
                    theme: theme,
                    store: store,
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------- Tab bar ----------

class _TabBar extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final bool isDark;
  final ThemeData theme;

  const _TabBar({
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

// ---------- Unpaid tab ----------

class _UnpaidTab extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final AppDataStore store;
  final bool showHistory;
  final VoidCallback onToggleHistory;

  const _UnpaidTab({
    required this.isDark,
    required this.theme,
    required this.store,
    required this.showHistory,
    required this.onToggleHistory,
  });

  @override
  Widget build(BuildContext context) {
    final unpaid = store.unpaidBills;
    final paid = store.paidBills;
    final unpaidTotal = store.unpaidBillTotal;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '待繳帳單',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            Text(
              '總計 \$ ${_fmt(unpaidTotal)}',
              style: GoogleFonts.firaCode(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? AppColors.expenseLight : AppColors.expense,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        if (unpaid.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 40),
            alignment: Alignment.center,
            child: Text(
              '無待繳的帳單',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ),
          ),

        ...unpaid.map((bill) => _BillCard(
              bill: bill,
              isDark: isDark,
              theme: theme,
              actionLabel: '標記已繳',
              onAction: () => store.markBillPaid(bill.id),
            )),

        if (paid.isNotEmpty) ...[
          const SizedBox(height: 16),
          GestureDetector(
            onTap: onToggleHistory,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    showHistory
                        ? Icons.expand_less
                        : Icons.expand_more,
                    size: 20,
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '歷史帳單（${paid.length}）',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: isDark
                          ? AppColors.darkTextMuted
                          : AppColors.lightTextMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showHistory) ...[
            const SizedBox(height: 8),
            ...paid.map((bill) => _BillCard(
                  bill: bill,
                  isDark: isDark,
                  theme: theme,
                  actionLabel: '取消繳費',
                  onAction: () => store.markBillUnpaid(bill.id),
                )),
          ],
        ],
      ],
    );
  }
}

// ---------- Payment history tab ----------

class _PaymentHistoryTab extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final AppDataStore store;

  const _PaymentHistoryTab({
    required this.isDark,
    required this.theme,
    required this.store,
  });

  @override
  Widget build(BuildContext context) {
    final paid = store.paidBills;
    final monthlyData = _buildMonthlyPayments(store.billSummaries);
    final activeMonths = monthlyData.where((d) => d.amount > 0).toList();
    final avgAmount = activeMonths.isNotEmpty
        ? activeMonths.fold<double>(0, (s, d) => s + d.amount) /
            activeMonths.length
        : 0.0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '每月繳費金額統計',
          style: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Container(
          height: 200,
          padding: const EdgeInsets.all(16),
          decoration: _cardDecoration(isDark),
          child: monthlyData.isNotEmpty
              ? _MonthlyBarChart(
                  data: monthlyData, isDark: isDark, theme: theme)
              : Center(
                  child:
                      Text('尚無繳費記錄', style: theme.textTheme.bodySmall)),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: _cardDecoration(isDark),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '平均金額',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: isDark
                      ? AppColors.darkTextMuted
                      : AppColors.lightTextMuted,
                ),
              ),
              Text(
                '\$ ${_fmt(avgAmount)}',
                style: GoogleFonts.firaCode(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isDark ? AppColors.darkText : AppColors.lightText,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          '繳費記錄',
          style: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        if (paid.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 40),
            alignment: Alignment.center,
            child: Text(
              '尚無繳費記錄',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ),
          ),
        ...paid.map((bill) => _PaymentRecordRow(
              bill: bill,
              isDark: isDark,
              theme: theme,
            )),
      ],
    );
  }
}

// ---------- Bill card ----------

class _BillCard extends StatelessWidget {
  final AppBillSummary bill;
  final bool isDark;
  final ThemeData theme;
  final String actionLabel;
  final VoidCallback onAction;

  const _BillCard({
    required this.bill,
    required this.isDark,
    required this.theme,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
              color: AppColors.chartAmber.withValues(alpha: isDark ? 0.15 : 0.1),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.account_balance_outlined,
              color: isDark ? AppColors.primaryLight : AppColors.primary,
              size: 16,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill.bankDisplayName,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w500, fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  '繳費期限 ${bill.dueDate}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '\$ ${_fmt(bill.amount)}',
                style: GoogleFonts.firaCode(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.expenseLight : AppColors.expense,
                ),
              ),
              const SizedBox(height: 4),
              GestureDetector(
                onTap: onAction,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.primary.withValues(alpha: 0.15)
                        : AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    actionLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color:
                          isDark ? AppColors.primaryLight : AppColors.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------- Payment record row ----------

class _PaymentRecordRow extends StatelessWidget {
  final AppBillSummary bill;
  final bool isDark;
  final ThemeData theme;

  const _PaymentRecordRow({
    required this.bill,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
              color: AppColors.chartGreen.withValues(alpha: isDark ? 0.15 : 0.1),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.check_circle_outline,
              color: isDark ? AppColors.incomeLight : AppColors.income,
              size: 16,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill.bankDisplayName,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w500, fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  '繳費期限 ${bill.dueDate}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '\$ ${_fmt(bill.amount)}',
            style: GoogleFonts.firaCode(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: isDark ? AppColors.darkText : AppColors.lightText,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- Monthly bar chart ----------

class _MonthPayment {
  final String label;
  final double amount;
  const _MonthPayment(this.label, this.amount);
}

List<_MonthPayment> _buildMonthlyPayments(List<AppBillSummary> bills) {
  final now = DateTime.now();
  final result = <_MonthPayment>[];
  for (int i = 7; i >= 0; i--) {
    final month = DateTime(now.year, now.month - i, 1);
    final nextMonth = DateTime(now.year, now.month - i + 1, 1);
    double total = 0;
    for (final b in bills) {
      if (!b.isPaid) continue;
      final d = DateTime.tryParse(b.dueDate.replaceAll('/', '-'));
      if (d == null) continue;
      if (!d.isBefore(month) && d.isBefore(nextMonth)) {
        total += b.amount;
      }
    }
    result.add(_MonthPayment('${month.month}月', total));
  }
  // Only return if at least one month has data
  if (result.every((m) => m.amount == 0)) return [];
  return result;
}

class _MonthlyBarChart extends StatelessWidget {
  final List<_MonthPayment> data;
  final bool isDark;
  final ThemeData theme;

  const _MonthlyBarChart({
    required this.data,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final maxVal = data.fold<double>(0, (m, d) => math.max(m, d.amount));

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: data.map((d) {
        final barH = maxVal > 0 ? (d.amount / maxVal) * 140 : 0.0;

        return Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Container(
                width: 20,
                height: barH,
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.expenseLight
                      : AppColors.expense,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(3)),
                ),
              ),
              const SizedBox(height: 6),
              Text(d.label,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 10)),
            ],
          ),
        );
      }).toList(),
    );
  }
}

// ---------- Helpers ----------

String _fmt(double amount) {
  return amount.abs().toStringAsFixed(0).replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
}

BoxDecoration _cardDecoration(bool isDark) {
  return BoxDecoration(
    color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
    borderRadius: BorderRadius.circular(14),
    border: Border.all(
      color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
    ),
  );
}
