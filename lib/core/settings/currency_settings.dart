import 'package:sqflite/sqflite.dart';

/// Currency choices are configured through app_settings. The original app
/// offered YER/SAR/USD; existing installations retain them until edited.
class CurrencySettings {
  CurrencySettings._();

  /// Converts the UI value to validated canonical codes without modifying
  /// invoices or any historical accounting entries.
  static List<String> validateCodes(String input) {
    final codes = input.split(',')
        .map((code) => code.trim().toUpperCase()).toList();
    if (codes.isEmpty || codes.any((code) =>
        !RegExp(r'^[A-Z]{3}$').hasMatch(code)) ||
        codes.toSet().length != codes.length) {
      throw const FormatException('Invalid or duplicate currency code');
    }
    return codes;
  }

  static Future<Set<String>> enabled(DatabaseExecutor db) async {
    final rows = await db.query('app_settings',
      columns: ['setting_value'], where: 'setting_key = ?',
      whereArgs: ['supported_currencies'], limit: 1);
    final value = rows.isEmpty ? 'YER,SAR,USD'
        : rows.single['setting_value'] as String;
    final configured = value.split(',')
        .map((code) => code.trim().toUpperCase())
        .where((code) => RegExp(r'^[A-Z]{3}$').hasMatch(code))
        .toSet();

    // Removing a code from the editable settings must never hide a currency
    // still referenced by historical invoices, payments, purchases or the
    // business/supplier profile. This is a read-only union, not a migration.
    final historical = await db.rawQuery('''
      SELECT DISTINCT currency FROM (
        SELECT default_currency AS currency FROM business_profiles
        UNION ALL SELECT default_currency FROM suppliers
        UNION ALL SELECT currency FROM credit_purchase_invoices
        UNION ALL SELECT currency FROM daily_purchase_operations
        UNION ALL SELECT currency FROM supplier_payments
        UNION ALL SELECT currency FROM supplier_opening_balances
        UNION ALL SELECT currency FROM supplier_account_movements
        UNION ALL SELECT currency FROM purchase_returns
      ) WHERE currency IS NOT NULL AND TRIM(currency) <> ''
    ''');
    for (final row in historical) {
      final code = (row['currency'] as String).trim().toUpperCase();
      if (RegExp(r'^[A-Z]{3}$').hasMatch(code)) configured.add(code);
    }
    return configured;
  }
}
