import 'package:flutter_test/flutter_test.dart';
import 'package:purchase_ledger/features/purchases/domain/purchase_models.dart';
import 'package:purchase_ledger/features/suppliers/domain/supplier_accounting_models.dart';

void main() {
  test('Opening credit settles an invoice but is not a payment', () {
    const supplierInvoice = SupplierInvoiceBalance(
      id: 1, invoiceNumber: 'INV-1', invoiceDate: '2026-11-19',
      currency: 'YER', totalMinor: 50000, allocatedMinor: 20000,
      openingCreditMinor: 15000, returnedMinor: 5000,
      outstandingMinor: 25000, dueDate: null,
    );
    expect(supplierInvoice.paymentAllocatedMinor, 5000);
    expect(supplierInvoice.openingCreditMinor, 15000);
    expect(supplierInvoice.status, 'partial');

    const summary = InvoiceSummary(
      id: 1, supplierId: 7, invoiceNumber: 'INV-1',
      supplierName: 'مورد', invoiceDate: '2026-11-19', currency: 'YER',
      totalMinor: 50000, paidMinor: 5000, openingCreditMinor: 15000,
      returnedMinor: 5000, dueDate: null,
    );
    expect(summary.remainingMinor, 25000);
  });

  test('Unallocated supplier credit does not change invoice settlement', () {
    const invoice = InvoiceSummary(
      id: 2, supplierId: 7, invoiceNumber: 'INV-2',
      supplierName: 'مورد', invoiceDate: '2026-11-19', currency: 'YER',
      totalMinor: 20000, paidMinor: 0, returnedMinor: 0, dueDate: null,
    );
    expect(invoice.remainingMinor, 20000);
  });

  test('Full explicit credit allocation completes invoice', () {
    const invoice = SupplierInvoiceBalance(
      id: 3, invoiceNumber: 'INV-3', invoiceDate: '2026-11-19',
      currency: 'SAR', totalMinor: 30000, allocatedMinor: 30000,
      openingCreditMinor: 30000, returnedMinor: 0,
      outstandingMinor: 0, dueDate: null,
    );
    expect(invoice.status, 'paid');
    expect(invoice.paymentAllocatedMinor, 0);
  });
}
