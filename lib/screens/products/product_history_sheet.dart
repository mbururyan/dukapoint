import 'package:flutter/material.dart';

import '../../models/product.dart';
import '../../models/sale.dart';
import '../../models/stock_move.dart';
import '../../services/catalog_service.dart';
import '../../services/sales_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/counting.dart';
import '../../utils/format.dart';

/// The History popup on the Stock tab: how fast one product sells, then
/// every change to its stock, newest first. Anyone can open it: it shows
/// no money except buying prices on deliveries, which cashiers already
/// type in themselves.
Future<void> showProductHistory(BuildContext context, Product product) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.92,
      builder: (_, scroll) => _HistoryBody(product: product, scroll: scroll),
    ),
  );
}

class _HistoryBody extends StatefulWidget {
  const _HistoryBody({required this.product, required this.scroll});

  final Product product;
  final ScrollController scroll;

  @override
  State<_HistoryBody> createState() => _HistoryBodyState();
}

class _HistoryBodyState extends State<_HistoryBody> {
  Product get p => widget.product;

  // Made once each. Sales: 30 days back, for the "sold" figures. Moves:
  // this product only.
  late final Stream<List<Sale>> _sales = SalesService.instance.salesFrom(SalesService.dayKey(_daysAgo(29)));
  late final Stream<List<StockMove>> _moves = CatalogService.instance.movesFor(p.code);

  static DateTime _daysAgo(int n) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day - n);
  }

  /// Units of this product in paid sales from [from] on.
  double _soldSince(List<Sale> sales, DateTime from) {
    final key = SalesService.dayKey(from);
    var n = 0.0;
    for (final s in sales) {
      if (s.status != 'paid' || s.dayKey.compareTo(key) < 0) continue;
      for (final i in s.items) {
        if (i.productId == p.code) n += i.qty;
      }
    }
    return n;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<StockMove>>(
      stream: _moves,
      builder: (context, movesSnap) {
        final moves = movesSnap.data ?? const <StockMove>[];
        final lastDelivery = moves.where((m) => m.isReceived).firstOrNull;

        return ListView(
          controller: widget.scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text('${p.name}: history', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            Text(
              [if (p.source != null) p.source!, '${p.stockText} now'].join(' · '),
              style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 12),
            StreamBuilder<List<Sale>>(
              stream: _sales,
              builder: (context, salesSnap) {
                final sales = salesSnap.data;
                String sold(int days) => sales == null ? '…' : qty(_soldSince(sales, _daysAgo(days - 1)));
                return Row(
                  children: [
                    _Stat(label: 'Sold 7 days', value: sold(7)),
                    const SizedBox(width: 8),
                    _Stat(label: 'Sold 30 days', value: sold(30)),
                    const SizedBox(width: 8),
                    _Stat(label: 'Last delivery', value: lastDelivery == null ? 'None' : _shortDate(lastDelivery.at)),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            if (movesSnap.hasError)
              Text('Could not load the history.\n${movesSnap.error}', style: const TextStyle(color: AppColors.danger))
            else if (!movesSnap.hasData)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if (moves.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No deliveries or fixes yet.', style: TextStyle(color: AppColors.inkSoft)),
              )
            else
              for (final m in moves) _MoveRow(move: m, product: p),
            const SizedBox(height: 10),
            const Text(
              'Sales aren\'t listed one by one here; they\'re in the History tab.',
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
            ),
          ],
        );
      },
    );
  }

  static String _shortDate(DateTime t) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${t.day} ${m[t.month - 1]}';
  }
}

class _MoveRow extends StatelessWidget {
  const _MoveRow({required this.move, required this.product});

  final StockMove move;
  final Product product;

  @override
  Widget build(BuildContext context) {
    final m = move;
    final (icon, fg, bg, title) = switch (m.type) {
      'received' => (Icons.local_shipping_outlined, const Color(0xFF15803D), AppColors.successBg,
          m.supplier == null ? 'Received' : 'Received from ${m.supplier}'),
      'void' => (Icons.undo, AppColors.primary, AppColors.surfaceMuted, 'Back from a cancelled sale'),
      'created' => (Icons.add_box_outlined, AppColors.inkSoft, const Color(0xFFF3F4F6), 'Product added'),
      _ => (Icons.edit_outlined, const Color(0xFFB45309), AppColors.warningBg, 'Count fixed'),
    };
    final details = [
      if (m.byName.isNotEmpty) m.byName,
      dayTime(m.at),
      if (m.unitCost != null) '${ksh(m.unitCost!)} each',
      if (m.receiptNo != null) m.receiptNo!,
      if ((m.note ?? '').isNotEmpty) '"${m.note}"',
    ].join(' · ');
    final up = m.qty >= 0;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEF0F3)))),
      child: Row(
        children: [
          CircleAvatar(radius: 17, backgroundColor: bg, child: Icon(icon, size: 18, color: fg)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                Text(details, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // "+12" in green, "−2" in amber; the unit under it for kg items.
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                signedQty(m.qty),
                style: AppTheme.mono(size: 16, weight: FontWeight.w700, color: up ? const Color(0xFF15803D) : const Color(0xFFB45309)),
              ),
              Text(
                product.isKg ? 'kg' : plural(product.countedAs),
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(color: AppColors.surfaceMuted, borderRadius: BorderRadius.circular(10)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            Text(value, style: AppTheme.mono(size: 17)),
          ],
        ),
      ),
    );
  }
}