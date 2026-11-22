import 'package:sqflite/sqflite.dart';

/// V9 preserves opening balances as immutable original documents and records
/// subsequent corrections as separate append-only adjustments, never edits.
class PurchaseLedgerV9Migration {
  PurchaseLedgerV9Migration._();

  static Future<void> apply(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS supplier_opening_corrections (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        opening_balance_id INTEGER NOT NULL
          REFERENCES supplier_opening_balances(id) ON DELETE RESTRICT,
        signed_delta_minor INTEGER NOT NULL CHECK (signed_delta_minor <> 0),
        resulting_signed_minor INTEGER NOT NULL,
        correction_date TEXT NOT NULL,
        reason TEXT NOT NULL CHECK (length(trim(reason)) > 0),
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS supplier_opening_payment_allocations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        opening_balance_id INTEGER NOT NULL REFERENCES supplier_opening_balances(id) ON DELETE RESTRICT,
        payment_id INTEGER NOT NULL UNIQUE REFERENCES supplier_payments(id) ON DELETE RESTRICT,
        amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_supplier_opening_payment_allocations_opening
      ON supplier_opening_payment_allocations(opening_balance_id, id)
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_supplier_opening_payment_allocations_no_update
      BEFORE UPDATE ON supplier_opening_payment_allocations
      BEGIN SELECT RAISE(ABORT, 'Opening payment allocation is append-only'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_supplier_opening_payment_allocations_no_delete
      BEFORE DELETE ON supplier_opening_payment_allocations
      BEGIN SELECT RAISE(ABORT, 'Opening payment allocation is append-only'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_supplier_opening_payment_cap
      BEFORE INSERT ON supplier_opening_payment_allocations
      BEGIN
        SELECT RAISE(ABORT, 'Payment and opening currencies or suppliers differ')
        WHERE NOT EXISTS (
          SELECT 1 FROM supplier_payments p
          JOIN supplier_opening_balances o ON o.id = NEW.opening_balance_id
          WHERE p.id = NEW.payment_id AND p.supplier_id = o.supplier_id
            AND p.currency = o.currency
        );
        SELECT RAISE(ABORT, 'Opening allocation exceeds payment')
        WHERE NEW.amount_minor +
          COALESCE((SELECT SUM(amount_minor) FROM payment_allocations
                    WHERE payment_id = NEW.payment_id), 0) >
          (SELECT amount_minor FROM supplier_payments WHERE id = NEW.payment_id);
        SELECT RAISE(ABORT, 'Opening allocation exceeds opening due')
        WHERE NEW.amount_minor > (
          SELECT o.amount_minor * (CASE WHEN o.balance_side = 'advance' THEN -1 ELSE 1 END)
            + COALESCE((SELECT SUM(c.signed_delta_minor)
                FROM supplier_opening_corrections c WHERE c.opening_balance_id = o.id), 0)
            - COALESCE((SELECT SUM(a.amount_minor)
                FROM supplier_opening_payment_allocations a
                LEFT JOIN supplier_payment_reversals r ON r.payment_id = a.payment_id
                WHERE a.opening_balance_id = o.id AND r.id IS NULL), 0)
          FROM supplier_opening_balances o WHERE o.id = NEW.opening_balance_id
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_invoice_allocation_respects_opening
      BEFORE INSERT ON payment_allocations
      WHEN EXISTS (SELECT 1 FROM supplier_opening_payment_allocations
                   WHERE payment_id = NEW.payment_id)
      BEGIN
        SELECT RAISE(ABORT, 'Allocation exceeds payment after opening settlement')
        WHERE NEW.amount_minor +
          COALESCE((SELECT SUM(amount_minor) FROM payment_allocations
                    WHERE payment_id = NEW.payment_id), 0) +
          COALESCE((SELECT SUM(amount_minor) FROM supplier_opening_payment_allocations
                    WHERE payment_id = NEW.payment_id), 0) >
          (SELECT amount_minor FROM supplier_payments WHERE id = NEW.payment_id);
      END
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_supplier_opening_corrections_opening
      ON supplier_opening_corrections(opening_balance_id, id)
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_supplier_opening_corrections_no_update
      BEFORE UPDATE ON supplier_opening_corrections
      BEGIN SELECT RAISE(ABORT, 'Opening correction is append-only'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_supplier_opening_corrections_no_delete
      BEFORE DELETE ON supplier_opening_corrections
      BEGIN SELECT RAISE(ABORT, 'Opening correction is append-only'); END
    ''');
  }
}
