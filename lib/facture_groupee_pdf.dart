// Impression de la facture groupée de transit : une ligne par conteneur, avec
// les mêmes colonnes que la facture papier (client, BL, camion, TC, frais).
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'models.dart';

const _bleu = PdfColor.fromInt(0xFF1A237E);
const _clair = PdfColor.fromInt(0xFFF1F3FB);

String _montant(double value) =>
    NumberFormat('#,##0', 'en_US').format(value).replaceAll(',', ' ');

const _unites = [
  'zéro', 'un', 'deux', 'trois', 'quatre', 'cinq', 'six', 'sept', 'huit', //
  'neuf', 'dix', 'onze', 'douze', 'treize', 'quatorze', 'quinze', 'seize',
  'dix-sept', 'dix-huit', 'dix-neuf',
];
const _dizaines = ['vingt', 'trente', 'quarante', 'cinquante', 'soixante'];

// 1 à 999. « quatre-vingts » et « cents » perdent leur s devant « mille ».
String _centaines(int n, {required bool pluriel}) {
  if (n >= 100) {
    final reste = n % 100;
    final cent = n ~/ 100 == 1 ? 'cent' : '${_unites[n ~/ 100]} cent';
    if (reste == 0) return n >= 200 && pluriel ? '${cent}s' : cent;
    return '$cent ${_centaines(reste, pluriel: pluriel)}';
  }
  if (n < 20) return _unites[n];
  if (n >= 80) {
    if (n == 80) return pluriel ? 'quatre-vingts' : 'quatre-vingt';
    return 'quatre-vingt-${_unites[n - 80]}';
  }
  final base = n >= 60 ? 60 : n ~/ 10 * 10;
  final dizaine = _dizaines[base ~/ 10 - 2];
  final reste = n - base;
  if (reste == 0) return dizaine;
  if (reste == 1 || reste == 11) return '$dizaine et ${_unites[reste]}';
  return '$dizaine-${_unites[reste]}';
}

// Nombre entier en toutes lettres (jusqu'aux milliards).
String nombreEnLettres(int n) {
  if (n == 0) return 'zéro';
  final parts = <String>[];
  for (final (valeur, nom) in const [
    (1000000000, 'milliard'),
    (1000000, 'million'),
  ]) {
    final q = n ~/ valeur;
    if (q > 0) {
      parts.add('${_centaines(q, pluriel: true)} $nom${q > 1 ? 's' : ''}');
    }
    n %= valeur;
  }
  if (n >= 1000) {
    final q = n ~/ 1000;
    parts.add(q == 1 ? 'mille' : '${_centaines(q, pluriel: false)} mille');
    n %= 1000;
  }
  if (n > 0) parts.add(_centaines(n, pluriel: true));
  return parts.join(' ');
}

// « 2X40 » : nombre et taille des conteneurs d'un même BL sur la facture.
String nombreTC(Iterable<FactureTransitaireLigne> lignes) {
  final tailles = <String, int>{};
  for (final l in lignes) {
    final taille =
        RegExp(r'^\s*(\d+)').firstMatch(l.typeConteneur)?.group(1) ?? '';
    tailles[taille] = (tailles[taille] ?? 0) + 1;
  }
  return [
    for (final MapEntry(key: taille, value: n) in tailles.entries)
      taille.isEmpty ? '$n' : '${n}X$taille',
  ].join(' + ');
}

pw.Document factureGroupeePdf(
  FactureTransitaire f, {
  // Société qui émet la facture : son en-tête vient de sa fiche prestataire.
  required Prestataire? emetteur,
  required String Function(String dossierId) client,
  pw.ImageProvider? logo,
}) {
  final nom = (emetteur?.entreprise ?? '').toUpperCase();
  final doc = pw.Document(title: 'Facture ${f.reference}', author: nom);
  // Les conteneurs d'un même BL se suivent, dans l'ordre de saisie.
  final groupes = <String, List<FactureTransitaireLigne>>{};
  for (final l in f.lignes) {
    groupes.putIfAbsent('${l.dossierId}|${l.bl}', () => []).add(l);
  }
  final colonnes = <(String, double, double Function(FactureTransitaireLigne))>[
    ('PRESTATION', 1.25, (l) => l.fraisTransit),
    ('SURESTARIE\nET MAG', 1.25, (l) => l.surestariesMagasinage),
    ('AUTOROUTE', 1.2, (l) => l.fraisPeage),
    ('PESAGE', 1, (l) => l.volumePoids),
    ('AUTRES', 1, (l) => l.autresFrais),
    ('AV. TRANS', 1.2, (l) => l.avanceCamion),
    ('TOTAL', 1.35, (l) => l.montant + l.avanceCamion),
  ];

  pw.Widget cellule(
    String text, {
    bool droite = false,
    bool gras = false,
    PdfColor color = PdfColors.black,
  }) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.8),
    alignment: droite ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
    child: pw.Text(
      text,
      textAlign: droite ? pw.TextAlign.right : pw.TextAlign.left,
      style: pw.TextStyle(
        fontSize: 8,
        color: color,
        fontWeight: gras ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    ),
  );

  final rows = <pw.TableRow>[
    pw.TableRow(
      repeat: true,
      verticalAlignment: pw.TableCellVerticalAlignment.middle,
      decoration: const pw.BoxDecoration(color: _bleu),
      children: [
        for (final t in ['CLIENT', 'N° BL', 'NBRE TC', 'N° CAMION', 'N° TC'])
          cellule(t, gras: true, color: PdfColors.white),
        for (final (t, _, _) in colonnes)
          cellule(t, droite: true, gras: true, color: PdfColors.white),
      ],
    ),
  ];
  for (final (g, lignes) in groupes.values.indexed) {
    for (final (i, l) in lignes.indexed) {
      // Répétés en gris : la ligne reste lisible après un saut de page.
      final color = i == 0 ? PdfColors.black : PdfColors.grey500;
      rows.add(
        pw.TableRow(
          verticalAlignment: pw.TableCellVerticalAlignment.middle,
          decoration: pw.BoxDecoration(
            color: g.isOdd ? _clair : null,
            border: i == 0
                ? const pw.Border(
                    top: pw.BorderSide(color: PdfColors.grey500, width: 0.6),
                  )
                : null,
          ),
          children: [
            cellule(client(l.dossierId), gras: i == 0, color: color),
            cellule(l.bl, color: color),
            cellule(i == 0 ? nombreTC(lignes) : ''),
            cellule(l.plaque),
            cellule(l.numeroConteneur),
            for (final (c, (_, _, valeur)) in colonnes.indexed)
              cellule(
                _montant(valeur(l)),
                droite: true,
                gras: c == colonnes.length - 1,
              ),
          ],
        ),
      );
    }
  }
  rows.add(
    pw.TableRow(
      verticalAlignment: pw.TableCellVerticalAlignment.middle,
      decoration: const pw.BoxDecoration(
        color: _clair,
        border: pw.Border(top: pw.BorderSide(color: _bleu, width: 1.2)),
      ),
      children: [
        cellule('TOTAL', gras: true, color: _bleu),
        cellule(''),
        cellule('${f.lignes.length} TC', gras: true, color: _bleu),
        cellule(''),
        cellule(''),
        for (final (_, _, valeur) in colonnes)
          cellule(
            _montant(f.lignes.fold(0, (s, l) => s + valeur(l))),
            droite: true,
            gras: true,
            color: _bleu,
          ),
      ],
    ),
  );

  final coordonnees = [
    emetteur?.services ?? '',
    emetteur?.adresse ?? '',
    [
      emetteur?.telephone ?? '',
      emetteur?.email ?? '',
    ].where((t) => t.isNotEmpty).join('  -  '),
  ].where((t) => t.isNotEmpty);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      footer: (context) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 6),
        child: pw.Text(
          'Facture N° ${f.reference}  |  Page ${context.pageNumber}/${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
        ),
      ),
      build: (context) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            if (logo != null) ...[
              pw.Image(logo, height: 62),
              pw.SizedBox(width: 16),
            ],
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    nom,
                    style: pw.TextStyle(
                      color: _bleu,
                      fontSize: 19,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  for (final t in coordonnees)
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 3),
                      child: pw.Text(t, style: const pw.TextStyle(fontSize: 9)),
                    ),
                ],
              ),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 9,
              ),
              decoration: pw.BoxDecoration(
                color: _clair,
                border: pw.Border.all(color: _bleu, width: 1.2),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'FACTURE N° ${f.reference}',
                    style: pw.TextStyle(
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    'Date : ${f.dateEmission}',
                    style: const pw.TextStyle(fontSize: 9.5),
                  ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Table(
          columnWidths: {
            for (final (i, w) in const [2.2, 1.55, 0.9, 1.25, 1.45].indexed)
              i: pw.FlexColumnWidth(w),
            for (final (i, (_, w, _)) in colonnes.indexed)
              i + 5: pw.FlexColumnWidth(w),
          },
          children: rows,
        ),
        pw.SizedBox(height: 9),
        pw.Text(
          'Arrêtée la présente facture à la somme de : '
          '${nombreEnLettres(f.montant.round())} francs CFA '
          '(${_montant(f.montant)} FCFA).',
          style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
        ),
        if (f.totalRegle > 0) ...[
          pw.SizedBox(height: 6),
          pw.Text(
            'Déjà réglé : ${_montant(f.totalRegle)} FCFA  -  '
            'Reste à payer : ${_montant(f.reliquat)} FCFA',
            style: const pw.TextStyle(fontSize: 9.5),
          ),
        ],
        if (f.observations.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Text(
            'Observations : ${f.observations}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        ],
      ],
    ),
  );
  return doc;
}
