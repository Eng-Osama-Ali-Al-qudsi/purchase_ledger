import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/utils/money.dart';
import '../domain/supplier.dart';

/// An opening is a historical starting position, not a new purchase invoice.
/// Corrections are posted as independent signed adjustments with a reason.
class SupplierOpeningBalanceDialog extends ConsumerStatefulWidget {
  const SupplierOpeningBalanceDialog({super.key, required this.supplier});

  final Supplier supplier;

  @override
  ConsumerState<SupplierOpeningBalanceDialog> createState() =>
      _SupplierOpeningBalanceDialogState();
}

class _SupplierOpeningBalanceDialogState
    extends ConsumerState<SupplierOpeningBalanceDialog> {
  final _amount = TextEditingController();
  final _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final _notes = TextEditingController();
  late String _currency;
  String _side = 'due';
  bool _saving = false;
  String? _error;
  late Future<Map<String, Object?>?> _openingFuture;
  late Future<List<String>> _currenciesFuture;

  @override
  void initState() {
    super.initState();
    _currency = widget.supplier.defaultCurrency;
    _currenciesFuture = ref.read(supplierAccountingRepositoryProvider)
        .getAvailableCurrencies(widget.supplier.id);
    _reload();
  }

  void _reload() {
    _openingFuture = ref
        .read(supplierAccountingRepositoryProvider)
        .getOpeningBalance(widget.supplier.id, _currency);
  }

  @override
  void dispose() {
    _amount.dispose();
    _date.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_date.text) ?? DateTime.now(),
      firstDate: DateTime(1980),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    _date.text = '${selected.year.toString().padLeft(4, '0')}-'
        '${selected.month.toString().padLeft(2, '0')}-'
        '${selected.day.toString().padLeft(2, '0')}';
  }

  Future<void> _save(bool correction) async {
    if (_saving) return;
    try {
      final amount = Money.parseMinor(_amount.text);
      if (amount < 0 || (!correction && amount == 0)) {
        throw ArgumentError(tr(context, 'أدخل مبلغاً صحيحاً أكبر من صفر.',
            'Enter a valid amount greater than zero.'));
      }
      if (correction && _notes.text.trim().isEmpty) {
        throw ArgumentError(tr(context, 'سبب التصحيح مطلوب.',
            'A correction reason is required.'));
      }
      final signed = _side == 'due' ? amount : -amount;
      setState(() { _saving = true; _error = null; });
      final repository = ref.read(supplierAccountingRepositoryProvider);
      if (correction) {
        await repository.correctOpeningBalance(
          supplierId: widget.supplier.id, currency: _currency,
          newSignedAmountMinor: signed,
          correctionDate: _date.text, reason: _notes.text,
        );
      } else {
        await repository.createOpeningBalance(
          supplierId: widget.supplier.id, currency: _currency,
          signedAmountMinor: signed, entryDate: _date.text,
          notes: _notes.text,
        );
      }
      ref.invalidate(supplierDashboardProvider(widget.supplier.id));
      ref.invalidate(supplierPaymentsProvider(widget.supplier.id));
      ref.invalidate(suppliersProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _allocateExistingCredit(int availableMinor) async {
    final repo = ref.read(supplierAccountingRepositoryProvider);
    final invoices = (await repo.getInvoices(widget.supplier.id))
        .where((invoice) => invoice.currency == _currency &&
            invoice.outstandingMinor > 0)
        .toList(growable: false);
    if (!mounted) return;
    if (invoices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(
        context, 'لا توجد فواتير غير مسددة بهذه العملة.',
        'No outstanding invoices in this currency.'))));
      return;
    }
    final amount = TextEditingController();
    int? selectedInvoiceId;
    String? errorText;
    var submitting = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          scrollable: true,
          title: Text(tr(dialogContext, 'تخصيص رصيد المحل لفاتورة',
              'Allocate opening credit to invoice')),
          content: SizedBox(
            width: MediaQuery.sizeOf(dialogContext).width > 540
                ? 430 : MediaQuery.sizeOf(dialogContext).width * .76,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${tr(dialogContext, 'الرصيد المتاح', 'Available credit')}: '
                    '${Money.format(availableMinor, _currency)}'),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: selectedInvoiceId,
                  decoration: InputDecoration(labelText: tr(dialogContext,
                      'الفاتورة غير المسددة', 'Outstanding invoice')),
                  items: [for (final invoice in invoices)
                    DropdownMenuItem(
                      value: invoice.id,
                      child: Text('#${invoice.invoiceNumber} — '
                          '${Money.format(invoice.outstandingMinor, invoice.currency)}',
                          overflow: TextOverflow.ellipsis),
                    )],
                  onChanged: submitting ? null : (id) =>
                      refresh(() => selectedInvoiceId = id),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr(dialogContext,
                      'المبلغ المراد تخصيصه', 'Amount to allocate')),
                ),
                if (errorText != null) Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(errorText!,
                      style: const TextStyle(color: Colors.red)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(dialogContext),
              child: Text(tr(dialogContext, 'إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: submitting ? null : () async {
                if (submitting) return;
                try {
                  final value = Money.parseMinor(amount.text);
                  final selected = invoices.where((i) =>
                      i.id == selectedInvoiceId).toList();
                  if (selected.length != 1 || value <= 0 ||
                      value > availableMinor ||
                      value > selected.single.outstandingMinor) {
                    throw StateError(tr(dialogContext,
                        'اختر فاتورة ومبلغًا لا يتجاوز المتاح والمستحق.',
                        'Select an invoice and an amount within both limits.'));
                  }
                  refresh(() { submitting = true; errorText = null; });
                  await repo.allocateOpeningCredit(
                    supplierId: widget.supplier.id,
                    currency: _currency,
                    invoiceId: selected.single.id,
                    amountMinor: value,
                  );
                  if (!mounted) return;
                  ref.invalidate(supplierInvoicesProvider(widget.supplier.id));
                  ref.invalidate(supplierDashboardProvider(widget.supplier.id));
                  ref.invalidate(creditInvoicesProvider);
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (mounted) setState(_reload);
                } catch (error) {
                  if (dialogContext.mounted) {
                    refresh(() { errorText = '$error'; submitting = false; });
                  }
                }
              },
              child: Text(tr(dialogContext, 'تخصيص الرصيد', 'Allocate credit')),
            ),
          ],
        ),
      ),
    );
    amount.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr(context, 'الرصيد الافتتاحي للمورد',
          'Supplier opening balance')),
      content: SizedBox(
        width: MediaQuery.sizeOf(context).width > 540
            ? 460 : MediaQuery.sizeOf(context).width * .83,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.supplier.name,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              FutureBuilder<List<String>>(
                future: _currenciesFuture,
                builder: (context, snapshot) {
                  if (snapshot.hasError) return Text('${snapshot.error}');
                  final currencies = snapshot.data ?? [_currency];
                  return DropdownButtonFormField<String>(
                    key: ValueKey('opening-currency-$_currency'),
                    initialValue: _currency,
                    decoration: InputDecoration(labelText: tr(context,
                        'العملة', 'Currency')),
                    items: [for (final code in currencies.toSet())
                      DropdownMenuItem(value: code, child: Text(code))],
                    onChanged: _saving || !snapshot.hasData ? null : (value) {
                      if (value == null) return;
                      setState(() { _currency = value; _reload();
                        _amount.clear(); _error = null; });
                    },
                  );
                },
              ),
              const SizedBox(height: 9),
              FutureBuilder<Map<String, Object?>?>(
                future: _openingFuture,
                builder: (context, snapshot) {
                  if (!snapshot.hasData && snapshot.connectionState != ConnectionState.done) {
                    return const LinearProgressIndicator();
                  }
                  if (snapshot.hasError) return Text('${snapshot.error}');
                  final opening = snapshot.data;
                  if (opening == null) {
                    return Text(tr(context,
                      'لم يُسجل رصيد افتتاحي لهذه العملة. لا يُقبل تسجيل رصيد افتتاحي بعد بدء الحركات المالية لنفس العملة، تجنباً للازدواج.',
                      'No opening balance exists. Opening is blocked after financial transactions in this currency to prevent double counting.'));
                  }
                  final current = opening['current_signed_minor'] as int;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr(context, 'الرصيد الافتتاحي الأصلي محفوظ ولا يمكن تعديله.',
                          'The original opening record remains immutable.')),
                      const SizedBox(height: 5),
                      Text('${tr(context, 'الرصيد الافتتاحي بعد التصحيحات', 'Opening after corrections')}: '
                          '${Money.format(current.abs(), _currency)}'
                          ' • ${current >= 0 ? tr(context, 'مستحق للمورد', 'Due to supplier') : tr(context, 'لصالح المحل', 'Credit for shop')}'),
                      const SizedBox(height: 5),
                      Text(tr(context,
                        'أي تعديل سيُسجل كقيد تصحيح مستقل مع الاحتفاظ بالمبلغ السابق.',
                        'Changes create a separate audited correction movement.')),
                      if (current < 0) ...[
                        const SizedBox(height: 7),
                        Text('${tr(context, 'الرصيد المتاح لتسوية فواتير',
                            'Credit available for invoices')}: '
                            '${Money.format(opening['remaining_credit_minor'] as int, _currency)}'),
                        if ((opening['remaining_credit_minor'] as int) > 0)
                          OutlinedButton.icon(
                            onPressed: _saving ? null : () =>
                                _allocateExistingCredit(opening['remaining_credit_minor'] as int),
                            icon: const Icon(Icons.account_balance_wallet_outlined),
                            label: Text(tr(context, 'تخصيص رصيد المحل لفاتورة',
                                'Allocate credit to invoice')),
                          ),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _side,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr(context, 'اتجاه الرصيد', 'Balance direction')),
                items: [
                  DropdownMenuItem(value: 'due', child: Text(tr(context, 'مستحق للمورد', 'Due to supplier'))),
                  DropdownMenuItem(value: 'advance', child: Text(tr(context, 'رصيد لصالح المحل', 'Credit for the shop'))),
                ],
                onChanged: _saving ? null : (value) => setState(() => _side = value ?? 'due'),
              ),
              const SizedBox(height: 9),
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr(context, 'قيمة الرصيد', 'Balance amount')),
              ),
              const SizedBox(height: 9),
              TextFormField(
                controller: _date, readOnly: true,
                onTap: _saving ? null : _pickDate,
                decoration: InputDecoration(
                  labelText: tr(context, 'تاريخ الرصيد / التصحيح', 'Opening / correction date'),
                  suffixIcon: const Icon(Icons.calendar_month_outlined),
                ),
              ),
              const SizedBox(height: 9),
              TextFormField(
                controller: _notes, maxLines: 2,
                decoration: InputDecoration(labelText: tr(context,
                    'البيان (إلزامي عند التصحيح)', 'Notes (required for corrections)')),
              ),
              if (_error != null) Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
              const SizedBox(height: 12),
              FutureBuilder<Map<String, Object?>?>(
                future: _openingFuture,
                builder: (context, snapshot) => FilledButton(
                  onPressed: _saving || snapshot.connectionState != ConnectionState.done || snapshot.hasError
                      ? null : () => _save(snapshot.data != null),
                  child: Text(snapshot.data == null
                      ? tr(context, 'تسجيل الرصيد الافتتاحي', 'Save opening balance')
                      : tr(context, 'تسجيل تصحيح موثق', 'Record audited correction')),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tr(context, 'إلغاء', 'Cancel'))),
      ],
    );
  }
}
