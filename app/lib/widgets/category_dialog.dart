import 'package:flutter/material.dart';
import '../theme/colors.dart';

const availableCategoryIcons = [
  'payments', 'emoji_events', 'work_outline', 'savings', 'trending_up',
  'home_work', 'replay', 'account_balance', 'redeem', 'casino',
  'health_and_safety', 'add_circle_outline', 'restaurant', 'checkroom',
  'home', 'directions_car', 'sports_esports', 'local_hospital', 'school',
  'subscriptions', 'shopping_cart', 'spa', 'pets', 'devices', 'flight',
  'shield', 'receipt_long', 'volunteer_activism', 'card_giftcard', 'more_horiz',
  'label',
  // Transfer icons
  'contactless', 'credit_card', 'swap_horiz', 'calendar_today', 'undo',
  'show_chart', 'currency_exchange', 'lock', 'lock_open',
  'account_balance_wallet', 'request_quote', 'calculate', 'autorenew',
  'kitchen', 'inventory', 'business_center',
];

const availableCategoryColors = [
  'FFEF5350', 'FFEC407A', 'FFAB47BC', 'FF7E57C2', 'FF5C6BC0',
  'FF42A5F5', 'FF29B6F6', 'FF26C6DA', 'FF26A69A', 'FF66BB6A',
  'FF4CAF50', 'FF8D6E63', 'FFFFA726', 'FFFF7043', 'FF78909C',
  'FFFFC107', 'FFF48FB1', 'FF9E9E9E',
];

IconData categoryIconFromName(String name) {
  const map = {
    'payments': Icons.payments,
    'emoji_events': Icons.emoji_events,
    'work_outline': Icons.work_outline,
    'savings': Icons.savings,
    'trending_up': Icons.trending_up,
    'home_work': Icons.home_work,
    'replay': Icons.replay,
    'account_balance': Icons.account_balance,
    'redeem': Icons.redeem,
    'casino': Icons.casino,
    'health_and_safety': Icons.health_and_safety,
    'add_circle_outline': Icons.add_circle_outline,
    'restaurant': Icons.restaurant,
    'checkroom': Icons.checkroom,
    'home': Icons.home,
    'directions_car': Icons.directions_car,
    'sports_esports': Icons.sports_esports,
    'local_hospital': Icons.local_hospital,
    'school': Icons.school,
    'subscriptions': Icons.subscriptions,
    'shopping_cart': Icons.shopping_cart,
    'spa': Icons.spa,
    'pets': Icons.pets,
    'devices': Icons.devices,
    'flight': Icons.flight,
    'shield': Icons.shield,
    'receipt_long': Icons.receipt_long,
    'volunteer_activism': Icons.volunteer_activism,
    'card_giftcard': Icons.card_giftcard,
    'more_horiz': Icons.more_horiz,
    'label': Icons.label,
    // Transfer icons
    'contactless': Icons.contactless,
    'credit_card': Icons.credit_card,
    'swap_horiz': Icons.swap_horiz,
    'calendar_today': Icons.calendar_today,
    'undo': Icons.undo,
    'show_chart': Icons.show_chart,
    'currency_exchange': Icons.currency_exchange,
    'lock': Icons.lock,
    'lock_open': Icons.lock_open,
    'account_balance_wallet': Icons.account_balance_wallet,
    'request_quote': Icons.request_quote,
    'calculate': Icons.calculate,
    'autorenew': Icons.autorenew,
    'kitchen': Icons.kitchen,
    'inventory': Icons.inventory,
    'business_center': Icons.business_center,
  };
  return map[name] ?? Icons.label;
}

class CategoryDialog extends StatefulWidget {
  final bool isDark;
  final ThemeData theme;
  final String initialName;
  final String initialIcon;
  final String initialColor;
  final Future<void> Function(String name, String icon, String color) onSave;

  const CategoryDialog({
    super.key,
    required this.isDark,
    required this.theme,
    required this.initialName,
    required this.initialIcon,
    required this.initialColor,
    required this.onSave,
  });

  @override
  State<CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<CategoryDialog> {
  late final TextEditingController _nameController;
  late String _selectedIcon;
  late String _selectedColor;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _selectedIcon = widget.initialIcon;
    _selectedColor = widget.initialColor;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final theme = widget.theme;

    return AlertDialog(
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      title: Text(
        widget.initialName.isEmpty ? '新增分類' : '編輯分類',
        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameController,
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
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Text(
              '選擇顏色',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: availableCategoryColors.map((hex) {
                final color = Color(int.tryParse(hex, radix: 16) ?? 0xFF9E9E9E);
                final isSelected = _selectedColor == hex;
                return GestureDetector(
                  onTap: () => setState(() => _selectedColor = hex),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: isSelected
                          ? Border.all(color: isDark ? Colors.white : Colors.black, width: 2.5)
                          : null,
                    ),
                    child: isSelected
                        ? Icon(Icons.check, size: 16, color: Colors.white.withValues(alpha: 0.9))
                        : null,
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text(
              '選擇圖示',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 200,
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 6,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: availableCategoryIcons.length,
                itemBuilder: (context, index) {
                  final iconName = availableCategoryIcons[index];
                  final isSelected = _selectedIcon == iconName;
                  final selectedColor = Color(int.tryParse(_selectedColor, radix: 16) ?? 0xFF9E9E9E);
                  return GestureDetector(
                    onTap: () => setState(() => _selectedIcon = iconName),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isSelected
                            ? selectedColor.withValues(alpha: 0.15)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected
                              ? selectedColor
                              : (isDark
                                  ? AppColors.darkBorder
                                  : AppColors.lightBorder),
                        ),
                      ),
                      child: Icon(
                        categoryIconFromName(iconName),
                        size: 20,
                        color: isSelected
                            ? selectedColor
                            : (isDark
                                ? AppColors.darkTextMuted
                                : AppColors.lightTextMuted),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () async {
            final name = _nameController.text.trim();
            if (name.isEmpty) return;
            await widget.onSave(name, _selectedIcon, _selectedColor);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('儲存'),
        ),
      ],
    );
  }
}
