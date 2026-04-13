import 'dart:async';

import 'package:flutter/material.dart';
import 'data/app_data.dart';
import 'data/app_repository.dart';
import 'theme/app_theme.dart';
import 'pages/dashboard_page.dart';
import 'pages/transactions_page.dart';
import 'pages/analytics_page.dart';
import 'pages/settings_page.dart';
import 'services/backend_api.dart';

void main() {
  const backendBaseUrl = String.fromEnvironment(
    'PICA_BACKEND_URL',
    defaultValue: 'http://127.0.0.1:8080',
  );
  final repository = BackendAppRepository(
    apiClient: BackendApiClient(baseUri: Uri.parse(backendBaseUrl)),
  );
  final store = AppDataStore(repository: repository)..seedMockData();
  unawaited(store.refreshFromRepository());
  runApp(PicabobookApp(store: store));
}

class PicabobookApp extends StatelessWidget {
  final AppDataStore store;

  const PicabobookApp({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return AppData(
      store: store,
      child: MaterialApp(
        title: 'picabobook',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.system,
        home: const MainScreen(),
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => MainScreenState();
}

class MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;
  String? _transactionAccountFilter;
  String? _transactionEntryTypeFilter;
  int _analyticsTabIndex = 0;

  /// Navigate to the transactions tab with an optional account filter.
  void navigateToTransactions({String? accountId, String? entryType}) {
    setState(() {
      _transactionAccountFilter = accountId;
      _transactionEntryTypeFilter = entryType;
      _currentIndex = 1;
    });
  }

  void navigateToSettings() {
    setState(() {
      _currentIndex = 3;
    });
  }

  void navigateToAnalytics({int tabIndex = 0}) {
    setState(() {
      _analyticsTabIndex = tabIndex;
      _currentIndex = 2;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          const DashboardPage(),
          TransactionsPage(
            initialAccountId: _transactionAccountFilter,
            initialEntryType: _transactionEntryTypeFilter,
            onFilterConsumed: () {
              _transactionAccountFilter = null;
              _transactionEntryTypeFilter = null;
            },
          ),
          AnalyticsPage(initialTabIndex: _analyticsTabIndex),
          const SettingsPage(),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) => setState(() => _currentIndex = index),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard_outlined),
            activeIcon: Icon(Icons.dashboard),
            label: '總覽',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long_outlined),
            activeIcon: Icon(Icons.receipt_long),
            label: '交易',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart_outlined),
            activeIcon: Icon(Icons.bar_chart),
            label: '分析',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.settings_outlined),
            activeIcon: Icon(Icons.settings),
            label: '設定',
          ),
        ],
      ),
    );
  }
}
