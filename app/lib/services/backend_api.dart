import 'dart:convert';

import 'package:http/http.dart' as http;

class BackendApiClient {
  final Uri baseUri;
  final http.Client _httpClient;

  BackendApiClient({required this.baseUri, http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  Future<Map<String, dynamic>> fetchOverview() async {
    return _getJson('/overview');
  }

  Future<List<Map<String, dynamic>>> fetchBankConnections() async {
    final response = await _getJson('/bank-connections');
    return _readMapList(response['items']);
  }

  Future<List<Map<String, dynamic>>> fetchTransactions({
    String? accountId,
    DateTime? from,
    DateTime? to,
  }) async {
    final response = await _getJson(
      '/transactions',
      queryParameters: {
        if (accountId != null && accountId.isNotEmpty) 'account_id': accountId,
        if (from != null) 'from': _dateOnly(from),
        if (to != null) 'to': _dateOnly(to),
      },
    );
    return _readMapList(response['items']);
  }

  Future<Map<String, dynamic>> createBankConnection({
    required String bankCode,
    required String displayName,
    required Map<String, dynamic> credentials,
  }) async {
    return _postJson(
      '/bank-connections',
      body: {
        'bank_code': bankCode,
        'display_name': displayName,
        'credentials': credentials,
      },
    );
  }

  Future<Map<String, dynamic>> updateBankConnection({
    required String bankConnectionId,
    required String bankCode,
    required String displayName,
    required Map<String, dynamic> credentials,
  }) async {
    return _putJson(
      '/bank-connections/$bankConnectionId',
      body: {
        'bank_code': bankCode,
        'display_name': displayName,
        'credentials': credentials,
      },
    );
  }

  Future<void> deleteBankConnection({required String bankConnectionId}) async {
    final uri = baseUri.resolve('/bank-connections/$bankConnectionId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<Map<String, dynamic>> createManualAccount({
    required String name,
    String type = 'deposit',
  }) async {
    return _postJson('/accounts', body: {'name': name, 'type': type});
  }

  Future<void> deleteManualAccount({required String accountId}) async {
    final uri = baseUri.resolve('/accounts/$accountId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<void> createManualTransaction({
    required String accountId,
    required String description,
    required double amount,
    required String date,
    String? categoryId,
  }) async {
    await _postJson('/transactions', body: {
      'account_id': accountId,
      'description': description,
      'amount': amount,
      'date': date,
      'category_id': categoryId,
    });
  }

  Future<void> reorderBankConnections({required List<String> ids}) async {
    await _putJson(
      '/bank-connections/reorder',
      body: {'ids': ids},
    );
  }

  Future<void> reorderAccounts({required List<String> ids}) async {
    await _putJson(
      '/accounts/reorder',
      body: {'ids': ids},
    );
  }

  Future<Map<String, dynamic>> createSyncRun({
    required String bankConnectionId,
  }) async {
    return _postJson(
      '/sync-runs',
      body: {'bank_connection_id': bankConnectionId},
    );
  }

  Future<Map<String, dynamic>> getSyncRun(String syncRunId) async {
    return _getJson('/sync-runs/$syncRunId');
  }

  Future<List<Map<String, dynamic>>> fetchCategories() async {
    final response = await _getJson('/categories');
    return _readMapList(response['items']);
  }

  Future<Map<String, dynamic>> createCategory({
    required String name,
    required String icon,
    required String color,
    required String direction,
  }) async {
    return _postJson(
      '/categories',
      body: {
        'name': name,
        'icon': icon,
        'color': color,
        'direction': direction,
      },
    );
  }

  Future<Map<String, dynamic>> updateCategory({
    required String categoryId,
    required String name,
    required String icon,
    required String color,
  }) async {
    return _putJson(
      '/categories/$categoryId',
      body: {'name': name, 'icon': icon, 'color': color},
    );
  }

  Future<void> deleteCategory({required String categoryId}) async {
    final uri = baseUri.resolve('/categories/$categoryId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<void> updateTransactionCategory({
    required String transactionId,
    required String? categoryId,
    String futureMatchScope = 'none',
  }) async {
    await _patchJson(
      '/transactions/$transactionId/category',
      body: {'category_id': categoryId, 'future_match_scope': futureMatchScope},
    );
  }

  Future<void> updateBillCategory({
    required String billId,
    required String? categoryId,
    String futureMatchScope = 'none',
  }) async {
    await _patchJson(
      '/credit-card-bills/$billId/category',
      body: {'category_id': categoryId, 'future_match_scope': futureMatchScope},
    );
  }

  Future<void> deleteTransaction({required String transactionId}) async {
    final uri = baseUri.resolve('/transactions/$transactionId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<void> deleteCreditCardBill({required String billId}) async {
    final uri = baseUri.resolve('/credit-card-bills/$billId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<Map<String, dynamic>> submitSyncResult({
    required String syncRunId,
    required Map<String, dynamic> result,
  }) async {
    return _postJson('/sync-runs/$syncRunId/result', body: result);
  }

  Future<void> markBillPaid({required String billId}) async {
    final uri = baseUri.resolve('/bill-summaries/$billId/pay');
    final response = await _httpClient.patch(
      uri,
      headers: {'Content-Type': 'application/json'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<void> markBillUnpaid({required String billId}) async {
    final uri = baseUri.resolve('/bill-summaries/$billId/unpay');
    final response = await _httpClient.patch(
      uri,
      headers: {'Content-Type': 'application/json'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    final uri = baseUri.resolve(path).replace(queryParameters: queryParameters);
    final response = await _httpClient.get(uri);
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _postJson(
    String path, {
    required Map<String, dynamic> body,
  }) async {
    final uri = baseUri.resolve(path);
    final response = await _httpClient.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _putJson(
    String path, {
    required Map<String, dynamic> body,
  }) async {
    final uri = baseUri.resolve(path);
    final response = await _httpClient.put(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _patchJson(
    String path, {
    required Map<String, dynamic> body,
  }) async {
    final uri = baseUri.resolve(path);
    final response = await _httpClient.patch(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _decodeResponse(http.Response response) async {
    final raw = utf8.decode(response.bodyBytes);
    final decoded = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: $raw',
      );
    }
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw const FormatException('Expected JSON object response');
  }

  List<Map<String, dynamic>> _readMapList(dynamic value) {
    if (value is! List) return const [];
    return value.whereType<Map>().map((item) {
      return item.map((key, val) => MapEntry(key.toString(), val));
    }).toList();
  }

  String _dateOnly(DateTime date) => date.toIso8601String().split('T').first;
}
