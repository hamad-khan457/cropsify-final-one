import 'package:latlong2/latlong.dart';

import '../../models.dart';

/// A manager as the search endpoint returns them (`/api/v1/managers/search`),
/// with the profile fields a landowner picks on: where they work, which crops,
/// how they have been rated.
///
/// [toManagerProfile] converts to the view model the Find-a-Manager screen
/// already renders.
class ManagerModel {
  final String id;
  final String fullName;

  /// Only on a profile (`/managers/:id`) or an assignment row — search results
  /// leave it out so the directory cannot be scraped for addresses.
  final String? email;
  final String? phone;
  final String? location;
  final int? yearsExperience;
  final List<String> specializations;
  final String? bio;
  final bool isAvailable;

  /// From the manager's own account profile ("BSc (Hons) Agriculture").
  final String? qualification;

  /// Their profile picture's attachment id, or null to show initials.
  final String? photoId;

  /// Null until somebody has rated them. Distinct from 0: an unrated manager is
  /// unmeasured, not bad.
  final double? avgRating;
  final int ratingCount;
  final int assignedParcels;

  /// Set when this row came from an assignment rather than a search.
  final String? assignmentId;
  final String? permissionLevel;
  final double? maxExpenseAmount;
  final bool canCreateTasks;

  const ManagerModel({
    required this.id,
    required this.fullName,
    this.email,
    this.phone,
    this.location,
    this.yearsExperience,
    this.specializations = const [],
    this.bio,
    this.isAvailable = true,
    this.qualification,
    this.photoId,
    this.avgRating,
    this.ratingCount = 0,
    this.assignedParcels = 0,
    this.assignmentId,
    this.permissionLevel,
    this.maxExpenseAmount,
    this.canCreateTasks = true,
  });

  factory ManagerModel.fromJson(Map<String, dynamic> j) {
    final raw = j['specializations'];
    return ManagerModel(
      // A search row is keyed by `id`; an assignment row carries the manager's
      // id as `manager_id` and its own id as `id`, so the two are read apart.
      id: '${j['manager_id'] ?? j['id']}',
      fullName: j['full_name'] as String? ?? '',
      email: j['email'] as String?,
      phone: j['phone'] as String?,
      location: j['location'] as String?,
      yearsExperience: _i(j['years_experience']),
      specializations:
          raw is List ? raw.map((s) => '$s').where((s) => s.isNotEmpty).toList() : const [],
      bio: j['bio'] as String?,
      isAvailable: j['is_available'] != false,
      qualification: (j['qualification'] as String?)?.trim().isEmpty ?? true
          ? null
          : (j['qualification'] as String).trim(),
      photoId: j['photo_id']?.toString(),
      avgRating: _d(j['avg_rating']),
      ratingCount: _i(j['rating_count']) ?? 0,
      assignedParcels: _i(j['assigned_parcels']) ?? 0,
      assignmentId: j['manager_id'] != null ? '${j['id']}' : null,
      permissionLevel: j['permission_level'] as String?,
      maxExpenseAmount: _d(j['max_expense_amount']),
      canCreateTasks: j['can_create_tasks'] != false,
    );
  }

  /// 'Asif Khalil' -> 'AK'. Falls back to one letter for a single-word name.
  String get initials {
    final parts = fullName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  ManagerProfile toManagerProfile({
    String? doneLabel,
    int overdue = 0,
    String? accuracyLabel,
  }) {
    return ManagerProfile(
      id: id,
      name: fullName,
      loc: location ?? '—',
      exp: yearsExperience == null ? '—' : '$yearsExperience yrs exp.',
      // 0 reads as "rated badly"; the screen shows a dash for an unrated manager.
      rating: avgRating ?? 0,
      parcels: assignedParcels,
      // These come from the performance endpoint, not from search, so a search
      // result shows a dash until the landowner opens the profile.
      done: doneLabel ?? '—',
      overdue: overdue,
      acc: accuracyLabel ?? '—',
      assigned: assignmentId != null,
      initials: initials,
    );
  }
}

/// A manager's scorecard (`/api/v1/managers/:id/performance`).
///
/// The server refuses to invent a score it cannot measure: components with no
/// source report `available: false`, and `coverage` says how much of the
/// intended weighting the headline score actually rests on. The UI has to show
/// that rather than presenting a partial score as a complete one.
class ManagerPerformance {
  final String managerId;

  /// Null when nothing measurable exists yet — unscored, not failing.
  final int? score;
  final double coverage;
  final List<String> measuredComponents;
  final Map<String, dynamic> components;
  final int assignedParcels;
  final int tasksTotal;
  final int tasksApproved;
  final int tasksOnTime;
  final int tasksEscalated;
  final double? avgStars;
  final int ratingCount;

  const ManagerPerformance({
    required this.managerId,
    required this.score,
    required this.coverage,
    required this.measuredComponents,
    required this.components,
    required this.assignedParcels,
    this.tasksTotal = 0,
    this.tasksApproved = 0,
    this.tasksOnTime = 0,
    this.tasksEscalated = 0,
    this.avgStars,
    this.ratingCount = 0,
  });

  factory ManagerPerformance.fromJson(Map<String, dynamic> j) {
    final basis = (j['scoreBasis'] as Map?)?.cast<String, dynamic>() ?? const {};
    final tasks = (j['tasks'] as Map?)?.cast<String, dynamic>() ?? const {};
    final ratings = (j['ratings'] as Map?)?.cast<String, dynamic>() ?? const {};
    final measured = basis['measuredComponents'];

    return ManagerPerformance(
      managerId: '${j['managerId']}',
      score: _i(j['score']),
      coverage: _d(basis['coverage']) ?? 0,
      measuredComponents:
          measured is List ? measured.map((m) => '$m').toList() : const [],
      components: (j['components'] as Map?)?.cast<String, dynamic>() ?? const {},
      assignedParcels: _i(j['assignedParcels']) ?? 0,
      tasksTotal: _i(tasks['total']) ?? 0,
      tasksApproved: _i(tasks['approved']) ?? 0,
      tasksOnTime: _i(tasks['on_time']) ?? 0,
      tasksEscalated: _i(tasks['escalated']) ?? 0,
      avgStars: _d(ratings['avgStars']),
      ratingCount: _i(ratings['count']) ?? 0,
    );
  }

  /// Task completion as a percentage, or null when no tasks exist yet.
  int? get completionRate => tasksTotal == 0
      ? null
      : ((tasksApproved / tasksTotal) * 100).round();

  /// True while the score rests on less than the full weighting. The screen
  /// should caveat the number when this is set.
  bool get isPartial => score != null && coverage < 1.0;
}

/// A parcel a manager has been given (`/api/v1/managers/me/parcels`).
class AssignedParcel {
  final String parcelId;
  final String name;
  final String? location;
  final double? areaAcres;
  final String? activeCrop;
  final double? ndviScore;
  final String permissionLevel;
  final double? maxExpenseAmount;
  final bool canCreateTasks;
  final String? ownerName;

  /// The drawn boundary. Sent here because `GET /parcels/:id` is the owner's
  /// alone, and the manager's satellite map draws the outline from it.
  final List<LatLng> coordinates;

  const AssignedParcel({
    required this.parcelId,
    required this.name,
    required this.permissionLevel,
    this.location,
    this.areaAcres,
    this.activeCrop,
    this.ndviScore,
    this.maxExpenseAmount,
    this.canCreateTasks = true,
    this.ownerName,
    this.coordinates = const [],
  });

  factory AssignedParcel.fromJson(Map<String, dynamic> j) => AssignedParcel(
        parcelId: '${j['id']}',
        name: j['name'] as String? ?? '',
        location: j['location'] as String?,
        areaAcres: _d(j['area_acres']),
        activeCrop: j['active_crop'] as String?,
        ndviScore: _d(j['ndvi_score']),
        permissionLevel: j['permission_level'] as String? ?? 'standard',
        maxExpenseAmount: _d(j['max_expense_amount']),
        canCreateTasks: j['can_create_tasks'] != false,
        ownerName: j['owner_name'] as String?,
        coordinates: _coords(j['coordinates']),
      );
}

/// `[{lat, lng}, ...]` as the parcel was drawn; malformed points are dropped.
List<LatLng> _coords(dynamic raw) {
  if (raw is! List) return const [];
  final out = <LatLng>[];
  for (final c in raw.whereType<Map>()) {
    final lat = _d(c['lat']);
    final lng = _d(c['lng']);
    if (lat != null && lng != null) out.add(LatLng(lat, lng));
  }
  return out;
}

// DECIMAL arrives as a String through the pg driver, so every number is parsed
// from its text form rather than cast.
double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());

int? _i(dynamic v) => v == null ? null : int.tryParse(v.toString());
