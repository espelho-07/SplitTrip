import 'package:flutter/material.dart';

/// Controlled radius tokens from the Airbnb iOS design specification.
/// - 8px: Buttons (Reserve CTA, actions)
/// - 10px: Mini map & secondary cards
/// - 12px: Signature Airbnb listing cards, hero frames, modals
/// - 18px / 24px: Bottom sheets
/// - 9999px: Search bar pill, filter pills, map pins
class AppRadius {
  AppRadius._();

  static const double hairline = 4.0;
  static const double inset = 6.0;
  static const double button = 8.0;
  static const double sm = 8.0;
  static const double mapCard = 10.0;
  static const double card = 12.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double sheet = 18.0;
  static const double xl = 20.0;
  static const double xxl = 24.0;
  static const double modal = 24.0;
  static const double pill = 9999.0;
  static const double full = 9999.0;

  static const BorderRadius hairlineBorder = BorderRadius.all(Radius.circular(hairline));
  static const BorderRadius insetBorder = BorderRadius.all(Radius.circular(inset));
  static const BorderRadius buttonBorder = BorderRadius.all(Radius.circular(button));
  static const BorderRadius smBorder = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius cardBorder = BorderRadius.all(Radius.circular(card));
  static const BorderRadius mdBorder = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgBorder = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius sheetBorder = BorderRadius.all(Radius.circular(sheet));
  static const BorderRadius xlBorder = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius xxlBorder = BorderRadius.all(Radius.circular(xxl));
  static const BorderRadius pillBorder = BorderRadius.all(Radius.circular(pill));
  static const BorderRadius fullBorder = BorderRadius.all(Radius.circular(full));

  static const BorderRadius topSheetBorder = BorderRadius.vertical(top: Radius.circular(24.0));
}
