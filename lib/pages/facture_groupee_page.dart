part of '../main.dart';

// --- FACTURE GROUPÉE : une facture pour plusieurs BL, à encaisser. Chaque BL
// garde sa facture client : la caisse et la comptabilité ne changent pas. ---

const _fraisFacture = <(String, double Function(FactureTransitaireLigne))>[
  ('Prestation', _prestation),
  ('Surest. et mag.', _surestarie),
  ('Autoroute', _autoroute),
  ('Pesage', _pesage),
  ('Autres', _autres),
  ('Av. trans', _avance),
];
double _prestation(FactureTransitaireLigne l) => l.fraisTransit;
double _surestarie(FactureTransitaireLigne l) => l.surestariesMagasinage;
double _autoroute(FactureTransitaireLigne l) => l.fraisPeage;
double _pesage(FactureTransitaireLigne l) => l.volumePoids;
double _autres(FactureTransitaireLigne l) => l.autresFrais;
double _avance(FactureTransitaireLigne l) => l.avanceCamion;

double _totalLigne(FactureTransitaireLigne l) => l.montant + l.avanceCamion;

List<TransitDossier> _dossiersDe(FactureGroupee f) => [
  for (final id in f.dossierIds) ?_dossierById(id),
];

double _totalGroupe(FactureGroupee f) =>
    _dossiersDe(f).fold(0, (s, d) => s + d.factureClient.montant);
double _regleGroupe(FactureGroupee f) =>
    _dossiersDe(f).fold(0, (s, d) => s + d.totalReglementsClient);

Client? _clientById(String id) => _clients.where((c) => c.id == id).firstOrNull;

FactureTransitaireLigne _ligneFacture(TransitDossier d, InvoiceLine l) {
  final frais = l.totalPrestataire + l.avanceCamion;
  return FactureTransitaireLigne(
    dossierId: d.id,
    bl: d.numBL,
    numeroConteneur: l.numeroConteneur,
    marchandise: l.marchandise,
    typeConteneur: l.typeConteneur,
    plaque: l.plaqueVehicule,
    telephoneChauffeur: l.telephoneChauffeur,
    // Montant corrigé ailleurs sans détail : la différence va à la prestation.
    fraisTransit: l.fraisTransit + l.total - frais,
    surestariesMagasinage: l.surestariesMagasinage,
    volumePoids: l.volumePoids,
    autresFrais: l.autresFrais,
    fraisPeage: l.fraisPeage,
    avanceCamion: l.avanceCamion,
  );
}

// La facture telle que le modèle imprimé l'attend.
FactureTransitaire _factureImprimable(FactureGroupee f) {
  final regle = _regleGroupe(f);
  return FactureTransitaire(
    id: f.id,
    reference: f.reference,
    transitaireId: '',
    dateEmission: f.dateEmission,
    observations: f.observations,
    lignes: [
      for (final d in _dossiersDe(f))
        for (final l in d.factureClient.lignes) _ligneFacture(d, l),
    ],
    reglements: [
      if (regle > 0) ReglementFacture(date: f.dateEmission, montant: regle),
    ],
  );
}

// Une ligne du détail : un conteneur, ou tous ceux d'un client.
class _LigneVue {
  final String id;
  final String client;
  final List<FactureTransitaireLigne> lignes;

  const _LigneVue(this.id, this.client, this.lignes);

  String get bl => {for (final l in lignes) l.bl}.join(', ');
  String get tc => nombreTC(lignes.map((l) => l.typeConteneur));
  double somme(double Function(FactureTransitaireLigne) frais) =>
      lignes.fold(0, (s, l) => s + frais(l));
}

class FactureGroupeePage extends StatefulWidget {
  const FactureGroupeePage({super.key});

  @override
  State<FactureGroupeePage> createState() => _FactureGroupeePageState();
}

class _FactureGroupeePageState extends State<FactureGroupeePage> {
  String _query = '';
  String? _selectedId;
  bool _regroupee = false;

  static String _clientsDe(FactureGroupee f) =>
      {for (final d in _dossiersDe(f)) d.client.nom}.join(', ');

  static ErpGridColumn<T> _montant<T>(
    String label,
    double Function(T) valeur, {
    double width = 130,
  }) => ErpGridColumn<T>(
    label: label,
    width: width,
    numeric: true,
    value: (r) => _amountText(valeur(r)),
    sortValue: valeur,
  );

  static final _columns = <ErpGridColumn<FactureGroupee>>[
    ErpGridColumn(label: 'N° facture', width: 120, value: (f) => f.reference),
    ErpGridColumn(
      label: 'Date',
      width: 110,
      value: (f) => f.dateEmission,
      sortValue: (f) => _parseFrDate(f.dateEmission) ?? DateTime(0),
    ),
    ErpGridColumn(
      label: 'Société facturée',
      width: 200,
      value: (f) => _clientById(f.societeId)?.nom ?? '',
    ),
    ErpGridColumn(label: 'Clients', width: 230, value: _clientsDe),
    ErpGridColumn(
      label: 'BL',
      width: 80,
      numeric: true,
      value: (f) => '${f.dossierIds.length}',
      sortValue: (f) => f.dossierIds.length,
    ),
    _montant('Total', _totalGroupe),
    _montant('Réglé', _regleGroupe),
    _montant('Reste à payer', (f) => _totalGroupe(f) - _regleGroupe(f)),
    ErpGridColumn(
      label: 'Statut',
      width: 150,
      value: (f) => _statut(f).$1,
      builder: (f) => ErpStatusChip(_statut(f).$1, _statut(f).$2),
    ),
    ErpGridColumn(label: 'Saisie par', width: 150, value: (f) => f.auteur),
  ];

  static (String, Color) _statut(FactureGroupee f) {
    final regle = _regleGroupe(f);
    if (regle <= 0) return ('Non payé', _statutColor('Non payé'));
    final statut = regle >= _totalGroupe(f) - 0.001
        ? statutPaye
        : statutCommencement;
    return (statut, _statutColor(statut));
  }

  List<ErpGridColumn<_LigneVue>> get _colonnesDetail => [
    ErpGridColumn(label: 'Client', width: 190, value: (r) => r.client),
    ErpGridColumn(
      label: 'N° BL',
      width: _regroupee ? 300 : 150,
      value: (r) => r.bl,
    ),
    ErpGridColumn(label: 'Nbre TC', width: 110, value: (r) => r.tc),
    if (!_regroupee) ...[
      ErpGridColumn(
        label: 'N° camion',
        width: 120,
        value: (r) => r.lignes.single.plaque,
      ),
      ErpGridColumn(
        label: 'N° TC',
        width: 150,
        value: (r) => r.lignes.single.numeroConteneur,
      ),
    ],
    for (final (label, frais) in _fraisFacture)
      _montant(label, (r) => r.somme(frais)),
    _montant('Total', (r) => r.somme(_totalLigne), width: 140),
  ];

  List<_LigneVue> _detail(FactureGroupee f) {
    final lignes = _factureImprimable(f).lignes;
    String client(FactureTransitaireLigne l) =>
        _dossierById(l.dossierId)?.client.nom ?? '';
    if (!_regroupee) {
      return [
        for (final (i, l) in lignes.indexed) _LigneVue('$i', client(l), [l]),
      ];
    }
    final parClient = <String, List<FactureTransitaireLigne>>{};
    for (final l in lignes) {
      parClient.putIfAbsent(client(l), () => []).add(l);
    }
    return [
      for (final MapEntry(key: nom, value: l) in parClient.entries)
        _LigneVue(nom, nom, l),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final rows = _facturesGroupees.reversed
        .where(
          (f) =>
              query.isEmpty ||
              [
                ..._columns.map((c) => c.value(f)),
                ..._dossiersDe(f).map((d) => d.numBL),
              ].join(' ').toLowerCase().contains(query),
        )
        .toList();
    final selected = rows.where((f) => f.id == _selectedId).firstOrNull;
    final paye = selected != null && _regleGroupe(selected) > 0;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FB),
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsets.all(constraints.maxWidth >= 1000 ? 18 : 10),
          children: [
            _caisseCard(
              Wrap(
                spacing: 8,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _caisseHeader(
                    Icons.library_books_rounded,
                    'Factures groupées',
                    paye
                        ? 'Cette facture a un règlement : elle ne change plus.'
                        : 'Une facture pour plusieurs BL, à encaisser à la caisse.',
                    const [_gridPrimary, _gridAccent],
                  ),
                  const SizedBox(width: 8),
                  ErpActionButton(
                    key: const ValueKey('groupee-new'),
                    label: 'Nouvelle facture',
                    icon: Icons.add_rounded,
                    primary: true,
                    onPressed: _saisir,
                  ),
                  ErpActionButton(
                    key: const ValueKey('groupee-edit'),
                    label: 'Modifier',
                    icon: Icons.edit_outlined,
                    onPressed: selected == null || paye
                        ? null
                        : () => _saisir(selected),
                  ),
                  ErpActionButton(
                    key: const ValueKey('groupee-print'),
                    label: 'Imprimer',
                    icon: Icons.print_outlined,
                    onPressed: selected == null
                        ? null
                        : () => showDialog<void>(
                            context: context,
                            builder: (_) => _ImprimerFactureDialog(
                              facture: _factureImprimable(selected),
                              societe: _clientById(selected.societeId),
                              emiseParNous: true,
                            ),
                          ),
                  ),
                  SizedBox(
                    width: 260,
                    child: TextField(
                      decoration: _inputDecoration(
                        'Rechercher',
                        icon: Icons.search_rounded,
                        hint: 'Numéro, client, BL…',
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 330,
              child: ErpGrid<FactureGroupee>(
                key: const ValueKey('groupees-grid'),
                columns: _columns,
                rows: rows,
                rowId: (f) => f.id,
                selected: selected,
                onSelect: (f) => setState(() => _selectedId = f.id),
                emptyIcon: Icons.library_books_outlined,
                emptyText: 'Aucune facture. Cliquez sur « Nouvelle facture ».',
              ),
            ),
            const SizedBox(height: 12),
            _caisseCard(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    selected == null
                        ? 'Choisissez une facture pour voir son détail.'
                        : 'Facture ${selected.reference}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  for (final (valeur, label) in const [
                    (false, 'Détaillée'),
                    (true, 'Regroupée par client'),
                  ])
                    ChoiceChip(
                      key: ValueKey('groupee-vue-$valeur'),
                      label: Text(label),
                      selected: _regroupee == valeur,
                      onSelected: (_) => setState(() => _regroupee = valeur),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 380,
              child: ErpGrid<_LigneVue>(
                key: ValueKey('groupee-detail-$_regroupee'),
                columns: _colonnesDetail,
                rows: selected == null ? const [] : _detail(selected),
                rowId: (r) => r.id,
                emptyIcon: Icons.touch_app_outlined,
                emptyText: 'Aucune ligne à afficher.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saisir([FactureGroupee? facture]) async {
    final saved = await showDialog<FactureGroupee>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _FactureGroupeeDialog(initial: facture),
    );
    if (saved == null || !mounted) return;
    setState(() {
      _facturesGroupees
        ..removeWhere((f) => f.id == saved.id)
        ..add(saved);
      _selectedId = saved.id;
    });
  }
}

// Frais saisis pour un conteneur.
class _LigneSaisie {
  final FactureTransitaireLigne depart;
  late final frais = [
    for (final (_, valeur) in _fraisFacture)
      TextEditingController(
        text: valeur(depart) == 0 ? '' : valeur(depart).toStringAsFixed(0),
      ),
  ];

  _LigneSaisie(this.depart);

  double montant(int i) => _parseAmount(frais[i].text) ?? 0;
  double get total =>
      [for (var i = 0; i < frais.length; i++) montant(i)].fold(0, _plus);
  static double _plus(double a, double b) => a + b;

  InvoiceLine get ligne => InvoiceLine(
    description: depart.numeroConteneur.isEmpty
        ? 'Prestation'
        : 'Conteneur ${depart.numeroConteneur}',
    quantite: 1,
    prixUnitaire: total,
    numeroConteneur: depart.numeroConteneur,
    bl: depart.bl,
    marchandise: depart.marchandise,
    typeConteneur: depart.typeConteneur,
    plaqueVehicule: depart.plaque,
    telephoneChauffeur: depart.telephoneChauffeur,
    fraisTransit: montant(0),
    surestariesMagasinage: montant(1),
    fraisPeage: montant(2),
    volumePoids: montant(3),
    autresFrais: montant(4),
    avanceCamion: montant(5),
  );
}

class _FactureGroupeeDialog extends StatefulWidget {
  final FactureGroupee? initial;

  const _FactureGroupeeDialog({this.initial});

  @override
  State<_FactureGroupeeDialog> createState() => _FactureGroupeeDialogState();
}

class _FactureGroupeeDialogState extends State<_FactureGroupeeDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _id = widget.initial?.id ?? newLocalId('fg');
  late final _reference = TextEditingController(
    text: widget.initial?.reference ?? _numeroSuivant(),
  );
  late final _observations = TextEditingController(
    text: widget.initial?.observations ?? '',
  );
  late DateTime _date =
      _parseFrDate(widget.initial?.dateEmission ?? '') ?? DateTime.now();
  late Client? _societe = _clientById(widget.initial?.societeId ?? '');
  // BL choisis, dans l'ordre de la facture.
  late final List<TransitDossier> _choisis = widget.initial == null
      ? []
      : _dossiersDe(widget.initial!);
  // Gardés quand un BL est décoché : la saisie n'est pas perdue.
  final Map<String, List<_LigneSaisie>> _frais = {};
  bool _saving = false;

  bool get _nouvelle => widget.initial == null;

  // Avances déjà ajoutées dans cette fenêtre, par dossier et par rang.
  final Set<(String, int)> _avancesPrises = {};

  // Avances des BL choisis, avec la ligne qui les reçoit. Celles des factures de
  // Sylla Transit Dakar sont déjà reprises dans « Av. trans ».
  List<((_LigneSaisie, _AvancePayee, (String, int)), String, _AvancePayee)>
  get _avancesAFacturer => [
    if (_nouvelle)
      for (final d in _choisis)
        for (final (i, a) in _avancesPayees(d).indexed)
          if (!_avancesPrises.contains((d.id, i)))
            if (_ligneDe(d, a) case final ligne?)
              ((ligne, a, (d.id, i)), '${d.client.nom} • BL ${d.numBL}', a),
  ];

  _LigneSaisie? _ligneDe(TransitDossier d, _AvancePayee a) {
    final lignes = _fraisDe(d);
    final cle = SuiviConteneur.normaliser(a.conteneur);
    final ligne =
        lignes
            .where(
              (l) =>
                  cle.isNotEmpty &&
                  SuiviConteneur.normaliser(l.depart.numeroConteneur) == cle,
            )
            .firstOrNull ??
        lignes
            .where(
              (l) =>
                  a.plaque.isNotEmpty &&
                  _normalizePlate(l.depart.plaque) == _normalizePlate(a.plaque),
            )
            .firstOrNull ??
        lignes.firstOrNull;
    final reprise = cle.isNotEmpty && (ligne?.depart.avanceCamion ?? 0) > 0;
    return reprise ? null : ligne;
  }

  Future<void> _ajouterAvances() async {
    final choix = await _choisirAvances(context, _avancesAFacturer);
    if (choix == null || !mounted) return;
    setState(() {
      for (final (ligne, avance, cle) in choix) {
        final rang = _fraisFacture.length - 1;
        ligne.frais[rang].text = (ligne.montant(rang) + avance.montant)
            .toStringAsFixed(0);
        _avancesPrises.add(cle);
      }
    });
  }

  late final Map<Client, List<TransitDossier>> _aFacturer = () {
    final result = <String, (Client, List<TransitDossier>)>{};
    for (final d in _dossiers) {
      if (d.estCloture || d.factureClient.estValidee) continue;
      result.putIfAbsent(d.client.id, () => (d.client, [])).$2.add(d);
    }
    final clients = result.values.toList()
      ..sort((a, b) => a.$1.nom.compareTo(b.$1.nom));
    return {for (final (c, dossiers) in clients) c: dossiers};
  }();
  final Set<String> _clientsChoisis = {};

  // Numéros simples (27, 28…) : le suivant est proposé.
  static String _numeroSuivant() {
    final dernier = _facturesGroupees
        .map((f) => int.tryParse(f.reference) ?? 0)
        .fold(0, math.max);
    return dernier == 0 ? '' : '${dernier + 1}';
  }

  List<_LigneSaisie> _fraisDe(TransitDossier d) => _frais.putIfAbsent(d.id, () {
    if (!_nouvelle) {
      return [
        for (final l in d.factureClient.lignes)
          _LigneSaisie(_ligneFacture(d, l)),
      ];
    }
    // Frais déjà saisis sur une facture transitaire de Sylla Transit Dakar : ils
    // sont repris. Ceux d'un autre transitaire sont un coût, pas notre prix :
    // seul le camion est repris.
    final sylla = {for (final p in _prestataires.where(_estSylla)) p.id};
    final connues = {
      for (final f in _facturesTransitaire)
        for (final l in f.lignes.where((l) => l.dossierId == d.id))
          SuiviConteneur.normaliser(l.numeroConteneur): (
            l,
            sylla.contains(f.transitaireId),
          ),
    };
    // Sinon, le camion saisi dans le suivi logistique.
    final suivis = {
      for (final s in _suiviConteneurs.where((s) => s.dossierId == d.id))
        s.numero: s,
    };
    final conteneurs = d.conteneurs.isEmpty
        ? <TransitContainer?>[null]
        : d.conteneurs;
    return [
      for (final c in conteneurs)
        () {
          final (l, nous) =
              connues[SuiviConteneur.normaliser(c?.numero ?? '')] ??
              (FactureTransitaireLigne(), false);
          final suivi = suivis[SuiviConteneur.normaliser(c?.numero ?? '')];
          return _LigneSaisie(
            FactureTransitaireLigne(
              dossierId: d.id,
              bl: d.numBL,
              numeroConteneur: c?.numero ?? '',
              marchandise: c?.marchandise ?? d.typeMarchandise,
              typeConteneur: c?.type ?? '',
              plaque: l.plaque.isNotEmpty ? l.plaque : suivi?.plaque ?? '',
              telephoneChauffeur: l.plaque.isNotEmpty
                  ? l.telephoneChauffeur
                  : suivi?.telephone ?? '',
              fraisTransit: nous ? l.fraisTransit : 0,
              surestariesMagasinage: nous ? l.surestariesMagasinage : 0,
              fraisPeage: nous ? l.fraisPeage : 0,
              volumePoids: nous ? l.volumePoids : 0,
              autresFrais: nous ? l.autresFrais : 0,
              avanceCamion: nous ? l.avanceCamion : 0,
            ),
          );
        }(),
    ];
  });

  double _totalDe(TransitDossier d) =>
      _fraisDe(d).fold(0, (s, f) => s + f.total);
  double get _total => _choisis.fold(0, (s, d) => s + _totalDe(d));

  @override
  void dispose() {
    _reference.dispose();
    _observations.dispose();
    for (final f in _frais.values.expand((f) => f)) {
      for (final c in f.frais) {
        c.dispose();
      }
    }
    super.dispose();
  }

  void _choisirClient(Client c, bool oui) => setState(() {
    final dossiers = _aFacturer[c]!;
    if (oui) {
      _clientsChoisis.add(c.id);
      _choisis.addAll(dossiers);
    } else {
      _clientsChoisis.remove(c.id);
      _choisis.removeWhere(dossiers.contains);
    }
  });

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: math.min(screen.width - 28, 1320),
        height: math.min(screen.height - 28, 900),
        child: Column(
          children: [
            _dialogHeader(
              icon: Icons.library_books_rounded,
              title: _nouvelle
                  ? 'Nouvelle facture groupée'
                  : 'Facture ${widget.initial!.reference}',
              subtitle: '${_choisis.length} BL',
              onClose: () => Navigator.pop(context),
            ),
            Expanded(
              child: Container(
                color: const Color(0xFFF4F6FB),
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _dialogSection(
                        icon: Icons.receipt_long_rounded,
                        title: 'Facture',
                        child: Wrap(
                          spacing: 14,
                          runSpacing: 14,
                          children: [
                            SizedBox(
                              width: 170,
                              child: TextFormField(
                                key: const ValueKey('groupee-numero'),
                                controller: _reference,
                                decoration: _inputDecoration(
                                  'N° facture *',
                                  hint: 'ex. 28',
                                ),
                                validator: (v) => (v ?? '').trim().isEmpty
                                    ? 'Champ obligatoire'
                                    : null,
                              ),
                            ),
                            SizedBox(
                              width: 200,
                              child: _FormDateField(
                                label: 'Date de facture',
                                value: _date,
                                clearable: false,
                                onChanged: (d) =>
                                    setState(() => _date = d ?? _date),
                              ),
                            ),
                            SizedBox(
                              width: 330,
                              child: SearchableDropdownFormField<Client>(
                                key: const ValueKey('groupee-societe'),
                                options: _clients,
                                value: _societe,
                                label: 'Société facturée (facultatif)',
                                emptyText: 'Aucun client',
                                required: false,
                                displayString: (c) => c.nom,
                                onChanged: (c) => _societe = c,
                              ),
                            ),
                            SizedBox(
                              width: 330,
                              child: TextFormField(
                                controller: _observations,
                                decoration: _inputDecoration('Observations'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_nouvelle)
                        _dialogSection(
                          icon: Icons.people_rounded,
                          title: 'Clients et BL à facturer',
                          child: _aFacturer.isEmpty
                              ? const Text('Tous les BL sont déjà facturés.')
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final MapEntry(key: c, value: d)
                                            in _aFacturer.entries)
                                          FilterChip(
                                            key: ValueKey(
                                              'groupee-client-${c.id}',
                                            ),
                                            label: Text(
                                              '${c.nom} (${d.length})',
                                            ),
                                            selected: _clientsChoisis.contains(
                                              c.id,
                                            ),
                                            onSelected: (oui) =>
                                                _choisirClient(c, oui),
                                          ),
                                      ],
                                    ),
                                    if (_clientsChoisis.isNotEmpty) ...[
                                      const Divider(height: 26),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final MapEntry(
                                                key: c,
                                                value: dossiers,
                                              )
                                              in _aFacturer.entries)
                                            if (_clientsChoisis.contains(c.id))
                                              for (final d in dossiers)
                                                FilterChip(
                                                  key: ValueKey(
                                                    'groupee-bl-${d.id}',
                                                  ),
                                                  label: Text(
                                                    'BL ${d.numBL.isEmpty ? d.numDossier : d.numBL}',
                                                  ),
                                                  selected: _choisis.contains(
                                                    d,
                                                  ),
                                                  onSelected: (oui) => setState(
                                                    () => oui
                                                        ? _choisis.add(d)
                                                        : _choisis.remove(d),
                                                  ),
                                                ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                        ),
                      _dialogSection(
                        icon: Icons.view_in_ar_rounded,
                        title: 'Frais par conteneur',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_avancesAFacturer.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: OutlinedButton.icon(
                                  key: const ValueKey('groupee-avances'),
                                  onPressed: _ajouterAvances,
                                  icon: const Icon(Icons.payments_outlined),
                                  label: Text(
                                    'Avances déjà payées (${_avancesAFacturer.length})',
                                  ),
                                ),
                              ),
                            _tableau(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _dialogFooter(
              onCancel: () => Navigator.pop(context),
              onValidate: _saving || _choisis.isEmpty ? null : _enregistrer,
              validateLabel: 'Valider la facture',
              validateKey: const ValueKey('groupee-save'),
              leading: Text(
                'Total : ${_amountText(_total)}',
                key: const ValueKey('groupee-total'),
                style: const TextStyle(
                  color: _suiviVert,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tableau() => _EditableTable(
    columns: [
      const ('Client', 145),
      const ('N° BL', 125),
      const ('N° TC', 120),
      const ('Type', 75),
      const ('Camion', 85),
      for (final (label, _) in _fraisFacture) (label, 100),
      const ('Total', 100),
    ],
    rowKeys: [
      for (final d in _choisis)
        for (final (i, _) in _fraisDe(d).indexed) ValueKey('${d.id}|$i'),
    ],
    emptyText: 'Choisissez un client pour voir ses conteneurs.',
    rows: [
      for (final d in _choisis)
        for (final (n, f) in _fraisDe(d).indexed)
          [
            Text(d.client.nom, overflow: TextOverflow.ellipsis),
            Text(d.numBL, overflow: TextOverflow.ellipsis),
            Text(f.depart.numeroConteneur, overflow: TextOverflow.ellipsis),
            Text(f.depart.typeConteneur, overflow: TextOverflow.ellipsis),
            Text(f.depart.plaque, overflow: TextOverflow.ellipsis),
            for (var i = 0; i < _fraisFacture.length; i++)
              TextFormField(
                key: ValueKey('groupee-${d.id}-$n-$i'),
                controller: f.frais[i],
                textAlign: TextAlign.right,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: _cellDecoration(hint: '0'),
                onChanged: (_) => setState(() {}),
                validator: (v) {
                  final montant = _parseAmount(v ?? '');
                  return montant == null || montant < 0 ? 'Invalide' : null;
                },
              ),
            Text(
              formatCurrency(f.total),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
    ],
  );

  Future<void> _enregistrer() async {
    if (!_formKey.currentState!.validate()) return;
    final vides = _choisis.where((d) => _totalDe(d) <= 0);
    if (vides.isNotEmpty) {
      await _showInfoAlert(
        context,
        title: 'Montant requis',
        message:
            'Saisissez les frais de ces BL, ou retirez-les : ${vides.map((d) => d.numBL).join(', ')}.',
      );
      return;
    }
    setState(() => _saving = true);
    FactureGroupee? result;
    final saved = await _persist(context, () async {
      result = await erpBackend.saveFactureGroupee(
        FactureGroupee(
          id: _id,
          reference: _reference.text.trim(),
          societeId: _societe?.id ?? '',
          dateEmission: _frDate(_date),
          observations: _observations.text.trim(),
          auteur: widget.initial?.auteur ?? _currentUser?.name ?? '',
          version: widget.initial?.version ?? 0,
          dossierIds: const [],
        ),
        {
          for (final d in _choisis) d: [for (final f in _fraisDe(d)) f.ligne],
        },
      );
    });
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, result);
    } else {
      setState(() => _saving = false);
    }
  }
}
