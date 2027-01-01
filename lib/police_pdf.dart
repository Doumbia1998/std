import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

/// La police des impressions n'a ni tiret long, ni apostrophe courbe, ni « œ » :
/// elle dessine un carré noir à la place. Cette petite police (Liberation Sans,
/// licence SIL OFL 1.1) les fournit, pour tous les documents à la fois.
Future<void> chargerPoliceSecours() async {
  if (pw.ThemeData.buildThemeData != null) return;
  try {
    final police = pw.Font.ttf(
      await rootBundle.load('assets/police_secours.ttf'),
    );
    pw.ThemeData.buildThemeData = () =>
        pw.ThemeData.withFont(fontFallback: [police]);
  } catch (_) {
    // Sans elle, on imprime comme avant ; nouvel essai à la prochaine connexion.
  }
}
