import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../data/app_data.dart';
import '../data/app_repository.dart';

// ---------- Public result ----------

class MoneybookImportResult {
  final int accountCount;
  final int transactionCount;
  final List<String> errors;

  MoneybookImportResult({
    required this.accountCount,
    required this.transactionCount,
    this.errors = const [],
  });
}

// ---------- Constants ----------

/// Internal transfer categories — not real income/expense, skip (set to null).
const _skipCategories = {
  '尚未分類',
  '帳戶互轉',
  '繳信用卡費',
  '電子票證加值',
  '算帳',
  '貸款繳納',
  '借款',
  '貸款匯入',
  '循環信貸',
  '轉定存',
  '外幣買賣',
  '信用卡刷退',
  '現金消費',
  '優惠回饋',
  '費用/手續費',
  '稅款暫存',
};

// ---------- Main entry point ----------

Future<MoneybookImportResult> importMoneybookZip({
  required Uint8List zipBytes,
  required String password,
  required AppDataStore store,
  required void Function(String message) onProgress,
}) async {
  final errors = <String>[];

  // 1. Decompress ZIP
  onProgress('解壓縮 ZIP 檔案...');
  Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zipBytes, password: password);
  } catch (e) {
    return MoneybookImportResult(
      accountCount: 0,
      transactionCount: 0,
      errors: ['解壓縮失敗，請確認密碼是否正確：$e'],
    );
  }

  // 2. Find 5 CSVs by filename pattern
  Uint8List? accountsCsv;
  Uint8List? detailsCsv;
  for (final file in archive) {
    if (!file.isFile) continue;
    final name = file.name;
    if (!name.endsWith('.csv')) continue;

    final content = file.content;
    if (name.contains('帳戶')) {
      accountsCsv = content;
    } else if (name.contains('明細')) {
      detailsCsv = content;
    }
  }

  if (accountsCsv == null) errors.add('找不到帳戶 CSV 檔案');
  if (detailsCsv == null) errors.add('找不到明細 CSV 檔案');

  if (detailsCsv == null) {
    return MoneybookImportResult(
      accountCount: 0,
      transactionCount: 0,
      errors: errors,
    );
  }

  final repo = store.repository;
  if (repo == null) {
    return MoneybookImportResult(
      accountCount: 0,
      transactionCount: 0,
      errors: ['未設定 repository，無法匯入至後端'],
    );
  }

  // 3. Load existing categories
  onProgress('載入分類資料...');
  final existingCategories = await repo.loadCategories();
  // Map name -> AppCategory
  final categoryByName = <String, AppCategory>{
    for (final c in existingCategories) c.name: c,
  };

  // 4. Parse accounts CSV
  // Columns: 金融機構/手動新增[0], 身分證字號[1], 機構名稱[2], 帳戶名稱[3], 幣別[4],
  //          信用額度[5], 帳戶金額[6], 可用額度[7], 帳戶停用時間[8]

  // bankName -> list of (accountName, accountBalance, accountType)
  final bankAccounts = <String, List<_AccountInfo>>{};

  if (accountsCsv != null) {
    onProgress('解析帳戶資料...');
    final lines = _decodeCsvLines(accountsCsv);
    for (int i = 1; i < lines.length; i++) {
      final cols = _parseCsvLine(lines[i]);
      if (cols.length < 5) continue;

      final bankName = cols[2].trim();
      final accountName = cols[3].trim();
      final currency = cols[4].trim();
      final balance = cols.length > 6 ? (double.tryParse(cols[6].trim()) ?? 0) : 0.0;
      final disabled = cols.length >= 9 && cols[8].trim().isNotEmpty;

      if (currency != 'TWD') continue;
      if (disabled) continue;

      bankAccounts.putIfAbsent(bankName, () => []);
      bankAccounts[bankName]!.add(_AccountInfo(
        accountName: accountName,
        balance: balance,
      ));
    }
  }

  // 5. Parse details CSV
  // Columns: 金融機構/手動新增[0], 身分證字號[1], 機構名稱[2], 帳戶名稱[3], 分類[4],
  //          明細描述[5], 幣別[6], 金額[7], 消費日[8], 入帳日[9], 標籤[10], 備註[11], 帳戶停用時間[12]

  onProgress('解析交易明細...');
  final detailLines = _decodeCsvLines(detailsCsv);

  // Group rows by bankName
  // bankName -> list of detail rows
  final detailsByBank = <String, List<_DetailRow>>{};
  // Also collect unmapped category names for direction inference
  final unmappedCategoryAmounts = <String, List<double>>{};

  for (int i = 1; i < detailLines.length; i++) {
    final cols = _parseCsvLine(detailLines[i]);
    if (cols.length < 9) continue;

    final bankName = cols[2].trim();
    final accountName = cols[3].trim();
    final category = cols[4].trim();
    final description = cols[5].trim();
    final currency = cols[6].trim();
    final amountStr = cols[7].trim();
    final txnDate = cols[8].trim();
    final postingDate = cols.length > 9 ? cols[9].trim() : '';

    if (currency != 'TWD') continue;

    final amount = double.tryParse(amountStr) ?? 0;
    if (amount == 0) continue;

    // Track categories that might need to be created
    if (category.isNotEmpty && !_skipCategories.contains(category)) {
      unmappedCategoryAmounts.putIfAbsent(category, () => []);
      unmappedCategoryAmounts[category]!.add(amount);
    }

    detailsByBank.putIfAbsent(bankName, () => []);
    detailsByBank[bankName]!.add(_DetailRow(
      accountName: accountName,
      category: category,
      description: description,
      amount: amount,
      txnDate: txnDate,
      postingDate: postingDate,
    ));
  }

  // Ensure all banks from accounts are represented
  for (final bankName in bankAccounts.keys) {
    detailsByBank.putIfAbsent(bankName, () => []);
  }

  // 6. Resolve / create categories for unmapped ones
  onProgress('建立未對應的分類...');
  for (final entry in unmappedCategoryAmounts.entries) {
    final catName = entry.key;
    if (categoryByName.containsKey(catName)) continue;

    final amounts = entry.value;
    final positiveCount = amounts.where((a) => a > 0).length;
    final direction = positiveCount > amounts.length / 2 ? 'income' : 'expense';

    try {
      final newCat = await repo.createCategory(
        name: catName,
        icon: 'label',
        color: 'FF9E9E9E',
        direction: direction,
      );
      categoryByName[catName] = newCat;
    } catch (e) {
      errors.add('建立分類「$catName」失敗：$e');
    }
  }

  // Helper: resolve Moneybook category name to category ID
  String? resolveCategoryId(String mbCategory) {
    if (mbCategory.isEmpty || _skipCategories.contains(mbCategory)) return null;
    return categoryByName[mbCategory]?.id;
  }

  // 7. Create single bank_connection, collect all data, submit
  int totalTransactionCount = 0;

  onProgress('建立匯入帳戶...');
  AppBankConnection connection;
  try {
    connection = await repo.createBankConnection(
      bankCode: 'import_moneybook',
      displayName: '手動新增（Moneybook 匯入）',
      credentials: {'source': 'moneybook_import'},
    );
  } catch (e) {
    errors.add('建立匯入帳戶失敗：$e');
    return MoneybookImportResult(
      accountCount: 0,
      transactionCount: 0,
      errors: errors,
    );
  }

  SyncRunStatus syncRun;
  try {
    syncRun = await repo.startSync(connection.id);
  } catch (e) {
    errors.add('啟動同步失敗：$e');
    return MoneybookImportResult(
      accountCount: 1,
      transactionCount: 0,
      errors: errors,
    );
  }

  // Collect all transactions / credit_card_bills / loans from all banks
  final allTransactions = <Map<String, dynamic>>[];
  final allCreditCardBills = <Map<String, dynamic>>[];
  final allLoans = <Map<String, dynamic>>[];

  final allBankNames = {...detailsByBank.keys, ...bankAccounts.keys};
  for (final bankName in allBankNames) {
    onProgress('處理 $bankName 資料...');

    // Build loans from accounts that contain 貸款 or 放款
    final accounts = bankAccounts[bankName] ?? [];
    for (final acc in accounts) {
      if (acc.accountName.contains('貸款') || acc.accountName.contains('放款')) {
        final loanAmount = acc.balance.abs();
        if (loanAmount > 0) {
          allLoans.add({
            'description': '$bankName ${acc.accountName}',
            'amount': loanAmount,
            'interest_rate': 0,
            'maturity_date': '',
            'currency': 'TWD',
            'raw_text': '$bankName ${acc.accountName}',
          });
        }
      }
    }

    // Route detail rows
    final rows = detailsByBank[bankName] ?? [];
    for (final row in rows) {
      final dateFormatted = _normalizeDate(row.txnDate);
      final postingFormatted = row.postingDate.isNotEmpty
          ? _normalizeDate(row.postingDate)
          : dateFormatted;
      final desc = row.description.isNotEmpty ? row.description : row.category;
      final rawText = '${row.category}|${row.description}';
      final catId = resolveCategoryId(row.category);

      if (row.accountName.contains('信用卡')) {
        final billAmount = row.amount.abs();
        final entry = <String, dynamic>{
          'transaction_date': dateFormatted,
          'posting_date': postingFormatted,
          'description': desc,
          'amount': billAmount,
          'currency': 'TWD',
          'card_last_four': '',
          'raw_text': rawText,
        };
        if (catId != null) entry['category_id'] = catId;
        allCreditCardBills.add(entry);
      } else if (!row.accountName.contains('貸款') && !row.accountName.contains('放款')) {
        final entry = <String, dynamic>{
          'date': dateFormatted,
          'description': desc,
          'amount': row.amount,
          'balance': 0,
          'currency': 'TWD',
          'raw_text': rawText,
        };
        if (catId != null) entry['category_id'] = catId;
        allTransactions.add(entry);
      }
    }
  }

  // Submit all data in one sync result
  onProgress('匯入交易資料 (${allTransactions.length + allCreditCardBills.length} 筆)...');
  try {
    await repo.submitSyncResult(
      syncRunId: syncRun.id,
      result: {
        'bank': 'moneybook_import',
        'scraped_at': DateTime.now().toIso8601String(),
        'transactions': allTransactions,
        'credit_card_bills': allCreditCardBills,
        'loans': allLoans,
        'errors': <String>[],
      },
    );
    totalTransactionCount = allTransactions.length + allCreditCardBills.length;
  } catch (e) {
    errors.add('提交交易資料失敗：$e');
  }

  // 8. Refresh local store data
  onProgress('重新載入最新資料...');
  await store.refreshFromRepository();

  return MoneybookImportResult(
    accountCount: 1,
    transactionCount: totalTransactionCount,
    errors: errors,
  );
}

// ---------- Internal data classes ----------

class _AccountInfo {
  final String accountName;
  final double balance;

  const _AccountInfo({required this.accountName, required this.balance});
}

class _DetailRow {
  final String accountName;
  final String category;
  final String description;
  final double amount;
  final String txnDate;
  final String postingDate;

  const _DetailRow({
    required this.accountName,
    required this.category,
    required this.description,
    required this.amount,
    required this.txnDate,
    required this.postingDate,
  });
}

// ---------- Helpers ----------

/// Convert date from "yyyy/MM/dd" or "yyyy-MM-dd" to "yyyy-MM-dd" (dash format).
String _normalizeDate(String date) {
  if (date.isEmpty) return '';
  return date.replaceAll('/', '-');
}

/// Produce a stable slug from a bank name for unknown banks.

List<String> _decodeCsvLines(Uint8List bytes) {
  String content;
  try {
    content = utf8.decode(bytes);
  } catch (_) {
    content = latin1.decode(bytes);
  }
  // Strip BOM
  if (content.startsWith('\ufeff')) {
    content = content.substring(1);
  }
  return content
      .split('\n')
      .map((l) => l.trimRight())
      .where((l) => l.isNotEmpty)
      .toList();
}

/// Simple CSV parser that handles quoted fields.
List<String> _parseCsvLine(String line) {
  final result = <String>[];
  final buf = StringBuffer();
  bool inQuotes = false;

  for (int i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        buf.write('"');
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (c == ',' && !inQuotes) {
      result.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  result.add(buf.toString());
  return result;
}
