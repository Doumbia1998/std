import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sylla_transit_dakar/facture_groupee_pdf.dart';
import 'package:sylla_transit_dakar/models.dart';

void main() {
  test('Amounts are written in French words', () {
    for (final (n, texte) in const [
      (0, 'zéro'),
      (21, 'vingt et un'),
      (71, 'soixante et onze'),
      (80, 'quatre-vingts'),
      (81, 'quatre-vingt-un'),
      (99, 'quatre-vingt-dix-neuf'),
      (200, 'deux cents'),
      (201, 'deux cent un'),
      (1000, 'mille'),
      (80000, 'quatre-vingt mille'),
      (200000, 'deux cent mille'),
      (1000001, 'un million un'),
      (80000000, 'quatre-vingts millions'),
      (
        12345678,
        'douze millions trois cent quarante-cinq mille six cent soixante-dix-huit',
      ),
    ]) {
      expect(nombreEnLettres(n), texte);
    }
  });

  test('The grouped invoice fits its rows on the pages', () async {
    FactureTransitaireLigne ligne(int dossier, int n, String type) =>
        FactureTransitaireLigne(
          dossierId: 'd$dossier',
          bl: 'BL-EX-$dossier',
          numeroConteneur: 'EXEU00000${10 + n}',
          typeConteneur: type,
          plaque: 'EX 0$n',
          fraisTransit: type.startsWith('20') ? 500000 : 800000,
          surestariesMagasinage: n.isEven ? 0 : 140047,
          fraisPeage: 7000,
          autresFrais: 32000,
          avanceCamion: 200000,
        );
    final lignes = [
      for (var d = 1; d <= 12; d++)
        for (var c = 0; c < (d % 4 == 0 ? 4 : 1); c++)
          ligne(d, d * 2 + c, d % 4 == 0 ? '20 pieds' : '40 pieds'),
    ];
    expect(nombreTC(lignes.where((l) => l.dossierId == 'd4')), '4X20');
    FactureTransitaire facture(List<FactureTransitaireLigne> l) =>
        FactureTransitaire(
          id: 'f',
          reference: '01',
          transitaireId: 't',
          dateEmission: '31/12/2026',
          lignes: l,
        );
    pw.Document pdf(List<FactureTransitaireLigne> l) => factureGroupeePdf(
      facture(l),
      emetteur: Prestataire(
        id: 't',
        entreprise: 'Sylla Transit Dakar',
        type: 'Transitaire',
        pays: 'Sénégal',
        villePort: 'Dakar',
        contact: '',
        telephone: '',
        email: 'adresse e-mail de la fiche',
        services: 'Transit vers Mali - Toutes opérations en douane - Transport',
        adresse: 'Adresse de la fiche prestataire',
      ),
      client: (id) => 'Client exemple ${id.substring(1)}',
      logo: pw.MemoryImage(File('assets/logo.png').readAsBytesSync()),
    );
    final doc = pdf(lignes);
    final bytes = await doc.save();
    expect(doc.document.pdfPageList.pages.length, 1);
    final longue = pdf([...lignes, ...lignes]);
    await longue.save();
    expect(longue.document.pdfPageList.pages.length, 2);
    const sortie = String.fromEnvironment('PDF_EXEMPLE');
    if (sortie.isNotEmpty) File(sortie).writeAsBytesSync(bytes);
  });
}
