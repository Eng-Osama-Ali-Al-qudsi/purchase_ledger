import 'package:flutter/material.dart';

import '../localization/app_strings.dart';
import 'currency_settings.dart';

/// Currency editor whose controllers and async saves belong to its modal
/// widget lifecycle, not to the caller awaiting showDialog's result.
class CurrencyCodesDialog extends StatefulWidget {
  const CurrencyCodesDialog({
    super.key,
    required this.initialCodes,
    required this.onSave,
  });

  final Set<String> initialCodes;
  final Future<void> Function(List<String> codes) onSave;

  @override
  State<CurrencyCodesDialog> createState() => _CurrencyCodesDialogState();
}

class _CurrencyCodesDialogState extends State<CurrencyCodesDialog> {
  late final TextEditingController _codes = TextEditingController(
    text: (widget.initialCodes.toList()..sort()).join(', '),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _codes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    late final List<String> normalized;
    try {
      normalized = CurrencySettings.validateCodes(_codes.text);
    } on FormatException {
      setState(() => _error = tr(context,
        'استخدم رموزًا فريدة من ثلاثة أحرف مفصولة بفواصل.',
        'Use unique three-letter currency codes separated by commas.'));
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await widget.onSave(normalized);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = tr(context, 'فشل حفظ العملات. لم تُفقد بيانات الإدخال.',
            'Could not save currencies. Your entered codes are retained.');
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: Text(tr(context, 'العملات المتاحة', 'Available currencies')),
      content: SizedBox(
        width: 390,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr(context,
              'أدخل رموز العملات من ثلاثة أحرف مفصولة بفواصل، مثل YER, SAR, USD. لا تتأثر عملات المعاملات المالية القديمة.',
              'Enter unique three-letter currency codes separated by commas, for example YER, SAR, USD. Historical transaction currencies are preserved.')),
            const SizedBox(height: 12),
            TextField(
              controller: _codes,
              enabled: !_saving,
              textDirection: TextDirection.ltr,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: tr(context, 'رموز العملات', 'Currency codes'),
                hintText: 'YER, SAR, USD',
                border: const OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(
                  color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(tr(context, 'إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? tr(context, 'جارٍ الحفظ…', 'Saving…')
              : tr(context, 'حفظ', 'Save')),
        ),
      ],
    ),
  );
}
