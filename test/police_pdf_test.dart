import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sylla_transit_dakar/police_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Les caractères absents de la police de base sont imprimés', () async {
    await chargerPoliceSecours();
    final messages = <String>[];
    await runZoned(
      () async {
        final doc = pw.Document();
        doc.addPage(
          pw.Page(
            build: (_) => pw.Column(
              children: [
                pw.Text('— – … ’ ‘ “ ” œ Œ • → € ≤'),
                pw.Text(
                  'Main d’œuvre —',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
          ),
        );
        await doc.save();
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => messages.add(line),
      ),
    );
    expect(messages.where((m) => m.contains('Unable to find a font')), isEmpty);
  });
}
