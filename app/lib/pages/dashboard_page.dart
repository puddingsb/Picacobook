import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../main.dart';
import '../theme/colors.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final loanAccountIds = store.visibleAccounts
        .where((a) => a.type == 'loan')
        .map((a) => a.id)
        .toSet();
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);
    final allTxns = store.allItems;
    final monthTxns = allTxns.where((t) {
      if (loanAccountIds.contains(t.accountId)) return false;
      if (t.categoryDirection == 'transfer') return false;
      final d = DateTime.tryParse(t.date.replaceAll('/', '-'));
      return d != null && !d.isBefore(monthStart) && !d.isAfter(now);
    });
    final totalIncome = monthTxns
        .where((t) => t.amount > 0)
        .fold<double>(0, (s, t) => s + t.amount);
    final totalExpense = monthTxns
        .where((t) => t.amount < 0)
        .fold<double>(0, (s, t) => s + t.amount);

    final allLoans = store.loans;
    final unpaidBills = store.unpaidBills;
    final billsByBank = <String, double>{};
    for (final b in unpaidBills) {
      billsByBank[b.bankDisplayName] =
          (billsByBank[b.bankDisplayName] ?? 0) + b.amount;
    }
    final totalBillAmount = store.unpaidBillTotal;
    final totalLoanBalance = allLoans.fold<double>(
      0,
      (sum, loan) => sum + loan.balance,
    );
    // Total asset = sum of all visible account amounts
    double totalAssetEstimate = 0;
    for (final account in store.accounts) {
      switch (account.type) {
        case 'credit_card':
          totalAssetEstimate += store.creditCardNetAmountForDisplay(account);
          break;
        case 'loan':
          final acctLoans = store.loansForAccount(account.id);
          totalAssetEstimate -= acctLoans.fold<double>(
            0,
            (s, l) => s + l.balance,
          );
          break;
        default:
          totalAssetEstimate += account.balance;
      }
    }
    final syncedGroups = store.syncedAccountGroups;
    final hasAnyData =
        store.bankConnections.isNotEmpty ||
        allTxns.isNotEmpty ||
        unpaidBills.isNotEmpty ||
        allLoans.isNotEmpty;
    final hasSyncedData =
        allTxns.isNotEmpty || unpaidBills.isNotEmpty || allLoans.isNotEmpty;

    AppBankConnection? findConnection(String id) {
      for (final connection in store.bankConnections) {
        if (connection.id == id) return connection;
      }
      return null;
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _AppLogo(isDark: isDark),
            const SizedBox(width: 10),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Picabo',
                    style: GoogleFonts.firaCode(
                      fontWeight: FontWeight.w700,
                      fontSize: 20,
                      color: isDark ? AppColors.darkText : AppColors.lightText,
                    ),
                  ),
                  TextSpan(
                    text: 'Book',
                    style: GoogleFonts.firaCode(
                      fontWeight: FontWeight.w700,
                      fontSize: 20,
                      color: const Color(0xFF34D399),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(
              store.isSyncing ? Icons.sync_problem : Icons.sync,
              size: 20,
            ),
            onPressed: store.isSyncing
                ? null
                : () async {
                    await store.syncAllBankConnections();
                    if (!context.mounted) return;
                    final message = store.statusMessage;
                    if (message != null && message.isNotEmpty) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(message)));
                    }
                  },
            tooltip: store.isSyncing ? '同步中' : '同步銀行資料',
          ),
          IconButton(
            icon: const Icon(Icons.notifications_outlined, size: 20),
            onPressed: () {},
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (store.showStatusBanner) ...[
            _StatusBanner(
              message: store.statusMessage!,
              isDark: isDark,
              isSyncing: store.isSyncing,
            ),
            const SizedBox(height: 12),
          ],
          _PortfolioCard(
            isDark: isDark,
            theme: theme,
            totalAsset: totalAssetEstimate,
            bankConnectionCount: store.bankConnections.length,
            manualAccountCount: store.manualAccounts.length,
          ),
          const SizedBox(height: 16),
          if (!hasAnyData || !hasSyncedData) ...[
            _EmptyOverviewCard(
              isDark: isDark,
              theme: theme,
              hasBankConnections: store.bankConnections.isNotEmpty,
            ),
            const SizedBox(height: 16),
          ],

          _MonthSummary(
            isDark: isDark,
            theme: theme,
            income: totalIncome,
            expense: totalExpense,
          ),
          const SizedBox(height: 12),

          // Bills summary
          if (unpaidBills.isNotEmpty)
            GestureDetector(
              onTap: () {
                context
                    .findAncestorStateOfType<MainScreenState>()
                    ?.navigateToAnalytics(tabIndex: 1);
              },
              child: _BillsSummary(
                billsByBank: billsByBank,
                totalAmount: totalBillAmount,
                isDark: isDark,
                theme: theme,
              ),
            ),
          if (unpaidBills.isNotEmpty) const SizedBox(height: 24),
          if (unpaidBills.isEmpty) const SizedBox(height: 12),

          // Bank / account sections
          ...syncedGroups.map((group) {
            final connection = findConnection(group.id);
            if (connection == null) return const SizedBox.shrink();

            final accounts =
                store.accounts
                    .where(
                      (account) => account.bankConnectionId == connection.id,
                    )
                    .toList()
                  ..sort(
                    (left, right) => _accountTypeOrder(
                      left.type,
                    ).compareTo(_accountTypeOrder(right.type)),
                  );

            return Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: _SyncedBankSection(
                isDark: isDark,
                theme: theme,
                connection: connection,
                accounts: accounts,
              ),
            );
          }),
          if (store.manualAccounts.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '手動帳戶',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          ...store.manualAccounts.map((account) {
            final txns = store.transactionsForAccount(account.id);
            final bills = store.billsForAccount(account.id);
            final accountLoans = store.loansForAccount(account.id);

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SyncedAccountTile(
                isDark: isDark,
                theme: theme,
                account: account,
                transactions: txns,
                bills: bills,
                loans: accountLoans,
                syncLabel: txns.isNotEmpty
                    ? _formatRelativeSync(txns.first.createdAt)
                    : '',
                onTap: () {
                  context
                      .findAncestorStateOfType<MainScreenState>()
                      ?.navigateToTransactions(accountId: account.id);
                },
              ),
            );
          }),
        ],
      ),
    );
  }
}

int _accountTypeOrder(String? type) {
  switch (type) {
    case 'deposit':
      return 0;
    case 'credit_card':
      return 1;
    case 'loan':
      return 2;
    default:
      return 9;
  }
}

String _formatRelativeSync(String? raw) {
  if (raw == null || raw.isEmpty) return '尚未同步';
  final dt = DateTime.tryParse(raw);
  if (dt == null) return raw;
  final diff = DateTime.now().difference(dt.toLocal());
  if (diff.inMinutes < 1) return '剛剛';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分鐘前';
  if (diff.inHours < 24) return '${diff.inHours} 小時前';
  if (diff.inDays < 7) return '${diff.inDays} 天前';
  final local = dt.toLocal();
  return '${local.year}/${local.month.toString().padLeft(2, '0')}/${local.day.toString().padLeft(2, '0')}';
}

class _SyncedBankSection extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final AppBankConnection connection;
  final List<AppAccount> accounts;

  const _SyncedBankSection({
    required this.isDark,
    required this.theme,
    required this.connection,
    required this.accounts,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final isSyncing = store.isConnectionSyncing(connection.id);
    final syncLabel = isSyncing
        ? '同步中...'
        : _formatRelativeSync(connection.lastSyncAt);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              if (accounts.isNotEmpty && accounts.first.assetPath != null)
                SizedBox(
                  width: 38,
                  height: 38,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(
                      accounts.first.assetPath!,
                      fit: BoxFit.cover,
                    ),
                  ),
                )
              else
                SizedBox(
                  width: 38,
                  height: 38,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ColoredBox(
                      color: isDark
                          ? AppColors.darkSurface
                          : AppColors.lightSurface,
                      child: Center(
                        child: Text(
                          connection.displayName.substring(0, 1),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: isDark
                                ? AppColors.primaryLight
                                : AppColors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  connection.displayName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.12 : 0.08,
                      ),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: IconButton(
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    isSyncing ? Icons.sync : Icons.cloud_upload_outlined,
                    size: 18,
                    color: isDark ? AppColors.primaryLight : AppColors.primary,
                  ),
                  onPressed: isSyncing
                      ? null
                      : () async {
                          await store.syncBankConnection(connection.id);
                          if (!context.mounted) return;
                          final message = store.statusMessage;
                          if (message != null && message.isNotEmpty) {
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text(message)));
                          }
                        },
                  tooltip: isSyncing ? '同步中' : '重新同步',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        ...accounts.map((account) {
          final txns = store.transactionsForAccount(account.id);
          final bills = store.billsForAccount(account.id);
          final loans = store.loansForAccount(account.id);
          VoidCallback? onTap;
          if (account.type == 'credit_card') {
            onTap = () {
              context
                  .findAncestorStateOfType<MainScreenState>()
                  ?.navigateToTransactions(
                    accountId: account.id,
                    entryType: 'credit_card',
                  );
            };
          } else if (account.type == 'deposit' || account.type == null) {
            onTap = () {
              context
                  .findAncestorStateOfType<MainScreenState>()
                  ?.navigateToTransactions(
                    accountId: account.id,
                    entryType: 'account',
                  );
            };
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _SyncedAccountTile(
              isDark: isDark,
              theme: theme,
              account: account,
              creditLimit: store.creditLimitForDisplay(account),
              availableCredit: store.availableCreditForDisplay(account),
              usesSharedCreditSummary: store.usesSharedCreditSummary(account),
              creditCardNetAmount: store.creditCardNetAmountForDisplay(account),
              transactions: txns,
              bills: bills,
              loans: loans,
              syncLabel: syncLabel,
              onTap: onTap,
            ),
          );
        }),
      ],
    );
  }
}

class _SyncedAccountTile extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final AppAccount account;
  final double? creditLimit;
  final double? availableCredit;
  final bool usesSharedCreditSummary;
  final double creditCardNetAmount;
  final List<AppTransaction> transactions;
  final List<AppCreditCardBill> bills;
  final List<AppLoan> loans;
  final String syncLabel;
  final VoidCallback? onTap;

  const _SyncedAccountTile({
    required this.isDark,
    required this.theme,
    required this.account,
    this.creditLimit,
    this.availableCredit,
    this.usesSharedCreditSummary = false,
    this.creditCardNetAmount = 0,
    required this.transactions,
    required this.bills,
    required this.loans,
    required this.syncLabel,
    this.onTap,
  });

  String _fmt(double v) => v
      .abs()
      .toStringAsFixed(0)
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');

  bool get _isManual =>
      account.bankConnectionId == null || account.bankConnectionId!.isEmpty;

  String _title() {
    if (_isManual) return account.name;
    switch (account.type) {
      case 'credit_card':
        return '信用卡';
      case 'loan':
        return '貸款';
      default:
        if (account.currency.trim().toUpperCase() != 'TWD') {
          return '外幣帳戶';
        }
        return account.name == '主帳戶' ? account.name : '帳戶';
    }
  }

  String? _subtitle() {
    if (_isManual) return null;
    final acctNo = account.accountNumber;
    final hasAcctNo =
        acctNo != null && acctNo.isNotEmpty && !acctNo.startsWith('manual:');

    switch (account.type) {
      case 'credit_card':
        if (availableCredit != null) {
          final label = usesSharedCreditSummary ? '共享可用額度' : '可用額度';
          return hasAcctNo
              ? '$acctNo・$label \$ ${_fmt(availableCredit!)}'
              : '$label \$ ${_fmt(availableCredit!)}';
        }
        if (hasAcctNo) return acctNo;
        return bills.isNotEmpty ? '本期帳單 ${bills.length} 筆' : null;
      case 'loan':
        final parts = <String>[];
        if (hasAcctNo) parts.add(acctNo);
        if (loans.isNotEmpty && loans.first.rate > 0) {
          parts.add('利率 ${loans.first.rate}%');
        }
        return parts.isNotEmpty ? parts.join('・') : null;
      default:
        final parts = <String>[];
        if (account.currency.trim().toUpperCase() != 'TWD') {
          parts.add(account.currency.trim().toUpperCase());
        }
        if (hasAcctNo) parts.add(acctNo);
        return parts.isNotEmpty ? parts.join('・') : null;
    }
  }

  double _amount() {
    switch (account.type) {
      case 'credit_card':
        return creditCardNetAmount;
      case 'loan':
        return -loans.fold<double>(0, (sum, loan) => sum + loan.balance);
      default:
        return account.balance;
    }
  }

  Color _amountColor(double amount) {
    if (amount > 0) {
      return isDark ? AppColors.incomeLight : AppColors.income;
    }
    if (amount < 0) {
      return isDark ? AppColors.expenseLight : AppColors.expense;
    }
    return isDark ? AppColors.darkText : AppColors.lightText;
  }

  Color _tileIconColor() {
    return isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
  }

  Color _tileIconBackground() {
    return _tileIconColor().withValues(alpha: isDark ? 0.18 : 0.12);
  }

  IconData _icon() {
    switch (account.type) {
      case 'credit_card':
        return Icons.credit_card_rounded;
      case 'loan':
        return Icons.account_balance_rounded;
      default:
        return Icons.savings_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final amount = _amount();
    final amountColor = _amountColor(amount);
    final amountText = '\$ ${amount < 0 ? '-' : ''}${_fmt(amount)}';

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.14 : 0.08),
              blurRadius: 16,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: _tileIconBackground(),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_icon(), size: 22, color: _tileIconColor()),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _title(),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_subtitle() != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _subtitle()!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark
                            ? AppColors.darkTextMuted
                            : AppColors.lightTextMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  amountText,
                  style: GoogleFonts.firaCode(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: amountColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  syncLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final String message;
  final bool isDark;
  final bool isSyncing;

  const _StatusBanner({
    required this.message,
    required this.isDark,
    required this.isSyncing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF162033) : const Color(0xFFF3F6FB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isSyncing ? Icons.sync : Icons.check_circle_outline,
            size: 18,
            color: isDark ? AppColors.primaryLight : AppColors.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 12,
                color: isDark ? AppColors.darkText : AppColors.lightText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- Portfolio Card ----------

class _PortfolioCard extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final double totalAsset;
  final int bankConnectionCount;
  final int manualAccountCount;

  const _PortfolioCard({
    required this.isDark,
    required this.theme,
    required this.totalAsset,
    required this.bankConnectionCount,
    required this.manualAccountCount,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1A1F4E), const Color(0xFF0D1333)]
              : [const Color(0xFF0F172A), const Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark
              ? AppColors.primaryLight.withValues(alpha: 0.2)
              : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '總資產',
            style: TextStyle(color: Colors.white60, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Text(
            '\$ ${_fmt(totalAsset)}',
            style: GoogleFonts.firaCode(
              color: Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$bankConnectionCount 個銀行連線，$manualAccountCount 個手動帳戶',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(double value) => value
      .toStringAsFixed(0)
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
}

class _EmptyOverviewCard extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final bool hasBankConnections;

  const _EmptyOverviewCard({
    required this.isDark,
    required this.theme,
    required this.hasBankConnections,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.account_balance_wallet_outlined,
                size: 18,
                color: isDark ? AppColors.primaryLight : AppColors.primary,
              ),
              const SizedBox(width: 8),
              Text(
                hasBankConnections ? '還沒有同步資料' : '尚未連結銀行',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            hasBankConnections
                ? '前往設定頁確認銀行連線，或回到這裡按同步，抓取最新的存款、卡費與貸款資料。'
                : '先到設定頁新增銀行連線，之後回到總覽頁按一次同步，就會把該銀行支援的資料全部抓回來。',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () {
              context
                  .findAncestorStateOfType<MainScreenState>()
                  ?.navigateToSettings();
            },
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('前往設定頁'),
          ),
        ],
      ),
    );
  }
}

// ---------- Month Summary ----------

class _MonthSummary extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final double income;
  final double expense;

  const _MonthSummary({
    required this.isDark,
    required this.theme,
    required this.income,
    required this.expense,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StatCard(
            label: '本月收入',
            amount: '+${_fmt(income)}',
            color: isDark ? AppColors.incomeLight : AppColors.income,
            icon: Icons.trending_up_rounded,
            isDark: isDark,
            theme: theme,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StatCard(
            label: '本月支出',
            amount: '-${_fmt(expense.abs())}',
            color: isDark ? AppColors.expenseLight : AppColors.expense,
            icon: Icons.trending_down_rounded,
            isDark: isDark,
            theme: theme,
          ),
        ),
      ],
    );
  }

  String _fmt(double v) => v
      .abs()
      .toStringAsFixed(0)
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
}

class _StatCard extends StatelessWidget {
  final String label;
  final String amount;
  final Color color;
  final IconData icon;
  final bool isDark;
  final ThemeData theme;

  const _StatCard({
    required this.label,
    required this.amount,
    required this.color,
    required this.icon,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Text(label, style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            amount,
            style: GoogleFonts.firaCode(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- Account Section ----------

class _AccountSection extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;
  final AppAccount account;
  final double balance;
  final List<AppTransaction> transactions;
  final double billTotal;
  final bool hasBills;
  final List<AppLoan> loans;

  const _AccountSection({
    required this.isDark,
    required this.theme,
    required this.account,
    this.balance = 0,
    required this.transactions,
    this.billTotal = 0,
    this.hasBills = false,
    required this.loans,
  });

  String _fmt(double v) => v
      .abs()
      .toStringAsFixed(0)
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');

  @override
  Widget build(BuildContext context) {
    final hasCreditSummary =
        account.creditLimit != null || account.availableCredit != null;
    final remainingCredit = account.availableCredit ?? 0;
    final usedCredit = math
        .max((account.creditLimit ?? 0) - remainingCredit, 0)
        .toDouble();
    final hasHeaderData =
        balance != 0 || hasCreditSummary || hasBills || loans.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
            ),
            child: Row(
              children: [
                if (account.assetPath != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      account.assetPath!,
                      width: 36,
                      height: 36,
                      fit: BoxFit.cover,
                    ),
                  )
                else
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: account.color.withValues(alpha: 0.15),
                    child: Text(
                      account.name.substring(0, 1),
                      style: TextStyle(
                        color: account.color,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    account.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.income.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    account.isManual ? '手動' : '已同步',
                    style: TextStyle(
                      color: isDark ? AppColors.incomeLight : AppColors.income,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Account balance
                _InfoRow(
                  label: '帳戶餘額',
                  value: 'NT\$ ${_fmt(balance)}',
                  isDark: isDark,
                  theme: theme,
                ),
                const SizedBox(height: 10),

                if (hasCreditSummary) ...[
                  _InfoRow(
                    label: '剩餘額度',
                    value: 'NT\$ ${_fmt(remainingCredit)}',
                    isDark: isDark,
                    theme: theme,
                  ),
                  const SizedBox(height: 10),
                  _InfoRow(
                    label: '已用額度',
                    value: 'NT\$ ${_fmt(usedCredit)}',
                    isDark: isDark,
                    theme: theme,
                  ),
                  const SizedBox(height: 10),
                ],

                // Credit card bill total
                if (hasBills) ...[
                  _InfoRow(
                    label: '本期帳單',
                    value: 'NT\$ ${_fmt(billTotal)}',
                    isDark: isDark,
                    theme: theme,
                  ),
                  const SizedBox(height: 10),
                ],

                // Loan info
                if (loans.isNotEmpty) ...[
                  ...loans.map(
                    (loan) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _InfoRow(
                        label: loan.description,
                        value: 'NT\$ ${_fmt(loan.balance)}',
                        isDark: isDark,
                        theme: theme,
                      ),
                    ),
                  ),
                  if (loans.first.rate > 0)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '利率 ${loans.first.rate}%',
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark
                              ? AppColors.darkTextMuted
                              : AppColors.lightTextMuted,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                ],

                // Recent transactions
                if (transactions.isNotEmpty) ...[
                  if (hasHeaderData)
                    Divider(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                      height: 1,
                    ),
                  if (hasHeaderData) const SizedBox(height: 12),
                  Text(
                    '近期交易',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: isDark
                          ? AppColors.darkTextMuted
                          : AppColors.lightTextMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...transactions
                      .take(3)
                      .map(
                        (t) => _TxnRow(txn: t, isDark: isDark, theme: theme),
                      ),
                  if (transactions.length > 3)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Center(
                        child: GestureDetector(
                          onTap: () {
                            context
                                .findAncestorStateOfType<MainScreenState>()
                                ?.navigateToTransactions(accountId: account.id);
                          },
                          child: Text(
                            '查看更多 →',
                            style: TextStyle(
                              color: isDark
                                  ? AppColors.primaryLight
                                  : AppColors.primary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],

                // Empty state for manual accounts
                if (transactions.isEmpty &&
                    !hasBills &&
                    loans.isEmpty &&
                    !hasCreditSummary)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text('尚無資料', style: theme.textTheme.bodySmall),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BillsSummary extends StatelessWidget {
  final Map<String, double> billsByBank;
  final double totalAmount;
  final bool isDark;
  final ThemeData theme;

  const _BillsSummary({
    required this.billsByBank,
    required this.totalAmount,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1A1040), const Color(0xFF0D1333)]
              : [const Color(0xFF4C1D95), const Color(0xFF6D28D9)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '本期帳單',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              Text(
                'NT\$ ${_fmt(totalAmount)}',
                style: GoogleFonts.firaCode(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...billsByBank.entries.map(
            (entry) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Text(
                    entry.key,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'NT\$ ${_fmt(entry.value)}',
                    style: GoogleFonts.firaCode(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(double v) => v
      .abs()
      .toStringAsFixed(0)
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isDark;
  final ThemeData theme;

  const _InfoRow({
    required this.label,
    required this.value,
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
          value,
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

class _TxnRow extends StatelessWidget {
  final AppTransaction txn;
  final bool isDark;
  final ThemeData theme;

  const _TxnRow({required this.txn, required this.isDark, required this.theme});

  @override
  Widget build(BuildContext context) {
    final isExpense = txn.amount < 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            isExpense
                ? Icons.arrow_outward_rounded
                : Icons.arrow_downward_rounded,
            color: isExpense
                ? (isDark ? AppColors.expenseLight : AppColors.expense)
                : (isDark ? AppColors.incomeLight : AppColors.income),
            size: 16,
          ),
          const SizedBox(width: 8),
          Text(
            txn.date.substring(5),
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    txn.description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark ? AppColors.darkText : AppColors.lightText,
                    ),
                    overflow: TextOverflow.ellipsis,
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
          ),
          const SizedBox(width: 12),
          Text(
            '${txn.amount < 0 ? "" : "+"}${txn.amount.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},')}',
            style: GoogleFonts.firaCode(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isExpense
                  ? (isDark ? AppColors.expenseLight : AppColors.expense)
                  : (isDark ? AppColors.incomeLight : AppColors.income),
            ),
          ),
        ],
      ),
    );
  }
}

class _AppLogo extends StatelessWidget {
  final bool isDark;
  const _AppLogo({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: const Size(28, 28), painter: _AppLogoPainter(isDark));
  }
}

class _AppLogoPainter extends CustomPainter {
  final bool isDark;
  _AppLogoPainter(this.isDark);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 32;

    // Three bar colors
    const teal = Color(0xFF22D3EE);
    const violet = Color(0xFFA78BFA);
    const green = Color(0xFF34D399);
    const tealFill = Color(0xFF06B6D4);
    const violetFill = Color(0xFF8B5CF6);
    const greenFill = Color(0xFF10B981);

    // Bar definitions: (x, top, width, height, strokeColor, fillColor)
    final bars = [
      (4.0, 10.0, 6.0, 18.0, teal, tealFill),
      (13.0, 4.0, 6.0, 24.0, violet, violetFill),
      (22.0, 12.0, 6.0, 16.0, green, greenFill),
    ];

    for (final (x, top, w, h, stroke, fill) in bars) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x * s, top * s, w * s, h * s),
        Radius.circular(2 * s),
      );

      // Gradient fill
      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [fill.withValues(alpha: 0.05), fill],
        ).createShader(Rect.fromLTWH(x * s, top * s, w * s, h * s));
      canvas.drawRRect(rect, fillPaint);

      // Stroke
      final strokePaint = Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * s;
      canvas.drawRRect(rect, strokePaint);
    }

    // Base line
    final linePaint = Paint()
      ..color = isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)
      ..strokeWidth = 1.5 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(2 * s, 28 * s), Offset(30 * s, 28 * s), linePaint);
  }

  @override
  bool shouldRepaint(_AppLogoPainter old) => old.isDark != isDark;
}
