import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/product.dart';
import '../../services/catalog_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/counting.dart';
import '../../utils/format.dart';
import 'product_form_screen.dart';

/// What the sheet returns when "Name, barcode, brand..." is tapped: close
/// the sheet, then open the full form from the screen underneath.
const _openFullForm = '\u0000full';

/// The Edit popup on the Stock tab: the everyday changes (prices, stock
/// count, warning level, on sale or not) in a sheet. Everything else is in
/// the full product form, one tap away.
///
/// Returns a short message for a snackbar, or null if nothing changed.
/// The caller checks product access before opening it.
Future<String?> showQuickEdit(BuildContext context, Product product) async {
  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true, // rises above the keyboard
    showDragHandle: true,
    builder: (_) => _QuickEditSheet(product: product),
  );
  if (result != _openFullForm || !context.mounted) return result;
  return Navigator.of(context).push<String>(
    MaterialPageRoute(builder: (_) => ProductFormScreen(product: product)),
  );
}

class _QuickEditSheet extends StatefulWidget {
  const _QuickEditSheet({required this.product});

  final Product product;

  @override
  State<_QuickEditSheet> createState() => _QuickEditSheetState();
}

class _QuickEditSheetState extends State<_QuickEditSheet> {
  final _form = GlobalKey<FormState>();
  late final _price = TextEditingController(text: '${p.price}');
  late final _buy = TextEditingController(text: p.buyPrice?.toString() ?? '');
  late final _stock = TextEditingController(text: qty(p.stock));
  late final _warn = TextEditingController(text: qty(p.lowStockAt));
  late bool _active = p.active;

  Product get p => widget.product;

  @override
  void dispose() {
    _price.dispose();
    _buy.dispose();
    _stock.dispose();
    _warn.dispose();
    super.dispose();
  }

  /// Pieces are whole numbers; kg items may be 2.5.
  String? _checkCount(String? v) {
    final n = double.tryParse(v?.trim() ?? '');
    if (n == null || n < 0) return 'A number';
    if (!p.isKg && n != n.roundToDouble()) return 'Whole numbers';
    return null;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final buyText = _buy.text.trim();
    // update() logs any stock change as a "fix" in Stock history, exactly
    // as the full form does. Not awaited: works offline.
    CatalogService.instance.update(
      before: p,
      name: p.name,
      price: int.parse(_price.text.trim()),
      buyPrice: buyText.isEmpty ? null : int.parse(buyText),
      stock: double.parse(_stock.text.trim()),
      lowStockAt: double.parse(_warn.text.trim()),
      unit: p.unit,
      active: _active,
      countedAs: p.countedAs,
      source: p.source,
    );
    Navigator.pop(context, '${p.name} saved');
  }

  @override
  Widget build(BuildContext context) {
    final word = p.isKg ? 'kg' : plural(p.countedAs);
    final money = [FilteringTextInputFormatter.digitsOnly];
    final count = [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))];

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Edit ${p.name}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                Text(
                  [if (p.source != null) p.source!, p.code].join(' · '),
                  style: AppTheme.mono(size: 13, weight: FontWeight.w400, color: AppColors.inkSoft),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _price,
                        keyboardType: TextInputType.number,
                        inputFormatters: money,
                        style: AppTheme.mono(size: 17, weight: FontWeight.w500),
                        decoration: InputDecoration(labelText: p.isKg ? 'Price per kg' : 'Selling price', prefixText: 'Ksh '),
                        validator: (v) => (int.tryParse(v?.trim() ?? '') ?? 0) > 0 ? null : 'Needed',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _buy,
                        keyboardType: TextInputType.number,
                        inputFormatters: money,
                        style: AppTheme.mono(size: 17, weight: FontWeight.w500),
                        decoration: const InputDecoration(labelText: 'Buying price', prefixText: 'Ksh ', helperText: 'Optional'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _stock,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: count,
                        style: AppTheme.mono(size: 17, weight: FontWeight.w500),
                        decoration: InputDecoration(
                          labelText: 'Stock on hand',
                          suffixText: word,
                          helperText: 'A change is logged as a fix',
                        ),
                        validator: _checkCount,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _warn,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: count,
                        style: AppTheme.mono(size: 17, weight: FontWeight.w500),
                        decoration: InputDecoration(labelText: 'Warn when at', suffixText: word),
                        validator: _checkCount,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                  title: const Text('Available for sale', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Off hides it from selling. Past sales keep it.'),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context, _openFullForm),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    child: const Text('Name, barcode, brand, unit, delete ›'),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton(onPressed: _save, child: const Text('Save changes')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}