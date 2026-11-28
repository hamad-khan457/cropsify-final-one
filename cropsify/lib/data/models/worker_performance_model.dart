/// A manager's rating of a worker (FR1.33, M1 FE-7), with the training it recommends.
class WorkerRating {
  final String id;
  final int stars;

  /// Null when a moderator hid the comment; the stars still stand.
  final String? feedback;
  final List<String> trainingTopics;
  final String? trainingNote;
  final DateTime? createdAt;

  const WorkerRating({
    required this.id,
    required this.stars,
    this.feedback,
    this.trainingTopics = const [],
    this.trainingNote,
    this.createdAt,
  });

  factory WorkerRating.fromJson(Map<String, dynamic> j) => WorkerRating(
        id: j['id'] as String,
        stars: (j['stars'] as num).toInt(),
        feedback: j['feedback'] as String?,
        trainingTopics: [for (final t in (j['training_topics'] as List?) ?? const []) '$t'],
        trainingNote: j['training_note'] as String?,
        createdAt: DateTime.tryParse('${j['created_at']}'),
      );
}

/// One month of a worker's record: ratings, attendance and jobs finished.
class WorkerMonth {
  final String month; // YYYY-MM
  final double? avgStars;
  final int ratings;
  final int daysPresent;
  final int daysLate;
  final int daysAbsent;
  final int jobsDone;

  const WorkerMonth({
    required this.month,
    this.avgStars,
    this.ratings = 0,
    this.daysPresent = 0,
    this.daysLate = 0,
    this.daysAbsent = 0,
    this.jobsDone = 0,
  });

  factory WorkerMonth.fromJson(Map<String, dynamic> j) => WorkerMonth(
        month: '${j['month']}',
        avgStars: (j['avg_stars'] as num?)?.toDouble(),
        ratings: (j['ratings'] as num?)?.toInt() ?? 0,
        daysPresent: (j['days_present'] as num?)?.toInt() ?? 0,
        daysLate: (j['days_late'] as num?)?.toInt() ?? 0,
        daysAbsent: (j['days_absent'] as num?)?.toInt() ?? 0,
        jobsDone: (j['jobs_done'] as num?)?.toInt() ?? 0,
      );

  int get daysRecorded => daysPresent + daysLate + daysAbsent;

  static const _names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "Nov 2026".
  String get label {
    final parts = month.split('-');
    final m = parts.length == 2 ? int.tryParse(parts[1]) : null;
    return m == null || m < 1 || m > 12 ? month : '${_names[m - 1]} ${parts[0]}';
  }
}

/// GET /workers/:id/performance: the trend, oldest month first, and the latest training advice.
class WorkerPerformance {
  final List<WorkerMonth> months;
  final List<String> latestTrainingTopics;
  final String? latestTrainingNote;

  const WorkerPerformance({this.months = const [], this.latestTrainingTopics = const [], this.latestTrainingNote});

  factory WorkerPerformance.fromJson(Map<String, dynamic> j) {
    final t = (j['latest_training'] as Map?)?.cast<String, dynamic>();
    return WorkerPerformance(
      months: [for (final m in (j['months'] as List?) ?? const [])
        WorkerMonth.fromJson((m as Map).cast<String, dynamic>())],
      latestTrainingTopics: [for (final x in (t?['topics'] as List?) ?? const []) '$x'],
      latestTrainingNote: t?['note'] as String?,
    );
  }
}

/// The training topics the server accepts (worker.validators TRAINING_TOPICS), as shown.
const trainingTopicLabels = {
  'pesticide_safety': 'Pesticide safety',
  'irrigation': 'Irrigation',
  'harvesting': 'Harvesting',
  'machinery': 'Machinery',
  'crop_care': 'Crop care',
  'record_keeping': 'Record keeping',
};
