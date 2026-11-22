import 'package:sqflite/sqflite.dart';

/// V10 allocates a pre-existing credit for the shop to actual invoices.
/// An allocation changes invoice settlement only: it does NOT post another
/// supplier-account movement, since the opening credit is already posted.
class PurchaseLedgerV10Migration {
  PurchaseLedgerV10Migration._();

  static Future<void> apply(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS supplier_opening_credit_allocations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        opening_balance_id INTEGER NOT NULL
          REFERENCES supplier_opening_balances(id) ON DELETE RESTRICT,
        invoice_id INTEGER NOT NULL
          REFERENCES credit_purchase_invoices(id) ON DELETE RESTRICT,
        amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_opening_credit_allocations_opening
      ON supplier_opening_credit_allocations(opening_balance_id, id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_opening_credit_allocations_invoice
      ON supplier_opening_credit_allocations(invoice_id, id)
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_opening_credit_no_update
      BEFORE UPDATE ON supplier_opening_credit_allocations
      BEGIN SELECT RAISE(ABORT, 'Opening credit allocation is immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_opening_credit_no_delete
      BEFORE DELETE ON supplier_opening_credit_allocations
      BEGIN SELECT RAISE(ABORT, 'Opening credit allocation is immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_opening_credit_allocation_validate
      BEFORE INSERT ON supplier_opening_credit_allocations
      BEGIN
        SELECT RAISE(ABORT, 'Opening credit and invoice must share supplier and currency')
        WHERE NOT EXISTS (
          SELECT 1 FROM supplier_opening_balances o
          JOIN credit_purchase_invoices i
            ON i.supplier_id = o.supplier_id AND i.currency = o.currency
          WHERE o.id = NEW.opening_balance_id AND i.id = NEW.invoice_id
            AND i.status = 'posted'
        );
        SELECT RAISE(ABORT, 'Opening credit is exhausted')
        WHERE NEW.amount_minor > (
          SELECT -o.amount_minor * (CASE WHEN o.balance_side = 'advance'
                    THEN -1 ELSE 1 END)
            - COALESCE((SELECT SUM(c.signed_delta_minor)
                FROM supplier_opening_corrections c
                WHERE c.opening_balance_id = o.id), 0)
            - COALESCE((SELECT SUM(a.amount_minor)
                FROM supplier_opening_credit_allocations a
                WHERE a.opening_balance_id = o.id), 0)
          FROM supplier_opening_balances o WHERE o.id = NEW.opening_balance_id
        );
        SELECT RAISE(ABORT, 'Invoice is already settled')
        WHERE NEW.amount_minor > (
          SELECT i.total_minor
            - COALESCE((SELECT SUM(a.amount_minor)
                FROM payment_allocations a
                JOIN supplier_payments p ON p.id = a.payment_id
                LEFT JOIN supplier_payment_reversals r ON r.payment_id = p.id
                WHERE a.invoice_id = i.id AND r.id IS NULL), 0)
            - COALESCE((SELECT SUM(r.total_minor)
                FROM purchase_returns r WHERE r.invoice_id = i.id), 0)
            - COALESCE((SELECT SUM(a.amount_minor)
                FROM supplier_opening_credit_allocations a
                WHERE a.invoice_id = i.id), 0)
          FROM credit_purchase_invoices i WHERE i.id = NEW.invoice_id
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_opening_credit_blocks_invoice_void
      BEFORE UPDATE OF status ON credit_purchase_invoices
      WHEN NEW.status = 'void' AND OLD.status <> 'void'
        AND EXISTS (SELECT 1 FROM supplier_opening_credit_allocations a
                    WHERE a.invoice_id = OLD.id)
      BEGIN SELECT RAISE(ABORT, 'Allocated opening credit prevents invoice void'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_invoice_payment_respects_opening_credit
      BEFORE INSERT ON payment_allocations
      WHEN EXISTS (SELECT 1 FROM supplier_opening_credit_allocations c
                   WHERE c.invoice_id = NEW.invoice_id)
      BEGIN
        SELECT RAISE(ABORT, 'Payment plus opening credit exceeds invoice')
        WHERE NEW.amount_minor > (
          SELECT i.total_minor
            - COALESCE((SELECT SUM(a.amount_minor)
                FROM payment_allocations a
                JOIN supplier_payments p ON p.id = a.payment_id
                LEFT JOIN supplier_payment_reversals r ON r.payment_id = p.id
                WHERE a.invoice_id = i.id AND r.id IS NULL), 0)
            - COALESCE((SELECT SUM(r.total_minor)
                FROM purchase_returns r WHERE r.invoice_id = i.id), 0)
            - COALESCE((SELECT SUM(c.amount_minor)
                FROM supplier_opening_credit_allocations c
                WHERE c.invoice_id = i.id), 0)
          FROM credit_purchase_invoices i WHERE i.id = NEW.invoice_id
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_invoice_return_respects_opening_credit
      BEFORE INSERT ON purchase_returns
      WHEN EXISTS (SELECT 1 FROM supplier_opening_credit_allocations c
                   WHERE c.invoice_id = NEW.invoice_id)
      BEGIN
        SELECT RAISE(ABORT, 'Return plus opening credit exceeds invoice')
        WHERE NEW.total_minor > (
          SELECT i.total_minor
            - COALESCE((SELECT SUM(a.amount_minor)
                FROM payment_allocations a
                JOIN supplier_payments p ON p.id = a.payment_id
                LEFT JOIN supplier_payment_reversals r ON r.payment_id = p.id
                WHERE a.invoice_id = i.id AND r.id IS NULL), 0)
            - COALESCE((SELECT SUM(r.total_minor)
                FROM purchase_returns r WHERE r.invoice_id = i.id), 0)
            - COALESCE((SELECT SUM(c.amount_minor)
                FROM supplier_opening_credit_allocations c
                WHERE c.invoice_id = i.id), 0)
          FROM credit_purchase_invoices i WHERE i.id = NEW.invoice_id
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_opening_correction_respects_credit
      BEFORE INSERT ON supplier_opening_corrections
      BEGIN
        SELECT RAISE(ABORT, 'Opening correction must match the signed delta')
        WHERE NEW.resulting_signed_minor <> (
          SELECT o.amount_minor * (CASE WHEN o.balance_side = 'advance'
                    THEN -1 ELSE 1 END)
            + COALESCE((SELECT SUM(c.signed_delta_minor)
                FROM supplier_opening_corrections c
                WHERE c.opening_balance_id = o.id), 0)
            + NEW.signed_delta_minor
          FROM supplier_opening_balances o WHERE o.id = NEW.opening_balance_id
        );
        SELECT RAISE(ABORT, 'Correction would invalidate opening credit allocations')
        WHERE NEW.resulting_signed_minor > -(
          SELECT COALESCE(SUM(amount_minor), 0)
          FROM supplier_opening_credit_allocations
          WHERE opening_balance_id = NEW.opening_balance_id
        ) AND EXISTS (
          SELECT 1 FROM supplier_opening_credit_allocations
          WHERE opening_balance_id = NEW.opening_balance_id
        );
      END
    ''');
  }
}
