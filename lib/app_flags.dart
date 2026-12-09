/// App-wide on/off switches for features that are built but parked.
///
/// Flip one to true and that feature comes back exactly as it was: none of
/// the code behind it was removed, only skipped. One place, so nothing is
/// forgotten when the first paying shop arrives.
class AppFlags {
  AppFlags._();

  /// Ask for the owner PIN to open the Manage tab and the owner pages in
  /// the drawer (Sales summary, Inventory).
  ///
  /// Off for demos and the first shops. While it's off, anyone holding the
  /// phone can see buying prices, profit and every cashier's sales, so turn
  /// it back on before handing a phone to a shop with cashiers.
  /// Voiding a sale ALWAYS needs the owner PIN, whatever this says: that's
  /// the anti-fraud check and it never switches off.
  static const manageNeedsPin = false;

  /// Plans and paying: paid-until dates, the plan tile, the warning banners
  /// and the "Selling paused" block on Sell.
  ///
  /// Off while the first 3–5 shops get their free months. While it's off,
  /// every shop sells normally whatever its paid-until date says. A shop
  /// you set to "suspended" in the console is still stopped: that's your
  /// emergency brake, not billing.
  static const billingEnabled = false;
}