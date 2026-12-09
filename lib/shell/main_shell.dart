import 'package:flutter/material.dart';

import '../app_flags.dart';
import '../screens/owner/owner_gate.dart';
import '../screens/products/products_screen.dart';
import '../screens/sales/sales_screen.dart';
import '../screens/sell/sell_screen.dart';
import '../services/cart_service.dart';
import '../services/session_service.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';
import '../widgets/stock_icon.dart';
import 'app_drawer.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  // Tab order: History · Sell · Stock · Manage. History sits first, but the
  // app still OPENS on Sell, because that's what the till needs first.
  static const _sellTab = 1;
  static const _manageTab = 3;

  int _index = _sellTab;

  void _selectTab(int i) {
    // Leaving Manage re-locks it, so an owner who unlocked it during a
    // cashier's shift can't forget and leave it open. (Only matters while
    // the PIN is switched on in app_flags.dart.)
    if (AppFlags.manageNeedsPin && _index == _manageTab && i != _manageTab) {
      SessionService.instance.lockOwner();
    }
    // Close the keyboard from another tab's search box, so the scanner
    // gun's keystrokes go to the Sell screen instead.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _index = i);
  }

  /// Switching cashier clears the cart (a sale belongs to whoever rings it
  /// up), so warn first if there's something in it.
  Future<void> _switchCashier() async {
    final cart = CartService.instance;
    if (!cart.isEmpty) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Switch cashier?'),
          content: Text('The cart (${cart.itemCount} items, ${ksh(cart.total)}) will be cleared.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep selling')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Switch')),
          ],
        ),
      );
      if (yes != true) return;
    }
    cart.clear();
    SessionService.instance.endShift();
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionService.instance;

    return Scaffold(
      // Having a drawer is enough: the app bar adds the ☰ button itself.
      drawer: AppDrawer(onSwitchCashier: _switchCashier),
      appBar: AppBar(
        title: Text(
          session.shop?.name ?? '',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        shape: const Border(bottom: BorderSide(color: AppColors.border)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _ShiftChip(name: session.current?.name ?? '', onTap: _switchCashier),
          ),
        ],
      ),
      // IndexedStack, not swapping widgets: a cashier who peeks at History
      // mid-sale must come back to the same screen state.
      body: SafeArea(
        child: IndexedStack(
          index: _index,
          children: [
            // Same order as the tabs below. The class names are still the
            // old ones (SalesScreen = History, ProductsScreen = Stock,
            // OwnerGate = Manage): renaming files isn't worth the churn.
            const SalesScreen(),
            SellScreen(active: _index == _sellTab),
            const ProductsScreen(),
            const OwnerGate(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _selectTab,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.history),
            label: 'History',
          ),
          NavigationDestination(
            icon: Icon(Icons.qr_code_scanner_outlined),
            selectedIcon: Icon(Icons.qr_code_scanner),
            label: 'Sell',
          ),
          NavigationDestination(
            icon: StockIcon(),
            selectedIcon: StockIcon(filled: true),
            label: 'Stock',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune),
            label: 'Manage',
          ),
        ],
      ),
    );
  }
}

/// "● Jane Wairigia" pill in the top bar. Tapping it still switches
/// cashier (as does Switch cashier in the drawer); the word "Switch" went
/// to give long names room on small phones.
class _ShiftChip extends StatelessWidget {
  const _ShiftChip({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceMuted,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}