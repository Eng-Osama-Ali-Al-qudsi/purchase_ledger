import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/localization/app_strings.dart';

/// Shared searchable picker. Results are limited in SQLite instead of loading
/// the whole product catalog into each purchase-line widget.
class ProductCatalogPicker extends ConsumerWidget {
  const ProductCatalogPicker({
    super.key,
    required this.controller,
    required this.onSelected,
    required this.onManualChanged,
    this.enabled = true,
  });

  final TextEditingController controller;
  final ValueChanged<Map<String, Object?>> onSelected;
  final VoidCallback onManualChanged;
  final bool enabled;

  Future<void> _openPicker(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(businessDirectoryRepositoryProvider);
    var search = '';
    var future = repo.searchActiveProducts();
    Timer? searchTimer;
    final selected = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: StatefulBuilder(
          builder: (sheetContext, setModalState) => SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * .65,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: tr(sheetContext, 'ابحث في الأصناف المسجلة',
                          'Search saved products'),
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (value) {
                      search = value;
                      searchTimer?.cancel();
                      searchTimer = Timer(const Duration(milliseconds: 220), () {
                        if (sheetContext.mounted) {
                          setModalState(() => future =
                              repo.searchActiveProducts(query: search));
                        }
                      });
                    },
                  ),
                ),
                Expanded(
                  child: FutureBuilder<List<Map<String, Object?>>>(
                    future: future,
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) {
                        return snapshot.hasError
                            ? Center(child: Text('${snapshot.error}'))
                            : const Center(child: CircularProgressIndicator());
                      }
                      final products = snapshot.data!;
                      if (products.isEmpty) return Center(child: Text(
                          tr(context, 'لا توجد أصناف مطابقة، يمكنك الكتابة يدويًا.',
                              'No matching products. You may enter one manually.')));
                      return ListView.builder(
                        itemCount: products.length,
                        itemBuilder: (context, index) {
                          final product = products[index];
                          final category = product['category_name'] as String?;
                          final unit = product['default_unit'] as String?;
                          return ListTile(
                            title: Text(product['name'] as String),
                            subtitle: category == null && unit == null
                                ? null : Text([
                                    if (category != null) category,
                                    if (unit != null) unit,
                                  ].join(' • ')),
                            onTap: () => Navigator.pop(sheetContext, product),
                          );
                        },
                      );
                    },
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(tr(sheetContext, 'كتابة الصنف يدويًا',
                      'Type product manually')),
                  onTap: () => Navigator.pop(sheetContext,
                      const <String, Object?>{'manual': true}),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    searchTimer?.cancel();
    if (!context.mounted) return;
    if (selected?['manual'] == true) {
      controller.clear();
      onManualChanged();
    } else if (selected != null) {
      onSelected(selected);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextFormField(
        controller: controller,
        enabled: enabled,
        decoration: InputDecoration(
          labelText: tr(context, 'اسم الصنف *', 'Product name *'),
          suffixIcon: IconButton(
            icon: const Icon(Icons.manage_search_outlined),
            tooltip: tr(context, 'اختيار صنف مسجل', 'Choose saved product'),
            onPressed: enabled ? () => _openPicker(context, ref) : null,
          ),
        ),
        onChanged: (_) => onManualChanged(),
        validator: (value) => value == null || value.trim().isEmpty
            ? tr(context, 'اسم الصنف مطلوب', 'Product name is required') : null,
      );
}
