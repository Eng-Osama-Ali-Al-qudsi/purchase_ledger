import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_text_shaper/pdf_text_shaper.dart';
import 'package:printing/printing.dart';

import '../../features/purchases/domain/daily_sheet_models.dart';
import '../../features/suppliers/domain/supplier_accounting_models.dart';

class ReportPdfService {
  ReportPdfService._();

  static Future<Uint8List> buildSupplierStatement({
    required SupplierStatement statement,
    required Map<String, Object?> businessProfile,
    String? branchName,
    String? buyerName,
    String? managerName,
  }) async {
    final fontData = await rootBundle.load('assets/fonts/NotoSansArabic.ttf');
    final font = ShapedFont.fromBytes(
      fontData.buffer.asUint8List(),
      name: 'Noto Sans Arabic',
    );
    final logoBytes = await _readLogo(businessProfile['logo_path'] as String?);
    try {
      final document = pw.Document(
        title: 'Supplier statement - ${statement.supplierName}',
        author: (businessProfile['shop_name'] as String?) ?? 'Purchase Ledger',
      );
      document.addPage(
        pw.MultiPage(
          // Seven Arabic columns require a wider printable area so labels
          // and figures remain legible rather than being clipped in portrait.
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.fromLTRB(23, 23, 23, 25),
          header: (context) => _documentHeader(
            font: font,
            shopName:
                (businessProfile['shop_name'] as String?) ?? 'دفتر المشتريات',
            shopNumber: businessProfile['shop_number'] as String?,
            phone: businessProfile['phone'] as String?,
            address: businessProfile['address'] as String?,
            reportTitle: 'كشف حساب مورد',
            reportSubtitle: statement.supplierName,
            logoBytes: logoBytes,
          ),
          footer: (context) => _footer(font, context),
          build: (context) {
            final rows = <pw.TableRow>[
              _tableRow(
                font,
                [
                  'الرصيد الجاري',
                  'دائن',
                  'مدين',
                  'تفاصيل الحركة',
                  'نوع الحركة',
                  'رقم المستند',
                  'التاريخ',
                ],
                header: true,
              ),
              _tableRow(
                font,
                [
                  _money(statement.openingBalanceMinor, statement.currency),
                  '',
                  '',
                  'الرصيد الافتتاحي للفترة',
                  'رصيد افتتاحي',
                  'OPENING',
                  _reportDate(statement.periodFrom ?? 'البداية'),
                ],
              ),
              ...statement.movements.map((movement) {
                final debit = movement.signedAmountMinor > 0
                    ? movement.signedAmountMinor
                    : 0;
                final credit = movement.signedAmountMinor < 0
                    ? -movement.signedAmountMinor
                    : 0;
                return _tableRow(
                  font,
                  [
                    _money(movement.runningBalanceMinor, statement.currency),
                    credit == 0 ? '' : _money(credit, statement.currency),
                    debit == 0 ? '' : _money(debit, statement.currency),
                    localizeSystemMovementDescription(movement.details),
                    _movementLabel(movement.movementType),
                    movement.documentNumber,
                    _reportDate(movement.entryDate),
                  ],
                );
              }),
            ];

            return [
              _supplierInfo(
                  font, statement, branchName, buyerName, managerName),
              pw.SizedBox(height: 8),
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.blueGrey300,
                  width: .45,
                ),
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.15),
                  1: pw.FlexColumnWidth(1.05),
                  2: pw.FlexColumnWidth(1.05),
                  3: pw.FlexColumnWidth(2.2),
                  4: pw.FlexColumnWidth(1.25),
                  5: pw.FlexColumnWidth(1.25),
                  6: pw.FlexColumnWidth(1.05),
                },
                children: rows,
              ),
              pw.SizedBox(height: 6),
              _summaryBlock(
                  font,
                  [
                    ('إجمالي المشتريات', statement.totalPurchasesMinor),
                    ('إجمالي المدفوعات', statement.totalPaymentsMinor),
                    ('إجمالي المرتجعات', statement.totalReturnsMinor),
                    ('صافي التسويات', statement.totalAdjustmentsMinor),
                    ('تصحيحات الرصيد الافتتاحي', statement.totalOpeningCorrectionsMinor),
                    ('الرصيد الختامي', statement.closingBalanceMinor),
                  ],
                  statement.currency,
                  closingBalanceMinor: statement.closingBalanceMinor),
            ];
          },
        ),
      );
      return await document.save();
    } finally {
      font.dispose();
    }
  }

  static Future<void> shareSupplierStatement({
    required SupplierStatement statement,
    required Map<String, Object?> businessProfile,
    String? branchName,
    String? buyerName,
    String? managerName,
  }) async {
    final bytes = await buildSupplierStatement(
      statement: statement,
      businessProfile: businessProfile,
      branchName: branchName,
      buyerName: buyerName,
      managerName: managerName,
    );
    await Printing.sharePdf(
      bytes: bytes,
      filename:
          'supplier_statement_${statement.supplierId}_${statement.currency}.pdf',
    );
  }

  static Future<void> printSupplierStatement({
    required SupplierStatement statement,
    required Map<String, Object?> businessProfile,
    String? branchName,
    String? buyerName,
    String? managerName,
  }) async {
    final bytes = await buildSupplierStatement(
      statement: statement,
      businessProfile: businessProfile,
      branchName: branchName,
      buyerName: buyerName,
      managerName: managerName,
    );
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  static Future<Uint8List> buildDailyHandoverReport(
    DailyHandoverReport report,
  ) async {
    final fontData = await rootBundle.load('assets/fonts/NotoSansArabic.ttf');
    final font = ShapedFont.fromBytes(
      fontData.buffer.asUint8List(),
      name: 'Noto Sans Arabic',
    );
    final logoBytes = await _readLogo(report.shopLogoPath);
    try {
      final document = pw.Document(
        title: 'Daily purchase handover - ${report.sheet.sheetNumber}',
        author: report.shopName,
      );
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.fromLTRB(22, 22, 22, 25),
          header: (context) => _documentHeader(
            font: font,
            shopName: report.shopName,
            shopNumber: report.shopNumber,
            phone: report.shopPhone,
            address: report.shopAddress,
            reportTitle: 'تقرير تسليم المشتريات اليومية',
            reportSubtitle:
                '${report.sheet.sheetNumber} - ${report.sheet.purchaseDate}',
            logoBytes: logoBytes,
          ),
          footer: (context) => _footer(font, context),
          build: (context) {
            final tableRows = <pw.TableRow>[
              _tableRow(
                font,
                [
                  'المدفوع',
                  'طريقة الدفع',
                  'المورد (للآجل)',
                  'الإجمالي',
                  'سعر الوحدة',
                  'الوحدة',
                  'الكمية',
                  'التصنيف',
                  'اسم المادة',
                  'رقم العملية',
                ],
                header: true,
              ),
              for (final operation in report.sheet.operations)
                for (var itemIndex = 0;
                    itemIndex < operation.items.length;
                    itemIndex++)
                  _tableRow(
                    font,
                    [
                      itemIndex == 0
                          ? _money(
                              operation.amountPaidMinor +
                                  operation.laterPaidMinor,
                              operation.currency,
                            )
                          : '',
                      itemIndex == 0 ? _dailyPaymentLabel(operation) : '',
                      operation.isSupplierAccount
                          ? (operation.supplierName ?? operation.sellerName ?? '')
                          : '',
                      _money(operation.items[itemIndex].lineTotalMinor,
                          operation.currency),
                      _money(operation.items[itemIndex].unitPriceMinor,
                          operation.currency),
                      operation.items[itemIndex].unitName,
                      _quantity(operation.items[itemIndex].quantityMilli),
                      operation.items[itemIndex].categoryName ?? '',
                      operation.items[itemIndex].itemName,
                      operation.operationNumber,
                    ],
                  ),
            ];

            return [
              _handoverMetadata(font, report),
              pw.SizedBox(height: 7),
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.blueGrey300,
                  width: .4,
                ),
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.1),
                  1: pw.FlexColumnWidth(1.0),
                  2: pw.FlexColumnWidth(1.3),
                  3: pw.FlexColumnWidth(1.0),
                  4: pw.FlexColumnWidth(1.0),
                  5: pw.FlexColumnWidth(.75),
                  6: pw.FlexColumnWidth(.65),
                  7: pw.FlexColumnWidth(.9),
                  8: pw.FlexColumnWidth(1.65),
                  9: pw.FlexColumnWidth(.9),
                },
                children: tableRows,
              ),
              pw.SizedBox(height: 6),
              ...report.totalsByCurrency.map(
                (total) => _summaryBlock(
                    font,
                    [
                      ('إجمالي المشتريات', total.totalMinor),
                      ('المدفوع عند الشراء', total.cashMinor),
                      ('إجمالي المدفوع حتى التسليم', total.paidMinor),
                      ('المشتريات الآجلة', total.creditMinor),
                      ('المستحقات اليومية المتبقية', total.outstandingMinor),
                      (
                        'المبالغ المسجلة بحساب المورد',
                        total.supplierAccountCreditMinor
                      ),
                    ],
                    total.currency),
              ),
              if (report.amendments.isNotEmpty) ...[
                pw.SizedBox(height: 12),
                _arabicText(font, 'الملاحق والتصحيحات', size: 13, bold: true),
                pw.SizedBox(height: 5),
                ...report.amendments.map((amendment) => pw.Container(
                      margin: const pw.EdgeInsets.only(bottom: 5),
                      padding: const pw.EdgeInsets.all(7),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(color: PdfColors.orange300),
                        borderRadius: pw.BorderRadius.circular(4),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          _arabicText(font,
                              '${amendment.amendmentNumber} - ${amendment.reason}',
                              bold: true),
                          _arabicText(font, amendment.details, size: 9),
                          if (amendment.currency != null &&
                              amendment.amountDeltaMinor != 0)
                            pw.Text(
                              _money(amendment.amountDeltaMinor,
                                  amendment.currency!),
                              textDirection: pw.TextDirection.ltr,
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                        ],
                      ),
                    )),
              ],
            ];
          },
        ),
      );
      return await document.save();
    } finally {
      font.dispose();
    }
  }

  static Future<void> shareDailyHandoverReport(
    DailyHandoverReport report,
  ) async {
    final bytes = await buildDailyHandoverReport(report);
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'daily_handover_${report.sheet.sheetNumber}.pdf',
    );
  }

  static Future<void> printDailyHandoverReport(
    DailyHandoverReport report,
  ) async {
    final bytes = await buildDailyHandoverReport(report);
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  static pw.Widget _documentHeader({
    required ShapedFont font,
    required String shopName,
    String? shopNumber,
    String? phone,
    String? address,
    required String reportTitle,
    required String reportSubtitle,
    Uint8List? logoBytes,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.teal700, width: 1.4),
        ),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          if (logoBytes != null)
            pw.Container(
              width: 48,
              height: 48,
              padding: const pw.EdgeInsets.all(2),
              child:
                  pw.Image(pw.MemoryImage(logoBytes), fit: pw.BoxFit.contain),
            ),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                _arabicText(font, shopName, size: 16.5, bold: true),
                if (shopNumber != null && shopNumber.isNotEmpty)
                  _arabicText(font, 'رقم المحل: $shopNumber', size: 8),
                if (address != null && address.isNotEmpty)
                  _arabicText(font, address, size: 8),
                if (phone != null && phone.isNotEmpty)
                  _arabicText(font, phone, size: 9),
              ],
            ),
          ),
          pw.SizedBox(width: 16),
          pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: pw.BoxDecoration(
              color: PdfColors.teal800,
              borderRadius: pw.BorderRadius.circular(5),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                _arabicText(font, reportTitle,
                    size: 16, bold: true, color: PdfColors.white),
                _arabicText(font, reportSubtitle,
                    size: 10.0, color: PdfColors.white),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // A semantic three-column grid: a label is always immediately adjacent to
  // its value, and the value can wrap within its own flexible column. The old
  // fixed 184pt cards used a 63pt label column, clipping longer Arabic labels.
  static pw.Widget _metadataGrid(
      ShapedFont font, List<(String, String, bool)> fields) {
    // Long descriptions get two wide columns instead of forcing a truncated
    // value into a narrow cell. Normal metadata retains three compact columns.
    final columnCount = fields.any((field) => field.$2.runes.length > 39)
        ? 2 : 3;
    final rows = <pw.TableRow>[];
    for (var index = 0; index < fields.length; index += columnCount) {
      rows.add(pw.TableRow(children: [
        for (var column = 0; column < columnCount; column++)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: index + column < fields.length
                ? _infoItem(
                    font,
                    fields[index + column].$1,
                    fields[index + column].$2,
                    ltr: fields[index + column].$3,
                  )
                : pw.SizedBox(),
          ),
      ]));
    }
    return pw.Container(
      padding: const pw.EdgeInsets.all(4),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        border: pw.Border.all(color: PdfColors.grey300, width: .5),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Table(
        columnWidths: {
          for (var column = 0; column < columnCount; column++)
            column: const pw.FlexColumnWidth(1),
        },
        children: rows,
      ),
    );
  }

  static pw.Widget _supplierInfo(
    ShapedFont font,
    SupplierStatement statement,
    String? branchName,
    String? buyerName,
    String? managerName,
  ) {
    return _metadataGrid(font, [
      ('المورد', statement.supplierName, false),
      if (statement.supplierPhone?.isNotEmpty == true)
        ('هاتف المورد', statement.supplierPhone!, true),
      if (statement.supplierAddress?.isNotEmpty == true)
        ('عنوان المورد', statement.supplierAddress!, false),
      ('العملة', statement.currency, true),
      ('تاريخ الإصدار', _reportDate(DateTime.now().toIso8601String()), true),
      ('من تاريخ', _reportDate(statement.periodFrom ?? 'البداية'), false),
      ('إلى تاريخ', _reportDate(statement.periodTo ?? 'حتى اليوم'), false),
      if (branchName?.isNotEmpty == true) ('الفرع', branchName!, false),
      if (managerName?.isNotEmpty == true) ('المدير', managerName!, false),
      if (buyerName?.isNotEmpty == true)
        ('مسؤول المشتريات', buyerName!, false),
    ]);
  }

  static pw.Widget _handoverMetadata(
    ShapedFont font,
    DailyHandoverReport report,
  ) {
    return _metadataGrid(font, [
      ('رقم الورقة', report.sheet.sheetNumber, true),
      ('التاريخ', _reportDate(report.sheet.purchaseDate), true),
      if (report.branchName?.isNotEmpty == true)
        ('الفرع', report.branchName!, false),
      if (report.branchCode?.isNotEmpty == true)
        ('رقم الفرع', report.branchCode!, true),
      if (report.managerName?.isNotEmpty == true)
        ('المدير', report.managerName!, false),
      if (report.buyerName?.isNotEmpty == true)
        ('مسؤول المشتريات', report.buyerName!, false),
      ('حالة الورقة', _sheetStatus(report.sheet.status), false),
    ]);
  }

  static pw.Widget _infoItem(
    ShapedFont font,
    String label,
    String value, {
    bool ltr = false,
  }) {
    // An LTR fallback can only use a Latin core font for ASCII text.
    final asciiValue = !RegExp(r'[^\x00-\x7F]').hasMatch(value);
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: ltr && asciiValue
              ? pw.Text(
                  value,
                  textDirection: pw.TextDirection.ltr,
                  style: const pw.TextStyle(fontSize: 10),
                )
              : _arabicText(font, value, size: 10.1),
        ),
        pw.SizedBox(width: 5),
        _arabicText(font, '$label:', size: 9.2,
            color: PdfColors.grey700),
      ],
    );
  }

  static String _reportDate(String value) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(value);
    if (match == null) return value;
    return '${match.group(3)}/${match.group(2)}/${match.group(1)}';
  }

  /// Translate only known SYSTEM-GENERATED descriptions on display. Never
  /// alter arbitrary supplier notes or persist the translated presentation.
  static String localizeSystemMovementDescription(String description) {
    final normalized = description.trim();
    const known = <String, String>{
      'Credit purchase invoice': 'فاتورة مشتريات آجلة',
      'Supplier payment': 'دفعة للمورد',
      'Purchase return': 'مرتجع مشتريات',
      'Daily supplier purchase': 'شراء يومي على حساب المورد',
      'Supplier adjustment': 'تسوية حساب المورد',
      'Supplier opening balance': 'رصيد افتتاحي للمورد',
      'Opening balance': 'رصيد افتتاحي',
      'Opening balance correction': 'تصحيح الرصيد الافتتاحي',
      'Daily purchase linked to supplier account': 'شراء يومي على حساب المورد',
      'Account adjustment': 'تسوية حساب المورد',
      'Reversal': 'عكس حركة',
    };
    const generatedPrefixes = <String, String>{
      'Opening balance correction: ': 'تصحيح الرصيد الافتتاحي: ',
      'Payment reversal: ': 'عكس دفعة: ',
    };
    for (final entry in generatedPrefixes.entries) {
      if (normalized.startsWith(entry.key)) {
        // Everything after the known system prefix is the user's own note.
        return '${entry.value}${normalized.substring(entry.key.length)}';
      }
    }
    for (final entry in known.entries) {
      if (normalized.toLowerCase() == entry.key.toLowerCase()) {
        return entry.value;
      }
      // A document identifier is appended by some older versions.
      final prefix = '${entry.key} ';
      if (normalized.toLowerCase().startsWith(prefix.toLowerCase())) {
        final suffix = normalized.substring(prefix.length);
        if (RegExp(r'^(?:#?\d+|(?:INV|PAY|SP|DPO)-[A-Za-z0-9-]+)$', caseSensitive: false)
            .hasMatch(suffix)) {
          return '${entry.value} $suffix';
        }
      }
    }
    return description;
  }

  /// This must be a *direct* spanning Table child of MultiPage. Wrapping the
  /// table in Container makes a whole multi-row financial summary indivisible,
  /// pushing it to the next page despite room for most of its rows.
  static pw.Widget _summaryBlock(
    ShapedFont font,
    List<(String, int)> values,
    String currency, {
    int? closingBalanceMinor,
  }) {
    final rows = <pw.TableRow>[];
    for (var offset = 0; offset < values.length; offset += 3) {
      rows.add(pw.TableRow(children: [
        for (var column = 0; column < 3; column++)
          pw.Container(
            color: PdfColors.teal50,
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: column + offset < values.length
                ? pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      _arabicText(font, values[column + offset].$1,
                          size: 9.6, color: PdfColors.grey700),
                      pw.Text(
                        _money(values[column + offset].$2, currency),
                        textDirection: pw.TextDirection.ltr,
                        style: pw.TextStyle(
                          fontSize: 11.2,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.teal900,
                        ),
                      ),
                    ],
                  )
                : pw.SizedBox(),
          ),
      ]));
    }
    if (closingBalanceMinor != null) {
      final label = closingBalanceMinor > 0
          ? 'المبلغ الختامي مستحق للمورد على المحل'
          : closingBalanceMinor < 0
              ? 'يوجد رصيد مقدم للمحل لدى المورد'
              : 'الحساب متوازن ولا يوجد رصيد مستحق';
      rows.add(pw.TableRow(children: [
        pw.Padding(
          padding: const pw.EdgeInsets.all(6),
          child: pw.Text(_money(closingBalanceMinor.abs(), currency),
            textDirection: pw.TextDirection.ltr,
            style: pw.TextStyle(fontSize: 12,
                fontWeight: pw.FontWeight.bold,
                color: closingBalanceMinor < 0
                    ? PdfColors.green800 : PdfColors.red800)),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.all(6),
          child: _arabicText(font, label, size: 10, bold: true),
        ),
        pw.SizedBox(),
      ]));
    }
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.teal200, width: .45),
      columnWidths: const {
        0: pw.FlexColumnWidth(1),
        1: pw.FlexColumnWidth(1),
        2: pw.FlexColumnWidth(1),
      },
      children: rows,
    );
  }

  static pw.TableRow _tableRow(
    ShapedFont font,
    List<String> values, {
    bool header = false,
  }) {
    return pw.TableRow(
      repeat: header,
      decoration:
          header ? const pw.BoxDecoration(color: PdfColors.blueGrey800) : null,
      children: values.map((value) {
        final isNumeric =
            RegExp(r'^[0-9,.\- ]+(?: [A-Z]{3})?$').hasMatch(value) ||
                RegExp(r'^[A-Z0-9\-]+$').hasMatch(value);
        return pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.8),
          alignment: pw.Alignment.centerRight,
          child: isNumeric
              ? pw.Text(
                  value,
                  textDirection: pw.TextDirection.ltr,
                  style: pw.TextStyle(
                    fontSize: header ? 10.1 : 9.4,
                    fontWeight:
                        header ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: header ? PdfColors.white : PdfColors.black,
                  ),
                )
              : _arabicText(
                  font,
                  value,
                  size: header ? 10.1 : 9.4,
                  bold: header,
                  color: header ? PdfColors.white : PdfColors.black,
                ),
        );
      }).toList(),
    );
  }

  static pw.Widget _arabicText(
    ShapedFont font,
    String value, {
    double size = 9.8,
    bool bold = false,
    PdfColor color = PdfColors.black,
  }) {
    return pw.Align(
      alignment: pw.Alignment.centerRight,
      child: ShapedText(
        value,
        style: ShapedTextStyle(
          font: font,
          fontSize: size,
          color: color,
          preserveUnicodeText: true,
        ),
      ),
    );
  }

  static pw.Widget _footer(ShapedFont font, pw.Context context) {
    return pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          top: pw.BorderSide(color: PdfColors.grey300, width: .5),
        ),
      ),
      child: _arabicText(
        font,
        'دفتر المشتريات | صفحة ${context.pageNumber} من ${context.pagesCount}',
        size: 8,
        color: PdfColors.grey700,
      ),
    );
  }

  static Future<Uint8List?> _readLogo(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static String _money(int minor, String currency) {
    final negative = minor < 0;
    final value = minor.abs();
    final whole = (value ~/ 100).toString();
    final grouped = whole.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
    final fraction = (value % 100).toString().padLeft(2, '0');
    return '${negative ? '-' : ''}$grouped.$fraction $currency';
  }

  static String _quantity(int milli) {
    final whole = milli ~/ 1000;
    final fraction = milli % 1000;
    if (fraction == 0) return '$whole';
    return '$whole.${fraction.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '')}';
  }

  static String _dailyPaymentLabel(DailyPurchaseOperation operation) {
    final method = switch (operation.paymentMethod) {
      'cash' => 'نقداً',
      'bank_transfer' => 'تحويل بنكي',
      'wallet' => 'محفظة إلكترونية',
      'cheque' => 'شيك',
      'other' => 'أخرى',
      _ => 'غير محدد',
    };
    if (operation.isSupplierAccount) {
      return operation.amountPaidMinor > 0
          ? 'حساب المورد - دفعة عند الشراء: $method'
          : 'حساب المورد';
    }
    if (operation.amountPaidMinor <= 0) return 'آجل';
    if (operation.amountPaidMinor < operation.totalMinor) {
      return 'مدفوع جزئياً - $method';
    }
    return method;
  }

  static String _movementLabel(String type) {
    switch (type) {
      case 'opening_balance':
        return 'رصيد افتتاحي';
      case 'opening_balance_correction':
        return 'تصحيح الرصيد الافتتاحي';
      case 'credit_invoice':
        return 'مشتريات آجلة';
      case 'payment':
        return 'دفعة للمورد';
      case 'purchase_return':
        return 'مرتجع مشتريات';
      case 'daily_purchase':
        return 'شراء يومي على حساب المورد';
      case 'adjustment':
        return 'تسوية حساب';
      case 'reversal':
        return 'عكس حركة';
      default:
        return type;
    }
  }

  static String _sheetStatus(String status) {
    switch (status) {
      case 'DRAFT':
        return 'مسودة';
      case 'READY_FOR_HANDOVER':
        return 'جاهزة للتسليم';
      case 'HANDED_OVER':
        return 'تم التسليم';
      case 'CLOSED':
        return 'مغلقة';
      default:
        return status;
    }
  }
}
