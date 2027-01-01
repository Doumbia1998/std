part of '../main.dart';

// --- FRAIS ET AVANCES D'UN DOSSIER ---
// Ce que la caisse et les factures ont déjà payé pour un dossier. Rien n'est
// recopié : les bons payés sont lus là où ils sont, donc jamais comptés deux fois.

// Lignes des bons de caisse payés pour un dossier.
List<(BonCaisse, BonCaisseLigne)> _bonsPayesDuDossier(TransitDossier d) => [
  for (final b in _bonsCaisse)
    if (_caisseMouvements.any((m) => m.bonId == b.id))
      for (final l in b.lignes)
        if (l.dossierId == d.id) (b, l),
];

class _AvancePayee {
  final String reference;
  final String libelle;
  final String plaque;
  final String conteneur;
  final double montant;

  const _AvancePayee(
    this.reference,
    this.libelle,
    this.montant, {
    this.plaque = '',
    this.conteneur = '',
  });

  // Écrit sur la facture : une avance déjà facturée se reconnaît à ce texte.
  String get designation =>
      '${[libelle, if (plaque.isNotEmpty) plaque].join(' ')} ($reference)';
}

// Avances déjà payées pour le client d'un dossier, à proposer sur sa facture.
List<_AvancePayee> _avancesPayees(TransitDossier d) {
  final transit = [
    for (final f in _facturesTransitaire)
      for (final l in f.lignes)
        if (l.dossierId == d.id && l.avanceCamion > 0) (f, l),
  ];
  final conteneursAvances = {for (final (_, l) in transit) l.cleConteneur};
  return [
    for (final (f, l) in transit)
      _AvancePayee(
        f.reference,
        'Avance camion',
        l.avanceCamion,
        plaque: l.plaque,
        conteneur: l.numeroConteneur,
      ),
    for (final f in _facturesTransporteur)
      if (f.avance > 0)
        // La même avance est souvent reprise de la facture transitaire.
        if (!f.lignes.any((l) => conteneursAvances.contains(l.cleConteneur)))
          if (f.lignes.where((l) => l.dossierId == d.id).toList()
              case final lignes when lignes.isNotEmpty)
            _AvancePayee(
              f.reference,
              'Avance camion',
              (f.avance * lignes.length / f.lignes.length).roundToDouble(),
              plaque: f.plaque,
              conteneur: lignes.first.numeroConteneur,
            ),
    for (final o in d.operations)
      if (o.type == DossierOperationType.providerAdvance)
        _AvancePayee(o.date.split(' ').first, o.titre, o.montant),
    for (final (b, l) in _bonsPayesDuDossier(d))
      _AvancePayee(
        b.reference,
        l.libelle.isEmpty ? 'Frais camion' : l.libelle,
        l.montant,
        plaque: l.plaque,
      ),
  ];
}

// Choix des avances à ajouter. Rien n'est coché d'avance : tout n'est pas
// refacturé au client.
Future<List<T>?> _choisirAvances<T>(
  BuildContext context,
  List<(T, String titre, _AvancePayee)> avances,
) {
  final choix = <int>{};
  return showDialog<List<T>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Avances déjà payées'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cochez ce que le client doit rembourser.',
                  style: TextStyle(color: _gridMuted),
                ),
                const SizedBox(height: 8),
                for (final (i, (_, titre, a)) in avances.indexed)
                  CheckboxListTile(
                    key: ValueKey('avance-$i'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: choix.contains(i),
                    title: Text(a.designation),
                    subtitle: titre.isEmpty ? null : Text(titre),
                    secondary: Text(
                      _amountText(a.montant),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onChanged: (oui) => setState(
                      () => oui == true ? choix.add(i) : choix.remove(i),
                    ),
                  ),
                const Divider(),
                Text(
                  'Total choisi : ${_amountText(choix.fold(0, (s, i) => s + avances[i].$3.montant))}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            key: const ValueKey('avances-ajouter'),
            onPressed: choix.isEmpty
                ? null
                : () => Navigator.pop(context, [
                    for (final (i, a) in avances.indexed)
                      if (choix.contains(i)) a.$1,
                  ]),
            child: const Text('Ajouter à la facture'),
          ),
        ],
      ),
    ),
  );
}
