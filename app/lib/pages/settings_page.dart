import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';
import 'category_management_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _autoSync = true;
  int _syncFrequency = 0;
  int _themeMode = 0;

  static const _accountColors = [
    Color(0xFF3B82F6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFF8B5CF6),
    Color(0xFFEF4444),
    Color(0xFFEC4899),
    Color(0xFF14B8A6),
    Color(0xFFF97316),
  ];

  Widget _buildBankConnectionList(
    BuildContext context,
    AppDataStore store,
    bool isDark,
    ThemeData theme,
  ) {
    final connections = store.bankConnections
        .where((c) => !c.bankCode.startsWith('import_'))
        .toList();

    if (connections.isEmpty) {
      return _EmptyConnectionCard(isDark: isDark, theme: theme);
    }

    // Calculate height based on item count (each tile ~80px + 8px padding)
    final itemHeight = 88.0;
    final listHeight = connections.length * itemHeight + 16;

    return SizedBox(
      height: listHeight,
      child: ReorderableListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.only(top: 4),
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: connections.length,
        proxyDecorator: (child, index, animation) {
          return Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(12),
            color: Colors.transparent,
            child: child,
          );
        },
        onReorder: (oldIndex, newIndex) {
          if (newIndex > oldIndex) newIndex--;
          final ids = connections.map((c) => c.id).toList();
          final id = ids.removeAt(oldIndex);
          ids.insert(newIndex, id);
          store.reorderBankConnections(ids);
        },
        itemBuilder: (context, index) {
          final connection = connections[index];
          return Padding(
            key: ValueKey(connection.id),
            padding: const EdgeInsets.only(bottom: 8),
            child: _BankConnectionTile(
              connection: connection,
              isDark: isDark,
              theme: theme,
              isSyncing: store.isConnectionSyncing(connection.id),
              showDragHandle: true,
              dragIndex: index,
              lastSyncResult: store.lastSyncResult(connection.id),
              lastSyncError: store.lastSyncError(connection.id),
              onEdit: store.isConnectionSyncing(connection.id)
                  ? null
                  : () => _showConnectBank(
                      context,
                      store,
                      isDark,
                      theme,
                      existingConnection: connection,
                    ),
              onDelete: store.isConnectionSyncing(connection.id)
                  ? null
                  : () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('刪除銀行連線'),
                          content: Text(
                            '確定要刪除「${connection.displayName}」？相關的交易紀錄也會一併刪除。',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('取消'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text(
                                '刪除',
                                style: TextStyle(color: Colors.red),
                              ),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true || !context.mounted) return;
                      await store.deleteBankConnection(connection.id);
                      if (!context.mounted) return;
                      final message = store.statusMessage;
                      if (message != null && message.isNotEmpty) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(message)));
                      }
                    },
              onSync: store.isConnectionSyncing(connection.id)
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
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '設定',
          style: GoogleFonts.notoSansTc(fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionHeader(title: '銀行連線', isDark: isDark, theme: theme),
          const SizedBox(height: 8),
          _buildBankConnectionList(context, store, isDark, theme),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _showConnectBank(context, store, isDark, theme),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.account_balance_rounded,
                        size: 18,
                        color: isDark
                            ? AppColors.primaryLight
                            : AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '連結銀行',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: isDark
                              ? AppColors.primaryLight
                              : AppColors.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Connected accounts
          _SectionHeader(title: '手動帳戶管理', isDark: isDark, theme: theme),
          const SizedBox(height: 8),
          if (store.manualAccounts.isEmpty)
            _EmptyManagedAccountCard(isDark: isDark, theme: theme),
          if (store.manualAccounts.isNotEmpty)
            SizedBox(
              height: store.manualAccounts.length * 76.0 + 16,
              child: ReorderableListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(top: 4),
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: store.manualAccounts.length,
                proxyDecorator: (child, index, animation) {
                  return Material(
                    elevation: 4,
                    borderRadius: BorderRadius.circular(12),
                    color: Colors.transparent,
                    child: child,
                  );
                },
                onReorder: (oldIndex, newIndex) {
                  if (newIndex > oldIndex) newIndex--;
                  final ids = store.manualAccounts.map((a) => a.id).toList();
                  final id = ids.removeAt(oldIndex);
                  ids.insert(newIndex, id);
                  store.reorderAccounts(ids);
                },
                itemBuilder: (context, index) {
                  final account = store.manualAccounts[index];
                  return Padding(
                    key: ValueKey(account.id),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _AccountTile(
                      account: account,
                      isDark: isDark,
                      theme: theme,
                      onDelete: () => _confirmDeleteAccount(context, store, account),
                      showDragHandle: true,
                      dragIndex: index,
                    ),
                  );
                },
              ),
            ),
          // Add account button
          Container(
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _showAddAccount(context, store, isDark, theme),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.add_rounded,
                        size: 18,
                        color: isDark
                            ? AppColors.primaryLight
                            : AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '新增帳戶',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: isDark
                              ? AppColors.primaryLight
                              : AppColors.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Category management
          _SectionHeader(title: '分類管理', isDark: isDark, theme: theme),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
            child: ListTile(
              leading: Icon(
                Icons.category_outlined,
                color: isDark ? AppColors.primaryLight : AppColors.primary,
                size: 20,
              ),
              title: Text('管理收入與支出分類', style: theme.textTheme.bodyMedium),
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const CategoryManagementPage(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),

          // Sync settings
          _SectionHeader(title: '同步設定', isDark: isDark, theme: theme),
          const SizedBox(height: 8),
          _SettingsCard(
            isDark: isDark,
            children: [
              _SwitchTile(
                icon: Icons.sync_rounded,
                title: '自動同步',
                subtitle: '定時自動同步銀行資料',
                value: _autoSync,
                onChanged: (v) => setState(() => _autoSync = v),
                isDark: isDark,
                theme: theme,
              ),
              if (_autoSync) ...[
                Divider(
                  height: 1,
                  indent: 48,
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
                _OptionTile(
                  icon: Icons.schedule_rounded,
                  title: '同步頻率',
                  options: const ['每日', '每 12 小時', '手動'],
                  selected: _syncFrequency,
                  onChanged: (i) => setState(() => _syncFrequency = i),
                  isDark: isDark,
                  theme: theme,
                ),
              ],
            ],
          ),
          const SizedBox(height: 24),

          // Appearance
          _SectionHeader(title: '外觀', isDark: isDark, theme: theme),
          const SizedBox(height: 8),
          _SettingsCard(
            isDark: isDark,
            children: [
              _OptionTile(
                icon: Icons.palette_outlined,
                title: '主題模式',
                options: const ['跟隨系統', '淺色', '深色'],
                selected: _themeMode,
                onChanged: (i) => setState(() => _themeMode = i),
                isDark: isDark,
                theme: theme,
              ),
            ],
          ),
          const SizedBox(height: 24),

          // About
          _SectionHeader(title: '關於', isDark: isDark, theme: theme),
          const SizedBox(height: 8),
          _SettingsCard(
            isDark: isDark,
            children: [
              _InfoTile(
                icon: Icons.info_outline_rounded,
                title: '版本',
                value: 'v1.0.0',
                isDark: isDark,
                theme: theme,
              ),
              Divider(
                height: 1,
                indent: 48,
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
              _InfoTile(
                icon: Icons.code_rounded,
                title: '技術架構',
                value: 'Flutter + Go + Python',
                isDark: isDark,
                theme: theme,
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  String _defaultBankName(String bankCode) {
    switch (bankCode) {
      case 'taishin':
        return '台新銀行';
      case 'union_bank':
        return '聯邦銀行';
      case 'line_bank':
        return 'LINE Bank';
      case 'sinopac':
        return '永豐銀行';
      case 'yuanta':
        return '元大銀行';
      case 'esun':
        return '玉山銀行';
      default:
        return bankCode;
    }
  }

  void _showConnectBank(
    BuildContext context,
    AppDataStore store,
    bool isDark,
    ThemeData theme, {
    AppBankConnection? existingConnection,
  }) {
    final displayNameController = TextEditingController(
      text: existingConnection?.displayName ?? '',
    );
    final idController = TextEditingController();
    final usernameController = TextEditingController();
    final passwordController = TextEditingController();
    String selectedBank = existingConnection?.bankCode ?? 'taishin';
    final isEditing = existingConnection != null;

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
                        isEditing ? '編輯銀行連線' : '連結銀行',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<String>(
                        value: selectedBank,
                        decoration: InputDecoration(
                          labelText: '銀行',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'taishin',
                            child: Text('台新銀行'),
                          ),
                          DropdownMenuItem(
                            value: 'union_bank',
                            child: Text('聯邦銀行'),
                          ),
                          DropdownMenuItem(
                            value: 'line_bank',
                            child: Text('LINE Bank'),
                          ),
                          DropdownMenuItem(
                            value: 'sinopac',
                            child: Text('永豐銀行'),
                          ),
                          DropdownMenuItem(
                            value: 'yuanta',
                            child: Text('元大銀行'),
                          ),
                          DropdownMenuItem(
                            value: 'esun',
                            child: Text('玉山銀行'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setSheetState(() => selectedBank = value);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: displayNameController,
                        decoration: InputDecoration(
                          labelText: '顯示名稱',
                          hintText: '例：台新主帳戶',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (isEditing)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            '請重新輸入身分證字號、使用者代號與密碼後儲存。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                            ),
                          ),
                        ),
                      TextField(
                        controller: idController,
                        maxLength: 10,
                        textCapitalization: TextCapitalization.characters,
                        decoration: InputDecoration(
                          labelText: '身分證字號',
                          counterText: '',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: usernameController,
                        decoration: InputDecoration(
                          labelText: '使用者代號',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: passwordController,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: '密碼',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () async {
                            final idText = idController.text
                                .trim()
                                .toUpperCase()
                                .replaceAll(' ', '');
                            final idValid = RegExp(
                              r'^[A-Z]\d{9}$',
                            ).hasMatch(idText);
                            if (!idValid) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text('身分證字號格式錯誤（應為 1 碼英文 + 9 碼數字）'),
                                ),
                              );
                              return;
                            }
                            Navigator.pop(ctx);
                            final displayName =
                                displayNameController.text.trim().isEmpty
                                ? _defaultBankName(selectedBank)
                                : displayNameController.text.trim();
                            if (isEditing) {
                              await store.updateBankConnection(
                                bankConnectionId: existingConnection.id,
                                bankCode: selectedBank,
                                displayName: displayName,
                                idNumber: idController.text.trim(),
                                username: usernameController.text.trim(),
                                password: passwordController.text,
                              );
                            } else {
                              await store.connectBankConnection(
                                bankCode: selectedBank,
                                displayName: displayName,
                                idNumber: idController.text.trim(),
                                username: usernameController.text.trim(),
                                password: passwordController.text,
                              );
                            }
                            if (!context.mounted) return;
                            final message = store.statusMessage;
                            if (message != null && message.isNotEmpty) {
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text(message)));
                            }
                          },
                          child: Text(isEditing ? '儲存並同步' : '建立並同步'),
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

  void _showAddAccount(
    BuildContext context,
    AppDataStore store,
    bool isDark,
    ThemeData theme,
  ) {
    final nameController = TextEditingController();
    int selectedColorIndex = 0;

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
                        '新增帳戶',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: nameController,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: '帳戶名稱',
                          hintText: '例：現金、Line Pay、街口...',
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
                      const SizedBox(height: 14),
                      Text('顏色', style: theme.textTheme.bodySmall),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        children: List.generate(_accountColors.length, (i) {
                          final isSelected = selectedColorIndex == i;
                          return GestureDetector(
                            onTap: () =>
                                setSheetState(() => selectedColorIndex = i),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: _accountColors[i],
                                shape: BoxShape.circle,
                                border: isSelected
                                    ? Border.all(color: Colors.white, width: 3)
                                    : null,
                                boxShadow: isSelected
                                    ? [
                                        BoxShadow(
                                          color: _accountColors[i].withValues(
                                            alpha: 0.4,
                                          ),
                                          blurRadius: 8,
                                        ),
                                      ]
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
                        }),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            final name = nameController.text.trim();
                            if (name.isEmpty) return;
                            Navigator.pop(ctx);
                            await store.addAccount(
                              name: name,
                              color: _accountColors[selectedColorIndex],
                            );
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

  void _showImportMoneybook(
    BuildContext context,
    AppDataStore store,
    bool isDark,
    ThemeData theme,
  ) async {
    // Pick zip file
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
      withData: true,
      dialogTitle: '選擇 Moneybook 匯出的 ZIP 檔',
    );
    if (result == null || result.files.isEmpty) return;
    final zipBytes = result.files.first.bytes;
    if (zipBytes == null) return;

    if (!context.mounted) return;

    // Ask for password
    final passwordController = TextEditingController();
    final password = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          margin: const EdgeInsets.all(12),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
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
                    '輸入解壓縮密碼',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Moneybook 的解壓縮密碼為您的身分證字號',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: passwordController,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: '密碼（身分證字號）',
                      hintText: 'A123456789',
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
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () =>
                          Navigator.pop(ctx, passwordController.text.trim()),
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
                        '匯入',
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

    if (password == null || password.isEmpty) return;
    if (!context.mounted) return;

    // Show loading
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    // Import
    final importResult = await store.importMoneybook(
      zipBytes: zipBytes,
      password: password,
    );

    if (!context.mounted) return;
    Navigator.pop(context); // dismiss loading

    // Show result
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(importResult.errors.isEmpty ? '匯入完成' : '匯入完成（有警告）'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('匯入 ${importResult.accountCount} 個帳戶'),
            Text('匯入 ${importResult.transactionCount} 筆交易'),
            if (importResult.errors.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...importResult.errors.map(
                (e) => Text(
                  e,
                  style: const TextStyle(fontSize: 12, color: Colors.red),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('確定'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAccount(
    BuildContext context,
    AppDataStore store,
    AppAccount account,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除帳戶'),
        content: Text('確定要刪除「${account.name}」及其所有交易紀錄？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await store.removeAccount(account.id);
            },
            child: const Text('刪除'),
          ),
        ],
      ),
    );
  }
}

// ---------- Widgets ----------

class _SectionHeader extends StatelessWidget {
  final String title;
  final bool isDark;
  final ThemeData theme;
  const _SectionHeader({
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

class _EmptyConnectionCard extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;

  const _EmptyConnectionCard({required this.isDark, required this.theme});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Text(
        '尚未建立銀行連線，先連結一個銀行後即可從總覽頁測同步。',
        style: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
      ),
    );
  }
}

class _EmptyManagedAccountCard extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;

  const _EmptyManagedAccountCard({required this.isDark, required this.theme});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Text(
        '這裡只管理手動建立的帳戶。銀行同步資料會自動歸在銀行連線底下。',
        style: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
      ),
    );
  }
}

class _BankConnectionTile extends StatelessWidget {
  final AppBankConnection connection;
  final bool isDark;
  final ThemeData theme;
  final bool isSyncing;
  final bool showDragHandle;
  final int dragIndex;
  final String? lastSyncResult;
  final String? lastSyncError;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final Future<void> Function()? onSync;

  const _BankConnectionTile({
    required this.connection,
    required this.isDark,
    required this.theme,
    required this.isSyncing,
    this.showDragHandle = false,
    this.dragIndex = 0,
    this.lastSyncResult,
    this.lastSyncError,
    required this.onEdit,
    required this.onDelete,
    required this.onSync,
  });

  static String? _bankIconPath(String bankCode) {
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

  static List<String> _supportedDataTypes(String bankCode) {
    switch (bankCode) {
      case 'sinopac':
      case 'line_bank':
        return const ['帳戶'];
      case 'union_bank':
        return const ['信用卡'];
      case 'taishin':
        return const ['帳戶', '信用卡', '貸款'];
      case 'yuanta':
        return const ['帳戶', '貸款'];
      case 'esun':
        return const ['帳戶', '信用卡'];
      default:
        return const [];
    }
  }

  static String _formatLastSync(String? raw) {
    if (raw == null || raw.isEmpty) return '尚未同步';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.toLocal();
    return '${local.year}/${local.month.toString().padLeft(2, '0')}/${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final iconPath = _bankIconPath(connection.bankCode);
    final lastSync = isSyncing
        ? '同步中...'
        : _formatLastSync(connection.lastSyncAt);
    final supportedTypes = _supportedDataTypes(connection.bankCode);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showDragHandle)
              ReorderableDragStartListener(
                index: dragIndex,
                child: Icon(
                  Icons.drag_indicator,
                  size: 20,
                  color: isDark
                      ? AppColors.darkTextMuted
                      : AppColors.lightTextMuted,
                ),
              ),
            if (showDragHandle) const SizedBox(width: 8),
            CircleAvatar(
          backgroundColor: (isDark ? AppColors.primaryLight : AppColors.primary)
              .withValues(alpha: 0.14),
          child: iconPath != null
              ? ClipOval(
                  child: Image.asset(
                    iconPath,
                    width: 40,
                    height: 40,
                    fit: BoxFit.cover,
                  ),
                )
              : Text(
                  connection.displayName.characters.first,
                  style: TextStyle(
                    color: isDark ? AppColors.primaryLight : AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
          ),
          ],
        ),
        title: Text(
          connection.displayName,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (supportedTypes.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                supportedTypes.join('・'),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? AppColors.primaryLight.withValues(alpha: 0.92)
                      : AppColors.primary.withValues(alpha: 0.88),
                ),
              ),
              const SizedBox(height: 2),
            ],
            Row(
              children: [
                if (lastSyncResult == 'failed' && !isSyncing) ...[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: isDark ? AppColors.expenseLight : AppColors.expense,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    lastSyncResult == 'failed' && !isSyncing
                        ? (lastSyncError ?? '同步失敗')
                        : lastSync,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: lastSyncResult == 'failed' && !isSyncing
                          ? (isDark ? AppColors.expenseLight : AppColors.expense)
                          : null,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: Wrap(
          spacing: 2,
          children: [
            IconButton(
              icon: Icon(
                Icons.edit_outlined,
                size: 18,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
              onPressed: onEdit,
              tooltip: '編輯連線',
            ),
            IconButton(
              icon: Icon(
                Icons.delete_outline,
                size: 18,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
              onPressed: onDelete,
              tooltip: '刪除連線',
            ),
            IconButton(
              icon: Icon(
                isSyncing ? Icons.sync_rounded : Icons.cloud_upload_outlined,
                size: 18,
                color: isDark ? AppColors.primaryLight : AppColors.primary,
              ),
              onPressed: isSyncing || onSync == null
                  ? null
                  : () => onSync!.call(),
              tooltip: isSyncing ? '同步中' : '重新同步',
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  final AppAccount account;
  final bool isDark;
  final ThemeData theme;
  final VoidCallback? onDelete;
  final bool showDragHandle;
  final int dragIndex;

  const _AccountTile({
    required this.account,
    required this.isDark,
    required this.theme,
    this.onDelete,
    this.showDragHandle = false,
    this.dragIndex = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Row(
        children: [
          if (showDragHandle)
            ReorderableDragStartListener(
              index: dragIndex,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  Icons.drag_indicator,
                  size: 20,
                  color: isDark
                      ? AppColors.darkTextMuted
                      : AppColors.lightTextMuted,
                ),
              ),
            ),
          if (account.assetPath != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                account.assetPath!,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
              ),
            )
          else
            CircleAvatar(
              radius: 20,
              backgroundColor: account.color.withValues(alpha: 0.15),
              child: Text(
                account.name.substring(0, 1),
                style: TextStyle(
                  color: account.color,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      account.name,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color:
                            (account.isManual
                                    ? AppColors.chartBlue
                                    : AppColors.income)
                                .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        (account.bankConnectionId == null ||
                                account.bankConnectionId!.isEmpty)
                            ? '手動'
                            : '已同步',
                        style: TextStyle(
                          fontSize: 10,
                          color: (account.bankConnectionId == null ||
                                  account.bankConnectionId!.isEmpty)
                              ? AppColors.chartBlue
                              : (isDark
                                    ? AppColors.incomeLight
                                    : AppColors.income),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (onDelete != null)
            IconButton(
              icon: Icon(
                Icons.delete_outline,
                size: 18,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final bool isDark;
  final List<Widget> children;
  const _SettingsCard({required this.isDark, required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Column(children: children),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool isDark;
  final ThemeData theme;

  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: onChanged,
            activeTrackColor: isDark
                ? AppColors.primaryLight
                : AppColors.primary,
          ),
        ],
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  final bool isDark;
  final ThemeData theme;

  const _OptionTile({
    required this.icon,
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          showModalBottomSheet(
            context: context,
            backgroundColor: Colors.transparent,
            builder: (ctx) {
              return Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkSurface
                      : AppColors.lightSurface,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 10),
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkBorder
                              : AppColors.lightBorder,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      ...List.generate(options.length, (i) {
                        final isActive = selected == i;
                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () {
                              Navigator.pop(ctx);
                              onChanged(i);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 14,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      options[i],
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: isActive
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: isActive
                                                ? (isDark
                                                      ? AppColors.primaryLight
                                                      : AppColors.primary)
                                                : null,
                                          ),
                                    ),
                                  ),
                                  if (isActive)
                                    Icon(
                                      Icons.check_rounded,
                                      size: 18,
                                      color: isDark
                                          ? AppColors.primaryLight
                                          : AppColors.primary,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              );
            },
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Text(
                options[selected],
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isDark ? AppColors.darkText : AppColors.lightText,
                  fontSize: 12,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;
  final bool isDark;
  final ThemeData theme;

  const _InfoTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Text(
            value,
            style: GoogleFonts.firaCode(
              fontSize: 12,
              color: isDark
                  ? AppColors.darkTextMuted
                  : AppColors.lightTextMuted,
            ),
          ),
        ],
      ),
    );
  }
}
