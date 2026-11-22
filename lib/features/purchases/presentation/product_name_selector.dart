import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/localization/app_strings.dart';

/// Lets users reuse directory items without forcing them to register each purchase.
/// Historical invoice descriptions remain independent of later catalogue edits.
class ProductNameSelector extends ConsumerWidget {
  const ProductNameSelector({super.key, required this.controller,
      required this.onSelected});

  final TextEditingController controller;
  final void Function(int? id, int? categoryId) onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(purchaseProductsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: controller,
          decoration: InputDecoration(labelText: tr(context, 'اسم الصنف *', 'Item name *')),
          validator: (value) => value == null || value.trim().isEmpty
              ? tr(context, 'اسم الصنف مطلوب', 'Item name is required') : null,
          onChanged: (_) => onSelected(null, null),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.search),
            label: Text(tr(context, 'اختيار من الأصناف المسجلة', 'Choose saved item')),
            onPressed: products.hasValue ? () async {
              final selected = await showSearch<Map<String, Object?>?>(
                context: context,
                delegate: _ProductSearch(products.requireValue),
              );
              if (selected != null) {
                controller.text = selected['name'] as String;
                onSelected(selected['id'] as int?, selected['category_id'] as int?);
              }
            } : null,
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined),
            label: Text(tr(context, 'حفظ الاسم في دليل الأصناف', 'Save item to catalogue')),
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) return;
              final existing = products.valueOrNull ?? const <Map<String, Object?>>[];
              if (existing.any((p) => (p['name'] as String? ?? '').trim().toLowerCase() == name.toLowerCase())) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
                  tr(context, 'الصنف موجود بالفعل في الدليل', 'This item already exists'))));
                return;
              }
              try {
                final id = await ref.read(businessDirectoryRepositoryProvider).createProduct(name: name);
                ref.invalidate(purchaseProductsProvider);
                if (context.mounted) {
                  onSelected(id, null);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
                    tr(context, 'تم حفظ الصنف في الدليل', 'Item saved to catalogue'))));
                }
              } catch (_) {
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
                  tr(context, 'تعذر حفظ الصنف', 'Could not save item'))));
              }
            },
          ),
        ),
      ],
    );
  }
}

class _ProductSearch extends SearchDelegate<Map<String, Object?>?> {
  _ProductSearch(this.products);
  final List<Map<String, Object?>> products;
  @override
  List<Widget> buildActions(BuildContext context) => [
    IconButton(onPressed: () => query = '', icon: const Icon(Icons.clear)),
  ];
  @override
  Widget? buildLeading(BuildContext context) => IconButton(
    onPressed: () => close(context, null), icon: const Icon(Icons.arrow_back));
  @override
  Widget buildResults(BuildContext context) => buildSuggestions(context);
  @override
  Widget buildSuggestions(BuildContext context) {
    final q = query.trim().toLowerCase();
    final matches = products.where((p) =>
      (p['name'] as String? ?? '').toLowerCase().contains(q)).take(80);
    return ListView(children: [
      for (final p in matches) ListTile(
        title: Text(p['name'] as String? ?? ''),
        subtitle: p['category_name'] == null ? null : Text(p['category_name'].toString()),
        onTap: () => close(context, p),
      ),
    ]);
  }
}
