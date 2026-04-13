import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';
import 'bill_detail_page.dart';

class AnalyticsPage extends StatefulWidget {
  final int initialTabIndex;

  const AnalyticsPage({super.key, this.initialTabIndex = 0});

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  late int _tabIndex;
  int _selectedPeriod = 0; // 0=本月, 1=上月, 2=近三月

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex;
  }

  @override
  void didUpdateWidget(covariant AnalyticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTabIndex != oldWidget.initialTabIndex) {
      setState(() {
        _tabIndex = widget.initialTabIndex;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(title: const Text('分析')),
      body: Column(
        children: [
          // Tab bar
          _UnderlineTabBar(
            labels: const ['收支', '帳單'],
            selected: _tabIndex,
            onChanged: (i) => setState(() => _tabIndex = i),
            isDark: isDark,
            theme: theme,
          ),
          // Tab content
          Expanded(
            child: _tabIndex == 0
                ? _IncomeExpenseTab(
                    selectedPeriod: _selectedPeriod,
                    onPeriodChanged: (i) => setState(() => _selectedPeriod = i),
                    isDark: isDark,
                    theme: theme,
                  )
                : _BillsTab(isDark: isDark, theme: theme),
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
          final activeColor = isDark
              ? AppColors.primaryLight
              : AppColors.primary;
          final inactiveColor = isDark
              ? AppColors.darkTextMuted
              : AppColors.lightTextMuted;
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

// ==================== 收支 Tab ====================

class _IncomeExpenseTab extends StatelessWidget {
  final int selectedPeriod;
  final ValueChanged<int> onPeriodChanged;
  final bool isDark;
  final ThemeData theme;

  const _IncomeExpenseTab({
    required this.selectedPeriod,
    required this.onPeriodChanged,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final now = DateTime.now();
    final loanAccountIds = store.visibleAccounts
        .where((a) => a.type == 'loan')
        .map((a) => a.id)
        .toSet();
    final allTxns = store.allItems
        .where((t) => !loanAccountIds.contains(t.accountId))
        .toList();
    final allLoans = store.loans;
    final totalLoanBalance = allLoans.fold<double>(0, (s, l) => s + l.balance);
    final depositTotal = store.visibleAccounts.fold<double>(
      0,
      (s, a) => s + a.balance,
    );

    final DateTime periodStart;
    final DateTime periodEnd;
    switch (selectedPeriod) {
      case 1:
        final lastMonth = DateTime(now.year, now.month - 1, 1);
        periodStart = lastMonth;
        periodEnd = DateTime(now.year, now.month, 0);
      case 2:
        periodStart = DateTime(now.year, now.month - 2, 1);
        periodEnd = now;
      default:
        periodStart = DateTime(now.year, now.month, 1);
        periodEnd = now;
    }

    final periodTxns = allTxns.where((t) {
      final d = _parseDate(t.date);
      return d != null && !d.isBefore(periodStart) && !d.isAfter(periodEnd);
    }).toList();

    final monthlyData = _buildMonthlyData(allTxns, now);
    final categories = _buildCategories(periodTxns, store.categories);
    final totalExpense = categories.fold<double>(0, (s, c) => s + c.amount);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _PeriodSelector(
          selected: selectedPeriod,
          onChanged: onPeriodChanged,
          isDark: isDark,
          theme: theme,
        ),
        const SizedBox(height: 16),

        _SectionTitle(title: '收支趨勢', isDark: isDark, theme: theme),
        const SizedBox(height: 10),
        Container(
          height: 200,
          padding: const EdgeInsets.all(16),
          decoration: _cardDecoration(isDark),
          child: monthlyData.isNotEmpty
              ? _BarChart(data: monthlyData, isDark: isDark, theme: theme)
              : Center(child: Text('尚無資料', style: theme.textTheme.bodySmall)),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _LegendDot(
              color: isDark ? AppColors.incomeLight : AppColors.income,
              label: '收入',
              theme: theme,
            ),
            const SizedBox(width: 20),
            _LegendDot(
              color: isDark ? AppColors.expenseLight : AppColors.expense,
              label: '支出',
              theme: theme,
            ),
          ],
        ),
        const SizedBox(height: 24),

        _SectionTitle(title: '支出分類', isDark: isDark, theme: theme),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: _cardDecoration(isDark),
          child: categories.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text('尚無支出資料', style: theme.textTheme.bodySmall),
                  ),
                )
              : Row(
                  children: [
                    SizedBox(
                      width: 120,
                      height: 120,
                      child: CustomPaint(
                        painter: _DonutPainter(
                          categories: categories,
                          isDark: isDark,
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '\$ ${_fmt(totalExpense)}',
                                style: GoogleFonts.firaCode(
                                  fontSize: totalExpense >= 1000000 ? 11 : 14,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? AppColors.darkText
                                      : AppColors.lightText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        children: categories.map((c) {
                          final pct = totalExpense > 0
                              ? (c.amount / totalExpense * 100).toStringAsFixed(
                                  1,
                                )
                              : '0.0';
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: c.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    c.name,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: isDark
                                          ? AppColors.darkText
                                          : AppColors.lightText,
                                      fontSize: 12,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '$pct%',
                                  style: GoogleFonts.firaCode(
                                    fontSize: 11,
                                    color: isDark
                                        ? AppColors.darkTextMuted
                                        : AppColors.lightTextMuted,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 60,
                                  child: Text(
                                    _fmt(c.amount),
                                    textAlign: TextAlign.right,
                                    style: GoogleFonts.firaCode(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? AppColors.darkText
                                          : AppColors.lightText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 24),

        if (allLoans.isNotEmpty) ...[
          _SectionTitle(title: '貸款概覽', isDark: isDark, theme: theme),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: _cardDecoration(isDark),
            child: Column(
              children: [
                for (int i = 0; i < allLoans.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _LoanRow(
                    label: allLoans[i].description,
                    bank: store.accountName(allLoans[i].accountId),
                    balance: allLoans[i].balance,
                    rate: allLoans[i].rate,
                    maturity: allLoans[i].maturityDate,
                    isDark: isDark,
                    theme: theme,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ],
    );
  }
}

// ==================== 帳單 Tab ====================

class _BillsTab extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;

  const _BillsTab({required this.isDark, required this.theme});

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final unpaidTotal = store.unpaidBillTotal;
    final unbilledTotal = store.syncedAccountGroups
        .where(
          (a) =>
              a.creditLimit != null &&
              a.availableCredit != null &&
              a.creditLimit! > a.availableCredit!,
        )
        .fold<double>(0, (s, a) => s + (a.creditLimit! - a.availableCredit!));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '帳單',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Column(
            children: [
              _BillSummaryRow(
                label: '尚未繳款帳單',
                amount: unpaidTotal,
                isDark: isDark,
                theme: theme,
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const BillDetailPage(initialTab: 0),
                    ),
                  );
                },
              ),
              Divider(
                height: 1,
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
              _BillSummaryRow(
                label: '信用卡未出帳消費',
                amount: unbilledTotal,
                isDark: isDark,
                theme: theme,
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const BillDetailPage(initialTab: 1),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BillSummaryRow extends StatelessWidget {
  final String label;
  final double amount;
  final bool isDark;
  final ThemeData theme;
  final VoidCallback onTap;

  const _BillSummaryRow({
    required this.label,
    required this.amount,
    required this.isDark,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isDark ? AppColors.darkText : AppColors.lightText,
              ),
            ),
            Row(
              children: [
                Text(
                  '\$ ${_fmt(amount)}',
                  style: GoogleFonts.firaCode(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.darkText : AppColors.lightText,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: isDark
                      ? AppColors.darkTextMuted
                      : AppColors.lightTextMuted,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Shared helpers ----------

DateTime? _parseDate(String dateStr) {
  return DateTime.tryParse(dateStr.replaceAll('/', '-'));
}

String _fmt(double amount) {
  return amount
      .abs()
      .toStringAsFixed(0)
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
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

List<_MonthData> _buildMonthlyData(List<AppTransaction> allTxns, DateTime now) {
  final months = <_MonthData>[];
  for (int i = 5; i >= 0; i--) {
    final month = DateTime(now.year, now.month - i, 1);
    final nextMonth = DateTime(now.year, now.month - i + 1, 1);
    double income = 0;
    double expense = 0;
    for (final t in allTxns) {
      if (t.categoryDirection == 'transfer') continue;
      final d = _parseDate(t.date);
      if (d == null) continue;
      if (!d.isBefore(month) && d.isBefore(nextMonth)) {
        if (t.amount > 0) {
          income += t.amount;
        } else {
          expense += t.amount.abs();
        }
      }
    }
    if (income > 0 || expense > 0) {
      months.add(_MonthData('${month.month}月', income, expense));
    }
  }
  return months;
}

List<_Category> _buildCategories(
  List<AppTransaction> txns,
  List<AppCategory> appCategories,
) {
  // Build a color lookup from category name → color hex
  final colorMap = <String, String>{};
  for (final c in appCategories) {
    colorMap[c.name] = c.color;
  }

  final map = <String, double>{};
  for (final t in txns) {
    if (t.amount >= 0) continue;
    if (t.categoryDirection == 'transfer') continue;
    final label = (t.categoryName != null && t.categoryName!.isNotEmpty)
        ? t.categoryName!
        : '未分類';
    map[label] = (map[label] ?? 0) + t.amount.abs();
  }
  if (map.isEmpty) return [];

  final sorted = map.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));

  final result = <_Category>[];
  for (final entry in sorted) {
    final hex = colorMap[entry.key] ?? 'FF9E9E9E';
    final color = Color(int.tryParse(hex, radix: 16) ?? 0xFF9E9E9E);
    result.add(_Category(entry.key, entry.value, color));
  }
  return result;
}

// ---------- Data classes ----------

class _MonthData {
  final String label;
  final double income;
  final double expense;
  const _MonthData(this.label, this.income, this.expense);
}

class _Category {
  final String name;
  final double amount;
  final Color color;
  const _Category(this.name, this.amount, this.color);
}

// ---------- Shared widgets ----------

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

  static const _labels = ['本月', '上月', '近三月'];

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

class _SectionTitle extends StatelessWidget {
  final String title;
  final bool isDark;
  final ThemeData theme;

  const _SectionTitle({
    required this.title,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final ThemeData theme;

  const _LegendDot({
    required this.color,
    required this.label,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _LoanRow extends StatelessWidget {
  final String label;
  final String bank;
  final double balance;
  final double rate;
  final String maturity;
  final bool isDark;
  final ThemeData theme;

  const _LoanRow({
    required this.label,
    required this.bank,
    required this.balance,
    required this.rate,
    required this.maturity,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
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
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$bank  |  利率 $rate%  |  到期 $maturity',
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
              ),
            ],
          ),
        ),
        Text(
          'NT\$ ${_fmt(balance)}',
          style: GoogleFonts.firaCode(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: isDark ? AppColors.expenseLight : AppColors.expense,
          ),
        ),
      ],
    );
  }
}

class _NetWorthRow extends StatelessWidget {
  final String label;
  final double amount;
  final bool isDark;
  final ThemeData theme;

  const _NetWorthRow({
    required this.label,
    required this.amount,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        Text(
          'NT\$ ${_fmt(amount)}',
          style: GoogleFonts.firaCode(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: isDark ? AppColors.darkText : AppColors.lightText,
          ),
        ),
      ],
    );
  }
}

// ---------- Custom painters ----------

class _BarChart extends StatelessWidget {
  final List<_MonthData> data;
  final bool isDark;
  final ThemeData theme;

  const _BarChart({
    required this.data,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final maxVal = data.fold<double>(
      0,
      (m, d) => math.max(m, math.max(d.income, d.expense)),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: data.map((d) {
        final incomeH = maxVal > 0 ? (d.income / maxVal) * 140 : 0.0;
        final expenseH = maxVal > 0 ? (d.expense / maxVal) * 140 : 0.0;

        return Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    width: 14,
                    height: incomeH,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.incomeLight : AppColors.income,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Container(
                    width: 14,
                    height: expenseH,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.expenseLight
                          : AppColors.expense,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                d.label,
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<_Category> categories;
  final bool isDark;

  _DonutPainter({required this.categories, required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final total = categories.fold<double>(0, (s, c) => s + c.amount);
    if (total == 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    const strokeWidth = 20.0;
    final rect = Rect.fromCircle(
      center: center,
      radius: radius - strokeWidth / 2,
    );

    double startAngle = -math.pi / 2;
    for (final cat in categories) {
      final sweep = (cat.amount / total) * 2 * math.pi;
      canvas.drawArc(
        rect,
        startAngle,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.butt
          ..color = cat.color,
      );
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
