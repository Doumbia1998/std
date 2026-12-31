part of '../main.dart';

// --- SUIVI LOGISTIQUE : télex, surestaries (conteneur au port) et détention
// (conteneur sorti, pas encore rendu), avec les chauffeurs à appeler ---

const _suiviVert = Color(0xFF15803D);
const _suiviOrange = Color(0xFFC2410C);
const _suiviRouge = Color(0xFFDC2626);
const _moduleSuivi = 'Suivi logistique';

enum _Niveau {
  vert(_suiviVert),
  orange(_suiviOrange),
  rouge(_suiviRouge),
  neutre(_gridMuted);

  final Color color;
  const _Niveau(this.color);
}

// Nombre de jours calendaires entre deux dates (sans effet des heures).
int _joursEntre(DateTime de, DateTime a) => DateTime.utc(
  a.year,
  a.month,
  a.day,
).difference(DateTime.utc(de.year, de.month, de.day)).inDays;

DateTime _plusJours(DateTime date, int jours) =>
    DateTime(date.year, date.month, date.day + jours);

String _frDate(DateTime? date) =>
    date == null ? '' : DateFormat('dd/MM/yyyy').format(date);

// Où en est le dossier, donc qui doit agir.
enum _Etape { suivi, facturation, cloture }

String _nomAgentSuivi(String id) =>
    _agentsSuivi.where((a) => a.id == id).firstOrNull?.nom ?? '';

// Une ligne du tableau : un conteneur d'un dossier (numéro vide : le BL dont
// les conteneurs ne sont pas encore numérotés).
class _SuiviRow {
  final TransitDossier dossier;
  final String numero;
  final TransitContainer? conteneur;
  final SuiviDossier bl;
  final SuiviConteneur suivi;
  final List<SuiviAppel> appels;
  // Date de départ du camion sur la facture transitaire, quand le chargement
  // n'est pas encore saisi ici.
  final String departFacture;
  final DateTime aujourdhui;
  // Ligne d'un BL entier, et non d'un conteneur.
  final bool ligneBl;
  // Renseignés une fois tous les conteneurs du dossier connus.
  bool dossierSorti = false;
  int aRendre = 0;

  _SuiviRow({
    required this.dossier,
    required this.numero,
    required this.conteneur,
    required this.bl,
    required this.suivi,
    required this.appels,
    required this.departFacture,
    required this.aujourdhui,
    this.ligneBl = false,
  });

  String get id => '${dossier.id}|$numero';

  DateTime? get arrivee => _parseFrDate(
    bl.dateArrivee.isNotEmpty ? bl.dateArrivee : dossier.dateArriveeBateau,
  );
  DateTime? get chargement => _parseFrDate(
    suivi.dateChargement.isNotEmpty ? suivi.dateChargement : departFacture,
  );
  DateTime? get retour => _parseFrDate(suivi.dateRetour);
  bool get estCharge => ligneBl ? dossierSorti : chargement != null;

  _Etape get etape => dossier.estFacture
      ? _Etape.cloture
      : dossierSorti
      ? _Etape.facturation
      : _Etape.suivi;

  // Personne qui a le dossier en main. Sans relais choisi, c'est toujours le
  // responsable du dossier.
  String get titulaireId {
    final relais = switch (etape) {
      _Etape.suivi => '',
      _Etape.facturation => _suiviParametres.facturationId,
      _Etape.cloture => _suiviParametres.clotureId,
    };
    return _nomAgentSuivi(relais).isEmpty ? bl.responsableId : relais;
  }

  String get titulaire => _nomAgentSuivi(titulaireId);

  (String, Color) get aFaire => !dossier.estFacture
      ? ('À facturer', _suiviOrange)
      : aRendre > 0
      ? ('$aRendre conteneur(s) à rendre', _suiviOrange)
      : dossier.soldeClient > 0
      ? ('Paiement à recevoir', _suiviOrange)
      : !dossier.peutCloturer
      ? ('Fournisseur à régler', _suiviOrange)
      : ('Prêt à clôturer', _suiviVert);
  bool get estRendu => retour != null;

  // Surestaries : arrivée du bateau + jours gratuits de la compagnie.
  DateTime? get limitePort => arrivee == null || bl.joursFranchise == null
      ? null
      : _plusJours(arrivee!, bl.joursFranchise!);
  int? get restePort => estCharge || limitePort == null
      ? null
      : _joursEntre(aujourdhui, limitePort!);

  (String, _Niveau) get etatPort {
    if (estCharge) return ('Sorti du port', _Niveau.neutre);
    if (arrivee == null) return ('Arrivée à saisir', _Niveau.neutre);
    if (bl.joursFranchise == null) {
      return ('Jours gratuits à saisir', _Niveau.neutre);
    }
    final reste = restePort!;
    return (
      _resteText(reste),
      reste < 0
          ? _Niveau.rouge
          : reste <= 3
          ? _Niveau.orange
          : _Niveau.vert,
    );
  }

  // Détention : chargement du camion + 23 jours, jusqu'au retour du vide.
  DateTime? get limiteDetention =>
      chargement == null ? null : _plusJours(chargement!, joursDetention);
  int? get resteDetention => estRendu || limiteDetention == null
      ? null
      : _joursEntre(aujourdhui, limiteDetention!);

  (String, _Niveau) get etatDetention {
    if (estRendu) return ('Rendu le ${suivi.dateRetour}', _Niveau.neutre);
    if (!estCharge) return ('Pas encore chargé', _Niveau.neutre);
    final reste = resteDetention!;
    return (
      _resteText(reste),
      reste <= 2
          ? _Niveau.rouge
          : reste <= 7
          ? _Niveau.orange
          : _Niveau.vert,
    );
  }

  // Conteneur sorti du port : le télex n'est plus à relancer.
  bool get telexARelancer => !bl.documentsOk && !estCharge;
  bool get estArrive =>
      arrivee != null && _joursEntre(aujourdhui, arrivee!) <= 0;

  // Situation du BL, avec les mots du tableau de suivi de l'équipe.
  (String, Color) get situation => bl.badLe.isNotEmpty
      ? ('BAD ${bl.badLe}', _suiviVert)
      : switch (bl.document) {
          DocumentBl.waybill => ('Waybill', _suiviVert),
          DocumentBl.telex =>
            bl.telexConfirme
                ? ('Télex OK', _suiviVert)
                : ('Pas de télex', _suiviRouge),
          DocumentBl.original =>
            bl.telexConfirme
                ? ('Original', _suiviVert)
                : ('Originaux incomplets', _suiviRouge),
        };
  String get precisions => [
    if (bl.declareeLe.isNotEmpty) 'Déclarée le ${bl.declareeLe}',
    if (bl.observations.isNotEmpty) bl.observations,
  ].join(' • ');

  String get nature {
    final natures = {
      for (final c in dossier.conteneurs)
        if (c.marchandise.trim().isNotEmpty) c.marchandise.trim(),
    };
    return natures.isEmpty ? dossier.typeMarchandise : natures.join(', ');
  }

  String get tc => dossier.conteneurs.isEmpty
      ? '${dossier.nbConteneurs}'
      : nombreTC(dossier.conteneurs.map((c) => c.type));
  bool get portUrgent =>
      const {_Niveau.rouge, _Niveau.orange}.contains(etatPort.$2);
  bool get aAppeler =>
      const {_Niveau.rouge, _Niveau.orange}.contains(etatDetention.$2);

  // Jours avant le prochain délai : sert à mettre les plus urgents en haut.
  int get urgence => resteDetention ?? restePort ?? 100000;

  static String _resteText(int reste) => reste < 0
      ? 'Dépassé de ${-reste} j'
      : reste == 0
      ? 'Dernier jour'
      : '$reste j restants';
}

List<_SuiviRow> _buildSuivi(DateTime aujourdhui) {
  final bls = {for (final s in _suiviDossiers) s.dossierId: s};
  final suivis = {
    for (final s in _suiviConteneurs) '${s.dossierId}|${s.numero}': s,
  };
  final appels = <String, List<SuiviAppel>>{};
  for (final a in _suiviAppels) {
    appels.putIfAbsent('${a.dossierId}|${a.numero}', () => []).add(a);
  }
  final camions = <String, Vehicule>{
    for (final p in _prestataires)
      for (final v in p.vehicules) _normalizePlate(v.plaque): v,
  };
  final lignes = <String, FactureTransitaireLigne>{
    for (final f in _facturesTransitaire)
      for (final l in f.lignes)
        '${l.dossierId}|${SuiviConteneur.normaliser(l.numeroConteneur)}': l,
  };
  final rows = <_SuiviRow>[];
  for (final d in _dossiers) {
    // Conteneurs du dossier, puis ceux suivis dont le numéro a changé depuis :
    // leur délai court toujours.
    final numeros = <String, TransitContainer?>{};
    for (final c in d.conteneurs) {
      numeros.putIfAbsent(SuiviConteneur.normaliser(c.numero), () => c);
    }
    for (final s in _suiviConteneurs.where((s) => s.dossierId == d.id)) {
      numeros.putIfAbsent(s.numero, () => null);
    }
    if (numeros.isEmpty) numeros[''] = null;
    for (final MapEntry(key: numero, value: conteneur) in numeros.entries) {
      final id = '${d.id}|$numero';
      final saisi = suivis[id];
      // Dossier clôturé : seulement un conteneur parti dans ce suivi.
      if (d.estCloture && (saisi?.dateChargement ?? '').isEmpty) continue;
      final ligne = numero.isEmpty ? null : lignes[id];
      String ou(String? a, String? b) => (a ?? '').isEmpty ? b ?? '' : a!;
      final camion = camions[_normalizePlate(ou(saisi?.plaque, ligne?.plaque))];
      rows.add(
        _SuiviRow(
          dossier: d,
          numero: numero,
          conteneur: conteneur,
          bl: bls[d.id] ?? SuiviDossier(dossierId: d.id),
          // Le camion de la facture transitaire complète ce qui n'est pas saisi.
          suivi: SuiviConteneur(
            dossierId: d.id,
            numero: numero,
            dateChargement: saisi?.dateChargement ?? '',
            dateRetour: saisi?.dateRetour ?? '',
            plaque: ou(saisi?.plaque, ligne?.plaque),
            chauffeur: ou(saisi?.chauffeur, camion?.chauffeur),
            telephone: ou(
              saisi?.telephone,
              ou(ligne?.telephoneChauffeur, camion?.telephone),
            ),
            version: saisi?.version ?? 0,
          ),
          appels: appels[id] ?? const [],
          departFacture: (ligne?.plaque ?? '').isEmpty ? '' : ligne!.dateDepart,
          aujourdhui: aujourdhui,
        ),
      );
    }
  }
  final sortis = <String, bool>{};
  final aRendre = <String, int>{};
  for (final r in rows) {
    sortis[r.dossier.id] = (sortis[r.dossier.id] ?? true) && r.estCharge;
    if (!r.estRendu) aRendre[r.dossier.id] = (aRendre[r.dossier.id] ?? 0) + 1;
  }
  for (final r in rows) {
    r
      ..dossierSorti = sortis[r.dossier.id]!
      ..aRendre = aRendre[r.dossier.id] ?? 0;
  }
  rows.sort((a, b) {
    final byUrgence = a.urgence.compareTo(b.urgence);
    if (byUrgence != 0) return byUrgence;
    // À délai égal, le télex pas confirmé passe devant.
    if (a.telexARelancer != b.telexARelancer) return a.telexARelancer ? -1 : 1;
    return a.id.compareTo(b.id);
  });
  return rows;
}

// Une ligne par dossier ouvert, dans l'ordre d'arrivée des bateaux.
List<_SuiviRow> _suiviParBl(List<_SuiviRow> rows) {
  final parDossier = <String, _SuiviRow>{};
  for (final r in rows.where((r) => !r.dossier.estCloture)) {
    parDossier.putIfAbsent(
      r.dossier.id,
      () =>
          _SuiviRow(
              dossier: r.dossier,
              numero: '',
              conteneur: null,
              bl: r.bl,
              suivi: SuiviConteneur(dossierId: r.dossier.id, numero: ''),
              appels: const [],
              departFacture: '',
              aujourdhui: r.aujourdhui,
              ligneBl: true,
            )
            ..dossierSorti = r.dossierSorti
            ..aRendre = r.aRendre,
    );
  }
  final loin = DateTime(9999);
  return parDossier.values.toList()..sort((a, b) {
    final byArrivee = (a.arrivee ?? loin).compareTo(b.arrivee ?? loin);
    return byArrivee != 0 ? byArrivee : a.id.compareTo(b.id);
  });
}

// Alertes de la cloche : délais proches d'abord, puis les télex à confirmer.
List<(String, IconData, Color)> _suiviNotifications() {
  final rows = _buildSuivi(DateTime.now());
  final bls = _suiviParBl(rows);
  final telex = bls.where((r) => r.telexARelancer).length;
  final moi = _currentUser?.id ?? '';
  final aFacturer = bls
      .where((r) => r.etape == _Etape.facturation && r.titulaireId == moi)
      .length;
  return [
    if (moi.isNotEmpty && aFacturer > 0)
      (
        '$aFacturer dossier(s) à facturer par vous',
        Icons.request_quote_rounded,
        _suiviOrange,
      ),
    for (final r in rows.where((r) => r.aAppeler))
      (
        'Détention ${r.numero} : ${r.etatDetention.$1} • appeler ${r.suivi.chauffeur} ${r.suivi.telephone}'
            .trim(),
        Icons.phone_in_talk_rounded,
        r.etatDetention.$2.color,
      ),
    for (final r in rows.where((r) => r.portUrgent))
      (
        'Surestaries ${r.numero.isEmpty ? r.dossier.numBL : r.numero} : ${r.etatPort.$1}',
        Icons.anchor_rounded,
        r.etatPort.$2.color,
      ),
    if (telex > 0)
      (
        '$telex BL sans télex ou original',
        Icons.mark_email_unread_rounded,
        _suiviRouge,
      ),
  ];
}

enum _SuiviOnglet {
  dossiersEnCours('Dossiers en cours', _gridAccent),
  dossiersEnAttente('Dossiers en attente', _gridAccent),
  telex('Sans télex ou original', _suiviRouge),
  aFacturer('À facturer', _suiviOrange),
  aCloturer('À clôturer', _suiviOrange),
  enCours('Conteneurs en cours', _gridAccent),
  port('Surestaries à surveiller', _suiviOrange),
  appels('Chauffeurs à appeler', _suiviRouge),
  rendus('Conteneurs rendus', _suiviVert);

  final String label;
  final Color color;
  const _SuiviOnglet(this.label, this.color);

  // Une ligne par BL, sinon une ligne par conteneur.
  bool get parBl =>
      const {dossiersEnCours, dossiersEnAttente, telex}.contains(this) || apres;

  // Après le chargement : facture, retours et paiements.
  bool get apres => const {aFacturer, aCloturer}.contains(this);

  bool garde(_SuiviRow r) => switch (this) {
    dossiersEnCours => !r.estCharge && r.estArrive,
    dossiersEnAttente => !r.estCharge && !r.estArrive,
    aFacturer => r.etape == _Etape.facturation,
    aCloturer => r.etape == _Etape.cloture,
    enCours => !r.estRendu,
    telex => r.telexARelancer,
    port => r.portUrgent,
    appels => r.aAppeler,
    rendus => r.estRendu,
  };
}

class SuiviLogistiquePage extends StatefulWidget {
  const SuiviLogistiquePage({super.key});

  @override
  State<SuiviLogistiquePage> createState() => _SuiviLogistiquePageState();
}

class _SuiviLogistiquePageState extends State<SuiviLogistiquePage> {
  _SuiviOnglet _onglet = _SuiviOnglet.dossiersEnCours;
  String _query = '';
  String? _selectedId;
  // '' : tout le monde.
  String _personne = '';
  static const _aAttribuer = '?';

  static ErpGridColumn<_SuiviRow> _etat(
    String label,
    (String, _Niveau) Function(_SuiviRow) etat,
    int? Function(_SuiviRow) reste,
  ) => ErpGridColumn(
    label: label,
    width: 185,
    value: (r) => etat(r).$1,
    sortValue: (r) => reste(r) ?? 100000,
    builder: (r) {
      final (text, niveau) = etat(r);
      return niveau == _Niveau.neutre
          ? Text(text, style: const TextStyle(color: _gridMuted))
          : ErpStatusChip(text, niveau.color);
    },
  );

  static final _situation = ErpGridColumn<_SuiviRow>(
    label: 'Situation',
    width: 190,
    value: (r) => r.situation.$1,
    builder: (r) => ErpStatusChip(r.situation.$1, r.situation.$2),
  );
  static final _arrivee = ErpGridColumn<_SuiviRow>(
    label: 'Date arrivée',
    width: 120,
    value: (r) => _frDate(r.arrivee),
    sortValue: (r) => r.arrivee ?? DateTime(0),
  );

  static final _responsable = ErpGridColumn<_SuiviRow>(
    label: 'Responsable',
    width: 150,
    value: (r) => r.titulaire.isEmpty ? 'À attribuer' : r.titulaire,
    builder: (r) => r.titulaire.isEmpty
        ? const ErpStatusChip('À attribuer', _suiviOrange)
        : Text(r.titulaire, overflow: TextOverflow.ellipsis),
  );

  static ErpGridColumn<_SuiviRow> _montant(
    String label,
    double Function(TransitDossier) valeur,
  ) => ErpGridColumn(
    label: label,
    width: 130,
    numeric: true,
    value: (r) => _amountText(valeur(r.dossier)),
    sortValue: (r) => valeur(r.dossier),
  );

  // Dossiers sortis du port : ce qui reste à faire avant la clôture.
  static final _columnsApres = <ErpGridColumn<_SuiviRow>>[
    ErpGridColumn(label: 'BL', width: 160, value: (r) => r.dossier.numBL),
    ErpGridColumn(
      label: 'Client',
      width: 190,
      value: (r) => r.dossier.client.nom,
    ),
    ErpGridColumn(label: 'TC', width: 80, value: (r) => r.tc),
    ErpGridColumn(
      label: 'À faire',
      width: 210,
      value: (r) => r.aFaire.$1,
      builder: (r) => ErpStatusChip(r.aFaire.$1, r.aFaire.$2),
    ),
    _responsable,
    ErpGridColumn(
      label: 'Facture',
      width: 170,
      value: (r) =>
          r.dossier.estFacture ? r.dossier.factureClient.reference : '',
    ),
    _montant('Facturé', (d) => d.totalFacturesClient),
    _montant('Réglé', (d) => d.totalReglementsClient),
    _montant('Reste à payer', (d) => math.max(0, d.soldeClient)),
    ErpGridColumn(
      label: 'Conteneurs à rendre',
      width: 170,
      numeric: true,
      value: (r) => '${r.aRendre}',
      sortValue: (r) => r.aRendre,
    ),
    ErpGridColumn(label: 'Nature', width: 200, value: (r) => r.nature),
    ErpGridColumn(
      label: 'Dossier',
      width: 150,
      value: (r) => r.dossier.numDossier,
    ),
  ];

  // Mêmes colonnes, dans le même ordre, que le tableau de suivi de l'équipe.
  static final _columnsBl = <ErpGridColumn<_SuiviRow>>[
    ErpGridColumn(
      label: 'Date réception',
      width: 130,
      value: _reception,
      sortValue: (r) => _parseFrDate(_reception(r)) ?? DateTime(0),
    ),
    ErpGridColumn(
      label: 'BL',
      width: 160,
      value: (r) => r.dossier.numBL,
      builder: (r) => Text(
        r.dossier.numBL,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: r.telexARelancer ? _suiviRouge : _gridText,
        ),
      ),
    ),
    ErpGridColumn(
      label: 'Client',
      width: 190,
      value: (r) => r.dossier.client.nom,
    ),
    ErpGridColumn(label: 'Nature', width: 220, value: (r) => r.nature),
    ErpGridColumn(label: 'TC', width: 80, value: (r) => r.tc),
    _arrivee,
    _situation,
    _responsable,
    ErpGridColumn(label: 'Précisions', width: 280, value: (r) => r.precisions),
    _etat('Surestaries', (r) => r.etatPort, (r) => r.restePort),
    ErpGridColumn(label: 'Compagnie', width: 140, value: (r) => r.bl.compagnie),
    ErpGridColumn(
      label: 'Dossier',
      width: 150,
      value: (r) => r.dossier.numDossier,
    ),
  ];

  static String _reception(_SuiviRow r) => r.dossier.dateCreation.isEmpty
      ? r.dossier.dateDebut
      : r.dossier.dateCreation;

  static final _columnsConteneur = <ErpGridColumn<_SuiviRow>>[
    _situation,
    ErpGridColumn(
      label: 'Dossier',
      width: 150,
      value: (r) => r.dossier.numDossier,
    ),
    ErpGridColumn(
      label: 'Client',
      width: 170,
      value: (r) => r.dossier.client.nom,
    ),
    ErpGridColumn(label: 'BL', width: 140, value: (r) => r.dossier.numBL),
    ErpGridColumn(
      label: 'Conteneur',
      width: 160,
      value: (r) => r.numero.isEmpty
          ? 'Numéro à saisir'
          : r.conteneur == null
          ? '${r.numero} (retiré du dossier)'
          : r.numero,
    ),
    _etat('Surestaries', (r) => r.etatPort, (r) => r.restePort),
    ErpGridColumn(
      label: 'Limite port',
      width: 115,
      value: (r) => _frDate(r.limitePort),
      sortValue: (r) => r.limitePort ?? DateTime(0),
    ),
    _etat('Détention', (r) => r.etatDetention, (r) => r.resteDetention),
    ErpGridColumn(
      label: 'À rendre avant le',
      width: 145,
      value: (r) => _frDate(r.limiteDetention),
      sortValue: (r) => r.limiteDetention ?? DateTime(0),
    ),
    ErpGridColumn(
      label: 'Chauffeur',
      width: 150,
      value: (r) => r.suivi.chauffeur,
    ),
    ErpGridColumn(
      label: 'Téléphone',
      width: 140,
      value: (r) => r.suivi.telephone,
    ),
    ErpGridColumn(label: 'Camion', width: 120, value: (r) => r.suivi.plaque),
    ErpGridColumn(
      label: 'Dernier appel',
      width: 260,
      value: (r) => r.appels.isEmpty
          ? ''
          : '${r.appels.last.date} : ${r.appels.last.reponse}',
    ),
    _responsable,
    ErpGridColumn(label: 'Compagnie', width: 140, value: (r) => r.bl.compagnie),
    _arrivee,
    ErpGridColumn(
      label: 'Chargé le',
      width: 115,
      value: (r) => _frDate(r.chargement),
      sortValue: (r) => r.chargement ?? DateTime(0),
    ),
  ];

  List<ErpGridColumn<_SuiviRow>> get _columns => _onglet.apres
      ? _columnsApres
      : _onglet.parBl
      ? _columnsBl
      : _columnsConteneur;

  bool _correspond(_SuiviRow r) {
    if (_personne == _aAttribuer && r.titulaire.isNotEmpty) return false;
    if (!const {'', _aAttribuer}.contains(_personne) &&
        r.titulaireId != _personne) {
      return false;
    }
    final query = _query.trim().toLowerCase();
    return query.isEmpty ||
        [
          ..._columnsBl,
          ..._columnsConteneur,
        ].map((c) => c.value(r)).join(' ').toLowerCase().contains(query);
  }

  @override
  Widget build(BuildContext context) {
    final conteneurs = _buildSuivi(DateTime.now()).where(_correspond).toList();
    final bls = _suiviParBl(conteneurs);
    List<_SuiviRow> lignes(_SuiviOnglet o) =>
        (o.parBl ? bls : conteneurs).where(o.garde).toList();
    final rows = lignes(_onglet);
    final selected = rows.where((r) => r.id == _selectedId).firstOrNull;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FB),
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsets.all(constraints.maxWidth >= 1000 ? 18 : 10),
          children: [
            _caisseCard(_toolbar(selected, rows)),
            const SizedBox(height: 12),
            _caisseCard(_onglets((o) => lignes(o).length)),
            const SizedBox(height: 12),
            SizedBox(
              height: math.max(460, constraints.maxHeight - 250),
              child: ErpGrid<_SuiviRow>(
                key: ValueKey(
                  _onglet.apres
                      ? 'suivi-grid-apres'
                      : _onglet.parBl
                      ? 'suivi-grid-bl'
                      : 'suivi-grid',
                ),
                rowColor: (r) =>
                    _onglet.parBl && !_onglet.apres && r.bl.badLe.isNotEmpty
                    ? const Color(0xFFE2F0D9)
                    : null,
                columns: _columns,
                rows: rows,
                rowId: (r) => r.id,
                filterable: true,
                selected: selected,
                onSelect: (r) => setState(() => _selectedId = r.id),
                onOpen: _modifier,
                emptyIcon: Icons.directions_boat_outlined,
                emptyText: _onglet.parBl
                    ? 'Aucun dossier dans cette liste.'
                    : 'Aucun conteneur dans cette liste.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(_SuiviRow? selected, List<_SuiviRow> rows) => Wrap(
    spacing: 8,
    runSpacing: 10,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _caisseHeader(
        Icons.directions_boat_rounded,
        'Suivi des dossiers et des conteneurs',
        selected == null
            ? 'Choisissez une ligne pour la mettre à jour.'
            : [
                selected.dossier.numBL,
                if (selected.numero.isNotEmpty) selected.numero,
                selected.dossier.client.nom,
              ].join(' • '),
        const [_gridPrimary, _gridAccent],
      ),
      const SizedBox(width: 8),
      if (selected != null && selected.telexARelancer)
        ErpActionButton(
          key: const ValueKey('suivi-telex'),
          label: selected.bl.document == DocumentBl.original
              ? 'Originaux reçus'
              : 'Télex confirmé',
          icon: Icons.mark_email_read_rounded,
          primary: true,
          color: _suiviVert,
          onPressed: () => _confirmerTelex(selected),
        ),
      ErpActionButton(
        key: const ValueKey('suivi-modifier'),
        label: 'Mettre à jour',
        icon: Icons.edit_calendar_rounded,
        primary: true,
        onPressed: selected == null ? null : () => _modifier(selected),
      ),
      ErpActionButton(
        key: const ValueKey('suivi-attribuer'),
        label: 'Attribuer',
        icon: Icons.assignment_ind_rounded,
        onPressed: selected == null ? null : () => _attribuer(selected),
      ),
      if (_isDirectionUser)
        ErpActionButton(
          key: const ValueKey('suivi-relais'),
          label: 'Relais',
          icon: Icons.sync_alt_rounded,
          onPressed: _reglerRelais,
        ),
      ErpActionButton(
        key: const ValueKey('suivi-appel'),
        label: 'Noter un appel',
        icon: Icons.phone_in_talk_rounded,
        onPressed: selected == null || selected.numero.isEmpty
            ? null
            : () => _noterAppel(selected),
      ),
      ErpActionButton(
        label: 'Exporter',
        icon: Icons.file_download_outlined,
        onPressed: () => _exportGrid(
          context,
          baseName: 'suivi_logistique',
          columns: _columns,
          rows: rows,
        ),
      ),
      SizedBox(
        width: 210,
        child: DropdownButtonFormField<String>(
          key: const ValueKey('suivi-personne'),
          initialValue: _personne,
          isExpanded: true,
          decoration: _inputDecoration('Responsable'),
          items: [
            const DropdownMenuItem(value: '', child: Text('Tous')),
            const DropdownMenuItem(
              value: _aAttribuer,
              child: Text('À attribuer'),
            ),
            for (final a in _agentsSuivi)
              DropdownMenuItem(
                value: a.id,
                child: Text(
                  a.id == _currentUser?.id ? '${a.nom} (moi)' : a.nom,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) => setState(() => _personne = v ?? ''),
        ),
      ),
      SizedBox(
        width: 260,
        child: TextField(
          key: const ValueKey('suivi-recherche'),
          decoration: _inputDecoration(
            'Rechercher',
            icon: Icons.search_rounded,
            hint: 'BL, conteneur, client…',
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
    ],
  );

  Widget _onglets(int Function(_SuiviOnglet) nombre) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final o in _SuiviOnglet.values)
        ChoiceChip(
          key: ValueKey('suivi-onglet-${o.name}'),
          label: Text('${o.label} (${nombre(o)})'),
          selected: _onglet == o,
          showCheckmark: false,
          selectedColor: o.color.withValues(alpha: 0.16),
          side: BorderSide(color: _onglet == o ? o.color : _gridBorder),
          labelStyle: TextStyle(
            color: _onglet == o ? o.color : _gridText,
            fontWeight: _onglet == o ? FontWeight.w700 : FontWeight.w500,
          ),
          onSelected: (_) => setState(() => _onglet = o),
        ),
    ],
  );

  Future<void> _attribuer(_SuiviRow r) async {
    final choix = await showDialog<String>(
      context: context,
      builder: (_) => SimpleDialog(
        title: Text('Attribuer le BL ${r.dossier.numBL}'),
        children: [
          if (_agentsSuivi.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'Donnez d’abord l’accès « Suivi logistique » à votre équipe dans Gestion utilisateur.',
              ),
            ),
          for (final (id, nom) in [
            for (final a in _agentsSuivi) (a.id, a.nom),
            if (r.bl.responsableId.isNotEmpty) ('', 'Personne'),
          ])
            SimpleDialogOption(
              key: ValueKey('suivi-agent-$id'),
              onPressed: () => Navigator.pop(context, id),
              child: ListTile(
                leading: Icon(
                  id.isEmpty ? Icons.person_off_outlined : Icons.person_rounded,
                ),
                title: Text(nom),
                trailing: id == r.bl.responsableId
                    ? const Icon(Icons.check_rounded, color: _suiviVert)
                    : null,
              ),
            ),
        ],
      ),
    );
    if (choix == null || choix == r.bl.responsableId || !mounted) return;
    final saved = await _persist(
      context,
      () async => _remplacerSuiviDossier(
        await erpBackend.attribuerDossier(r.bl, choix),
      ),
    );
    if (saved && mounted) setState(() {});
  }

  Future<void> _reglerRelais() async {
    final choix = await showDialog<SuiviParametres>(
      context: context,
      builder: (_) => const _RelaisDialog(),
    );
    if (choix == null || !mounted) return;
    final saved = await _persist(
      context,
      () => erpBackend.saveSuiviParametres(choix),
    );
    if (saved && mounted) setState(() => _suiviParametres = choix);
  }

  Future<void> _confirmerTelex(_SuiviRow r) async {
    // « En attente des 2 autres originaux » : à relire avant de confirmer.
    if (r.bl.observations.isNotEmpty) return _modifier(r);
    final saved = await _persist(
      context,
      () async => _remplacerSuiviDossier(
        await erpBackend.saveSuiviDossier(r.bl, telexConfirme: true),
      ),
    );
    if (saved && mounted) setState(() {});
  }

  Future<void> _modifier(_SuiviRow r) async {
    setState(() => _selectedId = r.id);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SuiviDialog(row: r),
    );
    if (mounted) setState(() {});
  }

  Future<void> _noterAppel(_SuiviRow r) async {
    final reponse = await showDialog<String>(
      context: context,
      builder: (_) => _AppelDialog(row: r),
    );
    if (reponse == null || !mounted) return;
    final saved = await _persist(
      context,
      () async => _suiviAppels.add(
        await erpBackend.noterAppel(r.dossier.id, r.numero, reponse),
      ),
    );
    if (saved && mounted) setState(() {});
  }
}

void _remplacerSuiviDossier(SuiviDossier s) => _suiviDossiers
  ..removeWhere((e) => e.dossierId == s.dossierId)
  ..add(s);

void _remplacerSuiviConteneur(SuiviConteneur s) => _suiviConteneurs
  ..removeWhere((e) => e.dossierId == s.dossierId && e.numero == s.numero)
  ..add(s);

// Qui prend le dossier pour la facture, puis pour la clôture.
class _RelaisDialog extends StatefulWidget {
  const _RelaisDialog();

  @override
  State<_RelaisDialog> createState() => _RelaisDialogState();
}

class _RelaisDialogState extends State<_RelaisDialog> {
  String _facturation = _connu(_suiviParametres.facturationId);
  String _cloture = _connu(_suiviParametres.clotureId);

  static String _connu(String id) => _nomAgentSuivi(id).isEmpty ? '' : id;

  Widget _choix(
    String key,
    String label,
    String value,
    ValueChanged<String> onChanged,
  ) => DropdownButtonFormField<String>(
    key: ValueKey(key),
    initialValue: value,
    isExpanded: true,
    decoration: _inputDecoration(label),
    items: [
      const DropdownMenuItem(
        value: '',
        child: Text('Le responsable du dossier'),
      ),
      for (final a in _agentsSuivi)
        DropdownMenuItem(value: a.id, child: Text(a.nom)),
    ],
    onChanged: (v) => onChanged(v ?? ''),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Relais entre les personnes'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Le dossier passe tout seul à la personne choisie, une fois les conteneurs chargés, puis une fois la facture faite.',
          ),
          const SizedBox(height: 18),
          _choix(
            'relais-facturation',
            'Fait la facture',
            _facturation,
            (v) => _facturation = v,
          ),
          const SizedBox(height: 14),
          _choix(
            'relais-cloture',
            'Suit jusqu’à la clôture',
            _cloture,
            (v) => _cloture = v,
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
        key: const ValueKey('relais-save'),
        onPressed: () => Navigator.pop(
          context,
          SuiviParametres(facturationId: _facturation, clotureId: _cloture),
        ),
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

class _AppelDialog extends StatefulWidget {
  final _SuiviRow row;

  const _AppelDialog({required this.row});

  @override
  State<_AppelDialog> createState() => _AppelDialogState();
}

class _AppelDialogState extends State<_AppelDialog> {
  final _reponse = TextEditingController();

  @override
  void dispose() {
    _reponse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.row.suivi;
    return AlertDialog(
      title: const Text('Appel au chauffeur'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                s.telephone.isEmpty ? 'Téléphone à saisir' : s.telephone,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                [
                  s.chauffeur,
                  s.plaque,
                  widget.row.numero,
                ].where((t) => t.isNotEmpty).join(' • '),
                style: const TextStyle(color: _gridMuted),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('suivi-appel-reponse'),
                controller: _reponse,
                autofocus: true,
                maxLines: 3,
                maxLength: 1000,
                decoration: _inputDecoration('Réponse du chauffeur *'),
                onChanged: (_) => setState(() {}),
              ),
              for (final a in widget.row.appels.reversed.take(5))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${a.date} • ${a.auteur} : ${a.reponse}',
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
          key: const ValueKey('suivi-appel-save'),
          onPressed: _reponse.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, _reponse.text.trim()),
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

// Mise à jour d'une ligne : le BL (télex, port), puis le conteneur (camion).
class _SuiviDialog extends StatefulWidget {
  final _SuiviRow row;

  const _SuiviDialog({required this.row});

  @override
  State<_SuiviDialog> createState() => _SuiviDialogState();
}

class _SuiviDialogState extends State<_SuiviDialog> {
  final _formKey = GlobalKey<FormState>();
  late SuiviDossier _bl = widget.row.bl;
  late final _compagnie = TextEditingController(text: _bl.compagnie);
  late final _franchise = TextEditingController(
    text: _bl.joursFranchise?.toString() ?? '',
  );
  late final _observations = TextEditingController(text: _bl.observations);
  late final _plaque = TextEditingController(text: widget.row.suivi.plaque);
  late final _chauffeur = TextEditingController(
    text: widget.row.suivi.chauffeur,
  );
  late final _telephone = TextEditingController(
    text: widget.row.suivi.telephone,
  );
  late DocumentBl _document = _bl.document;
  late bool _telex = _bl.telexConfirme;
  late DateTime? _declaree = _parseFrDate(_bl.declareeLe);
  late DateTime? _bad = _parseFrDate(_bl.badLe);
  late DateTime? _arrivee = widget.row.arrivee;
  late DateTime? _chargement = widget.row.chargement;
  late DateTime? _retour = widget.row.retour;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [
      _compagnie,
      _franchise,
      _observations,
      _plaque,
      _chauffeur,
      _telephone,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _champ(
    String key,
    String label,
    TextEditingController controller, {
    double width = 260,
    String? Function(String?)? validator,
    ValueChanged<String>? onChanged,
  }) => SizedBox(
    width: width,
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      decoration: _inputDecoration(label),
      validator: validator,
      onChanged: onChanged,
    ),
  );

  Widget _date(
    String key,
    String label,
    DateTime? value,
    ValueChanged<DateTime?> onChanged,
  ) => SizedBox(
    key: ValueKey(key),
    width: 260,
    child: _FormDateField(
      label: label,
      value: value,
      onChanged: (d) => setState(() => onChanged(d)),
    ),
  );

  // Camion déjà enregistré : son chauffeur et son téléphone sont repris.
  void _reprendreCamion(String plaque) {
    final key = _normalizePlate(plaque);
    if (key.isEmpty) return;
    for (final p in _prestataires) {
      for (final v in p.vehicules) {
        if (_normalizePlate(v.plaque) != key) continue;
        _chauffeur.text = v.chauffeur;
        _telephone.text = v.telephone;
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final r = widget.row;
    final limite = _chargement == null
        ? ''
        : 'À rendre avant le ${_frDate(_plusJours(_chargement!, joursDetention))}.';
    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: math.min(screen.width - 28, 640),
        height: math.min(screen.height - 28, 760),
        child: Column(
          children: [
            _dialogHeader(
              icon: Icons.directions_boat_rounded,
              title: r.numero.isEmpty
                  ? 'BL ${r.dossier.numBL}'
                  : 'Conteneur ${r.numero}',
              subtitle:
                  '${r.dossier.numDossier} • BL ${r.dossier.numBL} • ${r.dossier.client.nom}',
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
                        icon: Icons.anchor_rounded,
                        title: 'BL : situation et surestaries',
                        child: Wrap(
                          spacing: 14,
                          runSpacing: 14,
                          children: [
                            for (final d in DocumentBl.values)
                              ChoiceChip(
                                key: ValueKey('suivi-document-${d.name}'),
                                label: Text(d.label),
                                selected: _document == d,
                                onSelected: (_) => setState(() {
                                  _document = d;
                                  // La confirmation ne vaut que pour son type.
                                  _telex =
                                      d == _bl.document && _bl.telexConfirme;
                                }),
                              ),
                            if (_document != DocumentBl.waybill)
                              SwitchListTile(
                                key: const ValueKey('suivi-telex-switch'),
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  _document == DocumentBl.original
                                      ? 'Tous les originaux reçus'
                                      : 'Télex confirmé',
                                ),
                                subtitle:
                                    _document == _bl.document &&
                                        _bl.telexConfirme
                                    ? Text(
                                        'Le ${_bl.telexLe} par ${_bl.telexPar}',
                                      )
                                    : null,
                                value: _telex,
                                onChanged: (v) => setState(() => _telex = v),
                              ),
                            _date(
                              'suivi-declaree',
                              'Déclarée le',
                              _declaree,
                              (d) => _declaree = d,
                            ),
                            _date('suivi-bad', 'BAD le', _bad, (d) => _bad = d),
                            _champ(
                              'suivi-compagnie',
                              'Compagnie maritime',
                              _compagnie,
                            ),
                            _champ(
                              'suivi-franchise',
                              'Jours gratuits au port',
                              _franchise,
                              validator: (v) {
                                final t = (v ?? '').trim();
                                final n = int.tryParse(t);
                                return t.isEmpty ||
                                        (n != null && n >= 0 && n <= 365)
                                    ? null
                                    : 'Nombre de jours invalide';
                              },
                            ),
                            _date(
                              'suivi-arrivee',
                              'Arrivée du bateau',
                              _arrivee,
                              (d) => _arrivee = d,
                            ),
                            _champ(
                              'suivi-observations',
                              'Précisions (ex. en attente des 2 autres originaux)',
                              _observations,
                              width: 540,
                            ),
                            const Text(
                              'Ces informations valent pour tous les conteneurs du BL.',
                              style: TextStyle(color: _gridMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      if (r.numero.isEmpty)
                        r.dossier.conteneurs.any(
                              (c) => c.numero.trim().isNotEmpty,
                            )
                            ? const Text(
                                'Le chargement et le retour se saisissent par conteneur, dans « Conteneurs en cours ».',
                                style: TextStyle(color: _gridMuted),
                              )
                            : const Text(
                                'Saisissez le numéro du conteneur dans le dossier pour suivre son chargement et sa détention.',
                                style: TextStyle(color: _suiviOrange),
                              )
                      else
                        _dialogSection(
                          icon: Icons.local_shipping_rounded,
                          title: 'Conteneur : chargement et retour',
                          child: Wrap(
                            spacing: 14,
                            runSpacing: 14,
                            children: [
                              _date(
                                'suivi-chargement',
                                'Camion chargé le',
                                _chargement,
                                (d) => _chargement = d,
                              ),
                              _date(
                                'suivi-retour',
                                'Conteneur vide rendu le',
                                _retour,
                                (d) => _retour = d,
                              ),
                              _champ(
                                'suivi-plaque',
                                'Camion (plaque)',
                                _plaque,
                                onChanged: _reprendreCamion,
                              ),
                              _champ(
                                'suivi-chauffeur',
                                'Chauffeur',
                                _chauffeur,
                              ),
                              _champ(
                                'suivi-telephone',
                                'Téléphone du chauffeur',
                                _telephone,
                              ),
                              if (limite.isNotEmpty)
                                SizedBox(
                                  width: 540,
                                  child: Text(
                                    '$limite ($joursDetention jours après le chargement)',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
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
              onValidate: _saving ? null : _enregistrer,
              validateLabel: 'Enregistrer',
              validateKey: const ValueKey('suivi-save'),
            ),
          ],
        ),
      ),
    );
  }

  String? _erreurDates() {
    final now = DateTime.now();
    bool futur(DateTime? d) => d != null && _joursEntre(now, d) > 0;
    if (futur(_chargement) || futur(_retour)) {
      return 'La date de chargement ou de retour ne peut pas être dans le futur.';
    }
    if (_retour != null && _chargement == null) {
      return 'Saisissez d’abord la date de chargement du camion.';
    }
    if (_retour != null && _joursEntre(_chargement!, _retour!) < 0) {
      return 'Le retour du conteneur ne peut pas être avant son chargement.';
    }
    return null;
  }

  Future<void> _enregistrer() async {
    if (!_formKey.currentState!.validate()) return;
    final erreur = _erreurDates();
    if (erreur != null) {
      await _showInfoAlert(context, title: 'Dates à vérifier', message: erreur);
      return;
    }
    final r = widget.row;
    final arrivee = _frDate(_arrivee);
    final bl = SuiviDossier(
      dossierId: r.dossier.id,
      compagnie: _compagnie.text.trim(),
      document: _document,
      declareeLe: _frDate(_declaree),
      badLe: _frDate(_bad),
      telexLe: _document == _bl.document ? _bl.telexLe : '',
      telexPar: _document == _bl.document ? _bl.telexPar : '',
      // La date du dossier n'est pas recopiée : elle suit ses corrections.
      dateArrivee: arrivee == r.dossier.dateArriveeBateau ? '' : arrivee,
      joursFranchise: int.tryParse(_franchise.text.trim()),
      observations: _observations.text.trim(),
      responsableId: _bl.responsableId,
      version: _bl.version,
    );
    final blModifie =
        _telex != _bl.telexConfirme ||
        bl.document != _bl.document ||
        bl.declareeLe != _bl.declareeLe ||
        bl.badLe != _bl.badLe ||
        bl.compagnie != _bl.compagnie ||
        bl.dateArrivee != _bl.dateArrivee ||
        bl.joursFranchise != _bl.joursFranchise ||
        bl.observations != _bl.observations;
    final conteneur = SuiviConteneur(
      dossierId: r.dossier.id,
      numero: r.numero,
      dateChargement: _frDate(_chargement),
      dateRetour: _frDate(_retour),
      plaque: _plaque.text.trim(),
      chauffeur: _chauffeur.text.trim(),
      telephone: _telephone.text.trim(),
      version: r.suivi.version,
    );
    final conteneurModifie =
        r.numero.isNotEmpty &&
        (conteneur.dateChargement != _frDate(r.chargement) ||
            conteneur.dateRetour != r.suivi.dateRetour ||
            conteneur.plaque != r.suivi.plaque ||
            conteneur.chauffeur != r.suivi.chauffeur ||
            conteneur.telephone != r.suivi.telephone);
    setState(() => _saving = true);
    final saved = await _persist(context, () async {
      if (blModifie) {
        // Gardé ici aussi : si la suite échoue, un nouvel essai repart de là.
        _bl = await erpBackend.saveSuiviDossier(bl, telexConfirme: _telex);
        _remplacerSuiviDossier(_bl);
      }
      if (conteneurModifie) {
        _remplacerSuiviConteneur(
          await erpBackend.saveSuiviConteneur(conteneur),
        );
      }
    });
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }
}
