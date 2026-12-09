import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/product.dart';
import '../../models/sale.dart';
import '../../services/catalog_service.dart';
import '../../services/sales_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/counting.dart';
import '../../utils/format.dart';
import '../../widgets/owner_pin_sheet.dart';
import '../scan/scan_screen.dart';
import 'product_form_screen.dart';
import 'product_history_sheet.dart';
import 'quick_edit_sheet.dart';
import 'receive_stock_sheet.dart';

/// The Stock tab (was Products). A sortable table, or a list, of every
/// product. Tap one to open it in place: Add stock, Edit, History.
///
/// Everyone can look up prices and stock here. Adding stock, editing and
/// new products need product access (the owner, or a cashier trusted with
/// it); anyone else is asked for the owner PIN, as before.
class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

/// Every way to sort. [label] is the menu wording, [short] what the sort
/// button shows, so the reason for the order is always on screen.
/// Name Z–A and Most stock aren't in the menu: they're what a second tap
/// on the Product or Stock column gives.
enum _Sort {
  newest('Recently added', 'Recently added', 'Newest products first'),
  recentlySold('Recently sold', 'Recently sold', 'Last sold at the top'),
  bestSellers('Best sellers', 'Best sellers', 'In the most sales'),
  nameAZ('Name A–Z', 'Name A–Z', null),
  nameZA('Name Z–A', 'Name Z–A', null, inMenu: false),
  priceHigh('Price: high to low', 'Price ↓', null),
  priceLow('Price: low to high', 'Price ↑', null),
  stockLow('Lowest stock first', 'Lowest stock', null),
  stockHigh('Most stock first', 'Most stock', null, inMenu: false);

  const _Sort(this.label, this.short, this.hint, {this.inMenu = true});
  final String label;
  final String short;
  final String? hint;
  final bool inMenu;
}

enum _Only { out, low }

enum _View { table, list }

/// Out = nothing left. Running low = some left, at or below its warning
/// level. The same rules as the Inventory page and the drawer, so the
/// counts agree everywhere.
bool _isOut(Product p) => p.active && p.stock <= 0;
bool _isRunningLow(Product p) => p.active && p.stock > 0 && p.stock <= p.lowStockAt;

const _redBg = Color(0xFFFEE4E2);
const _amberInk = Color(0xFFB45309);

class _ProductsScreenState extends State<ProductsScreen> {
  static const _sortKey = 'productSort';
  static const _viewKey = 'productView';

  final _search = TextEditingController();
  _Only? _only; // null = everything
  _Sort _sort = _Sort.newest;
  _View _view = _View.table;

  /// The product whose row is open, by barcode (survives list refreshes).
  String? _openCode;

  /// "New product" while at the top of the list, just "+" once scrolling,
  /// so the button covers less of the rows.
  bool _fabWide = true;

  /// Last 30 days of sales, only while sorting by Recently sold. Made when
  /// that sort is picked and dropped when it isn't, so the tab costs no
  /// extra reads the rest of the time.
  Stream<List<Sale>>? _recent;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Per phone, not per shop: the owner may like the table on their phone
  /// while the till phone shows the list.
  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final savedSort = prefs.getString(_sortKey);
    // Names saved by the old Products screen, so nobody's choice resets.
    const old = {'name': 'nameAZ', 'priceUp': 'priceLow', 'priceDown': 'priceHigh', 'lowStock': 'stockLow'};
    final sortName = old[savedSort] ?? savedSort;
    final sort = _Sort.values.where((s) => s.name == sortName).firstOrNull;
    final view = _View.values.where((v) => v.name == prefs.getString(_viewKey)).firstOrNull;
    if (!mounted) return;
    setState(() {
      if (sort != null) _sort = sort;
      if (view != null) _view = view;
      _syncRecent();
    });
  }

  void _syncRecent() {
    if (_sort == _Sort.recentlySold) {
      _recent ??= SalesService.instance.salesFrom(SalesService.dayKey(_daysAgo(29)));
    } else {
      _recent = null;
    }
  }

  static DateTime _daysAgo(int n) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day - n);
  }

  Future<void> _setSort(_Sort s) async {
    setState(() {
      _sort = s;
      _syncRecent();
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sortKey, s.name);
  }

  Future<void> _setView(_View v) async {
    setState(() => _view = v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_viewKey, v.name);
  }

  /// A column header tap: first tap sorts the useful way round (highest
  /// price, lowest stock), the next flips it.
  void _tapColumn(String column) {
    _setSort(switch (column) {
      'name' => _sort == _Sort.nameAZ ? _Sort.nameZA : _Sort.nameAZ,
      'price' => _sort == _Sort.priceHigh ? _Sort.priceLow : _Sort.priceHigh,
      _ => _sort == _Sort.stockLow ? _Sort.stockHigh : _Sort.stockLow,
    });
  }

  void _say(String? message) {
    if (message != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  // ---------------------------------------------------------------------
  // Actions (same access rules as before)
  // ---------------------------------------------------------------------

  Future<void> _newProduct({String? code}) async {
    final ok = await requireProductAccess(context, reason: 'to add a product');
    if (!ok || !mounted) return;
    _say(await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ProductFormScreen(initialCode: code)),
    ));
  }

  Future<void> _addStock(Product p) async {
    final ok = await requireProductAccess(context, reason: 'to add stock to ${p.name}');
    if (!ok || !mounted) return;
    _say(await showReceiveStock(context, p));
  }

  Future<void> _edit(Product p) async {
    final ok = await requireProductAccess(context, reason: 'to edit ${p.name}');
    if (!ok || !mounted) return;
    _say(await showQuickEdit(context, p));
  }

  /// Price check: scan an item to jump to it, opened. If it isn't saved
  /// yet, offer to add it with the barcode filled in.
  Future<void> _scanToFind() async {
    final code = await scanBarcode(context);
    if (code == null || !mounted) return;
    if (CatalogService.instance.byCode(code) != null) {
      setState(() {
        _only = null;
        _search.text = code;
        _openCode = code;
      });
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('No product with barcode $code'),
        action: SnackBarAction(label: 'Add it', onPressed: () => _newProduct(code: code)),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Filtering and sorting
  // ---------------------------------------------------------------------

  /// Latest paid sale time per product, from the last 30 days.
  static Map<String, DateTime> _lastSold(List<Sale> sales) {
    final out = <String, DateTime>{};
    for (final s in sales) {
      if (s.status != 'paid') continue;
      for (final i in s.items) {
        final seen = out[i.productId];
        if (seen == null || s.at.isAfter(seen)) out[i.productId] = s.at;
      }
    }
    return out;
  }

  List<Product> _filter(List<Product> all, Map<String, DateTime> lastSold) {
    final q = _search.text.trim().toLowerCase();
    final list = all.where((p) {
      if (_only == _Only.out && !_isOut(p)) return false;
      if (_only == _Only.low && !_isRunningLow(p)) return false;
      if (q.isEmpty) return true;
      // Brand too, so typing "FCL" lists every FCL product.
      return p.name.toLowerCase().contains(q) ||
          p.code.toLowerCase().contains(q) ||
          (p.source?.toLowerCase().contains(q) ?? false);
    }).toList();

    // A product added offline has no server date yet: count it as newest.
    final now = DateTime.now();
    final never = DateTime(2000);
    int byName(Product a, Product b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
    list.sort((a, b) {
      // Hidden products always sink to the bottom, whatever the sort.
      if (a.active != b.active) return a.active ? -1 : 1;
      final r = switch (_sort) {
        _Sort.newest => (b.createdAt ?? now).compareTo(a.createdAt ?? now),
        _Sort.recentlySold => (lastSold[b.code] ?? never).compareTo(lastSold[a.code] ?? never),
        _Sort.bestSellers => b.soldCount.compareTo(a.soldCount),
        _Sort.nameAZ => 0,
        _Sort.nameZA => -byName(a, b),
        _Sort.priceHigh => b.price.compareTo(a.price),
        _Sort.priceLow => a.price.compareTo(b.price),
        _Sort.stockLow => a.stock.compareTo(b.stock),
        _Sort.stockHigh => b.stock.compareTo(a.stock),
      };
      // Ties fall back to A–Z, so the order never jumps between refreshes.
      return r != 0 ? r : byName(a, b);
    });
    return list;
  }

  /// The plum note under a name when the sort has no column of its own.
  /// Recently added deliberately has none: the date is in History.
  String? _hint(Product p, Map<String, DateTime> lastSold) {
    switch (_sort) {
      case _Sort.recentlySold:
        final t = lastSold[p.code];
        return t == null ? null : 'sold ${_when(t)}';
      case _Sort.bestSellers:
        return p.soldCount == 0 ? null : 'in ${p.soldCount} ${p.soldCount == 1 ? 'sale' : 'sales'}';
      default:
        return null;
    }
  }

  static String _when(DateTime t) {
    final now = DateTime.now();
    final day = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final hm = '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
    if (day == today) return '$hm today';
    if (day == DateTime(now.year, now.month, now.day - 1)) return 'yesterday';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${t.day} ${m[t.month - 1]}';
  }

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogService.instance;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'newProduct',
        onPressed: _newProduct,
        isExtended: _fabWide,
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New product'),
      ),
      body: ListenableBuilder(
        listenable: catalog,
        builder: (context, _) {
          if (_recent == null) return _body(catalog, const {});
          return StreamBuilder<List<Sale>>(
            stream: _recent,
            builder: (context, snap) => _body(catalog, snap.hasData ? _lastSold(snap.data!) : const {}),
          );
        },
      ),
    );
  }

  Widget _body(CatalogService catalog, Map<String, DateTime> lastSold) {
    final shown = _filter(catalog.products, lastSold);
    final outCount = catalog.products.where(_isOut).length;
    final lowCount = catalog.products.where(_isRunningLow).length;

    return Column(
      children: [
        // ---- Search + list / table switch ----
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search or scan',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? IconButton(tooltip: 'Scan to find', icon: const Icon(Icons.qr_code_scanner), onPressed: _scanToFind)
                        : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close), onPressed: () => setState(_search.clear)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _ViewSwitch(view: _view, onChanged: _setView),
            ],
          ),
        ),

        // ---- Filters + sort ----
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              FilterChip(
                label: Text('Out ($outCount)'),
                selected: _only == _Only.out,
                onSelected: (v) => setState(() => _only = v ? _Only.out : null),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                selectedColor: _redBg,
                labelStyle: TextStyle(color: outCount > 0 ? AppColors.danger : AppColors.inkSoft, fontWeight: FontWeight.w600),
                side: BorderSide(color: outCount > 0 ? const Color(0xFFFCA5A5) : AppColors.border),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text('Low ($lowCount)'),
                selected: _only == _Only.low,
                onSelected: (v) => setState(() => _only = v ? _Only.low : null),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                selectedColor: AppColors.warningBg,
              ),
              const SizedBox(width: 8),
              // Flexible: on a narrow phone a long sort name ("Recently
              // added") shortens with … instead of overflowing the row.
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _SortButton(sort: _sort, onPick: _setSort),
                ),
              ),
            ],
          ),
        ),

        if (_view == _View.table) _TableHeader(sort: _sort, onTap: _tapColumn),
        const Divider(height: 1),

        // ---- Rows ----
        Expanded(
          child: !catalog.loaded
              ? const Center(child: CircularProgressIndicator())
              : shown.isEmpty
                  ? _Empty(hasAny: catalog.products.isNotEmpty)
                  : NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        final wide = n.metrics.pixels < 40;
                        if (wide != _fabWide) setState(() => _fabWide = wide);
                        return false;
                      },
                      child: ListView.separated(
                        // Room under the last row so the + never covers it.
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: shown.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final p = shown[i];
                          if (p.code == _openCode) {
                            return _OpenProduct(
                              product: p,
                              onClose: () => setState(() => _openCode = null),
                              onAddStock: () => _addStock(p),
                              onEdit: () => _edit(p),
                              onHistory: () => showProductHistory(context, p),
                            );
                          }
                          void open() => setState(() => _openCode = p.code);
                          return _view == _View.table
                              ? _TableRow(product: p, hint: _hint(p, lastSold), onTap: open)
                              : _ListRow(product: p, hint: _hint(p, lastSold), onTap: open);
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------------------
// Pieces
// -------------------------------------------------------------------------

/// ≡ / ▦ beside the search box.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.view, required this.onChanged});

  final _View view;
  final ValueChanged<_View> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(_View v, IconData icon, String tip) {
      final on = v == view;
      return Tooltip(
        message: tip,
        child: InkWell(
          onTap: () => onChanged(v),
          child: Container(
            width: 44,
            height: 48,
            color: on ? AppColors.primaryTint : null,
            child: Icon(icon, size: 22, color: on ? AppColors.primary : AppColors.inkSoft),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.borderStrong, width: 1.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            seg(_View.list, Icons.view_list_outlined, 'List'),
            seg(_View.table, Icons.table_chart_outlined, 'Table'),
          ],
        ),
      ),
    );
  }
}

class _SortButton extends StatelessWidget {
  const _SortButton({required this.sort, required this.onPick});

  final _Sort sort;
  final ValueChanged<_Sort> onPick;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_Sort>(
      tooltip: 'Sort products',
      onSelected: onPick,
      itemBuilder: (_) => [
        for (final s in _Sort.values.where((s) => s.inMenu))
          PopupMenuItem(
            value: s,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.label),
                      if (s.hint != null) Text(s.hint!, style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                if (s == sort) const Icon(Icons.check, size: 18, color: AppColors.primary),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.primary, width: 1.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.sort, size: 18, color: AppColors.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                sort.short,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 20, color: AppColors.primary),
          ],
        ),
      ),
    );
  }
}

// Column widths, shared by the header and the rows so they line up.
const _priceW = 78.0;
const _stockW = 66.0;

/// PRODUCT · PRICE · STOCK. The active column is plum with an arrow; the
/// others show a faint ⇅ so it's clear they can be tapped.
class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.sort, required this.onTap});

  final _Sort sort;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    (bool, bool) state(String col) => switch (col) {
          'name' => (sort == _Sort.nameAZ || sort == _Sort.nameZA, sort == _Sort.nameAZ),
          'price' => (sort == _Sort.priceHigh || sort == _Sort.priceLow, sort == _Sort.priceLow),
          _ => (sort == _Sort.stockLow || sort == _Sort.stockHigh, sort == _Sort.stockLow),
        };

    Widget cell(String col, String label, {double? width}) {
      final (on, up) = state(col);
      final colour = on ? AppColors.primary : AppColors.inkSoft;
      final child = InkWell(
        onTap: () => onTap(col),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: width == null ? MainAxisAlignment.start : MainAxisAlignment.end,
            children: [
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: colour)),
              const SizedBox(width: 2),
              Icon(
                on ? (up ? Icons.arrow_upward : Icons.arrow_downward) : Icons.unfold_more,
                size: 14,
                color: on ? AppColors.primary : const Color(0xFFC4C8CF),
              ),
            ],
          ),
        ),
      );
      return width == null
          ? Expanded(child: Align(alignment: Alignment.centerLeft, child: child))
          : SizedBox(width: width, child: Align(alignment: Alignment.centerRight, child: child));
    }

    return Container(
      color: const Color(0xFFFAFAFB),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          cell('name', 'PRODUCT'),
          cell('price', 'PRICE', width: _priceW),
          cell('stock', 'STOCK', width: _stockW),
        ],
      ),
    );
  }
}

/// The brand, plus the sort note in plum when there is one.
class _SubLine extends StatelessWidget {
  const _SubLine({required this.product, this.hint, this.size = 12});

  final Product product;
  final String? hint;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = product;
    return Text.rich(
      TextSpan(
        children: [
          if (p.source != null) TextSpan(text: p.source),
          if (p.source != null && hint != null) const TextSpan(text: ' · '),
          if (hint != null) TextSpan(text: hint, style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
          if (!p.active) TextSpan(text: p.source != null || hint != null ? ' · Hidden' : 'Hidden'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: size, color: AppColors.inkSoft),
    );
  }
}

/// Wireframe T3: name with the brand under it | price | stock with its unit
/// under it. Red OUT, amber when low.
class _TableRow extends StatelessWidget {
  const _TableRow({required this.product, required this.hint, required this.onTap});

  final Product product;
  final String? hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final out = _isOut(p);
    final low = _isRunningLow(p);
    final colour = out ? AppColors.danger : (low ? _amberInk : AppColors.ink);

    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: p.active ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    _SubLine(product: p, hint: hint),
                  ],
                ),
              ),
              SizedBox(
                width: _priceW,
                child: Text(
                  p.isKg ? '${kes(p.price)}/kg' : kes(p.price),
                  textAlign: TextAlign.right,
                  style: AppTheme.mono(size: 14, weight: FontWeight.w500),
                ),
              ),
              SizedBox(
                width: _stockW,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(out ? 'OUT' : qty(p.stock), style: AppTheme.mono(size: 15, weight: FontWeight.w700, color: colour)),
                    Text(p.isKg ? 'kg' : plural(p.countedAs), style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wireframe L1: name and brand | price over a stock tag.
class _ListRow extends StatelessWidget {
  const _ListRow({required this.product, required this.hint, required this.onTap});

  final Product product;
  final String? hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = product;
    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: p.active ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    _SubLine(product: p, hint: hint, size: 13),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(p.isKg ? '${ksh(p.price)} /kg' : ksh(p.price), style: AppTheme.mono(size: 16)),
                  const SizedBox(height: 4),
                  _StockTag(product: p),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockTag extends StatelessWidget {
  const _StockTag({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final p = product;
    if (!p.active) return const _Tag(text: 'Hidden', fg: AppColors.inkSoft, bg: AppColors.surfaceMuted);
    // Red and worded for out, amber with a count for low: "Out of stock"
    // must not look like just another low item.
    if (_isOut(p)) return const _Tag(text: 'Out of stock', fg: AppColors.danger, bg: _redBg);
    if (p.isLow) return _Tag(text: '${p.stockText} left', fg: AppColors.warning, bg: AppColors.warningBg);
    return Text('${p.stockText} in stock', style: const TextStyle(fontSize: 12, color: AppColors.inkSoft));
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.fg, required this.bg});

  final String text;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}

/// A tapped product, opened in place: barcode, stock, warning level, and
/// the three buttons. Tap the top part to close it again. Looks the same
/// in both views.
class _OpenProduct extends StatelessWidget {
  const _OpenProduct({
    required this.product,
    required this.onClose,
    required this.onAddStock,
    required this.onEdit,
    required this.onHistory,
  });

  final Product product;
  final VoidCallback onClose;
  final VoidCallback onAddStock;
  final VoidCallback onEdit;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final p = product;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.primary, width: 1.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onClose,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(p.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                      Text(p.isKg ? '${ksh(p.price)} /kg' : ksh(p.price), style: AppTheme.mono(size: 16)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        if (p.source != null) TextSpan(text: '${p.source} · '),
                        TextSpan(text: p.code, style: AppTheme.mono(size: 12.5, weight: FontWeight.w400, color: AppColors.inkSoft)),
                        TextSpan(text: ' · ${p.stockText} · warns at ${qty(p.lowStockAt)}'),
                        if (!p.active) const TextSpan(text: ' · Hidden'),
                      ],
                    ),
                    style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(
              children: [
                // Hidden products can't be restocked until they're on sale
                // again, so a delivery isn't booked to a dead item.
                _Action(icon: Icons.local_shipping_outlined, label: 'Add stock', colour: const Color(0xFF15803D), onTap: p.active ? onAddStock : null),
                const SizedBox(width: 6),
                _Action(icon: Icons.edit_outlined, label: 'Edit', colour: _amberInk, onTap: onEdit),
                const SizedBox(width: 6),
                _Action(icon: Icons.history, label: 'History', colour: AppColors.primary, onTap: onHistory),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.colour, required this.onTap});

  final IconData icon;
  final String label;
  final Color colour;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: OutlinedButton.icon(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: colour,
          side: const BorderSide(color: AppColors.border, width: 1.5),
          padding: const EdgeInsets.symmetric(vertical: 10),
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        icon: Icon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.hasAny});

  final bool hasAny;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          hasAny ? 'No products match.' : 'No products yet.\nTap "New product" to add the first one.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, height: 1.5, color: AppColors.inkSoft),
        ),
      ),
    );
  }
}