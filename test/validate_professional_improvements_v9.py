"""V9 financial invariants + actual SQL queries from the current Dart source.

These tests use SQLite itself and migration SQL extracted from Dart.  They are
NOT Flutter build tests and are not a substitute for app/device transactions.
"""
import re
import sqlite3
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
V9 = (ROOT / 'lib/core/database/purchase_ledger_v9_migration.dart').read_text()
SUP = (ROOT / 'lib/features/suppliers/data/supplier_accounting_repository.dart').read_text()
DIR = (ROOT / 'lib/features/dashboard/data/business_directory_repository.dart').read_text()
PDF = (ROOT / 'lib/core/reports/report_pdf_service.dart').read_text()
HOME = (ROOT / 'lib/features/dashboard/presentation/home_shell.dart').read_text()


def embedded_sql(text, marker):
    after = text.index(marker) + len(marker)
    start = text.index("'''", after) + 3
    return text[start:text.index("'''", start)]


class V9OpeningAndProductTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        self.db.execute('PRAGMA foreign_keys = ON')
        self.db.executescript('''
            CREATE TABLE suppliers (id INTEGER PRIMARY KEY, name TEXT, is_archived INTEGER);
            CREATE TABLE supplier_opening_balances (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              supplier_id INTEGER NOT NULL REFERENCES suppliers(id),
              currency TEXT NOT NULL, amount_minor INTEGER NOT NULL,
              balance_side TEXT NOT NULL, as_of_date TEXT NOT NULL,
              created_at TEXT, UNIQUE(supplier_id, currency));
            CREATE TRIGGER trg_supplier_opening_balance_no_update
            BEFORE UPDATE ON supplier_opening_balances
            BEGIN SELECT RAISE(ABORT, 'append-only'); END;
            CREATE TRIGGER trg_supplier_opening_balance_no_delete
            BEFORE DELETE ON supplier_opening_balances
            BEGIN SELECT RAISE(ABORT, 'append-only'); END;
            CREATE TABLE supplier_payments (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              supplier_id INTEGER REFERENCES suppliers(id),
              currency TEXT, amount_minor INTEGER, payment_date TEXT);
            CREATE TABLE supplier_payment_reversals (
              id INTEGER PRIMARY KEY, payment_id INTEGER NOT NULL UNIQUE REFERENCES supplier_payments(id));
            CREATE TABLE payment_allocations (
              id INTEGER PRIMARY KEY, payment_id INTEGER REFERENCES supplier_payments(id),
              invoice_id INTEGER, amount_minor INTEGER NOT NULL);
            CREATE TABLE supplier_opening_credit_allocations (
              id INTEGER PRIMARY KEY, opening_balance_id INTEGER,
              invoice_id INTEGER, amount_minor INTEGER);
            CREATE TABLE supplier_account_movements (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              supplier_id INTEGER, currency TEXT, movement_type TEXT,
              source_type TEXT, source_id INTEGER, entry_date TEXT,
              signed_amount_minor INTEGER, note TEXT, created_at TEXT);
            CREATE TABLE purchase_categories (
              id INTEGER PRIMARY KEY, name TEXT, category_type TEXT);
            CREATE TABLE products (
              id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
              sku TEXT, category_id INTEGER REFERENCES purchase_categories(id),
              is_active INTEGER DEFAULT 1, created_at TEXT);
            CREATE TABLE product_units (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              product_id INTEGER NOT NULL REFERENCES products(id),
              unit_name TEXT, conversion_factor_milli INTEGER NOT NULL);
            INSERT INTO suppliers VALUES (7,'مورد تجريبي',0), (8,'آخر',0);
        ''')
        # Use V9 statements exactly as they appear in the Dart migration.
        statements = re.findall(r"await db.execute\('''(.*?)'''\);", V9, re.S)
        self.assertGreaterEqual(len(statements), 9)
        for stmt in statements:
            self.db.execute(stmt)
        self.db.execute('''INSERT INTO supplier_opening_balances
            (supplier_id,currency,amount_minor,balance_side,as_of_date)
            VALUES (7,'YER',50000000,'due','2026-09-01')''')
        self.open_id = self.db.execute('SELECT id FROM supplier_opening_balances').fetchone()[0]
        self.db.execute('''INSERT INTO supplier_account_movements (
            supplier_id,currency,movement_type,source_type,source_id,entry_date,signed_amount_minor)
            VALUES (7,'YER','opening_balance','opening_balance',7,'2026-09-01',50000000)''')

    def tearDown(self):
        self.db.close()

    def payment(self, amount=10000000, currency='YER', supplier=7):
        return self.db.execute('''INSERT INTO supplier_payments
            (supplier_id,currency,amount_minor,payment_date) VALUES (?,?,?,'2026-09-05')''',
            (supplier,currency,amount)).lastrowid

    def settle(self, payment_id, amount):
        self.db.execute('''INSERT INTO supplier_opening_payment_allocations
            (opening_balance_id,payment_id,amount_minor,created_at)
            VALUES (?,?,?,'2026-09-05')''', (self.open_id,payment_id,amount))
        self.db.execute('''INSERT INTO supplier_account_movements (
          supplier_id,currency,movement_type,source_type,source_id,entry_date,signed_amount_minor)
          VALUES (7,'YER','payment','payment',?,'2026-09-05',?)''',
          (payment_id,-self.db.execute('SELECT amount_minor FROM supplier_payments WHERE id=?',
           (payment_id,)).fetchone()[0]))

    def canonical_balance(self):
        return self.db.execute("SELECT SUM(signed_amount_minor) FROM supplier_account_movements WHERE supplier_id=7 AND currency='YER'").fetchone()[0]

    def test_opening_payments_lower_due_without_fake_invoices(self):
        payment_id = self.payment()
        self.settle(payment_id,10000000)
        self.assertEqual(40000000,self.canonical_balance())
        self.assertEqual(0,self.db.execute('SELECT COUNT(*) FROM payment_allocations').fetchone()[0])
        self.assertEqual(0,self.db.execute('SELECT COUNT(*) FROM products').fetchone()[0])
        self.assertIn('allocateToOpening', SUP)

    def test_opening_due_and_payment_summary_query_agree(self):
        self.settle(self.payment(),10000000)
        q = embedded_sql(SUP, 'Future<Map<String, Object?>?> getOpeningBalance(')
        # First SQL string in method starts after database variable.
        row = self.db.execute(q,[7,'YER']).fetchone()
        self.assertEqual(50000000,row[2])
        self.assertEqual(10000000,row[7])

    def test_duplicate_opening_rejected_by_existing_unique_constraint(self):
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('''INSERT INTO supplier_opening_balances
                (supplier_id,currency,amount_minor,balance_side,as_of_date)
                VALUES (7,'YER',1,'due','2026-09-03')''')

    def test_overpayment_cannot_be_allocated_to_opening(self):
        p = self.payment(10000000)
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('''INSERT INTO supplier_opening_payment_allocations
                (opening_balance_id,payment_id,amount_minor,created_at)
                VALUES (?,?,10000001,'x')''', (self.open_id,p))

    def test_payment_cannot_settle_opening_twice(self):
        p = self.payment()
        self.settle(p,10000000)
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('''INSERT INTO supplier_opening_payment_allocations
                (opening_balance_id,payment_id,amount_minor,created_at)
                VALUES (?,?,1,'x')''', (self.open_id,p))

    def test_supplier_and_currency_must_match(self):
        for p in (self.payment(currency='SAR'), self.payment(supplier=8)):
            with self.assertRaises(sqlite3.IntegrityError):
                self.db.execute('''INSERT INTO supplier_opening_payment_allocations
                  (opening_balance_id,payment_id,amount_minor,created_at)
                  VALUES (?,?,1,'x')''', (self.open_id,p))

    def test_opening_cap_uses_aggregate_of_active_allocations(self):
        self.settle(self.payment(30000000),30000000)
        with self.assertRaises(sqlite3.IntegrityError):
            self.settle(self.payment(21000000),21000000)
        self.assertEqual(1,self.db.execute('SELECT COUNT(*) FROM supplier_opening_payment_allocations').fetchone()[0])

    def test_reversed_payment_returns_opening_due_without_deletion(self):
        p = self.payment()
        self.settle(p,10000000)
        self.db.execute('INSERT INTO supplier_payment_reversals VALUES (1,?)',(p,))
        self.db.execute('''INSERT INTO supplier_account_movements
          (supplier_id,currency,movement_type,source_type,source_id,entry_date,signed_amount_minor)
          VALUES (7,'YER','reversal','supplier_payment_reversal',1,'2026-09-06',10000000)''')
        self.assertEqual(50000000,self.canonical_balance())
        q = embedded_sql(SUP,'Future<Map<String, Object?>?> getOpeningBalance(')
        self.assertEqual(0,self.db.execute(q,[7,'YER']).fetchone()[7])
        self.assertEqual(1,self.db.execute('SELECT COUNT(*) FROM supplier_opening_payment_allocations').fetchone()[0])

    def test_cannot_allocate_invoice_on_top_of_already_settled_opening(self):
        p=self.payment()
        self.settle(p,9000000)
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('INSERT INTO payment_allocations VALUES (1,?,?,?)',(p,9,2000000))
        self.db.execute('INSERT INTO payment_allocations VALUES (2,?,?,?)',(p,9,1000000))

    def test_corrections_are_append_only_and_original_unchanged(self):
        id=self.db.execute('''INSERT INTO supplier_opening_corrections
          (opening_balance_id,signed_delta_minor,resulting_signed_minor,correction_date,reason,created_at)
          VALUES (?,-10000000,40000000,'2026-09-09','مراجعة الرصيد','x')''',
          (self.open_id,)).lastrowid
        self.db.execute('''INSERT INTO supplier_account_movements
          (supplier_id,currency,movement_type,source_type,source_id,entry_date,signed_amount_minor)
          VALUES (7,'YER','adjustment','opening_balance_correction',?,'2026-09-09',-10000000)''',(id,))
        self.assertEqual(40000000,self.canonical_balance())
        self.assertEqual(50000000,self.db.execute('SELECT amount_minor FROM supplier_opening_balances').fetchone()[0])
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('UPDATE supplier_opening_corrections SET reason=? WHERE id=?',('changed',id))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('DELETE FROM supplier_opening_corrections WHERE id=?',(id,))

    def test_legacy_opening_does_not_change_on_v9_migration(self):
        row=self.db.execute('SELECT amount_minor,balance_side,as_of_date FROM supplier_opening_balances').fetchone()
        # Migration is idempotent, including existing opening records.
        for stmt in re.findall(r"await db.execute\('''(.*?)'''\);",V9,re.S):
            self.db.execute(stmt)
        self.assertEqual(row,self.db.execute('SELECT amount_minor,balance_side,as_of_date FROM supplier_opening_balances').fetchone())

    def test_catalog_search_filters_active_and_keeps_units(self):
        self.db.execute("INSERT INTO purchase_categories VALUES (1,'مواد غذائية','both')")
        self.db.execute("INSERT INTO products (id,name,category_id,is_active) VALUES (1,'سكر',1,1),(2,'سكر قديم',1,0),(3,'زيت',1,1)")
        self.db.execute("INSERT INTO product_units (product_id,unit_name,conversion_factor_milli) VALUES (1,'كيس',1000)")
        q=embedded_sql(DIR,'Future<List<Map<String, Object?>>> searchActiveProducts(')
        rows=self.db.execute(q,['%سكر%',40]).fetchall()
        self.assertEqual(1,len(rows))
        self.assertEqual('كيس',rows[0][6])
        self.assertEqual('سكر',rows[0][1])

    def test_catalog_search_escapes_wildcards(self):
        self.db.execute("INSERT INTO products (id,name,is_active) VALUES (1,'20% صافي',1),(2,'200 صافي',1)")
        q=embedded_sql(DIR,'Future<List<Map<String, Object?>>> searchActiveProducts(')
        self.assertEqual(1,len(self.db.execute(q,['%20~%%',40]).fetchall()))

    def test_catalog_lookup_does_not_merge_different_units(self):
        self.db.execute("INSERT INTO products(id,name,is_active) VALUES(1,'زيت',1),(2,'زيت',1)")
        self.db.execute("INSERT INTO product_units(product_id,unit_name,conversion_factor_milli) VALUES(1,'لتر',1000),(2,'كرتون',1000)")
        q=embedded_sql(DIR,'Future<int> findOrCreateProductByName(')
        self.assertEqual(1,self.db.execute(q,['زيت',None,None,'لتر']).fetchone()[0])
        self.assertEqual(2,self.db.execute(q,['زيت',None,None,'كرتون']).fetchone()[0])
        self.assertIsNone(self.db.execute(q,['زيت',None,None,'دبة']).fetchone())

    def test_design_sources_expose_required_controls(self):
        self.assertIn('PopScope(', HOME)
        self.assertIn('SystemNavigator.pop()',HOME)
        self.assertIn('Opening balance correction',SUP)
        self.assertIn('pw.Table(',PDF)
        self.assertNotIn('pw.PageBreak(',PDF)


if __name__ == '__main__':
    unittest.main()
