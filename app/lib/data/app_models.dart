import 'package:flutter/material.dart';

class AppBankConnection {
  final String id;
  final String bankCode;
  final String displayName;
  final String status;
  final String? lastSyncAt;
  final int sortOrder;

  const AppBankConnection({
    required this.id,
    required this.bankCode,
    required this.displayName,
    required this.status,
    this.lastSyncAt,
    this.sortOrder = 0,
  });
}

class AppAccount {
  final String id;
  final String name;
  final String? assetPath;
  final Color color;
  final bool isManual;
  final String? bankConnectionId;
  final String? type;
  final double balance;
  final double? creditLimit;
  final double? availableCredit;
  final String? accountNumber;
  final String currency;

  const AppAccount({
    required this.id,
    required this.name,
    this.assetPath,
    required this.color,
    this.isManual = false,
    this.bankConnectionId,
    this.type,
    this.balance = 0,
    this.creditLimit,
    this.availableCredit,
    this.accountNumber,
    this.currency = 'TWD',
  });
}

class AppTransaction {
  final String id;
  final String accountId;
  final String description;
  final double amount;
  final String date;
  final String type;
  final String? categoryId;
  final String? categoryName;
  final String? categoryIcon;
  final String? categoryDirection;
  final String? cardLastFour;
  final String? createdAt;

  const AppTransaction({
    required this.id,
    required this.accountId,
    required this.description,
    required this.amount,
    required this.date,
    required this.type,
    this.categoryId,
    this.categoryName,
    this.categoryIcon,
    this.categoryDirection,
    this.createdAt,
    this.cardLastFour,
  });
}

class AppCreditCardBill {
  final String id;
  final String accountId;
  final String description;
  final double amount;
  final String transactionDate;
  final String postingDate;
  final String cardLastFour;
  final String? categoryId;
  final String? categoryName;
  final String? categoryIcon;
  final String? categoryDirection;

  const AppCreditCardBill({
    required this.id,
    required this.accountId,
    required this.description,
    required this.amount,
    required this.transactionDate,
    required this.postingDate,
    required this.cardLastFour,
    this.categoryId,
    this.categoryName,
    this.categoryIcon,
    this.categoryDirection,
  });
}

class AppBillSummary {
  final String id;
  final String bankConnectionId;
  final String bankDisplayName;
  final String? accountId;
  final String billType;
  final double amount;
  final double minPayment;
  final String dueDate;
  final String? statementDate;
  final String? paidAt;

  const AppBillSummary({
    required this.id,
    required this.bankConnectionId,
    required this.bankDisplayName,
    this.accountId,
    required this.billType,
    required this.amount,
    required this.minPayment,
    required this.dueDate,
    this.statementDate,
    this.paidAt,
  });

  bool get isPaid => paidAt != null;
}

class AppLoan {
  final String accountId;
  final String description;
  final double balance;
  final double rate;
  final String maturityDate;

  const AppLoan({
    required this.accountId,
    required this.description,
    required this.balance,
    required this.rate,
    required this.maturityDate,
  });
}

class AppCategory {
  final String id;
  final String name;
  final String icon;
  final String color; // hex string e.g. "FF4CAF50"
  final String direction; // 'income' or 'expense'
  final bool isDefault;

  const AppCategory({
    required this.id,
    required this.name,
    required this.icon,
    this.color = 'FF9E9E9E',
    required this.direction,
    required this.isDefault,
  });
}

