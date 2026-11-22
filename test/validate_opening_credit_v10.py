"""Execute V9+V10 migration statements and current Dart SQL against SQLite.

These checks verify accounting constraints and regressions, not Flutter UI or
PDF rendering. All values below use stored integer minor units.
"""
import re
import sqlite3
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
V9 = (ROOT / 'lib/core/database/purchase_ledger_v9_migration.dart').read_text()
V10 = (ROOT / 'lib/core/database/purchase_ledger_v10_migration.dart').read_text()
SUP = (ROOT / 'lib/features/suppliers/data/supplier_accounting_repository.dart').read_text()
DIR = (ROOT / 'lib/features/dashboard/data/business_directory_repository.dart').read_text()
PDF = (ROOT / 'lib/core/reports/report_pdf_service.dart').read_text()
OPENING_UI = (ROOT / 'lib/features/suppliers/presentation/supplier_opening_balance_dialog.dart').read_text()
HOME = (ROOT / 'lib/features/dashboard/presentation/home_shell.dart').read_text()


def statements(source):
    return re.findall(r"await db.execute\('''(.*?)'''\);", source, re.S)


def sql_after(source, marker):
    start = source.index("'''", source.index(marker) + len(marker)) + 3
    return source[start:source.index("'''", start)]


class OpeningCreditV10Tests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        self.db.execute('PRAGMA foreign_keys = ON')
        self.db.executescript('''
          CREATE TABLE business_profiles (id INTEGER PRIMARY KEY, default_currency TEXT);
          CREATE TABLE app_settings (setting_key TEXT PRIMARY KEY, setting_value TEXT);
          CREATE TABLE suppliers (id INTEGER PRIMARY KEY, name TEXT,
            default_currency TEXT, is_archived INTEGER DEFAULT 0);
          CREATE TABLE supplier_opening_balances (id INTEGER PRIMARY KEY,
            supplier_id INTEGER REFERENCES suppliers(id), currency TEXT,
            amount_minor INTEGER NOT NULL, balance_side TEXT,
            as_of_date TEXT, created_at TEXT, UNIQUE(supplier_id, currency));
          CREATE TABLE supplier_opening_corrections_placeholder (id INTEGER);
          CREATE TABLE credit_purchase_invoices (id INTEGER PRIMARY KEY,
            supplier_id INTEGER REFERENCES suppliers(id), currency TEXT,
            total_minor INTEGER NOT NULL, invoice_number TEXT,
            invoice_date TEXT, due_date TEXT, status TEXT);
          CREATE TABLE supplier_payments (id INTEGER PRIMARY KEY,
            supplier_id INTEGER REFERENCES suppliers(id), currency TEXT,
            amount_minor INTEGER, payment_date TEXT);
          CREATE TABLE supplier_payment_reversals (id INTEGER PRIMARY KEY,
            payment_id INTEGER UNIQUE REFERENCES supplier_payments(id));
          CREATE TABLE payment_allocations (id INTEGER PRIMARY KEY,
            payment_id INTEGER REFERENCES supplier_payments(id),
            invoice_id INTEGER REFERENCES credit_purchase_invoices(id),
            amount_minor INTEGER NOT NULL);
          CREATE TABLE purchase_returns (id INTEGER PRIMARY KEY,
            supplier_id INTEGER, invoice_id INTEGER REFERENCES credit_purchase_invoices(id),
            currency TEXT, total_minor INTEGER, return_date TEXT);
          CREATE TABLE supplier_account_movements (id INTEGER PRIMARY KEY,
            supplier_id INTEGER, currency TEXT, signed_amount_minor INTEGER,
            source_type TEXT, movement_type TEXT, entry_date TEXT);
          INSERT INTO business_profiles VALUES (1,'SAR');
          INSERT INTO suppliers VALUES (7,'مورد','YER',0), (8,'Another','USD',0);
          INSERT INTO supplier_opening_balances
            VALUES (1,7,'YER',50000,'advance','2026-09-01','2026-09-01');
          INSERT INTO credit_purchase_invoices VALUES
            (10,7,'YER',30000,'INV10','2026-09-03',NULL,'posted'),
            (11,7,'YER',40000,'INV11','2026-09-04',NULL,'posted'),
            (12,8,'YER',10000,'OTHER','2026-09-04',NULL,'posted'),
            (13,7,'SAR',10000,'SAR','2026-09-04',NULL,'posted');
          INSERT INTO supplier_account_movements VALUES
            (1,7,'YER',-50000,'opening_balance','opening_balance','2026-09-01'),
            (2,7,'YER',30000,'credit_invoice','credit_invoice','2026-09-03'),
            (3,7,'YER',40000,'credit_invoice','credit_invoice','2026-09-04');
        ''')
        for sql in statements(V9):
            self.db.execute(sql)
        for sql in statements(V10):
            self.db.execute(sql)

    def tearDown(self):
        self.db.close()

    def allocate(self, invoice=10, amount=10000, opening=1):
        return self.db.execute('''INSERT INTO supplier_opening_credit_allocations
          (opening_balance_id,invoice_id,amount_minor,created_at)
          VALUES (?,?,?,'2026-09-05')''', (opening,invoice,amount)).lastrowid

    def supplier_net(self):
        return self.db.execute('''SELECT SUM(signed_amount_minor)
          FROM supplier_account_movements WHERE supplier_id=7 AND currency='YER' ''').fetchone()[0]

    def test_v10_upgrade_is_idempotent_and_preserves_history(self):
        opening = self.db.execute('SELECT * FROM supplier_opening_balances').fetchall()
        movement = self.supplier_net()
        for sql in statements(V10):
            self.db.execute(sql)
        self.assertEqual(opening, self.db.execute('SELECT * FROM supplier_opening_balances').fetchall())
        self.assertEqual(movement, self.supplier_net())

    def test_credit_allocation_changes_invoice_not_supplier_net(self):
        self.allocate(amount=10000)
        self.assertEqual(20000, self.supplier_net())
        q = sql_after(SUP, 'Future<List<SupplierInvoiceBalance>> getInvoices(')
        rows = self.db.execute(q, (7,)).fetchall()
        by_id = {r[0]: r for r in rows}
        self.assertEqual(10000, by_id[10][6])  # total allocated
        self.assertEqual(10000, by_id[10][7])  # allocated from opening
        self.assertEqual(20000, by_id[10][4] - by_id[10][6] - by_id[10][8])
        self.assertEqual(0, self.db.execute('SELECT COUNT(*) FROM payment_allocations').fetchone()[0])

    def test_credit_can_settle_partial_and_full_without_overallocation(self):
        self.allocate(amount=10000)
        self.allocate(amount=20000)
        self.assertEqual(30000, self.db.execute(
            'SELECT SUM(amount_minor) FROM supplier_opening_credit_allocations WHERE invoice_id=10'
        ).fetchone()[0])
        self.allocate(invoice=11, amount=20000)
        self.assertEqual(50000, self.db.execute(
            'SELECT SUM(amount_minor) FROM supplier_opening_credit_allocations'
        ).fetchone()[0])
        with self.assertRaises(sqlite3.IntegrityError):
            self.allocate(invoice=11, amount=1)
        with self.assertRaises(sqlite3.IntegrityError):
            self.allocate(invoice=10, amount=1)

    def test_wrong_supplier_and_currency_rejected(self):
        for invoice in (12, 13):
            with self.assertRaises(sqlite3.IntegrityError):
                self.allocate(invoice=invoice)

    def test_payment_and_return_cannot_over_settle_credit_invoice(self):
        self.allocate(amount=20000)
        self.db.execute("INSERT INTO supplier_payments VALUES (1,7,'YER',20000,'2026-09-05')")
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('INSERT INTO payment_allocations VALUES (1,1,10,10001)')
        self.db.execute('INSERT INTO payment_allocations VALUES (2,1,10,10000)')
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute("INSERT INTO purchase_returns VALUES (1,7,10,'YER',1,'2026-09-05')")

    def test_invoices_with_credit_cannot_be_voided_or_erased(self):
        a = self.allocate()
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute("UPDATE credit_purchase_invoices SET status='void' WHERE id=10")
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('UPDATE supplier_opening_credit_allocations SET amount_minor=1 WHERE id=?',(a,))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('DELETE FROM supplier_opening_credit_allocations WHERE id=?',(a,))

    def test_correction_keeps_credit_allocation_and_original(self):
        self.allocate(amount=20000)
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('''INSERT INTO supplier_opening_corrections
              (opening_balance_id,signed_delta_minor,resulting_signed_minor,
               correction_date,reason,created_at)
              VALUES (1,40000,-10000,'2026-09-06','wrong','2026-09-06')''')
        self.db.execute('''INSERT INTO supplier_opening_corrections
          (opening_balance_id,signed_delta_minor,resulting_signed_minor,
           correction_date,reason,created_at)
          VALUES (1,30000,-20000,'2026-09-06','review','2026-09-06')''')
        with self.assertRaises(sqlite3.IntegrityError):
            self.allocate(invoice=11, amount=1)
        self.assertEqual(50000, self.db.execute(
            'SELECT amount_minor FROM supplier_opening_balances WHERE id=1').fetchone()[0])

    def test_credit_direction_and_remaining_from_current_dart_query(self):
        q = sql_after(SUP, 'Future<Map<String, Object?>?> getOpeningBalance(')
        before = self.db.execute(q,(7,'YER')).fetchone()
        self.assertEqual(0,before[7])
        self.assertEqual(0,before[8])
        self.allocate(amount=10000)
        after = self.db.execute(q,(7,'YER')).fetchone()
        self.assertEqual(10000,after[8])

    def test_currencies_come_from_configured_and_recorded_data(self):
        q = sql_after(SUP, 'Future<List<String>> getAvailableCurrencies(')
        result = [r[0] for r in self.db.execute(q,(7,7,7,7,7))]
        self.assertEqual(['SAR','YER'],result)
        self.assertNotIn("<'YER', 'SAR', 'USD'>",OPENING_UI)

    def test_same_catalog_name_without_unit_reuses_unambiguous_product(self):
        self.db.executescript('''
          CREATE TABLE products (id INTEGER PRIMARY KEY, name TEXT,
            category_id INTEGER, is_active INTEGER);
          CREATE TABLE product_units (id INTEGER PRIMARY KEY,
            product_id INTEGER, unit_name TEXT, conversion_factor_milli INTEGER);
          INSERT INTO products VALUES (1,'سكر',NULL,1);
        ''')
        q = sql_after(DIR, 'final noUnit = await txn.rawQuery(')
        rows = self.db.execute(q,('سكر',None,None)).fetchall()
        self.assertEqual([(1,)],rows)

    def test_report_summary_table_is_direct_spanning_child(self):
        summary = PDF.split('static pw.Widget _summaryBlock(',1)[1]
        self.assertIn('return pw.Table(',summary)
        self.assertNotIn('return pw.Container(',summary.split('static pw.TableRow _tableRow',1)[0])
        self.assertIn('closingBalanceMinor:',PDF)
        self.assertEqual(2,PDF.count('document.addPage('))
        self.assertIn('pw.MultiPage(',PDF)

    def test_exit_strings_remain_bilingual(self):
        self.assertIn('PopScope(',HOME)
        self.assertIn('SystemNavigator.pop()',HOME)
        self.assertIn('Exit Application?',HOME)


if __name__ == '__main__':
    unittest.main()
