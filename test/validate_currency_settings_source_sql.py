"""SQL and source-contract checks for the currency settings regression.

These checks do not execute Flutter widgets or replace Android QA.
"""
import re
import sqlite3
import unittest
from pathlib import Path

SOURCE = (Path(__file__).resolve().parents[1] /
          'lib/core/settings/currency_settings.dart').read_text()
SETTINGS = (Path(__file__).resolve().parents[1] /
            'lib/features/dashboard/presentation/app_settings_screen.dart').read_text()
DIALOG = (Path(__file__).resolve().parents[1] /
          'lib/core/settings/currency_codes_dialog.dart').read_text()


class CurrencySettingsSourceChecks(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        self.db.executescript('''
          CREATE TABLE business_profiles (id INTEGER, default_currency TEXT);
          CREATE TABLE suppliers (id INTEGER, default_currency TEXT);
          CREATE TABLE credit_purchase_invoices (id INTEGER, currency TEXT);
          CREATE TABLE daily_purchase_operations (id INTEGER, currency TEXT);
          CREATE TABLE supplier_payments (id INTEGER, currency TEXT);
          CREATE TABLE supplier_opening_balances (id INTEGER, currency TEXT);
          CREATE TABLE supplier_account_movements (id INTEGER, currency TEXT);
          CREATE TABLE purchase_returns (id INTEGER, currency TEXT);
          INSERT INTO business_profiles VALUES(1,'YER');
          INSERT INTO suppliers VALUES(1,'SAR');
          INSERT INTO credit_purchase_invoices VALUES(1,'USD');
          INSERT INTO daily_purchase_operations VALUES(1,'YER');
          INSERT INTO supplier_payments VALUES(1,'EUR');
          INSERT INTO supplier_opening_balances VALUES(1,'OMR');
          INSERT INTO supplier_account_movements VALUES(1,'USD');
          INSERT INTO purchase_returns VALUES(1,'OMR');
        ''')

    def tearDown(self):
        self.db.close()

    def test_historical_currency_union_uses_real_schema_and_distinct_codes(self):
        match = re.search(r"final historical = await db.rawQuery\('''(.*?)'''\);", SOURCE, re.S)
        self.assertIsNotNone(match)
        rows = self.db.execute(match.group(1)).fetchall()
        self.assertEqual({'YER', 'SAR', 'USD', 'EUR', 'OMR'},
                         {row[0] for row in rows})
        self.assertEqual(len(rows), 5)

    def test_dialog_controller_is_widget_owned(self):
        self.assertIn('class _CurrencyCodesDialogState extends State', DIALOG)
        self.assertIn('void dispose()', DIALOG)
        self.assertIn('_codes.dispose()', DIALOG)
        self.assertNotIn('field.dispose()', SETTINGS)
        self.assertIn('CurrencyCodesDialog(', SETTINGS)

    def test_normalization_guards_invalid_case_insensitive_duplicates(self):
        self.assertIn('code.trim().toUpperCase()', SOURCE)
        self.assertIn('codes.toSet().length != codes.length', SOURCE)
        self.assertIn('onSave(normalized)', DIALOG)
        self.assertIn('if (!mounted) return;', DIALOG)


if __name__ == '__main__':
    unittest.main()
