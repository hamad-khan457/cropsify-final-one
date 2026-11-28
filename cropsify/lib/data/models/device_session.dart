/// One phone signed in to the account (`GET /auth/sessions`) — a row in
/// Security & devices.
class DeviceSession {
  final String id;

  /// "Samsung Galaxy A51 · Android 13".
  final String deviceName;

  /// Approximate, city level ("Islamabad, Pakistan"), or null when unknown —
  /// from the phone's GPS when it reported one, else from its network.
  final String? location;
  final DateTime? startedAt;
  final DateTime? lastActiveAt;

  /// The phone this app is running on.
  final bool current;

  const DeviceSession({
    required this.id,
    required this.deviceName,
    this.location,
    this.startedAt,
    this.lastActiveAt,
    this.current = false,
  });

  factory DeviceSession.fromJson(Map<String, dynamic> j) => DeviceSession(
        id: '${j['id']}',
        deviceName: j['deviceName'] as String? ?? 'Unknown device',
        location: (j['location'] as String?)?.trim().isEmpty ?? true ? null : j['location'] as String,
        startedAt: DateTime.tryParse('${j['startedAt'] ?? ''}')?.toLocal(),
        lastActiveAt: DateTime.tryParse('${j['lastActiveAt'] ?? ''}')?.toLocal(),
        current: j['current'] == true,
      );

  /// "Samsung Galaxy A51" without the OS part, for headings.
  String get model => deviceName.split(' · ').first;

  /// "Android 13", or empty.
  String get system {
    final parts = deviceName.split(' · ');
    return parts.length > 1 ? parts.sublist(1).join(' · ') : '';
  }

  bool get isIphone => deviceName.toLowerCase().contains('iphone') || system.startsWith('iOS');
}
