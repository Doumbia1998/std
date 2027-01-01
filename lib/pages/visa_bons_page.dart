part of '../main.dart';

// --- VISA DES BONS DE CAISSE : le responsable vise, la personne choisie valide,
// puis la caisse paie. Et alimentation d'une caisse par virement de
// fonds ---

// Direction au sens strict : elle règle qui fait quoi.
bool get _estDirection =>
    _currentUser == null ||
    const {
      roleSuperAdmin,
      roleAdministrateur,
      'Direction',
      'Gérant',
    }.contains(_currentUser!.role);

enum _EtatBon {
  aViser('À viser', _caisseOrange),
  aValider('À valider', _gridAccent),
  valide('Validé, à payer', _caisseGreen),
  refuse('Refusé', _caisseRed),
  paye('Payé', _gridMuted);

  final String label;
  final Color color;
  const _EtatBon(this.label, this.color);
}

_EtatBon _etatBon(BonCaisse b) {
  if (_paiementDuBon(b) != null) return _EtatBon.paye;
  if (b.estRefuse) return _EtatBon.refuse;
  if (b.estValide) return _EtatBon.valide;
  return b.estVise ? _EtatBon.aValider : _EtatBon.aViser;
}

final _colonneEtatBon = ErpGridColumn<BonCaisse>(
  label: 'État',
  width: 170,
  value: (b) => _etatBon(b).label,
  builder: (b) => ErpStatusChip(_etatBon(b).label, _etatBon(b).color),
);

// Qui a visé, validé ou refusé le bon.
List<String> _suiteVisa(BonCaisse b) => [
  if (b.estVise) 'Visé par ${b.visePar} le ${b.viseLe}',
  if (b.estValide) 'Validé par ${b.validePar} le ${b.valideLe}',
  if (b.estRefuse)
    'Refusé par ${b.refusePar} le ${b.refuseLe} : ${b.refuseMotif}',
];

bool _estMoi(String id) => id.isNotEmpty && id == _currentUser?.id;

String _viseurDe(BonCaisse b) => b.categorie == BonCaisse.fraisCamion
    ? _visaParametres.visaFraisId
    : _visaParametres.visaAdminId;

bool _peutViser(BonCaisse b) => _estDirection || _estMoi(_viseurDe(b));

bool get _peutValider => _estDirection || _estMoi(_visaParametres.validationId);

// Ce qui attend l'utilisateur : bons à viser ou à valider, puis à payer.
List<(String, IconData, Color)> _visaNotifications(Set<String> modules) {
  int nombre(bool Function(BonCaisse) test) => _bonsCaisse.where(test).length;
  final visa = modules.contains('Dépenses & Frais');
  final aViser = !visa
      ? 0
      : nombre((b) => _etatBon(b) == _EtatBon.aViser && _peutViser(b));
  final aValider = !visa || !_peutValider
      ? 0
      : nombre((b) => _etatBon(b) == _EtatBon.aValider);
  final aPayer = !modules.contains('Caisse') || _isCaissierPrincipal
      ? 0
      : nombre((b) => _etatBon(b) == _EtatBon.valide);
  return [
    if (aViser > 0)
      (
        '$aViser bon(s) de caisse à viser',
        Icons.approval_rounded,
        _caisseOrange,
      ),
    if (aValider > 0)
      (
        '$aValider bon(s) de caisse à valider',
        Icons.verified_rounded,
        _gridAccent,
      ),
    if (aPayer > 0)
      (
        '$aPayer bon(s) de caisse validé(s) à payer',
        Icons.payments_rounded,
        _caisseGreen,
      ),
  ];
}

class VisaBonsPage extends StatefulWidget {
  const VisaBonsPage({super.key});

  @override
  State<VisaBonsPage> createState() => _VisaBonsPageState();
}

class _VisaBonsPageState extends State<VisaBonsPage> {
  _EtatBon _etat = _EtatBon.aViser;
  String? _selectedId;

  static final _columns = <ErpGridColumn<BonCaisse>>[
    ErpGridColumn(label: 'N° bon', width: 110, value: (b) => b.reference),
    ErpGridColumn(
      label: 'Date',
      width: 110,
      value: (b) => b.date,
      sortValue: (b) => _parseFrDate(b.date) ?? DateTime(0),
    ),
    ErpGridColumn(label: 'Nature', width: 190, value: (b) => b.categorie),
    ErpGridColumn(
      label: 'Bénéficiaire',
      width: 190,
      value: (b) => b.beneficiaire,
    ),
    ErpGridColumn(label: 'Motif', width: 220, value: (b) => b.motif),
    ErpGridColumn(
      label: 'Montant',
      width: 130,
      numeric: true,
      value: (b) => _amountText(b.montant),
      sortValue: (b) => b.montant,
    ),
    _colonneEtatBon,
    ErpGridColumn(label: 'Saisi par', width: 150, value: (b) => b.auteur),
    ErpGridColumn(label: 'Visé par', width: 150, value: (b) => b.visePar),
    ErpGridColumn(label: 'Validé par', width: 150, value: (b) => b.validePar),
  ];

  @override
  Widget build(BuildContext context) {
    final parEtat = <_EtatBon, List<BonCaisse>>{
      for (final e in _EtatBon.values) e: [],
    };
    for (final b in _bonsCaisse) {
      parEtat[_etatBon(b)]!.add(b);
    }
    final bons = parEtat[_etat]!..sort((a, b) => b.numero.compareTo(a.numero));
    final bon = bons.where((b) => b.id == _selectedId).firstOrNull;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FB),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _caisseCard(
              Wrap(
                spacing: 8,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _caisseHeader(
                    Icons.approval_rounded,
                    'Visa des bons',
                    'Un bon est visé, puis validé. La caisse peut ensuite le payer.',
                    const [_purple, Color(0xFFA855F7)],
                  ),
                  const SizedBox(width: 12),
                  if (_estDirection)
                    ErpActionButton(
                      key: const ValueKey('visa-parametres'),
                      label: 'Qui vise et qui valide',
                      icon: Icons.manage_accounts_rounded,
                      onPressed: _reglerPersonnes,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _caisseCard(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in _EtatBon.values)
                    ChoiceChip(
                      key: ValueKey('visa-${e.name}'),
                      showCheckmark: false,
                      label: Text('${e.label} (${parEtat[e]!.length})'),
                      selected: _etat == e,
                      selectedColor: e.color.withValues(alpha: 0.18),
                      onSelected: (_) => setState(() {
                        _etat = e;
                        _selectedId = null;
                      }),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 340,
              child: ErpGrid<BonCaisse>(
                key: const ValueKey('visa-grid'),
                columns: _columns,
                rows: bons,
                rowId: (b) => b.id,
                filterable: true,
                selected: bon,
                onSelect: (b) => setState(() => _selectedId = b.id),
                emptyIcon: Icons.approval_rounded,
                emptyText: 'Aucun bon dans cette liste.',
              ),
            ),
            if (bon != null) ...[
              const SizedBox(height: 12),
              _caisseCard(_details(bon)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _details(BonCaisse bon) {
    final etat = _etatBon(bon);
    final viser =
        (etat == _EtatBon.aViser || etat == _EtatBon.refuse) && _peutViser(bon);
    final valider = etat == _EtatBon.aValider && _peutValider;
    final refuser = switch (etat) {
      _EtatBon.aViser || _EtatBon.aValider => _peutViser(bon) || _peutValider,
      _EtatBon.valide => _peutValider,
      _ => false,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Bon ${bon.reference}',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: _purple,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          [
            'Du ${bon.date}',
            if (bon.beneficiaire.isNotEmpty)
              'Bénéficiaire : ${bon.beneficiaire}',
            if (bon.motif.isNotEmpty) 'Motif : ${bon.motif}',
            if (bon.observations.isNotEmpty) bon.observations,
            'Saisi par ${bon.auteur}',
            ..._suiteVisa(bon),
          ].join('  •  '),
        ),
        const SizedBox(height: 10),
        _lignesBon(bon),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (viser)
              ErpActionButton(
                key: const ValueKey('visa-viser'),
                label: 'Viser',
                icon: Icons.approval_rounded,
                primary: true,
                color: _caisseOrange,
                onPressed: () => _agir(bon, 'viser'),
              ),
            if (valider)
              ErpActionButton(
                key: const ValueKey('visa-valider'),
                label: 'Valider',
                icon: Icons.verified_rounded,
                primary: true,
                color: _caisseGreen,
                onPressed: () => _agir(bon, 'valider'),
              ),
            if (refuser)
              ErpActionButton(
                key: const ValueKey('visa-refuser'),
                label: 'Refuser',
                icon: Icons.block_rounded,
                color: _caisseRed,
                onPressed: () => _refuser(bon),
              ),
            ErpActionButton(
              label: 'Imprimer le bon',
              icon: Icons.print_rounded,
              onPressed: () => _printBonCaisse(bon),
            ),
          ],
        ),
      ],
    );
  }

  // Le bon reste affiché : on suit son passage d'une liste à l'autre.
  Future<void> _agir(BonCaisse bon, String action, {String motif = ''}) async {
    final saved = await _persist(
      context,
      () => erpBackend.viserBonCaisse(bon, action, motif: motif),
    );
    if (saved && mounted) {
      setState(() {
        _etat = _etatBon(bon);
        _selectedId = bon.id;
      });
    }
  }

  Future<void> _refuser(BonCaisse bon) async {
    var motif = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Refuser le bon ${bon.reference} ?'),
          content: SizedBox(
            width: 420,
            child: TextField(
              key: const ValueKey('visa-motif'),
              autofocus: true,
              onChanged: (v) => setState(() => motif = v.trim()),
              decoration: _inputDecoration(
                'Motif du refus *',
                icon: Icons.notes_rounded,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              key: const ValueKey('visa-refus-confirm'),
              style: FilledButton.styleFrom(backgroundColor: _caisseRed),
              onPressed: motif.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('Refuser'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) await _agir(bon, 'refuser', motif: motif);
  }

  Future<void> _reglerPersonnes() async {
    final choix = await showDialog<VisaParametres>(
      context: context,
      builder: (_) => const _VisaParametresDialog(),
    );
    if (choix == null || !mounted) return;
    final saved = await _persist(
      context,
      () => erpBackend.saveVisaParametres(choix),
    );
    if (saved && mounted) setState(() => _visaParametres = choix);
  }
}

class _VisaParametresDialog extends StatefulWidget {
  const _VisaParametresDialog();

  @override
  State<_VisaParametresDialog> createState() => _VisaParametresDialogState();
}

class _VisaParametresDialogState extends State<_VisaParametresDialog> {
  String _frais = _connu(_visaParametres.visaFraisId);
  String _admin = _connu(_visaParametres.visaAdminId);
  String _validation = _connu(_visaParametres.validationId);

  static String _connu(String id) =>
      _agentsVisa.any((a) => a.id == id) ? id : '';

  Widget _choix(
    String key,
    String label,
    String value,
    ValueChanged<String> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: DropdownButtonFormField<String>(
      key: ValueKey(key),
      initialValue: value,
      isExpanded: true,
      decoration: _inputDecoration(label),
      items: [
        const DropdownMenuItem(value: '', child: Text('La Direction')),
        for (final a in _agentsVisa)
          DropdownMenuItem(value: a.id, child: Text(a.nom)),
      ],
      onChanged: (v) => onChanged(v ?? ''),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Qui vise et qui valide'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'La Direction peut toujours viser et valider. La liste montre les personnes qui ont l’accès « Dépenses & Frais ».',
          ),
          _choix(
            'visa-frais',
            'Vise les frais des camions',
            _frais,
            (v) => _frais = v,
          ),
          _choix(
            'visa-admin',
            'Vise les dépenses administratives',
            _admin,
            (v) => _admin = v,
          ),
          _choix(
            'visa-validation',
            'Valide tous les bons',
            _validation,
            (v) => _validation = v,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        key: const ValueKey('visa-parametres-save'),
        onPressed: () => Navigator.pop(
          context,
          VisaParametres(
            visaFraisId: _frais,
            visaAdminId: _admin,
            validationId: _validation,
          ),
        ),
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

// --- ALIMENTATION D'UNE CAISSE ---

String _provenance(CaisseMouvement m) =>
    m.journalSource.isEmpty ? m.provenance : _journalLabel(m.journalSource);

String _libelleAlimentation(CaisseMouvement m) =>
    '${m.observations} - ${_provenance(m)} vers ${_caisseLabel(m.caisse).toLowerCase()}';

Future<void> _alimenter(BuildContext context, String caisse) async {
  final choix = await showDialog<_Alimentation>(
    context: context,
    builder: (_) => _AlimentationDialog(caisse: caisse),
  );
  if (choix == null || !context.mounted) return;
  CaisseMouvement? saved;
  if (!await _persist(context, () async {
    saved = await erpBackend.alimenterCaisse(
      caisse: choix.caisse,
      journalSource: choix.source,
      montant: choix.montant,
      libelle: choix.libelle,
      date: choix.date,
    );
  })) {
    return;
  }
  _caisseMouvements.add(saved!);
}

typedef _Alimentation = ({
  String caisse,
  String source,
  double montant,
  String libelle,
  String date,
});

// Virement de fonds : d'où sort l'argent, où il arrive, et les écritures que la
// mise à jour de la comptabilité passera.
class _AlimentationDialog extends StatefulWidget {
  final String caisse;

  const _AlimentationDialog({required this.caisse});

  @override
  State<_AlimentationDialog> createState() => _AlimentationDialogState();
}

class _AlimentationDialogState extends State<_AlimentationDialog> {
  // Valeur du menu quand l'argent est remis par la Direction, sans journal.
  static const _direction = '';

  final _montant = TextEditingController();
  final _libelle = TextEditingController(text: 'Virement de fonds');
  late String _caisse = widget.caisse;
  late String _source = _sourceParDefaut;
  late DateTime _date = _dateParDefaut;

  // Chaque caissière ne touche qu'à sa caisse.
  static bool _permise(String caisse) =>
      caisse == caissePrincipale ? !_isCaissierDepenses : !_isCaissierPrincipal;

  List<String> get _destinations => [
    for (final c in [caissePrincipale, caisseDepenses])
      if (_permise(c)) c,
  ];

  String get _destination => _caisseParametres.journalDe(_caisse);

  List<JournalCode> get _sources => [
    for (final j in _caisses)
      if (j.code != _destination &&
          _permise(caissePrincipale) |
              (j.code != _caisseParametres.principale) &&
          _permise(caisseDepenses) | (j.code != _caisseParametres.depenses))
        j,
  ];

  // La caisse des dépenses est d'abord alimentée par la caisse principale.
  String get _sourceParDefaut {
    final codes = _sources.map((j) => j.code);
    return codes.contains(_caisseParametres.principale)
        ? _caisseParametres.principale
        : _sources
                  .where((j) => j.type == 'Banque')
                  .followedBy(_sources)
                  .firstOrNull
                  ?.code ??
              _direction;
  }

  // Après l'arrêt du jour, l'argent est le fond de caisse du lendemain.
  DateTime get _dateParDefaut {
    final jour = DateUtils.dateOnly(DateTime.now());
    return _clotureDuJour(_caisse) == null
        ? jour
        : DateUtils.addDaysToDate(jour, 1);
  }

  String? get _caisseSource =>
      _source.isNotEmpty && _source == _caisseParametres.principale
      ? caissePrincipale
      : _source.isNotEmpty && _source == _caisseParametres.depenses
      ? caisseDepenses
      : null;

  String _compte(String journal) =>
      _journalCodes
          .where((j) => j.code == journal)
          .firstOrNull
          ?.compteTresorerie ??
      '';

  String get _compteVirement {
    final codes =
        _planAccounts
            .map((a) => a.code)
            .where((c) => c.startsWith('585'))
            .toList()
          ..sort();
    return codes.contains('58500000')
        ? '58500000'
        : codes.firstOrNull ?? '58500000';
  }

  String _journalEtCompte(JournalCode j) => j.compteTresorerie.isEmpty
      ? '${j.code} - ${j.intitule}'
      : '${j.code} - ${j.intitule} (${j.compteTresorerie})';

  @override
  void dispose() {
    _montant.dispose();
    _libelle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final montant = _parseMontant(_montant.text) ?? 0;
    final caisseSource = _caisseSource;
    final solde = caisseSource == null
        ? null
        : soldeCaisse(caisseSource, _caisseMouvements);
    final manque = solde != null && montant > solde;
    final sansJournal = _destination.isEmpty;
    final sansCompte = [
      if (_source.isNotEmpty) ...[_source, _destination],
    ].where((j) => _compte(j).isEmpty).firstOrNull;
    final valide =
        montant > 0 &&
        !manque &&
        !sansJournal &&
        sansCompte == null &&
        _libelle.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.swap_horiz_rounded, color: _gridPrimary),
          SizedBox(width: 8),
          Flexible(child: Text('Alimenter la caisse (virement de fonds)')),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                key: ValueKey('alimentation-source-$_caisse'),
                initialValue: _source,
                isExpanded: true,
                decoration: _inputDecoration(
                  'Caisse ou banque SOURCE (d’où sort l’argent)',
                ),
                items: [
                  for (final j in _sources)
                    DropdownMenuItem(
                      value: j.code,
                      child: Text(
                        _journalEtCompte(j),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const DropdownMenuItem(
                    value: _direction,
                    child: Text('Remis par la Direction (sans journal)'),
                  ),
                ],
                onChanged: (v) => setState(() => _source = v ?? _source),
              ),
              if (solde != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text(
                    'Solde disponible : ${_amountText(solde)}',
                    style: TextStyle(
                      color: manque ? _caisseRed : _gridMuted,
                      fontSize: 12,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('alimentation-destination'),
                initialValue: _caisse,
                isExpanded: true,
                decoration: _inputDecoration(
                  'Caisse DESTINATION (où arrive l’argent)',
                ),
                items: [
                  for (final c in _destinations)
                    DropdownMenuItem(
                      value: c,
                      child: Text(
                        _caisses
                                .where(
                                  (j) =>
                                      j.code == _caisseParametres.journalDe(c),
                                )
                                .map(_journalEtCompte)
                                .firstOrNull ??
                            _caisseLabel(c),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() {
                  _caisse = v ?? _caisse;
                  _source = _sourceParDefaut;
                  _date = _dateParDefaut;
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('alimentation-montant'),
                controller: _montant,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: _inputDecoration('Montant à transférer *'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('alimentation-libelle'),
                controller: _libelle,
                onChanged: (_) => setState(() {}),
                decoration: _inputDecoration(
                  'Libellé (ex : Provision hebdomadaire) *',
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: ErpDateFilter(
                  label: 'Date',
                  value: _date,
                  onChanged: (v) => setState(() => _date = v ?? _dateParDefaut),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                key: const ValueKey('alimentation-ecritures'),
                padding: const EdgeInsets.all(12),
                color: const Color(0xFFE3F2FD),
                child: Text(
                  sansJournal
                      ? 'La Direction doit d’abord choisir le journal de cette caisse dans « Paramètres des caisses ».'
                      : sansCompte != null
                      ? 'Le journal $sansCompte n’a pas de compte de trésorerie : ajoutez-le dans « Code journaux ».'
                      : _source.isEmpty
                      ? 'Aucune écriture automatique : le comptable saisit cette entrée dans « Saisie des Journaux ».'
                      : 'Écritures passées à la Mise à jour de la comptabilité :\n'
                            '• Journal $_source : Débit $_compteVirement / Crédit ${_compte(_source)}\n'
                            '• Journal $_destination : Débit ${_compte(_destination)} / Crédit $_compteVirement',
                  style: const TextStyle(fontSize: 12.5),
                ),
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
          key: const ValueKey('alimentation-save'),
          onPressed: !valide
              ? null
              : () => Navigator.pop(context, (
                  caisse: _caisse,
                  source: _source,
                  montant: montant,
                  libelle: _libelle.text.trim(),
                  date: DateFormat('dd/MM/yyyy').format(_date),
                )),
          child: const Text('Valider le virement'),
        ),
      ],
    );
  }
}

// Dernières alimentations d'une caisse : reçu et annulation.
class _AlimentationsCard extends StatelessWidget {
  final String caisse;
  final VoidCallback onChanged;

  const _AlimentationsCard({required this.caisse, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final rows =
        _caisseMouvements
            .where(
              (m) =>
                  m.type == CaisseMouvement.alimentation && m.caisse == caisse,
            )
            .toList()
          ..sort((a, b) => b.recuNumero.compareTo(a.recuNumero));
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _caisseCard(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Dernières alimentations de la caisse',
              style: TextStyle(
                color: _gridText,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            for (final m in rows.take(5))
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        m.recu,
                        m.date,
                        _provenance(m),
                        m.observations,
                        m.auteur,
                      ].join('  •  '),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    _amountText(m.montant),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  IconButton(
                    tooltip: 'Imprimer le reçu',
                    onPressed: () => _printRecuCaisse(m),
                    icon: const Icon(Icons.print_rounded),
                  ),
                  IconButton(
                    key: ValueKey('alimentation-annuler-${m.recu}'),
                    tooltip: 'Annuler',
                    color: _caisseRed,
                    onPressed: () => _annuler(context, m),
                    icon: const Icon(Icons.undo_rounded),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _annuler(BuildContext context, CaisseMouvement m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Annuler l’alimentation ${m.recu} ?'),
        content: Text(
          '${_amountText(m.montant)} sera retiré de la caisse${m.caisseOrigine.isEmpty ? '' : ' et rendu à la ${_caisseLabel(m.caisseOrigine).toLowerCase()}'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Non'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _caisseRed),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Annuler l’alimentation'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    if (await _persist(context, () => erpBackend.annulerMouvementCaisse(m))) {
      _caisseMouvements.remove(m);
      onChanged();
    }
  }
}
