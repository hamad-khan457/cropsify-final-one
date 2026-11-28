/// The shape `GET /satellite/parcels/:id` sends (backend/tests/wire-shape.test.js
/// pins the keys). Decimals are a mix of numbers and strings on purpose: the
/// service converts most, but a `pg` DECIMAL that slips through arrives as "0.25".
Map<String, dynamic> healthJson({bool withZone = true}) => {
      'parcelId': 'p1',
      'hasData': true,
      'monitoring': {
        'status': 'ok',
        'last_success_at': '2026-10-07T08:18:12.616Z',
        'last_acquired_on': '2026-10-06',
      },
      'scene': {
        'id': 's1',
        'acquired_on': '2026-10-06',
        'status': 'usable',
        'cloud_pct': 0,
        'pixel_size_m': 10,
        'pixel_count': 3,
        'ndvi_mean': '0.070',
        'ndvi_min': -0.022,
        'ndvi_max': 0.562,
        'ndmi_mean': -0.093,
        'stressed_pct': 98.82,
        'pixels': [
          [73.080076, 31.420006, 0.034, -0.104],
          [73.080181, 31.420008, 0.562, null],
          ['73.080286', '31.42001', '0.5', '0.1'],
          [73.1], // malformed: dropped, not a crash
        ],
      },
      'latest_pass': {'acquired_on': '2026-10-06', 'status': 'usable', 'cloud_pct': 0},
      'age_days': 1,
      'stale': false,
      'zones': [
        if (withZone)
          <String, dynamic>{
            'id': 'z1',
            'zone_no': 1,
            'lat': 33.6,
            'lng': 73.0,
            'area_ha': '0.640',
            'mean_ndvi': 0.143,
            'mean_ndmi': -0.1,
            'prev_mean_ndvi': 0.818,
            'prev_acquired_on': '2026-09-29',
            'ndvi_drop_pct': 82.52,
            'rest_mean_ndvi': 0.818,
            'severity': 'critical',
            'likely_cause': 'water_stress',
            'confirmed': true,
            'confirmation': 'Confirmed: NDVI 0.14 against 0.82 in the rest of the parcel.',
            'maps_url': 'https://www.google.com/maps/search/?api=1&query=33.600000,73.000000',
            'investigation_task': true,
            'task_title': 'Inspect 0.64 ha stressed patch — North',
            'task_status': 'pending',
            'assigned_to_name': 'Bilal',
            'action_taken': "Investigation task created and assigned to the parcel's manager.",
            'boundary': {
              'type': 'MultiPolygon',
              'coordinates': [
                [
                  [[73.0, 33.6], [73.001, 33.6], [73.001, 33.601], [73.0, 33.601], [73.0, 33.6]],
                  [[73.0002, 33.6002], [73.0003, 33.6002], [73.0003, 33.6003], [73.0002, 33.6002]],
                ],
              ],
            },
          },
      ],
      'thresholds': {'stressed_below': 0.4, 'healthy_from': 0.6},
      'limitations': [
        '10 m pixels: problems affecting single plants, or smaller than about half an acre, will not show.',
      ],
    };
