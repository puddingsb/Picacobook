import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'app_models.dart';
import 'app_repository.dart';
import '../services/moneybook_import.dart';

export 'app_models.dart';

// ---------- Store ----------

class AppDataStore extends ChangeNotifier {

  final AppRepository? repository;
  final List<AppBankConnection> _bankConnections = [];
  final List<AppAccount> _accounts = [];
  final List<AppTransaction> _transactions = [];
  final List<AppCreditCardBill> _creditCardBills = [];
  final List<AppLoan> _loans = [];
  final List<AppCategory> _categories = [];
  final List<AppBillSummary> _billSummaries = [];
  int _nextId = 1000;
  bool _isLoadingRemote = false;
  final Set<String> _syncingConnectionIds = {};
  final Map<String, String> _lastSyncResult = {};
  final Map<String, String?> _lastSyncError = {};
  String? _statusMessage;
  bool _showStatusBanner = false;

  AppDataStore({this.repository});

  List<AppBankConnection> get bankConnections =>
      List.unmodifiable(_bankConnections);

  List<AppAccount> get accounts => List.unmodifiable(_accounts);
  List<AppTransaction> get transactions => List.unmodifiable(_transactions);
  List<AppCreditCardBill> get creditCardBills =>
      List.unmodifiable(_creditCardBills);
  List<AppLoan> get loans => List.unmodifiable(_loans);
  List<AppCategory> get categories => List.unmodifiable(_categories);
  List<AppBillSummary> get billSummaries => List.unmodifiable(_billSummaries);

  double get unpaidBillTotal =>
      _billSummaries.where((b) => !b.isPaid).fold(0.0, (s, b) => s + b.amount);

  List<AppBillSummary> get unpaidBills =>
      _billSummaries.where((b) => !b.isPaid).toList();

  List<AppBillSummary> get paidBills =>
      _billSummaries.where((b) => b.isPaid).toList();
  bool get isLoadingRemote => _isLoadingRemote;
  bool get isSyncing => _syncingConnectionIds.isNotEmpty;
  bool isConnectionSyncing(String id) => _syncingConnectionIds.contains(id);
  String? lastSyncResult(String id) => _lastSyncResult[id];
  String? lastSyncError(String id) => _lastSyncError[id];
  String? get statusMessage => _statusMessage;
  bool get showStatusBanner => _showStatusBanner && _statusMessage != null;

  String _genId() => '${_nextId++}';

  bool _isImportConnection(String? bankConnectionId) {
    if (bankConnectionId == null) return false;
    return _bankConnections.any(
      (c) => c.id == bankConnectionId && c.bankCode.startsWith('import_'),
    );
  }

  List<AppAccount> get manualAccounts => _accounts
      .where(
        (account) =>
            account.bankConnectionId == null ||
            account.bankConnectionId!.isEmpty ||
            _isImportConnection(account.bankConnectionId),
      )
      .toList();

  List<AppAccount> get syncedAccounts =>
      _accounts.where((account) {
        final bankConnectionId = account.bankConnectionId;
        return bankConnectionId != null &&
            bankConnectionId.isNotEmpty &&
            !_isImportConnection(bankConnectionId);
      }).toList()..sort((a, b) {
        final aConn = _bankConnections
            .where((c) => c.id == a.bankConnectionId)
            .firstOrNull;
        final bConn = _bankConnections
            .where((c) => c.id == b.bankConnectionId)
            .firstOrNull;

        final connCmp = (aConn?.sortOrder ?? 999).compareTo(
          bConn?.sortOrder ?? 999,
        );
        if (connCmp != 0) return connCmp;

        int typeOrder(String? type) {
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

        final typeCmp = typeOrder(a.type).compareTo(typeOrder(b.type));
        if (typeCmp != 0) return typeCmp;

        final numberCmp = (a.accountNumber ?? '').compareTo(
          b.accountNumber ?? '',
        );
        if (numberCmp != 0) return numberCmp;

        return a.name.compareTo(b.name);
      });

  List<AppAccount> get syncedAccountGroups {
    final groups = <String, AppAccount>{};
    final balances = <String, double>{};
    final creditLimits = <String, double>{};
    final availableCredits = <String, double>{};
    final hasCreditLimit = <String, bool>{};
    final hasAvailableCredit = <String, bool>{};
    for (final account in _accounts) {
      final bankConnectionId = account.bankConnectionId;
      if (bankConnectionId == null || bankConnectionId.isEmpty) continue;
      if (_isImportConnection(bankConnectionId)) continue;
      balances[bankConnectionId] =
          (balances[bankConnectionId] ?? 0) + account.balance;
      if (account.creditLimit != null) {
        creditLimits[bankConnectionId] = math.max(
          creditLimits[bankConnectionId] ?? 0,
          account.creditLimit!,
        );
        hasCreditLimit[bankConnectionId] = true;
      }
      if (account.availableCredit != null) {
        availableCredits[bankConnectionId] = math.max(
          availableCredits[bankConnectionId] ?? 0,
          account.availableCredit!,
        );
        hasAvailableCredit[bankConnectionId] = true;
      }
      groups.putIfAbsent(
        bankConnectionId,
        () => AppAccount(
          id: bankConnectionId,
          name: bankConnectionName(bankConnectionId) ?? account.name,
          assetPath: account.assetPath,
          color: account.color,
          isManual: false,
          bankConnectionId: bankConnectionId,
        ),
      );
    }
    return groups.entries.map((entry) {
      final account = entry.value;
      return AppAccount(
        id: account.id,
        name: account.name,
        assetPath: account.assetPath,
        color: account.color,
        isManual: false,
        bankConnectionId: account.bankConnectionId,
        balance: balances[entry.key] ?? 0,
        creditLimit: hasCreditLimit[entry.key] == true
            ? creditLimits[entry.key]
            : null,
        availableCredit: hasAvailableCredit[entry.key] == true
            ? availableCredits[entry.key]
            : null,
      );
    }).toList()..sort((a, b) {
      final aConn = _bankConnections
          .where((c) => c.id == a.bankConnectionId)
          .firstOrNull;
      final bConn = _bankConnections
          .where((c) => c.id == b.bankConnectionId)
          .firstOrNull;
      return (aConn?.sortOrder ?? 999).compareTo(bConn?.sortOrder ?? 999);
    });
  }

  List<AppAccount> get visibleAccounts => [
    ...syncedAccounts,
    ...manualAccounts,
  ];

  void replaceAll({
    required List<AppBankConnection> bankConnections,
    required List<AppAccount> accounts,
    required List<AppTransaction> transactions,
    required List<AppCreditCardBill> creditCardBills,
    required List<AppLoan> loans,
    List<AppCategory> categories = const [],
    List<AppBillSummary> billSummaries = const [],
    bool notify = true,
  }) {
    _bankConnections
      ..clear()
      ..addAll(bankConnections);
    _accounts
      ..clear()
      ..addAll(accounts);
    _transactions
      ..clear()
      ..addAll(transactions);
    _creditCardBills
      ..clear()
      ..addAll(creditCardBills);
    _loans
      ..clear()
      ..addAll(loans);
    _categories
      ..clear()
      ..addAll(categories);
    _billSummaries
      ..clear()
      ..addAll(billSummaries);
    _resetNextId();
    if (notify) {
      notifyListeners();
    }
  }

  Future<void> refreshFromRepository() async {
    await _refreshFromRepository();
  }

  Future<void> _refreshFromRepository({
    bool announceLoading = true,
    bool announceSuccess = true,
  }) async {
    if (repository == null) return;
    _isLoadingRemote = true;
    if (announceLoading) {
      _statusMessage = '同步本機畫面與後端資料...';
      _showStatusBanner = false;
    }
    notifyListeners();

    try {
      final snapshot = await repository!.loadSnapshot();
      replaceAll(
        bankConnections: snapshot.bankConnections,
        accounts: snapshot.accounts,
        transactions: snapshot.transactions,
        creditCardBills: snapshot.creditCardBills,
        loans: snapshot.loans,
        categories: snapshot.categories,
        billSummaries: snapshot.billSummaries,
        notify: false,
      );
      if (announceSuccess) {
        _statusMessage = '已從後端載入最新資料';
        _showStatusBanner = false;
      }
    } catch (e) {
      _statusMessage = '後端未連線，保留本地資料：$e';
      _showStatusBanner = true;
    } finally {
      _isLoadingRemote = false;
      notifyListeners();
    }
  }

  Future<void> connectBankConnection({
    required String bankCode,
    required String displayName,
    required String idNumber,
    required String username,
    required String password,
  }) async {
    if (repository == null) return;

    _statusMessage = '建立銀行連線中...';
    _showStatusBanner = true;
    notifyListeners();

    final normalizedIDNumber = _normalizeIDNumber(idNumber);
    final normalizedUsername = username.trim();

    try {
      final connection = await repository!.createBankConnection(
        bankCode: bankCode,
        displayName: displayName,
        credentials: {
          'id_number': normalizedIDNumber,
          'username': normalizedUsername,
          'password': password,
        },
      );
      await _refreshFromRepository(
        announceLoading: false,
        announceSuccess: false,
      );
      // Fire and forget — don't block UI while syncing
      syncBankConnection(connection.id, refreshAfter: true);
    } catch (e) {
      _statusMessage = '建立銀行連線失敗：$e';
      _showStatusBanner = true;
      notifyListeners();
    }
  }

  Future<void> updateBankConnection({
    required String bankConnectionId,
    required String bankCode,
    required String displayName,
    required String idNumber,
    required String username,
    required String password,
  }) async {
    if (repository == null) return;

    _statusMessage = '更新銀行連線中...';
    _showStatusBanner = true;
    notifyListeners();

    final normalizedIDNumber = _normalizeIDNumber(idNumber);
    final normalizedUsername = username.trim();

    try {
      final connection = await repository!.updateBankConnection(
        bankConnectionId: bankConnectionId,
        bankCode: bankCode,
        displayName: displayName,
        credentials: {
          'id_number': normalizedIDNumber,
          'username': normalizedUsername,
          'password': password,
        },
      );
      await _refreshFromRepository(
        announceLoading: false,
        announceSuccess: false,
      );
      _statusMessage = '銀行連線已更新';
      _showStatusBanner = true;
      notifyListeners();
      final ids = bankConnections.map((item) => item.id).toSet();
      if (ids.contains(connection.id)) {
        // Fire and forget — don't block UI while syncing
        syncBankConnection(connection.id, refreshAfter: true);
      }
    } catch (e) {
      _statusMessage = '更新失敗：$e';
      _showStatusBanner = true;
      notifyListeners();
    }
  }

  Future<void> deleteBankConnection(String bankConnectionId) async {
    if (repository == null) return;

    _statusMessage = '刪除銀行連線中...';
    _showStatusBanner = true;
    notifyListeners();

    try {
      await repository!.deleteBankConnection(
        bankConnectionId: bankConnectionId,
      );
      await _refreshFromRepository(
        announceLoading: false,
        announceSuccess: false,
      );
      _statusMessage = '銀行連線已刪除';
      _showStatusBanner = true;
    } catch (e) {
      _statusMessage = '刪除失敗：$e';
      _showStatusBanner = true;
    } finally {
      notifyListeners();
    }
  }

  Future<void> syncAllBankConnections() async {
    if (repository == null) return;
    final ids = bankConnections.map((item) => item.id).toList();
    if (ids.isEmpty) {
      _statusMessage = '目前沒有可同步的銀行連線';
      _showStatusBanner = true;
      notifyListeners();
      return;
    }

    _syncingConnectionIds.addAll(ids);
    int completedCount = 0;
    int successCount = 0;
    int failedCount = 0;
    _statusMessage = '銀行資料同步中... 0/${ids.length}';
    _showStatusBanner = true;
    notifyListeners();

    // Fire all sync requests in parallel.
    final futures = ids.map((id) async {
      try {
        final run = await repository!.startSync(id);
        final finalStatus = await _pollSyncRun(run.id);
        _lastSyncResult[id] = finalStatus.status;
        _lastSyncError[id] = finalStatus.status == 'failed'
            ? _friendlyError(finalStatus.errorSummary)
            : null;
        final failed = finalStatus.status == 'failed';
        if (failed) {
          failedCount += 1;
        } else {
          successCount += 1;
        }
        completedCount += 1;

        // Refresh data immediately so completed bank data shows up.
        await _refreshFromRepository(
          announceLoading: false,
          announceSuccess: false,
        );
        _statusMessage = completedCount < ids.length
            ? '銀行資料同步中... $completedCount/${ids.length}'
            : '銀行資料已同步完畢，$successCount 個成功，$failedCount 個失敗';
        _showStatusBanner = true;
      } catch (e) {
        _lastSyncResult[id] = 'failed';
        _lastSyncError[id] = '同步失敗';
        failedCount += 1;
        completedCount += 1;
        _statusMessage = '銀行資料同步中... $completedCount/${ids.length}';
      } finally {
        _syncingConnectionIds.remove(id);
      }
      notifyListeners();
    }).toList();

    await Future.wait(futures);

    if (failedCount == 0) {
      _statusMessage = '銀行資料已同步完畢';
    } else {
      final errors = _lastSyncError.values
          .where((e) => e != null)
          .toSet();
      _statusMessage = errors.length == 1
          ? '同步完畢（$failedCount 個失敗）：${errors.first}'
          : '同步完畢，$successCount 個成功，$failedCount 個失敗';
    }
    _showStatusBanner = true;
    notifyListeners();
  }

  Future<void> syncBankConnection(
    String bankConnectionId, {
    bool refreshAfter = true,
  }) async {
    await _syncBankConnection(bankConnectionId, refreshAfter: refreshAfter);
  }

  Future<String?> _syncBankConnection(
    String bankConnectionId, {
    bool refreshAfter = true,
    bool announceStart = true,
  }) async {
    if (repository == null) return null;

    // Skip import-only bank connections
    final connection = _bankConnections
        .where((c) => c.id == bankConnectionId)
        .firstOrNull;
    if (connection != null && connection.bankCode.startsWith('import_')) {
      _statusMessage = '「${connection.displayName}」為匯入帳戶，無法同步';
      _showStatusBanner = true;
      notifyListeners();
      return null;
    }

    _syncingConnectionIds.add(bankConnectionId);
    if (announceStart) {
      _statusMessage = '銀行資料同步中...';
      _showStatusBanner = true;
    }
    notifyListeners();

    try {
      final run = await repository!.startSync(bankConnectionId);
      final finalStatus = await _pollSyncRun(run.id);
      if (refreshAfter) {
        await _refreshFromRepository(
          announceLoading: false,
          announceSuccess: false,
        );
      }
      _lastSyncResult[bankConnectionId] = finalStatus.status;
      _lastSyncError[bankConnectionId] = finalStatus.status == 'failed'
          ? _friendlyError(finalStatus.errorSummary)
          : null;
      _statusMessage = _messageForSyncRun(finalStatus);
      _showStatusBanner = true;
      return finalStatus.status;
    } catch (e) {
      _lastSyncResult[bankConnectionId] = 'failed';
      _lastSyncError[bankConnectionId] = '同步失敗';
      rethrow;
    } finally {
      _syncingConnectionIds.remove(bankConnectionId);
      notifyListeners();
    }
  }

  Future<SyncRunStatus> _pollSyncRun(String syncRunId) async {
    SyncRunStatus current = await repository!.getSyncRun(syncRunId);
    for (int attempt = 0; attempt < 150; attempt++) {
      if (_isCompletedStatus(current.status)) {
        return current;
      }
      await Future<void>.delayed(const Duration(seconds: 4));
      current = await repository!.getSyncRun(syncRunId);
    }
    return current;
  }

  bool _isCompletedStatus(String status) {
    return status == 'success' ||
        status == 'partial_success' ||
        status == 'failed';
  }

  static String _friendlyError(String? raw) {
    if (raw == null || raw.isEmpty) return '同步失敗';
    final loginMatch = RegExp(r'login_error:\s*(.+)').firstMatch(raw);
    if (loginMatch != null) return '登入失敗：${loginMatch.group(1)!.trim()}';
    if (raw.contains('CAPTCHA failed')) return '驗證碼辨識失敗';
    if (raw.contains('SAFETY STOP')) return '安全停止：表單填入異常';
    if (raw.contains('missing bank credentials')) return '缺少銀行帳密';
    return '同步失敗';
  }

  String _messageForSyncRun(SyncRunStatus status) {
    switch (status.status) {
      case 'success':
        return '銀行資料已同步完畢';
      case 'partial_success':
        return '銀行資料已同步完畢（部分失敗）';
      case 'failed':
        return _friendlyError(status.errorSummary);
      default:
        return '同步時間過長，請稍後重新整理';
    }
  }

  Future<MoneybookImportResult> importMoneybook({
    required Uint8List zipBytes,
    required String password,
  }) async {
    _statusMessage = '準備匯入...';
    _showStatusBanner = true;
    notifyListeners();

    final result = await importMoneybookZip(
      zipBytes: zipBytes,
      password: password,
      store: this,
      onProgress: (message) {
        _statusMessage = message;
        notifyListeners();
      },
    );

    if (result.errors.isEmpty) {
      _statusMessage =
          '匯入完成：${result.accountCount} 個帳戶、'
          '${result.transactionCount} 筆交易';
    } else {
      _statusMessage = '匯入完成（有錯誤）：${result.errors.length} 項失敗';
    }
    _showStatusBanner = true;
    notifyListeners();

    return result;
  }

  String _normalizeIDNumber(String value) {
    return value.trim().replaceAll(' ', '').toUpperCase();
  }

  // ---------- Account CRUD ----------

  Future<void> addAccount({
    required String name,
    String? assetPath,
    Color color = Colors.blueGrey,
    bool isManual = true,
  }) async {
    if (repository != null) {
      await repository!.createManualAccount(name: name);
      await _refreshFromRepository(
        announceLoading: false,
        announceSuccess: false,
      );
    } else {
      _accounts.add(
        AppAccount(
          id: _genId(),
          name: name,
          assetPath: assetPath,
          color: color,
          isManual: isManual,
          bankConnectionId: null,
        ),
      );
      notifyListeners();
    }
  }

  Future<void> removeAccount(String accountId) async {
    if (repository != null) {
      await repository!.deleteManualAccount(accountId: accountId);
      await _refreshFromRepository(
        announceLoading: false,
        announceSuccess: false,
      );
    } else {
      _accounts.removeWhere((a) => a.id == accountId);
      _transactions.removeWhere((t) => t.accountId == accountId);
      _creditCardBills.removeWhere((b) => b.accountId == accountId);
      _loans.removeWhere((l) => l.accountId == accountId);
      notifyListeners();
    }
  }

  // ---------- Transaction CRUD ----------

  Future<void> addTransaction({
    required String accountId,
    required String description,
    required double amount,
    required String date,
    String type = '手動',
    String? categoryId,
  }) async {
    if (repository != null) {
      await repository!.createManualTransaction(
        accountId: accountId,
        description: description,
        amount: amount,
        date: date,
        categoryId: categoryId,
      );
      await _refreshFromRepository(
        announceLoading: false,
        announceSuccess: false,
      );
    } else {
      final cat = categoryId != null
          ? _categories.where((c) => c.id == categoryId).firstOrNull
          : null;
      _transactions.add(
        AppTransaction(
          id: _genId(),
          accountId: accountId,
          description: description,
          amount: amount,
          date: date,
          type: type,
          categoryId: categoryId,
          categoryName: cat?.name,
          categoryIcon: cat?.icon,
        ),
      );
      notifyListeners();
    }
  }

  void removeTransaction(String transactionId) {
    _transactions.removeWhere((t) => t.id == transactionId);
    notifyListeners();
  }

  Future<void> excludeTransaction(String itemId) async {
    if (repository == null) return;
    final isBill = itemId.startsWith('cc_');
    if (isBill) {
      final realId = itemId.replaceFirst('cc_', '');
      await repository!.deleteCreditCardBill(billId: realId);
      _creditCardBills.removeWhere((b) => b.id == realId);
    } else {
      await repository!.deleteTransaction(transactionId: itemId);
      _transactions.removeWhere((t) => t.id == itemId);
    }
    notifyListeners();
  }

  // ---------- Credit Card Bill CRUD ----------

  void addCreditCardBill({
    required String accountId,
    required String description,
    required double amount,
    required String transactionDate,
    required String postingDate,
    required String cardLastFour,
  }) {
    _creditCardBills.add(
      AppCreditCardBill(
        id: _genId(),
        accountId: accountId,
        description: description,
        amount: amount,
        transactionDate: transactionDate,
        postingDate: postingDate,
        cardLastFour: cardLastFour,
      ),
    );
    notifyListeners();
  }

  void removeCreditCardBill(String billId) {
    _creditCardBills.removeWhere((b) => b.id == billId);
    notifyListeners();
  }

  // ---------- Category ----------

  List<AppCategory> categoriesForDirection(String direction) {
    return _categories.where((c) => c.direction == direction).toList();
  }

  Future<void> updateTransactionCategory(
    String txnId,
    String? categoryId, {
    String futureMatchScope = 'none',
  }) async {
    if (repository == null) return;
    await repository!.updateTransactionCategory(
      transactionId: txnId,
      categoryId: categoryId,
      futureMatchScope: futureMatchScope,
    );
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> updateBillCategory(
    String billId,
    String? categoryId, {
    String futureMatchScope = 'none',
  }) async {
    if (repository == null) return;
    await repository!.updateBillCategory(
      billId: billId,
      categoryId: categoryId,
      futureMatchScope: futureMatchScope,
    );
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> markBillPaid(String billId) async {
    if (repository == null) return;
    await repository!.markBillPaid(billId: billId);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> markBillUnpaid(String billId) async {
    if (repository == null) return;
    await repository!.markBillUnpaid(billId: billId);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> reorderBankConnections(List<String> ids) async {
    if (repository == null) return;
    await repository!.reorderBankConnections(ids: ids);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> reorderAccounts(List<String> ids) async {
    if (repository == null) return;
    await repository!.reorderAccounts(ids: ids);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> createCategory({
    required String name,
    required String icon,
    required String color,
    required String direction,
  }) async {
    if (repository == null) return;
    await repository!.createCategory(
      name: name,
      icon: icon,
      color: color,
      direction: direction,
    );
    final cats = await repository!.loadCategories();
    _categories
      ..clear()
      ..addAll(cats);
    notifyListeners();
  }

  Future<void> updateCategoryInfo({
    required String categoryId,
    required String name,
    required String icon,
    required String color,
  }) async {
    if (repository == null) return;
    await repository!.updateCategory(
      categoryId: categoryId,
      name: name,
      icon: icon,
      color: color,
    );
    final cats = await repository!.loadCategories();
    _categories
      ..clear()
      ..addAll(cats);
    notifyListeners();
  }

  Future<void> deleteCategory(String categoryId) async {
    if (repository == null) return;
    await repository!.deleteCategory(categoryId: categoryId);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  // ---------- Loan ----------

  void addLoan({
    required String accountId,
    required String description,
    required double balance,
    required double rate,
    required String maturityDate,
  }) {
    _loans.add(
      AppLoan(
        accountId: accountId,
        description: description,
        balance: balance,
        rate: rate,
        maturityDate: maturityDate,
      ),
    );
    notifyListeners();
  }

  // ---------- Queries ----------

  /// All transactions + credit card bills merged into one list.
  List<AppTransaction> get allItems {
    final items = <AppTransaction>[..._transactions];
    for (final b in _creditCardBills) {
      items.add(
        AppTransaction(
          id: 'cc_${b.id}',
          accountId: b.accountId,
          description: b.description,
          amount: -b.amount,
          date: b.transactionDate,
          type: '信用卡',
          categoryId: b.categoryId,
          categoryName: b.categoryName,
          categoryIcon: b.categoryIcon,
          categoryDirection: b.categoryDirection,
          cardLastFour: b.cardLastFour,
        ),
      );
    }
    return items;
  }

  List<AppTransaction> allItemsForAccount(String accountId) {
    return allItems.where((t) => t.accountId == accountId).toList();
  }

  AppAccount? accountById(String id) {
    try {
      return _accounts.firstWhere((a) => a.id == id);
    } catch (_) {
      return null;
    }
  }

  bool isForeignCurrencyAccount(AppAccount account) {
    if (account.isManual) return false;
    if (account.type != 'deposit') return false;
    return account.currency.trim().toUpperCase() != 'TWD';
  }

  Iterable<AppAccount> _creditCardSiblings(AppAccount account) {
    final bankConnectionId = account.bankConnectionId;
    if (account.type != 'credit_card' ||
        bankConnectionId == null ||
        bankConnectionId.isEmpty) {
      return const <AppAccount>[];
    }

    return _accounts.where(
      (item) =>
          item.type == 'credit_card' &&
          item.bankConnectionId == bankConnectionId,
    );
  }

  AppAccount? sharedCreditSummarySource(AppAccount account) {
    final siblings = _creditCardSiblings(account).where(
      (item) => (item.creditLimit != null || item.availableCredit != null),
    );

    if (siblings.isEmpty) return null;

    return siblings.reduce((best, current) {
      final bestScore = (best.creditLimit ?? 0) + (best.availableCredit ?? 0);
      final currentScore =
          (current.creditLimit ?? 0) + (current.availableCredit ?? 0);
      return currentScore > bestScore ? current : best;
    });
  }

  double? creditLimitForDisplay(AppAccount account) {
    return account.creditLimit ??
        sharedCreditSummarySource(account)?.creditLimit;
  }

  double? availableCreditForDisplay(AppAccount account) {
    return account.availableCredit ??
        sharedCreditSummarySource(account)?.availableCredit;
  }

  bool usesSharedCreditSummary(AppAccount account) {
    if (sharedCreditSummarySource(account) == null) return false;

    final siblings = _creditCardSiblings(account).toList();
    if (siblings.length <= 1) return false;

    final summaryCount = siblings
        .where(
          (item) => item.creditLimit != null || item.availableCredit != null,
        )
        .length;
    return summaryCount > 0 && summaryCount < siblings.length;
  }

  String accountDisplayName(AppAccount account) {
    final bankName = account.bankConnectionId == null
        ? null
        : bankConnectionName(account.bankConnectionId!);
    final baseName = isForeignCurrencyAccount(account)
        ? '${bankName ?? account.name} 外幣帳戶'
        : account.name;

    final parts = <String>[baseName];
    if (isForeignCurrencyAccount(account)) {
      parts.add(account.currency.trim().toUpperCase());
    }

    final accountNumber = account.accountNumber?.trim() ?? '';
    if (accountNumber.isNotEmpty) {
      parts.add(accountNumber);
    }
    return parts.join(' ');
  }

  String accountName(String accountId) {
    final account = accountById(accountId);
    if (account == null) return '未知';
    return accountDisplayName(account);
  }

  String? bankConnectionName(String bankConnectionId) {
    for (final connection in _bankConnections) {
      if (connection.id == bankConnectionId) return connection.displayName;
    }
    return null;
  }

  String? bankConnectionIdForAccount(String accountId) {
    return accountById(accountId)?.bankConnectionId;
  }

  bool matchesVisibleAccountFilter(String visibleAccountId, String accountId) {
    if (visibleAccountId == 'all') return true;
    final account = accountById(accountId);
    if (account == null) return false;
    return account.id == visibleAccountId ||
        account.bankConnectionId == visibleAccountId;
  }

  List<AppTransaction> allItemsForVisibleAccount(String visibleAccountId) {
    if (visibleAccountId == 'all') return allItems;
    return allItems
        .where(
          (item) =>
              matchesVisibleAccountFilter(visibleAccountId, item.accountId),
        )
        .toList();
  }

  List<AppCreditCardBill> billsForVisibleAccount(String visibleAccountId) {
    if (visibleAccountId == 'all') return List.unmodifiable(_creditCardBills);
    return _creditCardBills
        .where(
          (bill) =>
              matchesVisibleAccountFilter(visibleAccountId, bill.accountId),
        )
        .toList();
  }

  List<AppLoan> loansForVisibleAccount(String visibleAccountId) {
    if (visibleAccountId == 'all') return List.unmodifiable(_loans);
    return _loans
        .where(
          (loan) =>
              matchesVisibleAccountFilter(visibleAccountId, loan.accountId),
        )
        .toList();
  }

  List<AppTransaction> transactionsForAccount(String accountId) {
    return _transactions.where((t) => t.accountId == accountId).toList();
  }

  List<AppCreditCardBill> billsForAccount(String accountId) {
    return _creditCardBills.where((b) => b.accountId == accountId).toList();
  }

  List<AppBillSummary> unpaidCreditCardSummariesForAccount(String accountId) {
    return _billSummaries
        .where(
          (summary) =>
              !summary.isPaid &&
              summary.billType == 'credit_card' &&
              summary.accountId == accountId,
        )
        .toList();
  }

  double unpaidCreditCardTotalForAccount(String accountId) {
    return unpaidCreditCardSummariesForAccount(
      accountId,
    ).fold<double>(0, (sum, summary) => sum + summary.amount);
  }

  double creditCardNetAmountForDisplay(AppAccount account) {
    if (account.type != 'credit_card') return 0;

    final hasOwnSummary =
        account.creditLimit != null || account.availableCredit != null;
    final creditLimit = creditLimitForDisplay(account);
    final availableCredit = availableCreditForDisplay(account);
    if (creditLimit != null && availableCredit != null) {
      final shouldSuppressSharedDuplicate =
          usesSharedCreditSummary(account) && !hasOwnSummary;
      if (shouldSuppressSharedDuplicate) return 0;
      return availableCredit - creditLimit;
    }

    final unpaidBillTotal = unpaidCreditCardTotalForAccount(account.id);
    if (unpaidBillTotal > 0) return -unpaidBillTotal;

    return 0;
  }

  List<AppLoan> loansForAccount(String accountId) {
    return _loans.where((l) => l.accountId == accountId).toList();
  }

  // ---------- Seed mock data ----------

  void seedMockData() {
    // Taishin
    const taishinId = 'taishin';
    _accounts.add(
      const AppAccount(
        id: taishinId,
        name: '台新銀行',
        assetPath: 'assets/banks/taishin.png',
        color: Color(0xFFE60012),
        bankConnectionId: null,
        creditLimit: 100000,
        availableCredit: 100030,
      ),
    );
    _transactions.addAll(const [
      AppTransaction(
        id: '1',
        accountId: taishinId,
        description: '繳台新卡費',
        amount: -30,
        date: '2026/04/06',
        type: '存款',
      ),
      AppTransaction(
        id: '2',
        accountId: taishinId,
        description: 'CD轉入',
        amount: 30,
        date: '2026/04/06',
        type: '存款',
      ),
      AppTransaction(
        id: '3',
        accountId: taishinId,
        description: '轉帳支取',
        amount: -13614,
        date: '2026/04/02',
        type: '存款',
      ),
      AppTransaction(
        id: '4',
        accountId: taishinId,
        description: 'CD轉入',
        amount: 13585,
        date: '2026/04/02',
        type: '存款',
      ),
    ]);
    _creditCardBills.addAll(const [
      AppCreditCardBill(
        id: '50',
        accountId: taishinId,
        description: 'GOOGLE*YOUTUBE',
        amount: 180,
        transactionDate: '2026/03/02',
        postingDate: '2026/03/05',
        cardLastFour: '5765',
      ),
    ]);
    _loans.add(
      const AppLoan(
        accountId: taishinId,
        description: '信用貸款',
        balance: 862476,
        rate: 3.88,
        maturityDate: '2032/03/12',
      ),
    );

    // Union Bank
    const unionId = 'union_bank';
    _accounts.add(
      const AppAccount(
        id: unionId,
        name: '聯邦銀行',
        assetPath: 'assets/banks/union_bank.png',
        color: Color(0xFF00A19A),
        bankConnectionId: null,
        creditLimit: 90000,
        availableCredit: 85695,
      ),
    );
    _creditCardBills.addAll(const [
      AppCreditCardBill(
        id: '60',
        accountId: unionId,
        description: '連加*愛買',
        amount: 269,
        transactionDate: '2026/03/04',
        postingDate: '2026/03/06',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '61',
        accountId: unionId,
        description: 'PAYPAL *XSOLLA TWITCH',
        amount: 81,
        transactionDate: '2026/03/04',
        postingDate: '2026/03/06',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '62',
        accountId: unionId,
        description: '歐付寶-lubby',
        amount: 2000,
        transactionDate: '2026/03/04',
        postingDate: '2026/03/07',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '63',
        accountId: unionId,
        description: '國外交易手續費',
        amount: 1,
        transactionDate: '2026/03/04',
        postingDate: '2026/03/06',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '64',
        accountId: unionId,
        description: 'Amazon web services',
        amount: 5,
        transactionDate: '2026/03/04',
        postingDate: '2026/03/06',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '65',
        accountId: unionId,
        description: '全聯福利中心',
        amount: 350,
        transactionDate: '2026/03/15',
        postingDate: '2026/03/17',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '66',
        accountId: unionId,
        description: '蝦皮購物',
        amount: 499,
        transactionDate: '2026/03/18',
        postingDate: '2026/03/20',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '67',
        accountId: unionId,
        description: 'STEAM PURCHASE',
        amount: 890,
        transactionDate: '2026/03/20',
        postingDate: '2026/03/22',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '68',
        accountId: unionId,
        description: 'Uber Eats',
        amount: 185,
        transactionDate: '2026/03/22',
        postingDate: '2026/03/24',
        cardLastFour: '4301',
      ),
      AppCreditCardBill(
        id: '69',
        accountId: unionId,
        description: '家樂福',
        amount: 1230,
        transactionDate: '2026/03/25',
        postingDate: '2026/03/27',
        cardLastFour: '4301',
      ),
    ]);

    _nextId = 1000;
  }

  void _resetNextId() {
    var nextNumericId = 1000;
    final ids = <String>[
      ..._accounts.map((item) => item.id),
      ..._transactions.map((item) => item.id),
      ..._creditCardBills.map((item) => item.id),
    ];
    for (final id in ids) {
      final numeric = int.tryParse(id.replaceFirst('cc_', ''));
      if (numeric != null && numeric >= nextNumericId) {
        nextNumericId = numeric + 1;
      }
    }
    _nextId = nextNumericId;
  }
}

// ---------- InheritedWidget ----------

class AppData extends InheritedNotifier<AppDataStore> {
  const AppData({super.key, required AppDataStore store, required super.child})
    : super(notifier: store);

  static AppDataStore of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppData>()!.notifier!;
  }
}
