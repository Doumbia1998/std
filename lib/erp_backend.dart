// Accès aux données de l'ERP : l'API PostgreSQL en production, une version en mémoire pour les tests.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'models.dart';
import 'models_json.dart';

class ErpBackendException implements Exception {
  final String message;
  final int? status;

  const ErpBackendException(this.message, {this.status});

  @override
  String toString() => message;
}

// Tout ce qui est chargé après la connexion.
class ErpData {
  final ErpUser user;
  final List<ErpUser> users;
  final List<Client> clients;
  final List<Prestataire> prestataires;
  final List<PlanAccount> comptes;
  final List<JournalCode> journaux;
  final List<Voyage> voyages;
  final List<TransitDossier> dossiers;
  final List<ModeReglement> modesReglement;
  final List<TypeFrais> typesFrais;
  final List<FactureTransitaire> facturesTransitaire;
  final List<FactureTransporteur> facturesTransporteur;
  final List<AffectationVoyage> affectationsVoyage;
  final List<AgentVoyage> agentsVoyage;
  final List<FactureAgent> facturesAgent;
  final List<BonCaisse> bonsCaisse;
  final List<CaisseMouvement> caisseMouvements;
  final List<CaisseCloture> caisseClotures;
  final CaisseParametres? caisseParametres;
  final List<SuiviDossier> suiviDossiers;
  final List<SuiviConteneur> suiviConteneurs;
  final List<SuiviAppel> suiviAppels;
  final List<FactureGroupee> facturesGroupees;
  final SuiviParametres suiviParametres;
  final VisaParametres visaParametres;
  final List<AgentVoyage> agentsVisa;
  final List<AgentVoyage> agentsSuivi;
  // Modules que le SuperAdmin a masqués à l'équipe.
  final Set<String> modulesMasques;

  const ErpData({
    required this.user,
    required this.users,
    required this.clients,
    required this.prestataires,
    required this.comptes,
    required this.journaux,
    required this.voyages,
    required this.dossiers,
    this.modesReglement = const [],
    this.typesFrais = const [],
    this.facturesTransitaire = const [],
    this.facturesTransporteur = const [],
    this.affectationsVoyage = const [],
    this.agentsVoyage = const [],
    this.facturesAgent = const [],
    this.bonsCaisse = const [],
    this.caisseMouvements = const [],
    this.caisseClotures = const [],
    this.caisseParametres,
    this.suiviDossiers = const [],
    this.suiviConteneurs = const [],
    this.suiviAppels = const [],
    this.facturesGroupees = const [],
    this.suiviParametres = const SuiviParametres(),
    this.visaParametres = const VisaParametres(),
    this.agentsVisa = const [],
    this.agentsSuivi = const [],
    this.modulesMasques = const {},
  });
}

// Synthèse d'un journal comptable pour un mois.
class JournalPeriode {
  final String journal;
  // « AAAA-MM »
  final String mois;
  final int ecritures;
  final double debit;
  final double credit;

  const JournalPeriode({
    required this.journal,
    required this.mois,
    required this.ecritures,
    required this.debit,
    required this.credit,
  });
}

class JournauxSynthese {
  final List<JournalPeriode> periodes;
  final String derniereMiseAJour;

  const JournauxSynthese(this.periodes, this.derniereMiseAJour);
}

// Ligne de la balance des comptes.
class BalanceLigne {
  final String compte;
  final String intitule;
  final double debit;
  final double credit;
  final double solde;

  const BalanceLigne({
    required this.compte,
    required this.intitule,
    required this.debit,
    required this.credit,
    required this.solde,
  });
}

// Ligne d'écriture comptable.
class EcritureLigne {
  final int ecriture;
  // Identifiant de la ligne (suppression d'une ligne saisie à la main).
  final int ligne;
  final String date;
  final String piece;
  final String libelle;
  final String compte;
  final String libelleLigne;
  final double debit;
  final double credit;
  // « manuel » (saisie des journaux) ou « gestion » (mise à jour comptable).
  final String origine;
  final String auteur;
  final String numeroFacture;
  final String reference;
  final String tiers;

  const EcritureLigne({
    required this.ecriture,
    this.ligne = 0,
    required this.date,
    required this.piece,
    required this.libelle,
    required this.compte,
    required this.libelleLigne,
    required this.debit,
    required this.credit,
    this.origine = 'gestion',
    this.auteur = '',
    this.numeroFacture = '',
    this.reference = '',
    this.tiers = '',
  });

  bool get estManuelle => origine == 'manuel';
}

EcritureLigne _ecritureLigneFromJson(Map<String, dynamic> r) => EcritureLigne(
  ecriture: (r['ecriture'] as num).toInt(),
  ligne: (r['ligne'] as num?)?.toInt() ?? 0,
  date: r['date'] as String? ?? '',
  piece: r['piece'] as String? ?? '',
  libelle: r['libelle'] as String? ?? '',
  compte: r['compte'] as String? ?? '',
  libelleLigne: r['libelleLigne'] as String? ?? '',
  debit: (r['debit'] as num).toDouble(),
  credit: (r['credit'] as num).toDouble(),
  origine: r['origine'] as String? ?? 'gestion',
  auteur: r['auteur'] as String? ?? '',
  numeroFacture: r['numeroFacture'] as String? ?? '',
  reference: r['reference'] as String? ?? '',
  tiers: r['tiers'] as String? ?? '',
);

// Résultat d'une mise à jour comptable : nombre d'écritures et montant par catégorie.
class MiseAJourResultat {
  final int ecritures;
  final Map<String, (int, double)> categories;
  final List<String> ignores;

  const MiseAJourResultat(this.ecritures, this.categories, this.ignores);
}

abstract class ErpBackend {
  // Vérifie l'identifiant et le mot de passe, puis charge toutes les données.
  Future<ErpData> login(String identifiant, String motDePasse);
  // Recharge toutes les données (bouton « Actualiser »).
  Future<ErpData> reload();
  Future<void> logout();

  Future<void> saveUser(ErpUser user);
  // SuperAdmin : masque ou réaffiche un module ; renvoie les modules masqués.
  Future<Set<String>> masquerModule(String module, {required bool masque});
  // Change la photo de l'utilisateur connecté (null pour la retirer).
  Future<void> saveMyPhoto(String? photo);
  Future<void> saveClient(Client client);
  Future<void> savePrestataire(Prestataire prestataire);
  Future<void> saveAccount(PlanAccount account);
  Future<void> deleteAccount(PlanAccount account);
  // [previousCode] : code actuel du journal s'il est renommé.
  Future<void> saveJournal(JournalCode journal, {String? previousCode});
  Future<void> saveVoyage(Voyage voyage);
  Future<void> saveModeReglement(ModeReglement mode);
  Future<void> deleteModeReglement(ModeReglement mode);
  // Enregistre le type de frais ; renvoie le sous-compte créé (ou null).
  Future<PlanAccount?> saveTypeFrais(TypeFrais type);
  Future<void> deleteTypeFrais(TypeFrais type);
  // Met à jour la version et le numéro de la facture après l'enregistrement.
  Future<void> saveFactureTransitaire(FactureTransitaire facture);
  Future<void> deleteFactureTransitaire(FactureTransitaire facture);
  Future<void> saveFactureTransporteur(FactureTransporteur facture);
  Future<void> deleteFactureTransporteur(FactureTransporteur facture);

  // Voyages affectés aux modules Frontière, Bureau DD et Enquête.
  Future<void> saveAffectationVoyage(
    AffectationVoyage affectation, {
    bool valider = false,
  });
  Future<void> deleteAffectationVoyage(AffectationVoyage affectation);
  Future<String?> photoT1(AffectationVoyage affectation);
  Future<void> saveFactureAgent(FactureAgent facture);
  Future<void> deleteFactureAgent(FactureAgent facture);

  // Suivi logistique : renvoie ce que le serveur a enregistré.
  Future<SuiviDossier> saveSuiviDossier(
    SuiviDossier suivi, {
    required bool telexConfirme,
  });
  Future<SuiviDossier> attribuerDossier(
    SuiviDossier suivi,
    String responsableId,
  );
  Future<void> saveSuiviParametres(SuiviParametres parametres);
  Future<SuiviConteneur> saveSuiviConteneur(SuiviConteneur suivi);
  Future<SuiviAppel> noterAppel(
    String dossierId,
    String numero,
    String reponse,
  );

  // Valide la facture client de chaque dossier, tous ou aucun. Les dossiers
  // donnés sont mis à jour une fois l'enregistrement accepté.
  Future<FactureGroupee> saveFactureGroupee(
    FactureGroupee facture,
    Map<TransitDossier, List<InvoiceLine>> lignes,
  );

  // Bons de caisse (frais des camions, dépenses administratives).
  Future<void> saveBonCaisse(BonCaisse bon);
  Future<void> deleteBonCaisse(BonCaisse bon);
  // action : viser, valider ou refuser (avec un motif).
  Future<void> viserBonCaisse(BonCaisse bon, String action, {String motif});
  Future<void> saveVisaParametres(VisaParametres parametres);

  // Caisse : journaux des caisses (Direction), encaissements des clients,
  // paiement des bons, virements entre caisses et clôture du jour.
  Future<void> saveCaisseParametres(CaisseParametres parametres);
  // Crée les comptes et journaux de caisse manquants, puis recharge les données.
  Future<ErpData> preparerCaisses();
  // Ajoute le règlement client au dossier et renvoie le reçu de caisse.
  Future<CaisseMouvement> encaisser({
    required TransitDossier dossier,
    required String statut,
    required double montant,
    String modePaiement = '',
    String observations = '',
  });
  Future<CaisseMouvement> payerBonCaisse(BonCaisse bon);
  Future<CaisseMouvement> virementCaisse({
    required String type,
    required double montant,
    String observations = '',
  });
  // Virement de fonds d'un journal de caisse ou de banque ('' : Direction) ;
  // reçu de caisse numéroté.
  Future<CaisseMouvement> alimenterCaisse({
    required String caisse,
    required double montant,
    required String journalSource,
    required String libelle,
    required String date,
  });
  Future<void> receptionnerVirement(CaisseMouvement virement);
  // Retire aussi le règlement client du dossier pour un encaissement.
  Future<void> annulerMouvementCaisse(
    CaisseMouvement mouvement, {
    TransitDossier? dossier,
  });
  Future<CaisseCloture> cloturerCaisse(String caisse);
  // Administrateur : rouvre la dernière clôture de la caisse.
  Future<void> rouvrirCaisse(String caisse);
  // Comptabilité : répartit un encaissement de la caisse sur les factures du client.
  Future<void> imputerEncaissement(
    CaisseMouvement mouvement, {
    required List<(TransitDossier, double)> imputations,
    required String codeJournal,
  });

  // Comptabilité générée depuis la gestion.
  Future<MiseAJourResultat> miseAJourComptable({
    required String du,
    required String au,
    required List<String> categories,
  });
  Future<JournauxSynthese> journauxComptables(int annee);
  Future<List<EcritureLigne>> ecritures(String journal, String mois);
  // Saisie des journaux : ajoute une ligne à la pièce (journal, date, N° pièce).
  Future<EcritureLigne> ajouterLigneEcriture({
    required String journal,
    required String date,
    required String piece,
    String numeroFacture = '',
    String reference = '',
    required String compte,
    String tiers = '',
    required String libelle,
    double debit = 0,
    double credit = 0,
  });
  Future<void> supprimerLigneEcriture(EcritureLigne ligne);
  // Administrateur : supprime un élément de test (dossier, client, facture…)
  // avec ce qui en dépend.
  Future<void> supprimerElement(String type, String id);
  Future<List<BalanceLigne>> balanceComptes({
    required String du,
    required String au,
    String? compteDu,
    String? compteAu,
    String? journalDu,
    String? journalAu,
  });
  // Met à jour la version, l'ID et la saisie du dossier après l'enregistrement.
  Future<void> saveDossier(TransitDossier dossier);
  Future<void> deleteDossier(TransitDossier dossier);
}

// Adresse de l'API, à fournir à la construction :
// --dart-define=API_BASE_URL=https://api.mon-domaine.com
const _apiBaseUrl = String.fromEnvironment('API_BASE_URL');

ErpBackend erpBackend = HttpErpBackend(_apiBaseUrl);

class HttpErpBackend implements ErpBackend {
  final String baseUrl;
  final http.Client _http;
  String? _token;

  HttpErpBackend(this.baseUrl, {http.Client? client})
    : _http = client ?? http.Client();

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    if (baseUrl.isEmpty) {
      throw const ErpBackendException(
        'Adresse du serveur non configurée (API_BASE_URL).',
      );
    }
    final request = http.Request(method, Uri.parse('$baseUrl/api/v1$path'))
      ..headers['Content-Type'] = 'application/json';
    if (_token != null) request.headers['Authorization'] = 'Bearer $_token';
    if (body != null) request.body = jsonEncode(body);
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 30)),
      );
    } on TimeoutException {
      throw const ErpBackendException(
        'Le serveur ne répond pas. Vérifiez la connexion internet et réessayez.',
      );
    } catch (_) {
      throw const ErpBackendException(
        'Impossible de joindre le serveur. Vérifiez la connexion internet et réessayez.',
      );
    }
    final text = utf8.decode(response.bodyBytes);
    final decoded = text.isEmpty ? null : jsonDecode(text);
    if (response.statusCode >= 400) {
      final message = decoded is Map && decoded['error'] is String
          ? decoded['error'] as String
          : 'Erreur du serveur (${response.statusCode}).';
      throw ErpBackendException(message, status: response.statusCode);
    }
    return decoded;
  }

  String _segment(String value) => Uri.encodeComponent(value);

  @override
  Future<ErpData> login(String identifiant, String motDePasse) async {
    final session = await _send('POST', '/auth/connexion', {
      'identifiant': identifiant,
      'motDePasse': motDePasse,
    });
    _token = session['jeton'] as String;
    return reload();
  }

  @override
  Future<ErpData> reload() async {
    final json = await _send('GET', '/donnees') as Map<String, dynamic>;
    List<Map<String, dynamic>> rows(String key) =>
        (json[key] as List).cast<Map<String, dynamic>>();

    Iterable<Map<String, dynamic>> suivi(String key) =>
        (((json['suivi'] as Map?)?[key] as List?) ?? const [])
            .cast<Map<String, dynamic>>();
    final clients = rows('clients').map(clientFromJson).toList();
    final prestataires = rows('prestataires').map(prestataireFromJson).toList();
    final clientsById = {for (final c in clients) c.id: c};
    final prestatairesById = {for (final p in prestataires) p.id: p};
    return ErpData(
      user: erpUserFromJson(json['utilisateur'] as Map<String, dynamic>),
      modulesMasques: {
        ...((json['modulesMasques'] as List?) ?? const []).cast<String>(),
      },
      users: rows('utilisateurs').map(erpUserFromJson).toList(),
      clients: clients,
      prestataires: prestataires,
      comptes: rows('comptes').map(planAccountFromJson).toList(),
      journaux: rows('journaux').map(journalFromJson).toList(),
      voyages: rows('voyages').map(voyageFromJson).toList(),
      modesReglement: ((json['modesReglement'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(modeReglementFromJson)
          .toList(),
      typesFrais: ((json['typesFrais'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(typeFraisFromJson)
          .toList(),
      facturesTransitaire: ((json['facturesTransitaire'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(factureTransitaireFromJson)
          .toList(),
      facturesTransporteur:
          ((json['facturesTransporteur'] as List?) ?? const [])
              .cast<Map<String, dynamic>>()
              .map(factureTransporteurFromJson)
              .toList(),
      affectationsVoyage: ((json['affectationsVoyage'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(affectationVoyageFromJson)
          .toList(),
      agentsVoyage: ((json['agentsVoyage'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(agentVoyageFromJson)
          .toList(),
      facturesAgent: ((json['facturesAgent'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(factureAgentFromJson)
          .toList(),
      bonsCaisse: ((json['bonsCaisse'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(bonCaisseFromJson)
          .toList(),
      caisseMouvements:
          (((json['caisse'] as Map?)?['mouvements'] as List?) ?? const [])
              .cast<Map<String, dynamic>>()
              .map(caisseMouvementFromJson)
              .toList(),
      caisseClotures:
          (((json['caisse'] as Map?)?['clotures'] as List?) ?? const [])
              .cast<Map<String, dynamic>>()
              .map(caisseClotureFromJson)
              .toList(),
      caisseParametres: caisseParametresFromJson(
        (json['caisse'] as Map?)?['parametres'] as Map<String, dynamic>?,
      ),
      suiviDossiers: suivi('dossiers').map(suiviDossierFromJson).toList(),
      suiviConteneurs: suivi('conteneurs').map(suiviConteneurFromJson).toList(),
      facturesGroupees: [
        for (final f in json['facturesGroupees'] as List? ?? const [])
          factureGroupeeFromJson(f as Map<String, dynamic>),
      ],
      visaParametres: visaParametresFromJson(
        (json['visaBons'] as Map?)?['parametres'] as Map<String, dynamic>?,
      ),
      agentsVisa: (((json['visaBons'] as Map?)?['agents'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(agentVoyageFromJson)
          .toList(),
      suiviParametres: suiviParametresFromJson(
        (json['suivi'] as Map?)?['parametres'] as Map<String, dynamic>?,
      ),
      agentsSuivi: suivi('agents').map(agentVoyageFromJson).toList(),
      suiviAppels: suivi('appels').map(suiviAppelFromJson).toList(),
      dossiers: _rememberDossiers([
        for (final dossier in rows('dossiers'))
          dossierFromJson(
            dossier,
            clients: clientsById,
            prestataires: prestatairesById,
          ),
      ]),
    );
  }

  List<TransitDossier> _rememberDossiers(List<TransitDossier> dossiers) {
    _dossiersById
      ..clear()
      ..addAll({for (final d in dossiers) d.id: d});
    return dossiers;
  }

  @override
  Future<void> logout() async {
    if (_token == null) return;
    try {
      await _send('POST', '/auth/deconnexion');
    } on ErpBackendException {
      // La session expirera d'elle-même côté serveur.
    } finally {
      _token = null;
    }
  }

  @override
  Future<void> saveUser(ErpUser user) =>
      _send('PUT', '/utilisateurs/${_segment(user.id)}', erpUserToJson(user));

  @override
  Future<Set<String>> masquerModule(
    String module, {
    required bool masque,
  }) async {
    final json = await _send('PUT', '/modules-masques/${_segment(module)}', {
      'masque': masque,
    });
    return {...(json['modulesMasques'] as List).cast<String>()};
  }

  @override
  Future<void> saveMyPhoto(String? photo) =>
      _send('PUT', '/moi/photo', {'photo': photo});

  @override
  Future<void> saveClient(Client client) =>
      _send('PUT', '/clients/${_segment(client.id)}', clientToJson(client));

  @override
  Future<void> savePrestataire(Prestataire prestataire) => _send(
    'PUT',
    '/prestataires/${_segment(prestataire.id)}',
    prestataireToJson(prestataire),
  );

  @override
  Future<void> saveAccount(PlanAccount account) => _send(
    'PUT',
    '/comptes/${_segment(account.id)}',
    planAccountToJson(account),
  );

  @override
  Future<void> deleteAccount(PlanAccount account) =>
      _send('DELETE', '/comptes/${_segment(account.id)}');

  @override
  Future<void> saveJournal(JournalCode journal, {String? previousCode}) =>
      _send(
        'PUT',
        '/journaux/${_segment(previousCode ?? journal.code)}',
        journalToJson(journal),
      );

  @override
  Future<void> saveVoyage(Voyage voyage) =>
      _send('PUT', '/voyages/${_segment(voyage.id)}', voyageToJson(voyage));

  @override
  Future<void> saveModeReglement(ModeReglement mode) => _send(
    'PUT',
    '/modes-reglement/${_segment(mode.id)}',
    modeReglementToJson(mode),
  );

  @override
  Future<void> deleteModeReglement(ModeReglement mode) =>
      _send('DELETE', '/modes-reglement/${_segment(mode.id)}');

  @override
  Future<PlanAccount?> saveTypeFrais(TypeFrais type) async {
    final json =
        await _send(
              'PUT',
              '/types-frais/${_segment(type.id)}',
              typeFraisToJson(type),
            )
            as Map<String, dynamic>;
    final saved = typeFraisFromJson(json['type'] as Map<String, dynamic>);
    type
      ..numero = saved.numero
      ..libelle = saved.libelle
      ..compte = saved.compte;
    final created = json['compteCree'] as Map<String, dynamic>?;
    return created == null ? null : planAccountFromJson(created);
  }

  @override
  Future<void> deleteTypeFrais(TypeFrais type) =>
      _send('DELETE', '/types-frais/${_segment(type.id)}');

  @override
  Future<void> saveFactureTransitaire(FactureTransitaire facture) async {
    final result = await _send(
      'PUT',
      '/factures-transitaire/${_segment(facture.id)}',
      factureTransitaireToJson(facture),
    );
    facture
      ..version = (result['version'] as num).toInt()
      ..numero = (result['numero'] as num?)?.toInt() ?? facture.numero;
  }

  @override
  Future<void> deleteFactureTransitaire(FactureTransitaire facture) =>
      _send('DELETE', '/factures-transitaire/${_segment(facture.id)}');

  @override
  Future<void> saveFactureTransporteur(FactureTransporteur facture) async {
    final result = await _send(
      'PUT',
      '/factures-transporteur/${_segment(facture.id)}',
      factureTransporteurToJson(facture),
    );
    facture
      ..version = (result['version'] as num).toInt()
      ..numero = (result['numero'] as num?)?.toInt() ?? facture.numero;
  }

  @override
  Future<void> deleteFactureTransporteur(FactureTransporteur facture) =>
      _send('DELETE', '/factures-transporteur/${_segment(facture.id)}');

  @override
  Future<void> saveAffectationVoyage(
    AffectationVoyage affectation, {
    bool valider = false,
  }) async {
    final result = await _send(
      'PUT',
      '/voyage-affectations/${_segment(affectation.id)}',
      affectationVoyageToJson(affectation, valider: valider),
    );
    applyAffectationVoyageJson(affectation, result as Map<String, dynamic>);
  }

  @override
  Future<void> deleteAffectationVoyage(AffectationVoyage affectation) =>
      _send('DELETE', '/voyage-affectations/${_segment(affectation.id)}');

  @override
  Future<String?> photoT1(AffectationVoyage affectation) async {
    final result = await _send(
      'GET',
      '/voyage-affectations/${_segment(affectation.id)}/t1',
    );
    return (result as Map<String, dynamic>)['image'] as String?;
  }

  @override
  Future<SuiviDossier> saveSuiviDossier(
    SuiviDossier suivi, {
    required bool telexConfirme,
  }) async => suiviDossierFromJson(
    await _send('PUT', '/suivi/${_segment(suivi.dossierId)}', {
          'compagnie': suivi.compagnie,
          'typeDocument': suivi.document.name,
          'telexConfirme': telexConfirme,
          'declareeLe': suivi.declareeLe,
          'badLe': suivi.badLe,
          'dateArrivee': suivi.dateArrivee,
          'joursFranchise': suivi.joursFranchise,
          'observations': suivi.observations,
          'version': suivi.version,
        })
        as Map<String, dynamic>,
  );

  @override
  Future<SuiviDossier> attribuerDossier(
    SuiviDossier suivi,
    String responsableId,
  ) async => suiviDossierFromJson(
    await _send('PUT', '/suivi/${_segment(suivi.dossierId)}/responsable', {
          'responsableId': responsableId,
        })
        as Map<String, dynamic>,
  );

  @override
  Future<void> saveSuiviParametres(SuiviParametres parametres) =>
      _send('PUT', '/suivi-parametres', {
        'facturationId': parametres.facturationId,
        'clotureId': parametres.clotureId,
      });

  @override
  Future<SuiviConteneur> saveSuiviConteneur(
    SuiviConteneur suivi,
  ) async => suiviConteneurFromJson(
    await _send(
          'PUT',
          '/suivi/${_segment(suivi.dossierId)}/conteneurs/${_segment(suivi.numero)}',
          {
            'dateChargement': suivi.dateChargement,
            'dateRetour': suivi.dateRetour,
            'plaque': suivi.plaque,
            'chauffeur': suivi.chauffeur,
            'telephone': suivi.telephone,
            'version': suivi.version,
          },
        )
        as Map<String, dynamic>,
  );

  @override
  Future<SuiviAppel> noterAppel(
    String dossierId,
    String numero,
    String reponse,
  ) async => suiviAppelFromJson(
    await _send(
          'POST',
          '/suivi/${_segment(dossierId)}/conteneurs/${_segment(numero)}/appels',
          {'reponse': reponse},
        )
        as Map<String, dynamic>,
  );

  @override
  Future<FactureGroupee> saveFactureGroupee(
    FactureGroupee facture,
    Map<TransitDossier, List<InvoiceLine>> lignes,
  ) async {
    final result = await _send(
      'PUT',
      '/factures-groupees/${_segment(facture.id)}',
      {
        'reference': facture.reference,
        'societeId': facture.societeId,
        'dateEmission': facture.dateEmission,
        'observations': facture.observations,
        'version': facture.version,
        'dossiers': [
          for (final MapEntry(key: dossier, value: l) in lignes.entries)
            {
              'dossierId': dossier.id,
              'version': dossier.version,
              'lignes': l.map(invoiceLineToJson).toList(),
            },
        ],
      },
    );
    final saved = _appliquerFactureGroupee(facture, lignes);
    final versions = {
      for (final d in result['dossiers'] as List)
        d['id'] as String: (d['version'] as num).toInt(),
    };
    for (final d in lignes.keys) {
      d.version = versions[d.id] ?? d.version;
    }
    return saved;
  }

  @override
  Future<void> saveFactureAgent(FactureAgent facture) async {
    final result = await _send(
      'PUT',
      '/factures-agent/${_segment(facture.id)}',
      factureAgentToJson(facture),
    );
    facture
      ..version = (result['version'] as num).toInt()
      ..numero = (result['numero'] as num?)?.toInt() ?? facture.numero
      ..montant = _numOf(result['montant'], facture.montant);
  }

  @override
  Future<void> deleteFactureAgent(FactureAgent facture) =>
      _send('DELETE', '/factures-agent/${_segment(facture.id)}');

  @override
  Future<void> saveBonCaisse(BonCaisse bon) async {
    final result =
        await _send(
              'PUT',
              '/bons-caisse/${_segment(bon.id)}',
              bonCaisseToJson(bon),
            )
            as Map<String, dynamic>;
    bon
      ..version = (result['version'] as num).toInt()
      ..numero = (result['numero'] as num?)?.toInt() ?? bon.numero;
    // Compte et libellé repris du type de frais par le serveur.
    final lines = (result['lignes'] as List?) ?? const [];
    for (final (i, l) in lines.indexed) {
      if (i >= bon.lignes.length) break;
      bon.lignes[i]
        ..compte = l['compte'] as String? ?? bon.lignes[i].compte
        ..libelle = l['libelle'] as String? ?? bon.lignes[i].libelle;
    }
  }

  @override
  Future<void> deleteBonCaisse(BonCaisse bon) =>
      _send('DELETE', '/bons-caisse/${_segment(bon.id)}');

  @override
  Future<void> viserBonCaisse(
    BonCaisse bon,
    String action, {
    String motif = '',
  }) async {
    final r =
        await _send('POST', '/bons-caisse/${_segment(bon.id)}/visa', {
              'action': action,
              'motif': motif,
              'version': bon.version,
            })
            as Map<String, dynamic>;
    bon
      ..version = (r['version'] as num).toInt()
      ..viseLe = r['viseLe'] as String
      ..visePar = r['visePar'] as String
      ..valideLe = r['valideLe'] as String
      ..validePar = r['validePar'] as String
      ..refuseLe = r['refuseLe'] as String
      ..refusePar = r['refusePar'] as String
      ..refuseMotif = r['refuseMotif'] as String;
  }

  @override
  Future<void> saveVisaParametres(VisaParametres parametres) =>
      _send('PUT', '/visa-bons/parametres', {
        'visaFraisId': parametres.visaFraisId,
        'visaAdminId': parametres.visaAdminId,
        'validationId': parametres.validationId,
      });

  @override
  Future<void> saveCaisseParametres(CaisseParametres parametres) => _send(
    'PUT',
    '/caisse/parametres',
    {'principale': parametres.principale, 'depenses': parametres.depenses},
  );

  @override
  Future<ErpData> preparerCaisses() async {
    await _send('POST', '/caisse/preparation', const {});
    return reload();
  }

  @override
  Future<CaisseMouvement> encaisser({
    required TransitDossier dossier,
    required String statut,
    required double montant,
    String modePaiement = '',
    String observations = '',
  }) async {
    final result =
        await _send('POST', '/caisse/encaissements', {
              'id': newLocalId('rc'),
              'dossierId': dossier.id,
              'statut': statut,
              'montant': montant,
              'modePaiement': modePaiement,
              'observations': observations,
            })
            as Map<String, dynamic>;
    dossier
      ..operations.add(
        dossierOperationFromJson(result['operation'] as Map<String, dynamic>),
      )
      ..version = (result['version'] as num).toInt();
    return caisseMouvementFromJson(result['mouvement'] as Map<String, dynamic>);
  }

  @override
  Future<CaisseMouvement> payerBonCaisse(BonCaisse bon) async {
    final result =
        await _send('POST', '/caisse/bons/${_segment(bon.id)}/paiement', {
              'id': newLocalId('pb'),
            })
            as Map<String, dynamic>;
    bon
      ..version = (result['version'] as num).toInt()
      ..codeJournal = result['codeJournal'] as String? ?? bon.codeJournal;
    return caisseMouvementFromJson(result['mouvement'] as Map<String, dynamic>);
  }

  @override
  Future<CaisseMouvement> virementCaisse({
    required String type,
    required double montant,
    String observations = '',
  }) async {
    final result =
        await _send('POST', '/caisse/virements', {
              'id': newLocalId('vir'),
              'type': type,
              'montant': montant,
              'observations': observations,
            })
            as Map<String, dynamic>;
    return caisseMouvementFromJson(result['mouvement'] as Map<String, dynamic>);
  }

  @override
  Future<CaisseMouvement> alimenterCaisse({
    required String caisse,
    required double montant,
    required String journalSource,
    required String libelle,
    required String date,
  }) async {
    final result =
        await _send('POST', '/caisse/alimentations', {
              'id': newLocalId('al'),
              'caisse': caisse,
              'montant': montant,
              'journalSource': journalSource,
              'libelle': libelle,
              'date': date,
            })
            as Map<String, dynamic>;
    return caisseMouvementFromJson(result['mouvement'] as Map<String, dynamic>);
  }

  @override
  Future<void> receptionnerVirement(CaisseMouvement virement) async {
    final result =
        await _send(
              'POST',
              '/caisse/virements/${_segment(virement.id)}/reception',
            )
            as Map<String, dynamic>;
    final saved = caisseMouvementFromJson(
      result['mouvement'] as Map<String, dynamic>,
    );
    virement
      ..receptionneLe = saved.receptionneLe
      ..receptionnePar = saved.receptionnePar;
  }

  @override
  Future<void> annulerMouvementCaisse(
    CaisseMouvement mouvement, {
    TransitDossier? dossier,
  }) async {
    final result =
        await _send('DELETE', '/caisse/mouvements/${_segment(mouvement.id)}')
            as Map<String, dynamic>;
    if (dossier != null && result['version'] != null) {
      dossier
        ..operations.removeWhere((o) => o.id == mouvement.operationUid)
        ..version = (result['version'] as num).toInt();
    }
  }

  @override
  Future<void> rouvrirCaisse(String caisse) =>
      _send('POST', '/caisse/clotures/annulation', {'caisse': caisse});

  @override
  Future<void> imputerEncaissement(
    CaisseMouvement mouvement, {
    required List<(TransitDossier, double)> imputations,
    required String codeJournal,
  }) async {
    final result =
        await _send(
              'POST',
              '/caisse/encaissements/${_segment(mouvement.id)}/imputation',
              {
                'codeJournal': codeJournal,
                'imputations': [
                  for (final (d, montant) in imputations)
                    {'dossierId': d.id, 'montant': montant},
                ],
              },
            )
            as Map<String, dynamic>;
    final dossiers = {for (final (d, _) in imputations) d.id: d};
    final origine = _dossiersById[mouvement.dossierId];
    if (origine != null) dossiers[origine.id] = origine;
    origine?.operations.removeWhere((o) => o.id == mouvement.operationUid);
    for (final entry in (result['operations'] as List)) {
      dossiers[entry['dossierId']]?.operations.add(
        dossierOperationFromJson(entry['operation'] as Map<String, dynamic>),
      );
    }
    for (final entry in (result['dossiers'] as List)) {
      dossiers[entry['id']]?.version = (entry['version'] as num).toInt();
    }
    final saved = caisseMouvementFromJson(
      result['mouvement'] as Map<String, dynamic>,
    );
    mouvement
      ..imputeLe = saved.imputeLe
      ..imputePar = saved.imputePar;
  }

  // Dossiers chargés, pour mettre à jour ceux touchés par une imputation.
  final Map<String, TransitDossier> _dossiersById = {};

  @override
  Future<CaisseCloture> cloturerCaisse(String caisse) async =>
      caisseClotureFromJson(
        await _send('POST', '/caisse/clotures', {'caisse': caisse})
            as Map<String, dynamic>,
      );

  static double _numOf(Object? value, double fallback) =>
      (value as num?)?.toDouble() ?? fallback;

  @override
  Future<MiseAJourResultat> miseAJourComptable({
    required String du,
    required String au,
    required List<String> categories,
  }) async {
    final json =
        await _send('POST', '/comptabilite/mise-a-jour', {
              'du': du,
              'au': au,
              'categories': categories,
            })
            as Map<String, dynamic>;
    return MiseAJourResultat(
      (json['ecritures'] as num).toInt(),
      {
        for (final entry
            in (json['categories'] as Map<String, dynamic>).entries)
          entry.key: (
            ((entry.value as Map)['ecritures'] as num).toInt(),
            ((entry.value as Map)['montant'] as num).toDouble(),
          ),
      },
      ((json['ignores'] as List?) ?? const []).cast<String>(),
    );
  }

  @override
  Future<JournauxSynthese> journauxComptables(int annee) async {
    final json =
        await _send('GET', '/comptabilite/journaux?annee=$annee')
            as Map<String, dynamic>;
    final last = json['derniereMiseAJour'] as Map<String, dynamic>?;
    return JournauxSynthese(
      [
        for (final p in (json['periodes'] as List).cast<Map<String, dynamic>>())
          JournalPeriode(
            journal: p['journal'] as String,
            mois: p['mois'] as String,
            ecritures: (p['ecritures'] as num).toInt(),
            debit: (p['debit'] as num).toDouble(),
            credit: (p['credit'] as num).toDouble(),
          ),
      ],
      last == null
          ? ''
          : 'Dernière mise à jour le ${last['le']} par ${last['auteur']} '
                '(du ${last['du']} au ${last['au']}, ${last['ecritures']} écritures)',
    );
  }

  @override
  Future<List<BalanceLigne>> balanceComptes({
    required String du,
    required String au,
    String? compteDu,
    String? compteAu,
    String? journalDu,
    String? journalAu,
  }) async {
    final query = Uri(
      queryParameters: {
        'du': du,
        'au': au,
        'compteDu': ?compteDu,
        'compteAu': ?compteAu,
        'journalDu': ?journalDu,
        'journalAu': ?journalAu,
      },
    ).query;
    final rows = await _send('GET', '/comptabilite/balance?$query') as List;
    return [
      for (final r in rows.cast<Map<String, dynamic>>())
        BalanceLigne(
          compte: r['compte'] as String? ?? '',
          intitule: r['intitule'] as String? ?? '',
          debit: (r['debit'] as num).toDouble(),
          credit: (r['credit'] as num).toDouble(),
          solde: (r['solde'] as num).toDouble(),
        ),
    ];
  }

  @override
  Future<List<EcritureLigne>> ecritures(String journal, String mois) async {
    final rows =
        await _send(
              'GET',
              '/comptabilite/ecritures?journal=${Uri.encodeQueryComponent(journal)}&mois=$mois',
            )
            as List;
    return [
      for (final r in rows.cast<Map<String, dynamic>>())
        _ecritureLigneFromJson(r),
    ];
  }

  @override
  Future<EcritureLigne> ajouterLigneEcriture({
    required String journal,
    required String date,
    required String piece,
    String numeroFacture = '',
    String reference = '',
    required String compte,
    String tiers = '',
    required String libelle,
    double debit = 0,
    double credit = 0,
  }) async => _ecritureLigneFromJson(
    await _send('POST', '/comptabilite/ecritures/lignes', {
          'journal': journal,
          'date': date,
          'piece': piece,
          'numeroFacture': numeroFacture,
          'reference': reference,
          'compte': compte,
          'tiers': tiers,
          'libelle': libelle,
          'debit': debit,
          'credit': credit,
        })
        as Map<String, dynamic>,
  );

  @override
  Future<void> supprimerLigneEcriture(EcritureLigne ligne) =>
      _send('DELETE', '/comptabilite/ecritures/lignes/${ligne.ligne}');

  @override
  Future<void> supprimerElement(String type, String id) => _send(
    'DELETE',
    '/administration/elements/${_segment(type)}/${_segment(id)}',
  );

  @override
  Future<void> saveDossier(TransitDossier dossier) async {
    final result = await _send(
      'PUT',
      '/dossiers/${_segment(dossier.id)}',
      dossierToJson(dossier),
    );
    dossier
      ..version = (result['version'] as num).toInt()
      ..numero = (result['numero'] as num?)?.toInt() ?? dossier.numero
      ..auteurSaisie = result['auteurSaisie'] as String? ?? dossier.auteurSaisie
      ..dateSaisie = result['dateSaisie'] as String? ?? dossier.dateSaisie;
  }

  @override
  Future<void> deleteDossier(TransitDossier dossier) =>
      _send('DELETE', '/dossiers/${_segment(dossier.id)}');
}

// Même résultat que le serveur sur les factures clients des dossiers.
FactureGroupee _appliquerFactureGroupee(
  FactureGroupee f,
  Map<TransitDossier, List<InvoiceLine>> lignes,
) {
  for (final (i, MapEntry(key: d, value: l)) in lignes.entries.indexed) {
    d.factureClient
      ..reference = '${f.reference}-${'${i + 1}'.padLeft(2, '0')}'
      ..description = 'Facture groupée ${f.reference}'
      ..observations = f.observations
      ..lignes = l
      ..montant = l.fold(0, (s, ligne) => s + ligne.total)
      ..statut = 'Clôturée'
      ..dateEmission = f.dateEmission;
  }
  return FactureGroupee(
    id: f.id,
    reference: f.reference,
    societeId: f.societeId,
    dateEmission: f.dateEmission,
    observations: f.observations,
    auteur: f.auteur,
    version: f.version + 1,
    dossierIds: [for (final d in lignes.keys) d.id],
  );
}

// Version sans serveur, utilisée par les tests automatiques.
class MemoryErpBackend implements ErpBackend {
  final List<ErpUser> users;
  final List<Client> clients = [];
  final List<Prestataire> prestataires = [];
  final List<PlanAccount> comptes = [];
  final List<JournalCode> journaux = [];
  final List<Voyage> voyages = [];
  final List<TransitDossier> dossiers = [];
  final List<ModeReglement> modesReglement = [];
  final List<TypeFrais> typesFrais = [];
  final List<FactureTransitaire> facturesTransitaire = [];
  final List<FactureTransporteur> facturesTransporteur = [];
  final List<AffectationVoyage> affectationsVoyage = [];
  final List<AgentVoyage> agentsVoyage = [];
  final List<FactureAgent> facturesAgent = [];
  final List<BonCaisse> bonsCaisse = [];
  final List<CaisseMouvement> caisseMouvements = [];
  final List<CaisseCloture> caisseClotures = [];
  final List<SuiviDossier> suiviDossiers = [];
  final List<SuiviConteneur> suiviConteneurs = [];
  final List<SuiviAppel> suiviAppels = [];
  final List<FactureGroupee> facturesGroupees = [];
  final List<AgentVoyage> agentsSuivi = [];
  SuiviParametres suiviParametres = const SuiviParametres();
  VisaParametres visaParametres = const VisaParametres();
  final List<AgentVoyage> agentsVisa = [];
  final Set<String> modulesMasques = {};
  final CaisseParametres caisseParametres = CaisseParametres();
  final Map<String, String> photosT1 = {};
  final Map<String, String> _passwords = {};

  MemoryErpBackend({String adminPassword = '1234'})
    : users = [
        ErpUser(
          id: 'admin',
          name: 'Administrateur',
          login: 'admin',
          password: '',
          role: 'Administrateur',
          accessModules: {
            'Gestion',
            'Prestataire & Client',
            'Factures',
            'Recouvrement',
            'Dossier',
            'Transport',
            'Comptabilité',
            'RH & Paie',
            'Frontière',
            'Bureau DD',
            'Enquête',
            'Dépenses & Frais',
            'Caisse',
            'Suivi logistique',
          },
        ),
      ] {
    _passwords['admin'] = adminPassword;
  }

  static void _upsert<T>(List<T> list, T item, bool Function(T) same) {
    final index = list.indexWhere(same);
    if (index < 0) {
      list.add(item);
    } else {
      list[index] = item;
    }
  }

  ErpUser? _user;

  @override
  Future<ErpData> login(String identifiant, String motDePasse) async {
    final key = identifiant.trim().toLowerCase();
    final user = users.where((u) => u.login.toLowerCase() == key).firstOrNull;
    if (user == null || _passwords[user.id] != motDePasse) {
      throw const ErpBackendException(
        'Identifiant ou mot de passe incorrect.',
        status: 401,
      );
    }
    _user = user;
    return reload();
  }

  @override
  Future<ErpData> reload() async {
    final user = _user!;
    final ouverts = estSuperAdmin(user.role)
        ? user.accessModules
        : user.accessModules.difference(modulesMasques);
    return ErpData(
      user: ErpUser(
        id: user.id,
        name: user.name,
        login: user.login,
        password: '',
        role: user.role,
        accessModules: ouverts,
        photo: user.photo,
      ),
      modulesMasques: {...modulesMasques},
      users: estAdministrateur(user.role) ? [...users] : [],
      clients: [...clients],
      prestataires: [...prestataires],
      comptes: [...comptes],
      journaux: [...journaux],
      voyages: [...voyages],
      dossiers: [...dossiers],
      modesReglement: [...modesReglement],
      typesFrais: [...typesFrais],
      facturesTransitaire: [...facturesTransitaire],
      facturesTransporteur: [...facturesTransporteur],
      affectationsVoyage: [...affectationsVoyage],
      agentsVoyage: [...agentsVoyage],
      facturesAgent: [...facturesAgent],
      bonsCaisse: [...bonsCaisse],
      caisseMouvements: [...caisseMouvements],
      caisseClotures: [...caisseClotures],
      suiviDossiers: [...suiviDossiers],
      suiviConteneurs: [...suiviConteneurs],
      suiviAppels: [...suiviAppels],
      facturesGroupees: [...facturesGroupees],
      agentsSuivi: [...agentsSuivi],
      suiviParametres: suiviParametres,
      visaParametres: visaParametres,
      agentsVisa: [...agentsVisa],
      caisseParametres: CaisseParametres(
        principale: caisseParametres.principale,
        depenses: caisseParametres.depenses,
      ),
    );
  }

  @override
  Future<FactureGroupee> saveFactureGroupee(
    FactureGroupee facture,
    Map<TransitDossier, List<InvoiceLine>> lignes,
  ) async {
    final saved = _appliquerFactureGroupee(facture, lignes);
    for (final d in lignes.keys) {
      d.version += 1;
    }
    _upsert(facturesGroupees, saved, (f) => f.id == saved.id);
    return saved;
  }

  @override
  Future<SuiviDossier> saveSuiviDossier(
    SuiviDossier suivi, {
    required bool telexConfirme,
  }) async {
    final saved = SuiviDossier(
      dossierId: suivi.dossierId,
      compagnie: suivi.compagnie,
      document: suivi.document,
      declareeLe: suivi.declareeLe,
      badLe: suivi.badLe,
      telexLe: !telexConfirme
          ? ''
          : suivi.telexConfirme
          ? suivi.telexLe
          : DateFormat('dd/MM/yyyy').format(DateTime.now()),
      telexPar: !telexConfirme
          ? ''
          : suivi.telexConfirme
          ? suivi.telexPar
          : _user?.name ?? '',
      dateArrivee: suivi.dateArrivee,
      joursFranchise: suivi.joursFranchise,
      observations: suivi.observations,
      responsableId: suivi.responsableId,
      version: suivi.version + 1,
    );
    _upsert(suiviDossiers, saved, (s) => s.dossierId == saved.dossierId);
    return saved;
  }

  @override
  Future<SuiviDossier> attribuerDossier(
    SuiviDossier suivi,
    String responsableId,
  ) async {
    final saved = SuiviDossier(
      dossierId: suivi.dossierId,
      compagnie: suivi.compagnie,
      document: suivi.document,
      telexLe: suivi.telexLe,
      telexPar: suivi.telexPar,
      declareeLe: suivi.declareeLe,
      badLe: suivi.badLe,
      dateArrivee: suivi.dateArrivee,
      joursFranchise: suivi.joursFranchise,
      observations: suivi.observations,
      responsableId: responsableId,
      version: suivi.version + 1,
    );
    _upsert(suiviDossiers, saved, (s) => s.dossierId == saved.dossierId);
    return saved;
  }

  @override
  Future<void> saveSuiviParametres(SuiviParametres parametres) async =>
      suiviParametres = parametres;

  @override
  Future<SuiviConteneur> saveSuiviConteneur(SuiviConteneur suivi) async {
    final saved = SuiviConteneur(
      dossierId: suivi.dossierId,
      numero: suivi.numero,
      dateChargement: suivi.dateChargement,
      dateRetour: suivi.dateRetour,
      plaque: suivi.plaque.toUpperCase(),
      chauffeur: suivi.chauffeur,
      telephone: suivi.telephone,
      version: suivi.version + 1,
    );
    _upsert(
      suiviConteneurs,
      saved,
      (s) => s.dossierId == saved.dossierId && s.numero == saved.numero,
    );
    return saved;
  }

  @override
  Future<SuiviAppel> noterAppel(
    String dossierId,
    String numero,
    String reponse,
  ) async {
    final appel = SuiviAppel(
      dossierId: dossierId,
      numero: numero,
      reponse: reponse,
      auteur: _user?.name ?? '',
      date: DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now()),
    );
    suiviAppels.add(appel);
    return appel;
  }

  @override
  Future<void> logout() async {}

  @override
  Future<void> saveUser(ErpUser user) async {
    if (user.password.isNotEmpty) _passwords[user.id] = user.password;
    _upsert(users, user, (u) => u.id == user.id);
  }

  @override
  Future<Set<String>> masquerModule(
    String module, {
    required bool masque,
  }) async {
    masque ? modulesMasques.add(module) : modulesMasques.remove(module);
    return {...modulesMasques};
  }

  @override
  Future<void> saveMyPhoto(String? photo) async {
    _user!.photo = photo;
  }

  @override
  Future<void> saveClient(Client client) async =>
      _upsert(clients, client, (c) => c.id == client.id);

  @override
  Future<void> savePrestataire(Prestataire prestataire) async =>
      _upsert(prestataires, prestataire, (p) => p.id == prestataire.id);

  @override
  Future<void> saveAccount(PlanAccount account) async =>
      _upsert(comptes, account, (a) => a.id == account.id);

  @override
  Future<void> deleteAccount(PlanAccount account) async =>
      comptes.removeWhere((a) => a.id == account.id);

  @override
  Future<void> saveJournal(JournalCode journal, {String? previousCode}) async =>
      _upsert(
        journaux,
        journal,
        (j) => j.code == (previousCode ?? journal.code),
      );

  @override
  Future<void> saveVoyage(Voyage voyage) async =>
      _upsert(voyages, voyage, (v) => v.id == voyage.id);

  @override
  Future<void> saveModeReglement(ModeReglement mode) async =>
      _upsert(modesReglement, mode, (m) => m.id == mode.id);

  @override
  Future<void> deleteModeReglement(ModeReglement mode) async =>
      modesReglement.removeWhere((m) => m.id == mode.id);

  @override
  Future<PlanAccount?> saveTypeFrais(TypeFrais type) async {
    type.libelle = type.libelle.toUpperCase();
    PlanAccount? created;
    final previous = typesFrais.where((t) => t.id == type.id).firstOrNull;
    if (type.compteGeneral.isEmpty) {
      type.compte = '';
    } else if (!isGeneralAccountCode(type.compteGeneral)) {
      // Compte détaillé choisi : utilisé tel quel.
      type.compte = type.compteGeneral;
    } else if (previous?.compteGeneral != type.compteGeneral ||
        type.compte.isEmpty) {
      type.compte = nextSubAccountCode(type.compteGeneral, [
        ...comptes.map((c) => c.code),
      ]);
      created = PlanAccount(
        id: newLocalId('compte'),
        code: type.compte,
        libelle: type.libelle,
        nature: 'Charge',
      );
      comptes.add(created);
    }
    if (type.numero == 0) type.numero = typesFrais.length + 1;
    _upsert(typesFrais, type, (t) => t.id == type.id);
    return created;
  }

  @override
  Future<void> deleteTypeFrais(TypeFrais type) async =>
      typesFrais.removeWhere((t) => t.id == type.id);

  @override
  Future<void> saveFactureTransitaire(FactureTransitaire facture) async {
    final taken = {
      for (final f in facturesTransitaire)
        if (f.id != facture.id)
          for (final l in f.lignes)
            if (l.numeroConteneur.isNotEmpty) l.cleConteneur,
    };
    if (facture.lignes.any((l) => taken.contains(l.cleConteneur))) {
      throw const ErpBackendException(
        'Un des conteneurs est déjà facturé dans une autre facture transitaire.',
        status: 409,
      );
    }
    facture.version += 1;
    if (facture.numero == 0) facture.numero = facturesTransitaire.length + 1;
    _upsert(facturesTransitaire, facture, (f) => f.id == facture.id);
  }

  @override
  Future<void> deleteFactureTransitaire(FactureTransitaire facture) async =>
      facturesTransitaire.removeWhere((f) => f.id == facture.id);

  @override
  Future<void> saveFactureTransporteur(FactureTransporteur facture) async {
    final taken = {
      for (final f in facturesTransporteur)
        if (f.id != facture.id)
          for (final l in f.lignes)
            if (l.numeroConteneur.isNotEmpty) l.cleConteneur,
    };
    if (facture.lignes.any((l) => taken.contains(l.cleConteneur))) {
      throw const ErpBackendException(
        'Un des conteneurs est déjà facturé dans une autre facture transporteur.',
        status: 409,
      );
    }
    facture.version += 1;
    if (facture.numero == 0) facture.numero = facturesTransporteur.length + 1;
    _upsert(facturesTransporteur, facture, (f) => f.id == facture.id);
  }

  @override
  Future<void> deleteFactureTransporteur(FactureTransporteur facture) async =>
      facturesTransporteur.removeWhere((f) => f.id == facture.id);

  @override
  Future<void> saveAffectationVoyage(
    AffectationVoyage affectation, {
    bool valider = false,
  }) async {
    if (affectationsVoyage.any(
      (a) =>
          a.id != affectation.id &&
          a.voyageCle == affectation.voyageCle &&
          a.module == affectation.module,
    )) {
      throw const ErpBackendException(
        'Ce voyage est déjà affecté à ce module.',
        status: 409,
      );
    }
    final stored = affectationsVoyage
        .where((a) => a.id == affectation.id)
        .firstOrNull;
    const previous = {'Bureau DD': 'Frontière', 'Enquête': 'Bureau DD'};
    final before = previous[affectation.module];
    if (stored == null &&
        before != null &&
        !affectationsVoyage.any(
          (a) =>
              a.voyageCle == affectation.voyageCle &&
              a.module == before &&
              a.estValide,
        )) {
      throw ErpBackendException(
        "Le voyage doit d'abord être validé par : $before.",
        status: 400,
      );
    }
    if (stored != null && stored.estValide && !identical(stored, affectation)) {
      throw const ErpBackendException(
        'Cette saisie est validée : elle ne peut plus être modifiée.',
        status: 409,
      );
    }
    final image = affectation.t1Image;
    if (image != null) {
      if (image.isEmpty) {
        photosT1.remove(affectation.id);
      } else {
        photosT1[affectation.id] = image;
      }
      affectation
        ..aT1 = image.isNotEmpty
        ..t1Image = null;
    }
    if (valider) {
      if (!affectation.estSaisi) {
        throw const ErpBackendException(
          'Saisissez au moins un frais avant de valider.',
          status: 400,
        );
      }
      affectation
        ..statut = 'Validé'
        ..validePar = _user?.name ?? ''
        ..valideLe = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    }
    affectation.version += 1;
    if (affectation.assignePar.isEmpty) {
      affectation.assignePar = _user?.name ?? '';
    }
    if (affectation.creeLe.isEmpty) {
      affectation.creeLe = DateFormat(
        'dd/MM/yyyy HH:mm',
      ).format(DateTime.now());
    }
    if (affectation.estSaisi && affectation.saisiPar.isEmpty) {
      affectation.saisiPar = _user?.name ?? '';
    }
    _upsert(affectationsVoyage, affectation, (a) => a.id == affectation.id);
  }

  @override
  Future<void> deleteAffectationVoyage(AffectationVoyage affectation) async =>
      affectationsVoyage.removeWhere((a) => a.id == affectation.id);

  @override
  Future<String?> photoT1(AffectationVoyage affectation) async =>
      photosT1[affectation.id];

  @override
  Future<void> saveFactureAgent(FactureAgent facture) async {
    final lines = affectationsVoyage
        .where((a) => facture.affectations.contains(a.id))
        .toList();
    if (lines.any((a) => a.factureId.isNotEmpty && a.factureId != facture.id)) {
      throw const ErpBackendException(
        'Une des saisies est déjà facturée dans une autre facture.',
        status: 409,
      );
    }
    for (final a in affectationsVoyage.where(
      (a) => a.factureId == facture.id,
    )) {
      a.factureId = '';
    }
    for (final a in lines) {
      a.factureId = facture.id;
    }
    facture
      ..montant = lines.fold(0, (s, a) => s + a.total)
      ..version += 1;
    if (facture.numero == 0) facture.numero = facturesAgent.length + 1;
    _upsert(facturesAgent, facture, (f) => f.id == facture.id);
  }

  @override
  Future<void> saveBonCaisse(BonCaisse bon) async {
    for (final l in bon.lignes) {
      final type = typesFrais.where((t) => t.id == l.typeFraisId).firstOrNull;
      if (type == null) continue;
      if (l.compte.isEmpty) l.compte = type.compte;
      if (l.libelle.isEmpty) l.libelle = type.libelle;
    }
    bon.version += 1;
    if (bon.numero == 0) {
      bon.numero = bonsCaisse.fold(0, (m, b) => math.max(m, b.numero)) + 1;
    }
    _upsert(bonsCaisse, bon, (b) => b.id == bon.id);
  }

  @override
  Future<void> deleteBonCaisse(BonCaisse bon) async {
    if (caisseMouvements.any((m) => m.bonId == bon.id)) {
      throw const ErpBackendException(
        'Ce bon de caisse est déjà payé par la caisse : il ne peut plus être modifié ni supprimé.',
        status: 409,
      );
    }
    bonsCaisse.removeWhere((b) => b.id == bon.id);
  }

  @override
  Future<void> viserBonCaisse(
    BonCaisse bon,
    String action, {
    String motif = '',
  }) async {
    final nom = _user?.name ?? 'Administrateur';
    final refus = action == 'refuser';
    bon.version += 1;
    if (action == 'valider') {
      bon
        ..valideLe = _todayFr
        ..validePar = nom;
      return;
    }
    bon
      ..viseLe = refus ? '' : _todayFr
      ..visePar = refus ? '' : nom
      ..valideLe = ''
      ..validePar = ''
      ..refuseLe = refus ? _todayFr : ''
      ..refusePar = refus ? nom : ''
      ..refuseMotif = motif;
  }

  @override
  Future<void> saveVisaParametres(VisaParametres parametres) async =>
      visaParametres = parametres;

  static String get _todayFr => DateFormat('dd/MM/yyyy').format(DateTime.now());

  void _verifierCaisse(String caisse) {
    if (caisseParametres.journalDe(caisse).isEmpty) {
      throw ErpBackendException(
        'Aucun journal n’est choisi pour la caisse ${caisse.toLowerCase()} : la Direction doit le définir dans « Paramètres des caisses ».',
        status: 409,
      );
    }
    if (caisseClotures.any((c) => c.caisse == caisse && c.date == _todayFr)) {
      throw ErpBackendException(
        'La caisse ${caisse.toLowerCase()} est clôturée aujourd’hui.',
        status: 409,
      );
    }
  }

  CaisseMouvement _mouvement(
    String type,
    double montant, {
    int recuNumero = 0,
    String dossierId = '',
    String operationUid = '',
    String statut = '',
    String modePaiement = '',
    String bonId = '',
    String observations = '',
    String caisse = '',
    String provenance = '',
    String journalSource = '',
    String caisseOrigine = '',
    String? date,
  }) {
    final m = CaisseMouvement(
      id: newLocalId('cm'),
      type: type,
      date: date ?? _todayFr,
      caisse: caisse,
      provenance: provenance,
      journalSource: journalSource,
      caisseOrigine: caisseOrigine,
      montant: montant,
      recuNumero: recuNumero,
      dossierId: dossierId,
      operationUid: operationUid,
      statutReglement: statut,
      modePaiement: modePaiement,
      bonId: bonId,
      observations: observations,
      auteur: _user?.name ?? '',
    );
    caisseMouvements.add(m);
    return m;
  }

  @override
  Future<void> saveCaisseParametres(CaisseParametres parametres) async {
    caisseParametres
      ..principale = parametres.principale
      ..depenses = parametres.depenses;
  }

  @override
  Future<ErpData> preparerCaisses() async {
    for (final (code, intitule, compte) in [
      ('CA', 'Caisse principale', '57110001'),
      ('CAD', 'Caisse des dépenses', '57110004'),
    ]) {
      if (journaux.any((j) => j.code == code)) continue;
      comptes.add(
        PlanAccount(
          id: 'compte-$compte',
          code: compte,
          libelle: intitule,
          nature: 'Caisse',
        ),
      );
      journaux.add(
        JournalCode(
          code: code,
          intitule: intitule,
          type: 'Caisse',
          compteTresorerie: compte,
        ),
      );
    }
    caisseParametres
      ..principale = 'CA'
      ..depenses = 'CAD';
    return reload();
  }

  @override
  Future<CaisseMouvement> encaisser({
    required TransitDossier dossier,
    required String statut,
    required double montant,
    String modePaiement = '',
    String observations = '',
  }) async {
    _verifierCaisse(caissePrincipale);
    final reste = dossier.soldeClient;
    if (!dossier.estFacture || reste <= 0) {
      throw const ErpBackendException('Facture non validée ou déjà soldée.');
    }
    final amount = statut == statutPaye ? reste : montant;
    if (amount <= 0 ||
        amount > reste ||
        (statut == statutCommencement && amount >= reste)) {
      throw const ErpBackendException('Montant invalide.', status: 400);
    }
    final numero =
        caisseMouvements.fold(0, (m, c) => math.max(m, c.recuNumero)) + 1;
    final recu = 'RC-${numero.toString().padLeft(5, '0')}';
    final operation = DossierOperation(
      type: DossierOperationType.clientPayment,
      titre: 'Reçu de caisse $recu',
      categorie: 'Règlement Client',
      montant: amount,
      date: DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now()),
      codeJournal: caisseParametres.principale,
      modePaiement: modePaiement,
      observations: '$statut • facture ${dossier.factureClient.reference}',
      auteur: _user?.name ?? '',
    );
    dossier
      ..operations.add(operation)
      ..version += 1;
    return _mouvement(
      CaisseMouvement.encaissement,
      amount,
      recuNumero: numero,
      dossierId: dossier.id,
      operationUid: operation.id,
      statut: statut,
      modePaiement: modePaiement,
      observations: observations,
    );
  }

  @override
  Future<CaisseMouvement> payerBonCaisse(BonCaisse bon) async {
    _verifierCaisse(caisseDepenses);
    if (caisseMouvements.any((m) => m.bonId == bon.id)) {
      throw ErpBackendException('Le bon ${bon.reference} est déjà payé.');
    }
    if (!bon.estValide) {
      throw ErpBackendException(
        'Le bon ${bon.reference} n’est pas encore visé et validé.',
        status: 409,
      );
    }
    if (bon.montant > soldeCaisse(caisseDepenses, caisseMouvements)) {
      throw const ErpBackendException(
        'Solde insuffisant dans la caisse des dépenses.',
        status: 409,
      );
    }
    bon
      ..codeJournal = caisseParametres.depenses
      ..version += 1;
    return _mouvement(CaisseMouvement.paiementBon, bon.montant, bonId: bon.id);
  }

  @override
  Future<CaisseMouvement> virementCaisse({
    required String type,
    required double montant,
    String observations = '',
  }) async {
    final source = type == CaisseMouvement.approvisionnement
        ? caissePrincipale
        : caisseDepenses;
    _verifierCaisse(
      caissePrincipale == source ? caisseDepenses : caissePrincipale,
    );
    _verifierCaisse(source);
    if (montant <= 0 || montant > soldeCaisse(source, caisseMouvements)) {
      throw ErpBackendException(
        'Solde insuffisant dans la caisse ${source.toLowerCase()}.',
        status: 409,
      );
    }
    return _mouvement(type, montant, observations: observations);
  }

  @override
  Future<CaisseMouvement> alimenterCaisse({
    required String caisse,
    required double montant,
    required String journalSource,
    required String libelle,
    required String date,
  }) async {
    final origine = [
      caissePrincipale,
      caisseDepenses,
    ].where((c) => caisseParametres.journalDe(c) == journalSource).firstOrNull;
    if (origine != null && montant > soldeCaisse(origine, caisseMouvements)) {
      throw const ErpBackendException('Solde insuffisant.', status: 409);
    }
    return _mouvement(
      CaisseMouvement.alimentation,
      montant,
      caisse: caisse,
      provenance: journalSource.isEmpty ? 'Direction' : '',
      journalSource: journalSource,
      caisseOrigine: origine ?? '',
      observations: libelle,
      recuNumero:
          caisseMouvements.fold(0, (m, c) => math.max(m, c.recuNumero)) + 1,
      date: date,
    );
  }

  @override
  Future<void> receptionnerVirement(CaisseMouvement virement) async {
    _verifierCaisse(virement.caisseDestination);
    virement
      ..receptionneLe = _todayFr
      ..receptionnePar = _user?.name ?? '';
  }

  @override
  Future<void> annulerMouvementCaisse(
    CaisseMouvement mouvement, {
    TransitDossier? dossier,
  }) async {
    final caisse = switch (mouvement.type) {
      CaisseMouvement.encaissement => caissePrincipale,
      CaisseMouvement.paiementBon => caisseDepenses,
      CaisseMouvement.alimentation => mouvement.caisse,
      _ => mouvement.caisseSource,
    };
    if (mouvement.estReceptionne ||
        mouvement.estImpute ||
        caisseClotures.any(
          (c) => c.caisse == caisse && c.date == mouvement.date,
        )) {
      throw const ErpBackendException(
        'Ce mouvement ne peut plus être annulé.',
        status: 409,
      );
    }
    caisseMouvements.removeWhere((m) => m.id == mouvement.id);
    if (dossier != null) {
      dossier
        ..operations.removeWhere((o) => o.id == mouvement.operationUid)
        ..version += 1;
    }
  }

  @override
  Future<void> rouvrirCaisse(String caisse) async {
    if (!estAdministrateur(_user?.role)) {
      throw const ErpBackendException(
        'Seul l’administrateur peut déclôturer une caisse.',
        status: 403,
      );
    }
    final last = caisseClotures.where((c) => c.caisse == caisse).lastOrNull;
    if (last != null) caisseClotures.remove(last);
  }

  @override
  Future<void> imputerEncaissement(
    CaisseMouvement mouvement, {
    required List<(TransitDossier, double)> imputations,
    required String codeJournal,
  }) async {
    final total = imputations.fold<double>(0, (s, i) => s + i.$2);
    if (mouvement.estImpute || (total - mouvement.montant).abs() > 0.001) {
      throw const ErpBackendException('Imputation invalide.', status: 400);
    }
    final origine = dossiers
        .where((d) => d.id == mouvement.dossierId)
        .firstOrNull;
    final ancienne = origine?.operations
        .where((o) => o.id == mouvement.operationUid)
        .firstOrNull;
    origine?.operations.remove(ancienne);
    for (final (n, (d, montant)) in imputations.indexed) {
      d.operations.add(
        DossierOperation(
          id: '${mouvement.id}-i${n + 1}',
          type: DossierOperationType.clientPayment,
          titre: ancienne?.titre ?? 'Reçu de caisse ${mouvement.recu}',
          categorie: 'Règlement Client',
          montant: montant,
          date: ancienne?.date ?? mouvement.date,
          codeJournal: codeJournal,
          modePaiement: mouvement.modePaiement,
          observations: 'Imputé par ${_user?.name ?? ''}',
          auteur: mouvement.auteur,
        ),
      );
      d.version += 1;
    }
    mouvement
      ..imputeLe = _todayFr
      ..imputePar = _user?.name ?? '';
  }

  @override
  Future<CaisseCloture> cloturerCaisse(String caisse) async {
    final today = _todayFr;
    if (caisseClotures.any((c) => c.caisse == caisse && c.date == today)) {
      throw const ErpBackendException(
        'Caisse déjà clôturée aujourd’hui.',
        status: 409,
      );
    }
    final events = evenementsCaisse(caisse, caisseMouvements);
    final duJour = events.where((e) => e.date == today);
    final cloture = CaisseCloture(
      caisse: caisse,
      date: today,
      recettes: duJour.fold(0, (s, e) => s + e.recette),
      depenses: duJour.fold(0, (s, e) => s + e.depense),
      solde: soldeCaisse(caisse, caisseMouvements),
      auteur: _user?.name ?? '',
    );
    caisseClotures.add(cloture);
    return cloture;
  }

  @override
  Future<void> deleteFactureAgent(FactureAgent facture) async {
    for (final a in affectationsVoyage.where(
      (a) => a.factureId == facture.id,
    )) {
      a.factureId = '';
    }
    facturesAgent.removeWhere((f) => f.id == facture.id);
  }

  // La version en mémoire n'a pas de comptabilité : rien à déverser.
  @override
  Future<MiseAJourResultat> miseAJourComptable({
    required String du,
    required String au,
    required List<String> categories,
  }) async => MiseAJourResultat(0, {for (final c in categories) c: (0, 0)}, []);

  @override
  Future<JournauxSynthese> journauxComptables(int annee) async =>
      const JournauxSynthese([], '');

  @override
  Future<List<EcritureLigne>> ecritures(String journal, String mois) async => [
    for (final l in lignesEcriture)
      if (l.$1 == journal &&
          l.$2.date.endsWith('/${mois.substring(5)}/${mois.substring(0, 4)}'))
        l.$2,
  ];

  // Lignes saisies à la main (journal, ligne).
  final List<(String, EcritureLigne)> lignesEcriture = [];

  @override
  Future<EcritureLigne> ajouterLigneEcriture({
    required String journal,
    required String date,
    required String piece,
    String numeroFacture = '',
    String reference = '',
    required String compte,
    String tiers = '',
    required String libelle,
    double debit = 0,
    double credit = 0,
  }) async {
    if ((debit > 0) == (credit > 0)) {
      throw const ErpBackendException(
        'Saisissez un montant au débit ou au crédit (pas les deux).',
        status: 400,
      );
    }
    final ligne = EcritureLigne(
      ecriture: lignesEcriture.length + 1,
      ligne: lignesEcriture.length + 1,
      date: date,
      piece: piece,
      libelle: libelle,
      compte: compte,
      libelleLigne: libelle,
      debit: debit,
      credit: credit,
      origine: 'manuel',
      auteur: _user?.name ?? '',
      numeroFacture: numeroFacture,
      reference: reference,
      tiers: tiers,
    );
    lignesEcriture.add((journal, ligne));
    return ligne;
  }

  @override
  Future<void> supprimerLigneEcriture(EcritureLigne ligne) async =>
      lignesEcriture.removeWhere((l) => l.$2.ligne == ligne.ligne);

  @override
  Future<void> supprimerElement(String type, String id) async {
    if (!estAdministrateur(_user?.role)) {
      throw const ErpBackendException(
        'Réservé à l’administrateur.',
        status: 403,
      );
    }
    switch (type) {
      case 'dossier':
        dossiers.removeWhere((d) => d.id == id);
        caisseMouvements.removeWhere((m) => m.dossierId == id);
      case 'client':
        final ids = dossiers
            .where((d) => d.client.id == id)
            .map((d) => d.id)
            .toSet();
        dossiers.removeWhere((d) => ids.contains(d.id));
        caisseMouvements.removeWhere((m) => ids.contains(m.dossierId));
        clients.removeWhere((c) => c.id == id);
      case 'prestataire':
        facturesTransitaire.removeWhere((f) => f.transitaireId == id);
        facturesTransporteur.removeWhere((f) => f.transporteurId == id);
        prestataires.removeWhere((p) => p.id == id);
      case 'facture-transitaire':
        facturesTransitaire.removeWhere((f) => f.id == id);
      case 'facture-transporteur':
        facturesTransporteur.removeWhere((f) => f.id == id);
      case 'facture-agent':
        facturesAgent.removeWhere((f) => f.id == id);
      case 'bon-caisse':
        caisseMouvements.removeWhere((m) => m.bonId == id);
        bonsCaisse.removeWhere((b) => b.id == id);
      case 'mouvement-caisse':
        caisseMouvements.removeWhere((m) => m.id == id);
    }
  }

  @override
  Future<List<BalanceLigne>> balanceComptes({
    required String du,
    required String au,
    String? compteDu,
    String? compteAu,
    String? journalDu,
    String? journalAu,
  }) async => const [];

  @override
  Future<void> saveDossier(TransitDossier dossier) async {
    dossier.version += 1;
    if (dossier.numero == 0) {
      dossier
        ..numero = dossiers.length + 1
        ..auteurSaisie = 'Administrateur';
    }
    _upsert(dossiers, dossier, (d) => d.id == dossier.id);
  }

  @override
  Future<void> deleteDossier(TransitDossier dossier) async =>
      dossiers.removeWhere((d) => d.id == dossier.id);
}
