import 'package:latlong2/latlong.dart';

import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/parcel_model.dart';

/// Wraps the /parcels endpoints. Every call is authenticated and throws
/// AppException on failure.
class ParcelRepository {
  final ApiService _api;
  ParcelRepository([ApiService? api]) : _api = api ?? ApiService();

  Future<List<ParcelModel>> getMyParcels() async {
    final res = await _api.authGet(ApiConfig.parcels);
    final data = res['data'] as Map<String, dynamic>? ?? const {};
    final list = data['parcels'] as List? ?? const [];
    return list.map((j) => ParcelModel.fromJson(j as Map<String, dynamic>)).toList();
  }

  /// [soilType] and [irrigation] must already be backend codes
  /// (see [ParcelModel.soilCodes] / [ParcelModel.irrigationCodes]).
  /// One parcel in full, including its crop history — the list endpoint does
  /// not select that, so a detail screen has to ask for it.
  ///
  /// Note this is owner-scoped on the server (`findByIdAndOwner`), unlike the
  /// rest of the parcel-scoped modules which go through `parcel.access.js`. A
  /// manager gets a 404 here even on a parcel they are assigned to.
  Future<ParcelModel> getById(String id) async {
    final res = await _api.authGet(ApiConfig.parcel(id));
    final data = res['data'] as Map<String, dynamic>;
    return ParcelModel.fromJson(data['parcel'] as Map<String, dynamic>);
  }

  Future<ParcelModel> createParcel({
    required String name,
    String? location,
    double? areaAcres,
    String? soilType,
    double? phLevel,
    double? nitrogen,
    double? phosphorus,
    double? potassium,
    String? irrigation,
    List<LatLng> coordinates = const [],
  }) async {
    final res = await _api.authPost(ApiConfig.parcels, {
      'name': name.trim(),
      if (location != null && location.trim().isNotEmpty) 'location': location.trim(),
      // The column is DECIMAL(10,3); round so validators see a clean number.
      if (areaAcres != null) 'areaAcres': double.parse(areaAcres.toStringAsFixed(3)),
      if (soilType != null) 'soilType': soilType,
      if (phLevel != null) 'phLevel': phLevel,
      if (nitrogen != null) 'nitrogen': nitrogen,
      if (phosphorus != null) 'phosphorus': phosphorus,
      if (potassium != null) 'potassium': potassium,
      if (irrigation != null) 'irrigation': irrigation,
      'coordinates': [
        for (final c in coordinates) {'lat': c.latitude, 'lng': c.longitude},
      ],
    });
    final data = res['data'] as Map<String, dynamic>;
    return ParcelModel.fromJson(data['parcel'] as Map<String, dynamic>);
  }

  /// Correct a parcel (`PATCH /parcels/:id`). Only the fields given are changed;
  /// a field given as null is cleared. [coordinates], when given, replaces the
  /// boundary and the server measures the area again — none is sent from here.
  Future<ParcelModel> updateParcel(
    String id, {
    String? name,
    String? location,
    String? soilType,
    String? irrigation,
    ({double? ph, ({double n, double p, double k})? npk})? soil,
    List<LatLng>? coordinates,
  }) async {
    final res = await _api.authPatch(ApiConfig.parcel(id), {
      if (name != null) 'name': name.trim(),
      if (location != null) 'location': location.trim().isEmpty ? null : location.trim(),
      if (soilType != null) 'soilType': soilType,
      if (irrigation != null) 'irrigation': irrigation,
      if (soil != null) ...{
        'phLevel': soil.ph,
        'nitrogen': soil.npk?.n,
        'phosphorus': soil.npk?.p,
        'potassium': soil.npk?.k,
      },
      if (coordinates != null)
        'coordinates': [
          for (final c in coordinates) {'lat': c.latitude, 'lng': c.longitude},
        ],
    });
    final data = res['data'] as Map<String, dynamic>;
    return ParcelModel.fromJson(data['parcel'] as Map<String, dynamic>);
  }
}
