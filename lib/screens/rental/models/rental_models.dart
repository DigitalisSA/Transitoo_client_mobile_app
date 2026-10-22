// lib/screens/rental/models/rental_models.dart
// Models for the TVS rental API — field names match the backend contract.

// ── Price estimation (catalogue, when dates are provided) ──
class RentalEstimation {
  final String modeTarification;
  final double montantTotal;
  final double? cautionMontant;
  final int? dureeJours;

  const RentalEstimation({
    required this.modeTarification,
    required this.montantTotal,
    this.cautionMontant,
    this.dureeJours,
  });

  factory RentalEstimation.fromJson(Map<String, dynamic> j) {
    final duree = j['duree'];
    return RentalEstimation(
      modeTarification: (j['mode_tarification'] ?? '').toString(),
      montantTotal: _d(j['montant_total']) ?? 0,
      cautionMontant: _d(j['caution_montant']),
      dureeJours: duree is Map<String, dynamic> ? _i(duree['jours']) : _i(duree),
    );
  }
}

// ── Category ──
class RentalCategory {
  final int id;
  final String nom;
  final String statut;
  final String? iconPath;

  const RentalCategory({
    required this.id,
    required this.nom,
    required this.statut,
    this.iconPath,
  });

  factory RentalCategory.fromJson(Map<String, dynamic> j) => RentalCategory(
        id: _i(j['id']) ?? 0,
        nom: (j['nom'] ?? '').toString(),
        statut: (j['statut'] ?? '').toString(),
        iconPath: _s(j['icon'] ?? j['icon_url']),
      );
}

// ── Vehicle (catalogue + detail) ──
class RentalCar {
  final int id;
  final String marque;
  final String modele;
  final int? annee;
  final String? couleur;
  final String? carburant;
  final String? transmission;
  final String? immatriculation;
  final int? seats;
  final double? capaciteCharge;
  final String? description;
  final String? generation;
  final int? categorieId;
  final String categoryName;
  final RentalCategory? categorie;
  final List<String> photoFilenames;

  // Tarifs (PDF étape 1 — configurer l'offre)
  final double prixLocation; // prix par jour
  final double? prixLocationSemaine;
  final double? prixLocationMois;
  final double? cautionLocation;
  final int? kilometrageInclusJour; // null = illimité
  final double? prixKmSupplementaire;
  final bool locationAvecChauffeur;
  final double? prixChauffeurJour;
  final String? conditionsLocation; // texte affiché au client

  // statut_location: DISPONIBLE | LOUE
  final String statutLocation;
  final bool estEnLocation;

  final RentalEstimation? estimation;

  const RentalCar({
    required this.id,
    required this.marque,
    required this.modele,
    this.annee,
    this.couleur,
    this.carburant,
    this.transmission,
    this.immatriculation,
    this.seats,
    this.capaciteCharge,
    this.description,
    this.generation,
    this.categorieId,
    this.categoryName = '',
    this.categorie,
    this.photoFilenames = const [],
    this.prixLocation = 0,
    this.prixLocationSemaine,
    this.prixLocationMois,
    this.cautionLocation,
    this.kilometrageInclusJour,
    this.prixKmSupplementaire,
    this.locationAvecChauffeur = false,
    this.prixChauffeurJour,
    this.conditionsLocation,
    this.statutLocation = 'DISPONIBLE',
    this.estEnLocation = true,
    this.estimation,
  });

  String get name => '$marque $modele'.trim();
  String get brand => marque;
  String get model => modele;
  String get fuelType => carburant ?? '';
  String get transmissionLabel => transmission ?? '';
  double get pricePerDay => prixLocation;
  bool get isAvailable => statutLocation.toUpperCase() == 'DISPONIBLE';

  String primaryPhotoFilename() =>
      photoFilenames.isNotEmpty ? photoFilenames.first : '';

  factory RentalCar.fromJson(Map<String, dynamic> j) {
    // categorie can be an object or a plain id
    RentalCategory? cat;
    int? catId;
    String catName = (j['categorie_nom'] ?? '').toString();
    final rawCat = j['categorie'];
    if (rawCat is Map<String, dynamic>) {
      cat = RentalCategory.fromJson(rawCat);
      catId = cat.id;
      catName = cat.nom;
    } else {
      catId = _i(rawCat) ?? _i(j['categorie_id']);
    }

    return RentalCar(
      id: _i(j['id']) ?? 0,
      marque: (j['marque'] ?? '').toString(),
      modele: (j['modele'] ?? '').toString(),
      annee: _i(j['annee']),
      couleur: _s(j['couleur']),
      carburant: _s(j['carburant']),
      transmission: _s(j['transmission']),
      immatriculation: _s(j['immatriculation']),
      seats: _i(j['nombre_places'] ?? j['places']),
      capaciteCharge: _d(j['capacite_charge']),
      description: _s(j['description']),
      generation: _s(j['generation']),
      categorieId: catId,
      categoryName: catName,
      categorie: cat,
      photoFilenames: _photos(
          j['VehiculePhotos'] ?? j['photos'] ?? j['photo_urls']),
      prixLocation: _d(j['prix_location']) ?? 0,
      prixLocationSemaine: _d(j['prix_location_semaine']),
      prixLocationMois: _d(j['prix_location_mois']),
      cautionLocation: _d(j['caution_location']),
      kilometrageInclusJour: _i(j['kilometrage_inclus_jour']),
      prixKmSupplementaire: _d(j['prix_km_supplementaire']),
      locationAvecChauffeur: _b(j['location_avec_chauffeur']),
      prixChauffeurJour: _d(j['prix_chauffeur_jour']),
      conditionsLocation: _s(j['conditions_location']),
      statutLocation: (j['statut_location'] ?? 'DISPONIBLE').toString(),
      estEnLocation: _b(j['est_en_location'], fallback: true),
      estimation: j['estimation'] is Map<String, dynamic>
          ? RentalEstimation.fromJson(j['estimation'] as Map<String, dynamic>)
          : null,
    );
  }
}

// ── Busy period (disponibilite → periodes_occupees) ──
class RentalPeriod {
  final String id;
  final String reference;
  final String statut;
  final DateTime? dateDebut;
  final DateTime? dateFinPrevue;

  const RentalPeriod({
    required this.id,
    required this.reference,
    required this.statut,
    this.dateDebut,
    this.dateFinPrevue,
  });

  factory RentalPeriod.fromJson(Map<String, dynamic> j) => RentalPeriod(
        id: (j['id'] ?? '').toString(),
        reference: (j['reference'] ?? '').toString(),
        statut: (j['statut'] ?? '').toString(),
        dateDebut: DateTime.tryParse((j['date_debut'] ?? '').toString()),
        dateFinPrevue:
            DateTime.tryParse((j['date_fin_prevue'] ?? '').toString()),
      );
}

// ── Availability (PDF 2b) ──
class RentalDisponibilite {
  final bool estEnLocation;
  final String statutLocation;
  final String statutVehicule;
  final List<RentalPeriod> periodesOccupees;
  final bool? disponible; // present when dates were sent
  final String? raison;

  const RentalDisponibilite({
    required this.estEnLocation,
    required this.statutLocation,
    required this.statutVehicule,
    this.periodesOccupees = const [],
    this.disponible,
    this.raison,
  });

  bool get isAvailable => disponible ??
      (estEnLocation && statutLocation.toUpperCase() == 'DISPONIBLE');

  factory RentalDisponibilite.fromJson(Map<String, dynamic> j) =>
      RentalDisponibilite(
        estEnLocation: _b(j['est_en_location']),
        statutLocation: (j['statut_location'] ?? '').toString(),
        statutVehicule: (j['statut_vehicule'] ?? '').toString(),
        periodesOccupees: (j['periodes_occupees'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(RentalPeriod.fromJson)
            .toList(),
        disponible: _bOrNull(j['disponible']),
        raison: _s(j['raison']),
      );
}

// ── Billed duration ──
class RentalDuree {
  final int heures;
  final int jours;
  final int semaines;
  final int mois;

  const RentalDuree({this.heures = 0, this.jours = 0, this.semaines = 0, this.mois = 0});

  factory RentalDuree.fromJson(Map<String, dynamic> j) => RentalDuree(
        heures: _i(j['heures']) ?? 0,
        jours: _i(j['jours']) ?? 0,
        semaines: _i(j['semaines']) ?? 0,
        mois: _i(j['mois']) ?? 0,
      );
}

// ── Quote (PDF 2c — POST /locations/devis) ──
class RentalDevis {
  final int vehiculeId;
  final bool disponible;
  final int conflitsCount;
  final String modeTarification;
  final double prixUnitaire;
  final int quantite;
  final bool prixNegocie;
  final double montantBase;
  final RentalDuree duree;
  final bool avecChauffeur;
  final double fraisChauffeur;
  final double fraisSupplementaires;
  final double remise;
  final int? kilometrageInclus; // null = illimité
  final double? prixKmSupplementaire;
  final double cautionMontant; // NOT included in montantTotal
  final double montantTotal;

  const RentalDevis({
    required this.vehiculeId,
    required this.disponible,
    required this.conflitsCount,
    required this.modeTarification,
    required this.prixUnitaire,
    required this.quantite,
    required this.prixNegocie,
    required this.montantBase,
    required this.duree,
    required this.avecChauffeur,
    required this.fraisChauffeur,
    required this.fraisSupplementaires,
    required this.remise,
    this.kilometrageInclus,
    this.prixKmSupplementaire,
    required this.cautionMontant,
    required this.montantTotal,
  });

  factory RentalDevis.fromJson(Map<String, dynamic> j) => RentalDevis(
        vehiculeId: _i(j['vehicule_id']) ?? 0,
        disponible: _b(j['disponible']),
        conflitsCount: (j['conflits'] as List<dynamic>? ?? []).length,
        modeTarification: (j['mode_tarification'] ?? '').toString(),
        prixUnitaire: _d(j['prix_unitaire']) ?? 0,
        quantite: _i(j['quantite']) ?? 0,
        prixNegocie: _b(j['prix_negocie']),
        montantBase: _d(j['montant_base']) ?? 0,
        duree: j['duree'] is Map<String, dynamic>
            ? RentalDuree.fromJson(j['duree'] as Map<String, dynamic>)
            : const RentalDuree(),
        avecChauffeur: _b(j['avec_chauffeur']),
        fraisChauffeur: _d(j['frais_chauffeur']) ?? 0,
        fraisSupplementaires: _d(j['frais_supplementaires']) ?? 0,
        remise: _d(j['remise']) ?? 0,
        kilometrageInclus: _i(j['kilometrage_inclus']),
        prixKmSupplementaire: _d(j['prix_km_supplementaire']),
        cautionMontant: _d(j['caution_montant']) ?? 0,
        montantTotal: _d(j['montant_total']) ?? 0,
      );
}

// ── Contract (PDF 3a — POST /locations → 201) ──
class RentalContract {
  final String id;
  final String reference; // ex: LOC-20261016-A1B2C3
  final String statut; // RESERVEE | CONFIRMEE | ...
  final String vehicleName;
  final String? immatriculation;
  final DateTime? dateDebut;
  final DateTime? dateFinPrevue;
  final bool avecChauffeur;
  final String modeTarification;
  final double montantTotal;
  final double montantPaye;
  final double resteAPayer;
  final double cautionMontant;
  final String statutPaiement;
  final int? dureeJours;

  const RentalContract({
    required this.id,
    required this.reference,
    required this.statut,
    required this.vehicleName,
    this.immatriculation,
    this.dateDebut,
    this.dateFinPrevue,
    required this.avecChauffeur,
    required this.modeTarification,
    required this.montantTotal,
    required this.montantPaye,
    required this.resteAPayer,
    required this.cautionMontant,
    required this.statutPaiement,
    this.dureeJours,
  });

  bool get isPendingConfirmation => statut.toUpperCase() == 'RESERVEE';

  factory RentalContract.fromJson(Map<String, dynamic> j) {
    final v = j['vehicule'] is Map<String, dynamic>
        ? j['vehicule'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final detail = j['detail_tarification'] is Map<String, dynamic>
        ? j['detail_tarification'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final duree = detail['duree'] is Map<String, dynamic>
        ? detail['duree'] as Map<String, dynamic>
        : const <String, dynamic>{};

    return RentalContract(
      id: (j['id'] ?? '').toString(),
      reference: (j['reference'] ?? '').toString(),
      statut: (j['statut'] ?? 'RESERVEE').toString(),
      vehicleName: '${v['marque'] ?? ''} ${v['modele'] ?? ''}'.trim(),
      immatriculation: _s(v['immatriculation']),
      dateDebut: DateTime.tryParse((j['date_debut'] ?? '').toString()),
      dateFinPrevue: DateTime.tryParse((j['date_fin_prevue'] ?? '').toString()),
      avecChauffeur: _b(j['avec_chauffeur']),
      modeTarification: (j['mode_tarification'] ?? '').toString(),
      montantTotal: _d(j['montant_total']) ?? 0,
      montantPaye: _d(j['montant_paye']) ?? 0,
      resteAPayer: _d(j['reste_a_payer']) ?? 0,
      cautionMontant: _d(j['caution_montant']) ?? 0,
      statutPaiement: (j['statut_paiement'] ?? '').toString(),
      dureeJours: _i(duree['jours']),
    );
  }
}

// ── Reservation payload (PDF 3a — client fields) ──
class RentalReservationRequest {
  final int vehiculeId;
  final DateTime dateDebut;
  final DateTime dateFinPrevue;
  final bool avecChauffeur;
  final String locataireType; // PARTICULIER | ENTREPRISE
  final String locataireNom;
  final String locataireTelephone;
  final String? locataireEmail;
  final String? locatairePieceIdentite;
  final String? locatairePermis;
  final String? lieuPriseEnCharge;
  final String? lieuRetour;
  final String? notes;

  const RentalReservationRequest({
    required this.vehiculeId,
    required this.dateDebut,
    required this.dateFinPrevue,
    required this.avecChauffeur,
    required this.locataireType,
    required this.locataireNom,
    required this.locataireTelephone,
    this.locataireEmail,
    this.locatairePieceIdentite,
    this.locatairePermis,
    this.lieuPriseEnCharge,
    this.lieuRetour,
    this.notes,
  });
}

// ── JSON helpers ──
double? _d(dynamic v) =>
    v == null ? null : (v is num ? v.toDouble() : double.tryParse(v.toString()));
int? _i(dynamic v) =>
    v == null ? null : (v is num ? v.toInt() : int.tryParse(v.toString()));
String? _s(dynamic v) => v == null ? null : v.toString();

bool _b(dynamic v, {bool fallback = false}) {
  if (v is bool) return v;
  if (v == null) return fallback;
  final s = v.toString().toLowerCase();
  if (s == 'true') return true;
  if (s == 'false') return false;
  return fallback;
}

bool? _bOrNull(dynamic v) {
  if (v is bool) return v;
  if (v == null) return null;
  final s = v.toString().toLowerCase();
  if (s == 'true') return true;
  if (s == 'false') return false;
  return null;
}

List<String> _photos(dynamic raw) {
  if (raw is! List) return const [];
  final out = <String>[];
  for (final p in raw) {
    if (p is String && p.isNotEmpty) {
      out.add(p);
    } else if (p is Map) {
      final f = p['filename'] ??
          p['nom_fichier'] ??
          p['photo_url'] ??
          p['url'] ??
          p['chemin'];
      if (f != null && f.toString().isNotEmpty) out.add(f.toString());
    }
  }
  return out;
}