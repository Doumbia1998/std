import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sylla_transit_dakar/main.dart';
import 'package:sylla_transit_dakar/mention_mld.dart';

void main() {
  testWidgets('The login page shows the MLD Consulting mention at the bottom', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in const [Size(1280, 800), Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      final mention = tester.getRect(find.text(mentionMld));
      expect(mention.bottom, closeTo(size.height - 16, 1));
      // Centrée sous le formulaire, à droite de l'illustration sur ordinateur.
      final bouton = tester.getRect(find.text('Se connecter'));
      expect(mention.center.dx, closeTo(bouton.center.dx, 1));
      expect(mention.top, greaterThan(bouton.bottom));
    }
  });

  // Tout nouveau document imprimé doit aussi porter la mention.
  test('Every printed document carries the MLD Consulting mention', () {
    var documents = 0;
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      final pages = RegExp(r'pw\.(Multi)?Page\(').allMatches(source).length;
      expect(
        RegExp(r'piedMld\(').allMatches(source).length -
            (file.path.endsWith('mention_mld.dart') ? 1 : 0),
        pages,
        reason: '${file.path} : un document imprimé sans piedMld()',
      );
      documents += pages;
    }
    expect(documents, greaterThan(0));
  });
}
