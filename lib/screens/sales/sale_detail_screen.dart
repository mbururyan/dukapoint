import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/sale.dart';
import '../../services/printer_service.dart';
import '../../services/sales_service.dart';
import '../../services/session_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/counting.dart';
import '../../utils/format.dart';
import '../../utils/receipt_image.dart';
import '../../utils/receipt_text.dart';
import '../../widgets/owner_pin_sheet.dart';
import 'void_sale_sheet.dart';

/// Wireframe D1: one sale, opened from the History tab.
///
/// The amount and who served it on top, then every item with its brand,
/// then how it was paid. Reprint, Share and Void sit at the bottom where a
/// thumb reaches them.
class SaleDetailScreen extends StatefulWidget {
  const SaleDetailScreen({super.key, required this.sale});

  final Sale sale;

  @override
  State<SaleDetailScreen> createState() => _SaleDetailScreenState();
}

class _SaleDetailScreenState extends State<SaleDetailScreen> {
  static const _redBg = Color(0xFFFEE4E2);

  // A copy we can swap for the cancelled version after a void, so the page
  // changes at once instead of waiting for Firestore.
  late Sale _sale = widget.sale;
  bool _printing = false;
  bool _sharing = false;

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _reprint() async {
    if (_printing) return;
    setState(() => _printing = true);
    final lines = buildReceiptLines(_sale, SessionService.instance.shop!, reprint: true);
    final outcome = await PrinterService.instance.printReceipt(lines);
    if (!mounted) return;
    setState(() => _printing = false);
    _say(outcome == PrintOutcome.printed ? 'Reprinted ${_sale.receiptNo}' : outcome.message);
  }

  /// A picture of the receipt, not text: WhatsApp shows text in its own
  /// font, which breaks the columns. Same reasoning as the receipt screen.
  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final shop = SessionService.instance.shop!;
      final png = await receiptPng(buildReceiptLines(_sale, shop, reprint: true));
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(png, mimeType: 'image/png')],
        fileNameOverrides: ['Receipt-${_sale.receiptNo}.png'],
        text: 'Receipt ${_sale.receiptNo} from ${shop.name}',
      ));
    } catch (_) {
      if (mounted) _say("Couldn't share the receipt from this phone");
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Reason first, then the owner's approval, then the void. Closing
  /// either sheet leaves the sale untouched. Same steps as before.
  Future<void> _void() async {
    final choice = await askVoidReason(context, _sale);
    if (choice == null || !mounted) return;
    final approved = await requireOwner(context, reason: 'to void ${_sale.receiptNo}');
    if (!approved || !mounted) return;
    final cancelled = SalesService.instance.voidSale(_sale, reason: choice.reason, note: choice.note);
    setState(() => _sale = cancelled);
    _say('Sale voided. Stock is back on the shelf.');
  }

  void _copyCode(String code) {
    Clipboard.setData(ClipboardData(text: code));
    _say('M-Pesa code copied');
  }

  String get _paidBy {
    if (_sale.method == 'cash') return 'Cash';
    return switch (_sale.channel) {
      'paybill' => 'M-Pesa Paybill',
      'pochi' => 'M-Pesa Pochi',
      _ => 'M-Pesa Till',
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = _sale;
    final cancelled = s.isCancelled;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sale'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(child: Text(s.receiptNo, style: AppTheme.mono(size: 13, weight: FontWeight.w500, color: AppColors.inkSoft))),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                if (cancelled) _CancelledBanner(sale: s),

                // ---- Amount, how paid, who served ----
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                  child: Column(
                    children: [
                      Text(
                        [s.title, if (s.countText.isNotEmpty) s.countText].join(' · '),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        ksh(s.total),
                        style: AppTheme.mono(size: 32, weight: FontWeight.w800, color: cancelled ? AppColors.inkSoft : AppColors.ink)
                            .copyWith(decoration: cancelled ? TextDecoration.lineThrough : null),
                      ),
                      if (!cancelled) ...[
                        const SizedBox(height: 4),
                        MethodPill(sale: s, withIcon: true),
                      ],
                      const SizedBox(height: 8),
                      Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(text: 'Served by '),
                            TextSpan(
                              text: s.cashierName.isEmpty ? 'Unknown' : s.cashierName,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            TextSpan(text: ' · ${dayTime(s.at)}'),
                          ],
                        ),
                        style: const TextStyle(fontSize: 14),
                      ),
                    ],
                  ),
                ),

                // ---- Items ----
                const _Section('ITEMS'),
                for (final i in s.items) _ItemLine(item: i),

                // ---- Payment ----
                const _Section('PAYMENT'),
                _Kv('Paid by', Text(_paidBy)),
                if (s.method == 'cash' && s.tendered != null) ...[
                  _Kv('Cash given', Text(ksh(s.tendered!), style: AppTheme.mono(size: 14, weight: FontWeight.w500))),
                  _Kv('Change', Text(ksh(s.change ?? 0), style: AppTheme.mono(size: 14, weight: FontWeight.w500))),
                ],
                if (s.mpesaCode != null && s.mpesaCode!.isNotEmpty)
                  _Kv(
                    'M-Pesa code',
                    InkWell(
                      onTap: () => _copyCode(s.mpesaCode!),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(s.mpesaCode!, style: AppTheme.mono(size: 14)),
                          const SizedBox(width: 6),
                          const Icon(Icons.copy, size: 16, color: AppColors.primary),
                        ],
                      ),
                    ),
                  ),

                // ---- Details ----
                const _Section('DETAILS'),
                _Kv('Receipt', Text(s.receiptNo, style: AppTheme.mono(size: 14, weight: FontWeight.w500))),
                _Kv(
                  'Saved online',
                  s.pendingSync
                      ? const Text('Not yet: goes up when there\'s internet', style: TextStyle(color: AppColors.warning))
                      : const Text('✓ Yes', style: TextStyle(color: AppColors.success)),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),

          // ---- Actions ----
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
              child: cancelled
                  // Same rule as the receipt screen: a cancelled sale can't be
                  // printed or shared, so a void can't be passed off as paid.
                  ? const Text(
                      'Cancelled sales can\'t be reprinted or shared.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.inkSoft),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: (!PrinterService.instance.supported || _printing) ? null : _reprint,
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                            icon: _printing
                                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Icon(Icons.print_outlined, size: 20),
                            label: const Text('Reprint'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _sharing ? null : _share,
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                            icon: const Icon(Icons.share_outlined, size: 20),
                            label: const Text('Share'),
                          ),
                        ),
                        // Void only while it's allowed (paid, within 7 days),
                        // so nobody taps a button that then says no.
                        if (s.canVoid) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _void,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                                foregroundColor: AppColors.danger,
                                side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.5),
                              ),
                              icon: const Icon(Icons.block, size: 20),
                              label: const Text('Void'),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Cash" in amber, "M-Pesa" in green, "Cancelled" in grey. Shared with the
/// History list. Words as well as colour, so it reads in bright sunlight.
class MethodPill extends StatelessWidget {
  const MethodPill({super.key, required this.sale, this.withIcon = false});

  final Sale sale;
  final bool withIcon;

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg, icon) = sale.isCancelled
        ? ('Cancelled', const Color(0xFFF3F4F6), const Color(0xFF6B7280), Icons.block)
        : sale.method == 'cash'
            ? ('Cash', AppColors.warningBg, const Color(0xFF92400E), Icons.payments_outlined)
            : ('M-Pesa', AppColors.successBg, AppColors.success, Icons.smartphone);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: withIcon ? 10 : 8, vertical: withIcon ? 4 : 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (withIcon) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 4)],
          Text(label, style: TextStyle(fontSize: withIcon ? 13 : 11.5, fontWeight: FontWeight.w700, color: fg)),
        ],
      ),
    );
  }
}

class _CancelledBanner extends StatelessWidget {
  const _CancelledBanner({required this.sale});

  final Sale sale;

  @override
  Widget build(BuildContext context) {
    final s = sale;
    final why = [s.cancelReason, if ((s.cancelNote ?? '').isNotEmpty) '"${s.cancelNote}"'].whereType<String>().join(' · ');
    return Container(
      width: double.infinity,
      color: _SaleDetailScreenState._redBg,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.block, size: 18, color: AppColors.danger),
              SizedBox(width: 6),
              Text('Cancelled · not in the day\'s total', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.danger)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              if ((s.cancelledByName ?? '').isNotEmpty) 'Approved by ${s.cancelledByName}',
              if (s.cancelledAt != null) dayTime(s.cancelledAt!),
            ].join(' · '),
            style: const TextStyle(fontSize: 13, color: AppColors.danger),
          ),
          if ((s.requestedByName ?? '').isNotEmpty || why.isNotEmpty)
            Text(
              [if ((s.requestedByName ?? '').isNotEmpty) 'Asked by ${s.requestedByName}', if (why.isNotEmpty) why].join(' · '),
              style: const TextStyle(fontSize: 13, color: AppColors.danger),
            ),
          const Text('Stock put back on the shelf', style: TextStyle(fontSize: 13, color: AppColors.danger)),
        ],
      ),
    );
  }
}

class _ItemLine extends StatelessWidget {
  const _ItemLine({required this.item});

  final SaleItem item;

  @override
  Widget build(BuildContext context) {
    final i = item;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEF0F3)))),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(i.name, style: const TextStyle(fontSize: 15)),
                    // The brand as it was when sold (copied onto the sale),
                    // so it's right even if the product changed since.
                    if (i.source != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: const Color(0xFFF3EEFF), borderRadius: BorderRadius.circular(4)),
                        child: Text(
                          i.source!,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.primary),
                        ),
                      ),
                  ],
                ),
                Text(
                  '${countOf(i.qty, unit: i.unit, word: i.countedAs)} × ${ksh(i.price)}',
                  style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
                ),
              ],
            ),
          ),
          Text(kes(i.lineTotal), style: AppTheme.mono(size: 15)),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFAFAFB),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 5),
      child: Text(title, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: AppColors.inkSoft)),
    );
  }
}

class _Kv extends StatelessWidget {
  const _Kv(this.label, this.value);

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: AppColors.inkSoft))),
          value,
        ],
      ),
    );
  }
}