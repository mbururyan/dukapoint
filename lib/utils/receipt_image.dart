import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';
import 'receipt_text.dart';

/// Draws receipt lines straight to a PNG, with no widget on screen.
///
/// The receipt screen photographs its paper card, but the sale page has no
/// paper card to photograph. Drawing the same lines with the same font and
/// sizes gives the customer the same picture they'd get from the receipt
/// screen.
Future<Uint8List> receiptPng(List<ReceiptLine> lines, {double scale = 3}) async {
  // The mono font downloads on first use; wait for it, or the first
  // shared receipt could come out in the phone's default font.
  await GoogleFonts.pendingFonts();

  final normal = AppTheme.mono(size: 12.5, weight: FontWeight.w400, color: Colors.black).copyWith(height: 1.45);
  final big = AppTheme.mono(size: 25, weight: FontWeight.w700, color: Colors.black).copyWith(height: 1.25);

  final painters = [
    for (final l in lines)
      TextPainter(
        // A blank line still needs its height, so it gets a space.
        text: TextSpan(text: l.text.isEmpty ? ' ' : l.text, style: l.big ? big : normal),
        textDirection: TextDirection.ltr,
      )..layout(),
  ];

  const pad = 16.0;
  final width = painters.fold<double>(0, (m, p) => math.max(m, p.width)) + pad * 2;
  final height = painters.fold<double>(0, (h, p) => h + p.height) + pad * 2;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  canvas.drawRect(Rect.fromLTWH(0, 0, width, height), Paint()..color = Colors.white);
  var y = pad;
  for (final p in painters) {
    p.paint(canvas, Offset(pad, y));
    y += p.height;
  }

  final image = await recorder.endRecording().toImage((width * scale).ceil(), (height * scale).ceil());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (data == null) throw StateError('No image data');
  return data.buffer.asUint8List();
}