import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:purchase_ledger/core/reports/report_pdf_service.dart';
import 'package:purchase_ledger/features/purchases/domain/daily_sheet_models.dart';
import 'package:purchase_ledger/features/suppliers/domain/supplier_accounting_models.dart';

// Run on a Flutter installation. Set WRITE_PDF_SAMPLES=true to retain actual
// app-generated PDFs under qa/pdf_samples for visual/print inspection.
int _pageCount(Uint8List bytes) {
  final source = latin1.decode(bytes, allowInvalid: true);
  return RegExp(r'/Type\s*/Page\b').allMatches(source).length;
}

Future<void> _saveIfRequested(String name, Uint8List bytes) async {
  if (Platform.environment['WRITE_PDF_SAMPLES'] != 'true') return;
  final folder = Directory('qa/pdf_samples');
  await folder.create(recursive: true);
  await File('${folder.path}/$name').writeAsBytes(bytes);
}

SupplierStatement _supplier(int count, {bool longMetadata = false}) {
  var balance = 0;
  final movements = <SupplierStatementMovement>[];
  for (var i = 0; i < count; i++) {
    balance += 10000;
    movements.add(SupplierStatementMovement(
      id: i + 1,
      entryDate: '2026-11-${(i % 28 + 1).toString().padLeft(2, '0')}',
      documentNumber: 'INV-${i + 1}',
      movementType: 'credit_invoice',
      details: i % 3 == 0
          ? 'مشتريات مواد غذائية للفرع الرئيسي - وصف طويل للصنف'
          : 'فاتورة مشتريات آجلة',
      signedAmountMinor: 10000,
      runningBalanceMinor: balance,
    ));
  }
  return SupplierStatement(
    supplierId: 1,
    supplierName: longMetadata
        ? 'شركة الوادي المتكاملة لتجارة المواد الغذائية والمستلزمات الطبية بالجملة والتجزئة'
        : 'شركة الاختبار للمشتريات والتوريدات التجارية',
    supplierPhone: '777123456',
    supplierAddress: longMetadata
        ? 'شارع الزبيري - مقابل المجمع التجاري الدولي - صنعاء، الجمهورية اليمنية'
        : 'صنعاء، الجمهورية اليمنية',
    currency: 'YER', periodFrom: '2026-11-01', periodTo: '2026-11-30',
    openingBalanceMinor: 0, movements: movements,
    closingBalanceMinor: balance,
    totalPurchasesMinor: balance, totalPaymentsMinor: 0,
    totalReturnsMinor: 0, totalAdjustmentsMinor: 0,
  );
}

DailyHandoverReport _daily(int count, {bool longMetadata = false}) {
  final operations = <DailyPurchaseOperation>[];
  for (var i = 0; i < count; i++) {
    operations.add(DailyPurchaseOperation(
      id: i + 1, operationNumber: 'DPO-${i + 1}',
      supplierId: null, supplierName: null,
      accountingMode: 'cash', outstandingId: null,
      sellerName: 'بقالة السوق المركزي', currency: 'YER',
      paymentMethod: 'cash', subtotalMinor: 12500,
      discountMinor: 0, taxMinor: 0, totalMinor: 12500,
      amountPaidMinor: 12500, laterPaidMinor: 0,
      outstandingMinor: 0, supplierAccountCreditMinor: 0,
      dueDate: null, status: 'posted', notes: null,
      items: [DailyPurchaseItem(
        id: i + 1, productId: null, categoryId: null,
        categoryName: 'مواد غذائية',
        itemName: i % 2 == 0
            ? 'صنف تجريبي طويل الاسم لاختبار التفاف أسماء الأصناف'
            : 'سكر أبيض',
        quantityMilli: 1000, unitName: 'كيس', unitPriceMinor: 12500,
        discountMinor: 0, taxMinor: 0, lineTotalMinor: 12500,
        sellerName: null, notes: null,
      )],
    ));
  }
  return DailyHandoverReport(
    sheet: DailySheetDetail(
      id: 1, sheetNumber: 'DPS-20261119-001', purchaseDate: '2026-11-19',
      branchId: null, branchName: 'الفرع الرئيسي',
      employeeId: null, employeeName: 'مسؤول المشتريات',
      notes: null, status: 'HANDED_OVER', handedOverAt: '2026-11-19',
      closedAt: null, headerSnapshotJson: null, totalsSnapshotJson: null,
      operationsSnapshotJson: null, operations: operations,
      hasOperationHistory: true, amendmentCount: 0,
    ),
    shopName: 'محل الاختبار للتجارة', shopLogoPath: null,
    shopNumber: '01', shopAddress: 'صنعاء', shopPhone: null,
    managerName: longMetadata
        ? 'مدير إدارة المشتريات والمخازن والتوزيع' : 'المدير',
    buyerName: longMetadata
        ? 'مسؤول المشتريات اليومية في الفرع المركزي' : 'المشتريات',
    branchName: 'الفرع الرئيسي', branchCode: 'MAIN',
    totalsByCurrency: [DailySheetCurrencyTotal(
      currency: 'YER', totalMinor: 12500 * count,
      cashMinor: 12500 * count, creditMinor: 0,
      paidMinor: 12500 * count, outstandingMinor: 0,
      supplierAccountCreditMinor: 0,
    )],
    amendments: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final count in [1, 3, 10, 70]) {
    test('Supplier statement: $count movements on A4 landscape', () async {
      final pdf = await ReportPdfService.buildSupplierStatement(
        statement: _supplier(count),
        businessProfile: const <String, Object?>{
          'shop_name': 'محل الاختبار للتجارة',
        },
      );
      final pages = _pageCount(pdf);
      expect(pages, greaterThan(0));
      if (count <= 3) expect(pages, 1);
      if (count == 70) expect(pages, greaterThan(1));
      await _saveIfRequested('supplier_${count}_movements.pdf', pdf);
    });

    test('Daily handover: $count items on A4 landscape', () async {
      final pdf = await ReportPdfService.buildDailyHandoverReport(_daily(count));
      final pages = _pageCount(pdf);
      expect(pages, greaterThan(0));
      if (count <= 3) expect(pages, 1);
      if (count == 70) expect(pages, greaterThan(1));
      await _saveIfRequested('daily_${count}_items.pdf', pdf);
    });
  }

  test('Supplier statement: long RTL metadata and large amounts', () async {
    final pdf = await ReportPdfService.buildSupplierStatement(
      statement: _supplier(3, longMetadata: true),
      businessProfile: const <String, Object?>{
        'shop_name': 'المحل التجاري الرئيسي لصناعة وتوريد المواد الغذائية',
        'phone': '777777777',
        'address': 'صنعاء - صنعاء القديمة',
      },
      branchName: 'فرع مبيعات الأدوية بالجملة',
      buyerName: 'الموظف المسؤول عن مشتريات الفرع',
      managerName: 'المدير العام للمؤسسة',
    );
    expect(_pageCount(pdf), 1);
    await _saveIfRequested('supplier_long_metadata.pdf', pdf);
  });

  test('Daily handover: long RTL metadata', () async {
    final pdf = await ReportPdfService.buildDailyHandoverReport(
        _daily(3, longMetadata: true));
    expect(_pageCount(pdf), 1);
    await _saveIfRequested('daily_long_metadata.pdf', pdf);
  });

}
