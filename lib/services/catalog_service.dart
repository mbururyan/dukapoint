import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/product.dart';
import '../models/stock_move.dart';
import 'session_service.dart';

/// The shop's whole product list, kept in memory and live-synced, plus the
/// writes that change products and stock.
///
/// Why in memory: a scan at the till must find the product instantly,
/// online or offline. Looking it up in a Map is instant; asking Firestore
/// per scan is not, and fails offline for anything not cached.
/// A duka has hundreds of products, not millions, so this is cheap.
class CatalogService extends ChangeNotifier {
  CatalogService._();
  static final instance = CatalogService._();

  final _db = FirebaseFirestore.instance;

  String? _shopId;
  StreamSubscription? _sub;
  Map<String, Product> _byCode = {};
  List<Product> products = []; // sorted: active first, then by name
  bool loaded = false;

  DocumentReference<Map<String, dynamic>> get _shopRef => _db.collection('shops').doc(_shopId);
  CollectionReference<Map<String, dynamic>> get _ref => _shopRef.collection('products');
  CollectionReference<Map<String, dynamic>> get _moves => _shopRef.collection('stockMoves');

  void start(String shopId) {
    if (_shopId == shopId && _sub != null) return;
    stop();
    _shopId = shopId;
    _sub = _ref.snapshots().listen((q) {
      final list = q.docs.map(Product.fromDoc).toList();
      list.sort((a, b) {
        if (a.active != b.active) return a.active ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      products = list;
      _byCode = {for (final p in list) p.code: p};
      loaded = true;
      notifyListeners();
    });
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _shopId = null;
    _byCode = {};
    products = [];
    loaded = false;
    notifyListeners();
  }

  Product? byCode(String code) => _byCode[code.trim()];

  /// Every brand already used on a product in this shop, A–Z, once each
  /// ignoring case. Feeds the Source field's suggestions, so there's no
  /// separate brand list for the owner to keep up to date.
  List<String> get knownSources {
    final seen = <String, String>{}; // lower case -> first spelling seen
    for (final p in products) {
      final s = p.source;
      if (s != null) seen.putIfAbsent(s.toLowerCase(), () => s);
    }
    final list = seen.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Tidies a typed source before saving: trims, single spaces, and reuses
  /// the existing spelling if the same brand is already in the shop, so
  /// "fcl" becomes "FCL" and reports don't split one brand in two.
  /// Returns null for blank (loose items have no source).
  String? canonicalSource(String? raw) {
    final t = (raw ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return null;
    for (final s in knownSources) {
      if (s.toLowerCase() == t.toLowerCase()) return s;
    }
    return t;
  }

  int get lowCount => products.where((p) => p.isLow).length;

  // ---------------------------------------------------------------------
  // Writes. None are awaited by screens: offline they only finish when
  // the server confirms. The listener above updates the list instantly.
  // Batches are used where two documents must change together: Firestore
  // queues a batch offline and applies all of it or none of it.
  // ---------------------------------------------------------------------

  Future<void> create({
    required String code,
    required String name,
    required int price,
    required int? buyPrice,
    required double stock,
    required double lowStockAt,
    required String unit,
    String countedAs = 'item',
    String? source,
  }) {
    final actor = SessionService.instance.actor;
    final batch = _db.batch();
    batch.set(_ref.doc(code), {
      'name': name,
      'nameLower': name.toLowerCase(),
      'price': price,
      'buyPrice': buyPrice,
      'stock': stock,
      'lowStockAt': lowStockAt,
      'unit': unit,
      'countedAs': countedAs,
      'source': canonicalSource(source),
      'active': true,
      'soldCount': 0,
      'createdBy': actor,
      'updatedBy': actor,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });

    // Log the new product with its opening stock, so the owner's Stock
    // history shows where every unit on the shelf came from: opening
    // stock, deliveries, and corrections. Logged even when the opening
    // stock is 0, as a record that the product was added and by whom.
    batch.set(_moves.doc(), _move(
      productId: code,
      productName: name,
      unit: unit,
      qty: stock,
      type: 'created',
      actor: actor,
      unitCost: buyPrice,
    ));
    return batch.commit();
  }

  /// Edits everything except the code (it's the document ID).
  /// Stock here is SET to what was typed: it's a deliberate correction
  /// (a count found 2 bags short), so the difference is logged as one.
  Future<void> update({
    required Product before,
    required String name,
    required int price,
    required int? buyPrice,
    required double stock,
    required double lowStockAt,
    required String unit,
    required bool active,
    String countedAs = 'item',
    String? source,
  }) {
    final actor = SessionService.instance.actor;
    final batch = _db.batch();
    batch.update(_ref.doc(before.code), {
      'name': name,
      'nameLower': name.toLowerCase(),
      'price': price,
      'buyPrice': buyPrice,
      'stock': stock,
      'lowStockAt': lowStockAt,
      'unit': unit,
      'countedAs': countedAs,
      'source': canonicalSource(source),
      'active': active,
      // Now that trusted cashiers can change prices, record who did it.
      'updatedBy': actor,
      'updatedAt': FieldValue.serverTimestamp(),
    });

    final delta = stock - before.stock;
    if (delta != 0) {
      batch.set(_moves.doc(), _move(
        productId: before.code,
        productName: name,
        unit: unit,
        qty: delta,
        type: 'correction',
        actor: actor,
      ));
    }
    return batch.commit();
  }

  /// A delivery arrived: add [qty] to stock and log where it came from.
  ///
  /// Uses an increment, not "set stock to X": if another phone sells one
  /// of these at the same moment, both changes survive. Setting a number
  /// would let one phone silently overwrite the other.
  Future<void> receiveStock({
    required Product product,
    required double qty,
    String? supplier,
    int? unitCost,
    String? note,
  }) {
    final actor = SessionService.instance.actor;
    final batch = _db.batch();

    batch.update(_ref.doc(product.code), {
      'stock': FieldValue.increment(qty),
      // A new delivery price becomes the product's buying price, so the
      // profit figures follow what the shop is actually paying now.
      if (unitCost != null) 'buyPrice': unitCost,
      if (supplier != null) 'lastSupplier': supplier,
      'updatedBy': actor,
      'updatedAt': FieldValue.serverTimestamp(),
    });

    batch.set(_moves.doc(), _move(
      productId: product.code,
      productName: product.name,
      unit: product.unit,
      qty: qty,
      type: 'received',
      actor: actor,
      supplier: supplier,
      unitCost: unitCost,
      note: note,
    ));

    // Remember the supplier for next time's suggestions. arrayUnion adds
    // it only if it isn't already in the list, and works offline.
    if (supplier != null) {
      batch.update(_shopRef, {'suppliers': FieldValue.arrayUnion([supplier])});
    }
    return batch.commit();
  }

  /// Only for products never sold; the screen hides the button otherwise,
  /// and the security rules refuse it too (soldCount must be 0).
  Future<void> delete(String code) {
    return _ref.doc(code).delete();
  }

  /// Newest stock changes first, for the owner's Stock history screen.
  Stream<List<StockMove>> recentMoves({int limit = 200}) {
    return _moves
        .orderBy('createdAtClient', descending: true)
        .limit(limit)
        .snapshots()
        .map((q) => q.docs.map(StockMove.fromDoc).toList());
  }

  /// One product's stock changes, newest first, for its History popup.
  ///
  /// Filtered on productId only and sorted here on the phone: adding an
  /// orderBy would need a composite index set up in the console, and one
  /// product has a few dozen moves at most.
  Stream<List<StockMove>> movesFor(String productId) {
    return _moves.where('productId', isEqualTo: productId).snapshots().map(
          (q) => q.docs.map(StockMove.fromDoc).toList()..sort((a, b) => b.at.compareTo(a.at)),
        );
  }

  Map<String, dynamic> _move({
    required String productId,
    required String productName,
    required String unit,
    required double qty,
    required String type,
    required Map<String, String> actor,
    String? supplier,
    int? unitCost,
    String? note,
  }) {
    return {
      'productId': productId,
      'productName': productName,
      'unit': unit,
      'qty': qty,
      'type': type,
      'supplier': supplier,
      'unitCost': unitCost,
      'note': note,
      'by': actor,
      // Ordering uses the phone's clock so offline entries sort correctly
      // the moment they're made; the server time is kept as a cross-check.
      'createdAtClient': Timestamp.now(),
      'createdAt': FieldValue.serverTimestamp(),
    };
  }
}