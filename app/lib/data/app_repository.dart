import 'package:flutter/material.dart';

import '../services/backend_api.dart';
import 'app_models.dart';

class AppSnapshot {
  final List<AppBankConnection> bankConnections;
  final List<AppAccount> accounts;
  final List<AppTransaction> transactions;
  final List<AppCreditCardBill> creditCardBills;
  final List<AppLoan> loans;
  final List<AppCategory> categories;
  final List<AppBillSummary> billSummaries;

  const AppSnapshot({
    required this.bankConnections,
    required this.accounts,
    required this.transactions,
    required this.creditCardBills,
    required this.loans,
    required this.categories,
    this.billSummaries = const [],
  });
}

class SyncRunStatus {
  final String id;
  final String status;
  final String? startedAt;
  final String? finishedAt;
  final String? errorSummary;

  const SyncRunStatus({
    required this.id,
    required this.status,
    this.startedAt,
    this.finishedAt,
    this.errorSummary,
  });

  factory SyncRunStatus.fromJson(Map<String, dynamic> json) {
    return SyncRunStatus(
      id: json['id']?.toString() ?? '',
      status: json['status']?.toString() ?? 'unknown',
      startedAt: json['started_at']?.toString(),
      finishedAt: json['finished_at']?.toString(),
      errorSummary: json['error_summary']?.toString(),
    );
  }
}

abstract class AppRepository {
  Future<AppSnapshot> loadSnapshot();

  Future<SyncRunStatus> startSync(String bankConnectionId);

  Future<SyncRunStatus> getSyncRun(String syncRunId);

  Future<AppBankConnection> createBankConnection({
    required String bankCode,
    required String displayName,
    required Map<String, dynamic> credentials,
  });

  Future<AppBankConnection> updateBankConnection({
    required String bankConnectionId,
    required String bankCode,
    required String displayName,
    required Map<String, dynamic> credentials,
  });

  Future<void> deleteBankConnection({required String bankConnectionId});

  Future<List<AppCategory>> loadCategories();
  Future<AppCategory> createCategory({
    required String name,
    required String icon,
    required String color,
    required String direction,
  });
  Future<AppCategory> updateCategory({
    required String categoryId,
    required String name,
    required String icon,
    required String color,
  });
  Future<void> deleteCategory({required String categoryId});
  Future<void> updateTransactionCategory({
    required String transactionId,
    required String? categoryId,
    String futureMatchScope = 'none',
  });
  Future<void> updateBillCategory({
    required String billId,
    required String? categoryId,
    String futureMatchScope = 'none',
  });
  Future<void> submitSyncResult({
    required String syncRunId,
    required Map<String, dynamic> result,
  });
  Future<void> deleteTransaction({required String transactionId});
  Future<void> deleteCreditCardBill({required String billId});
  Future<void> markBillPaid({required String billId});
  Future<void> markBillUnpaid({required String billId});
  Future<void> reorderBankConnections({required List<String> ids});
  Future<void> reorderAccounts({required List<String> ids});
  Future<Map<String, dynamic>> createManualAccount({
    required String name,
    String type = 'deposit',
  });
  Future<void> deleteManualAccount({required String accountId});
  Future<void> createManualTransaction({
    required String accountId,
    required String description,
    required double amount,
    required String date,
    String? categoryId,
  });
}

class BackendAppRepository implements AppRepository {
  final BackendApiClient apiClient;

  BackendAppRepository({required this.apiClient});

  @override
  Future<AppSnapshot> loadSnapshot() async {
    final results = await Future.wait([
      apiClient.fetchOverview(),
      apiClient.fetchBankConnections(),
      apiClient.fetchCategories(),
    ]);
    final overview = results[0] as Map<String, dynamic>;
    final bankConnections = results[1];
    final categoriesRaw = results[2];

    return AppSnapshot(
      bankConnections: _parseBankConnections(bankConnections),
      accounts: _parseAccounts(overview['accounts']),
      transactions: _parseTransactions(overview['transactions']),
      creditCardBills: _parseBills(overview['credit_card_bills']),
      loans: _parseLoans(overview['loans']),
      categories: _parseCategories(categoriesRaw),
      billSummaries: _parseBillSummaries(overview['bill_summaries']),
    );
  }

  @override
  Future<SyncRunStatus> startSync(String bankConnectionId) async {
    final response = await apiClient.createSyncRun(
      bankConnectionId: bankConnectionId,
    );
    return SyncRunStatus.fromJson(response);
  }

  @override
  Future<SyncRunStatus> getSyncRun(String syncRunId) async {
    final response = await apiClient.getSyncRun(syncRunId);
    return SyncRunStatus.fromJson(response);
  }

  @override
  Future<AppBankConnection> createBankConnection({
    required String bankCode,
    required String displayName,
    required Map<String, dynamic> credentials,
  }) async {
    final response = await apiClient.createBankConnection(
      bankCode: bankCode,
      displayName: displayName,
      credentials: credentials,
    );
    return _parseBankConnection(response);
  }

  @override
  Future<AppBankConnection> updateBankConnection({
    required String bankConnectionId,
    required String bankCode,
    required String displayName,
    required Map<String, dynamic> credentials,
  }) async {
    final response = await apiClient.updateBankConnection(
      bankConnectionId: bankConnectionId,
      bankCode: bankCode,
      displayName: displayName,
      credentials: credentials,
    );
    return _parseBankConnection(response);
  }

  @override
  Future<void> deleteBankConnection({required String bankConnectionId}) async {
    await apiClient.deleteBankConnection(bankConnectionId: bankConnectionId);
  }

  @override
  Future<List<AppCategory>> loadCategories() async {
    final raw = await apiClient.fetchCategories();
    return _parseCategories(raw);
  }

  @override
  Future<AppCategory> createCategory({
    required String name,
    required String icon,
    required String color,
    required String direction,
  }) async {
    final response = await apiClient.createCategory(
      name: name,
      icon: icon,
      color: color,
      direction: direction,
    );
    return _parseCategory(response);
  }

  @override
  Future<AppCategory> updateCategory({
    required String categoryId,
    required String name,
    required String icon,
    required String color,
  }) async {
    final response = await apiClient.updateCategory(
      categoryId: categoryId,
      name: name,
      icon: icon,
      color: color,
    );
    return _parseCategory(response);
  }

  @override
  Future<void> deleteCategory({required String categoryId}) async {
    await apiClient.deleteCategory(categoryId: categoryId);
  }

  @override
  Future<void> updateTransactionCategory({
    required String transactionId,
    required String? categoryId,
    String futureMatchScope = 'none',
  }) async {
    await apiClient.updateTransactionCategory(
      transactionId: transactionId,
      categoryId: categoryId,
      futureMatchScope: futureMatchScope,
    );
  }

  @override
  Future<void> updateBillCategory({
    required String billId,
    required String? categoryId,
    String futureMatchScope = 'none',
  }) async {
    await apiClient.updateBillCategory(
      billId: billId,
      categoryId: categoryId,
      futureMatchScope: futureMatchScope,
    );
  }

  @override
  Future<void> deleteTransaction({required String transactionId}) async {
    await apiClient.deleteTransaction(transactionId: transactionId);
  }

  @override
  Future<void> deleteCreditCardBill({required String billId}) async {
    await apiClient.deleteCreditCardBill(billId: billId);
  }

  @override
  Future<void> markBillPaid({required String billId}) async {
    await apiClient.markBillPaid(billId: billId);
  }

  @override
  Future<void> markBillUnpaid({required String billId}) async {
    await apiClient.markBillUnpaid(billId: billId);
  }

  @override
  Future<void> reorderBankConnections({required List<String> ids}) async {
    await apiClient.reorderBankConnections(ids: ids);
  }

  @override
  Future<void> reorderAccounts({required List<String> ids}) async {
    await apiClient.reorderAccounts(ids: ids);
  }

  @override
  Future<Map<String, dynamic>> createManualAccount({
    required String name,
    String type = 'deposit',
  }) async {
    return apiClient.createManualAccount(name: name, type: type);
  }

  @override
  Future<void> deleteManualAccount({required String accountId}) async {
    await apiClient.deleteManualAccount(accountId: accountId);
  }

  @override
  Future<void> createManualTransaction({
    required String accountId,
    required String description,
    required double amount,
    required String date,
    String? categoryId,
  }) async {
    await apiClient.createManualTransaction(
      accountId: accountId,
      description: description,
      amount: amount,
      date: date,
      categoryId: categoryId,
    );
  }

  @override
  Future<void> submitSyncResult({
    required String syncRunId,
    required Map<String, dynamic> result,
  }) async {
    await apiClient.submitSyncResult(syncRunId: syncRunId, result: result);
  }

  List<AppBankConnection> _parseBankConnections(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      return _parseBankConnection(
        item.map((key, value) => MapEntry(key.toString(), value)),
      );
    }).toList();
  }

  AppBankConnection _parseBankConnection(Map<String, dynamic> json) {
    return AppBankConnection(
      id: json['id']?.toString() ?? '',
      bankCode: json['bank_code']?.toString() ?? '',
      displayName: json['display_name']?.toString() ?? '',
      status: json['status']?.toString() ?? 'unknown',
      lastSyncAt: json['last_sync_at']?.toString(),
      sortOrder: (json['sort_order'] as int?) ?? 0,
    );
  }

  List<AppAccount> _parseAccounts(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      final json = item.map((key, value) => MapEntry(key.toString(), value));
      final bankCode = json['bank_code']?.toString() ?? '';
      final colorValue = json['color_value'];
      return AppAccount(
        id: json['id']?.toString() ?? '',
        name:
            json['name']?.toString() ??
            json['display_name']?.toString() ??
            '未知帳戶',
        assetPath:
            json['asset_path']?.toString() ?? _assetPathForBank(bankCode),
        color: colorValue is int ? Color(colorValue) : _colorForBank(bankCode),
        isManual: json['is_manual'] == true,
        bankConnectionId: json['bank_connection_id']?.toString(),
        type: json['type']?.toString(),
        balance: _readDouble(json['balance']),
        creditLimit: json['credit_limit'] == null
            ? null
            : _readDouble(json['credit_limit']),
        availableCredit: json['available_credit'] == null
            ? null
            : _readDouble(json['available_credit']),
        accountNumber: json['account_number']?.toString(),
        currency: json['currency']?.toString() ?? 'TWD',
      );
    }).toList();
  }

  List<AppTransaction> _parseTransactions(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      final json = item.map((key, value) => MapEntry(key.toString(), value));
      return AppTransaction(
        id: json['id']?.toString() ?? '',
        accountId: json['account_id']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        amount: _readDouble(json['amount']),
        date: _normalizeDate(json['txn_date'] ?? json['date']),
        type: json['type']?.toString() ?? '匯入',
        categoryId: json['category_id']?.toString(),
        categoryName: json['category_name']?.toString(),
        categoryIcon: json['category_icon']?.toString(),
        categoryDirection: json['category_direction']?.toString(),
        createdAt: json['created_at']?.toString(),
      );
    }).toList();
  }

  List<AppCreditCardBill> _parseBills(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      final json = item.map((key, value) => MapEntry(key.toString(), value));
      return AppCreditCardBill(
        id: json['id']?.toString() ?? '',
        accountId: json['account_id']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        amount: _readDouble(json['amount']),
        transactionDate: _normalizeDate(json['transaction_date']),
        postingDate: _normalizeDate(json['posting_date']),
        cardLastFour: json['card_last_four']?.toString() ?? '',
        categoryId: json['category_id']?.toString(),
        categoryName: json['category_name']?.toString(),
        categoryIcon: json['category_icon']?.toString(),
        categoryDirection: json['category_direction']?.toString(),
      );
    }).toList();
  }

  List<AppLoan> _parseLoans(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      final json = item.map((key, value) => MapEntry(key.toString(), value));
      return AppLoan(
        accountId: json['account_id']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        balance: _readDouble(json['balance'] ?? json['amount']).abs(),
        rate: _readDouble(json['interest_rate'] ?? json['rate']),
        maturityDate: _normalizeDate(json['maturity_date']),
      );
    }).toList();
  }

  List<AppBillSummary> _parseBillSummaries(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      final json = item.map((key, value) => MapEntry(key.toString(), value));
      return AppBillSummary(
        id: json['id']?.toString() ?? '',
        bankConnectionId: json['bank_connection_id']?.toString() ?? '',
        bankDisplayName: json['bank_display_name']?.toString() ?? '',
        accountId: json['account_id']?.toString(),
        billType: json['bill_type']?.toString() ?? '',
        amount: _readDouble(json['amount']),
        minPayment: _readDouble(json['min_payment']),
        dueDate: _normalizeDate(json['due_date']),
        statementDate: json['statement_date'] != null
            ? _normalizeDate(json['statement_date'])
            : null,
        paidAt: json['paid_at']?.toString(),
      );
    }).toList();
  }

  double _readDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _normalizeDate(dynamic value) {
    final text = value?.toString() ?? '';
    return text.replaceAll('-', '/');
  }

  Color _colorForBank(String bankCode) {
    switch (bankCode) {
      case 'taishin':
        return const Color(0xFFE60012);
      case 'union_bank':
        return const Color(0xFF00A19A);
      case 'sinopac':
        return const Color(0xFF003DA5);
      case 'yuanta':
        return const Color(0xFF005BAC);
      case 'esun':
        return const Color(0xFF00695C);
      default:
        return Colors.blueGrey;
    }
  }

  String? _assetPathForBank(String bankCode) {
    switch (bankCode) {
      case 'taishin':
        return 'assets/banks/taishin.png';
      case 'union_bank':
        return 'assets/banks/union_bank.png';
      case 'line_bank':
        return 'assets/banks/line_bank.png';
      case 'sinopac':
        return 'assets/banks/sinopac.png';
      case 'yuanta':
        return 'assets/banks/yuanta.png';
      case 'esun':
        return 'assets/banks/esun.png';
      default:
        return null;
    }
  }

  List<AppCategory> _parseCategories(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      return _parseCategory(
        item.map((key, value) => MapEntry(key.toString(), value)),
      );
    }).toList();
  }

  AppCategory _parseCategory(Map<String, dynamic> json) {
    return AppCategory(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      icon: json['icon']?.toString() ?? 'label',
      color: json['color']?.toString() ?? 'FF9E9E9E',
      direction: json['direction']?.toString() ?? 'expense',
      isDefault: json['is_default'] == true,
    );
  }
}
