import 'package:flutter_test/flutter_test.dart';
import 'package:purchase_ledger/core/reports/report_pdf_service.dart';

void main() {
  test('known system-generated supplier movements are presented in Arabic', () {
    expect(ReportPdfService.localizeSystemMovementDescription('Supplier payment'),
        'دفعة للمورد');
    expect(ReportPdfService.localizeSystemMovementDescription(
        'Credit purchase invoice INV-75'), 'فاتورة مشتريات آجلة INV-75');
    expect(ReportPdfService.localizeSystemMovementDescription(
        'Supplier opening balance'), 'رصيد افتتاحي للمورد');
    expect(ReportPdfService.localizeSystemMovementDescription(
        'Daily purchase linked to supplier account'), 'شراء يومي على حساب المورد');
    expect(ReportPdfService.localizeSystemMovementDescription(
        'Payment reversal: customer returned receipt'),
        'عكس دفعة: customer returned receipt');
  });

  test('user descriptions remain exactly as entered', () {
    for (final note in [
      'دفعة من فرع صنعاء',
      'Credit purchase invoice for our custom annual agreement',
      'The seller gave a discount',
      'Supplier payment personal note',
    ]) {
      expect(ReportPdfService.localizeSystemMovementDescription(note), note);
    }
  });
}
