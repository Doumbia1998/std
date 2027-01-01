import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Mention affichée sur la page de connexion et au bas de chaque document imprimé.
const mentionMld = 'Powered by MLD Consulting';

/// Pied de page des documents imprimés : la mention à gauche et, s'il y en a,
/// le texte propre au document (auteur, numéro de page…) à droite.
pw.Widget piedMld([pw.Widget? texte]) => pw.Padding(
  padding: pw.EdgeInsets.only(top: texte == null ? 8 : 0),
  child: pw.Row(
    children: [
      pw.Text(
        mentionMld,
        style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
      ),
      pw.SizedBox(width: 12),
      pw.Expanded(
        child: pw.Align(alignment: pw.Alignment.centerRight, child: texte),
      ),
    ],
  ),
);
