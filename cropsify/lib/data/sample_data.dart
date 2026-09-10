import 'package:flutter/material.dart';
import '../models.dart';
import '../theme.dart';

class SampleData {
  static const estateStats = [
    ('4', 'Parcels'),
    ('160', 'Acres'),
    ('3', 'Alerts'),
  ];

  static final parcels = <Parcel>[
    const Parcel(id: 'p1', name: 'Chak 12 North', loc: 'Multan', acres: 45, crop: 'Wheat', soil: 'Loam', ndvi: 0.72, status: ParcelStatus.healthy),
    const Parcel(id: 'p2', name: 'Riverside Block', loc: 'Muzaffargarh', acres: 30, crop: 'Cotton', soil: 'Sandy loam', ndvi: 0.58, status: ParcelStatus.watch),
    const Parcel(id: 'p3', name: 'Green Acres', loc: 'Bahawalpur', acres: 60, crop: 'Sugarcane', soil: 'Clay loam', ndvi: 0.41, status: ParcelStatus.stressed),
    const Parcel(id: 'p4', name: 'Kot Addu Field', loc: 'Kot Addu', acres: 25, crop: 'Maize', soil: 'Loam', ndvi: 0.66, status: ParcelStatus.healthy),
  ];

  /// The parcels this manager is responsible for, shown on their Today tab.
  static const managerParcels = [
    (name: 'Chak 12 North', crop: 'Wheat', acres: 45),
    (name: 'Kot Addu Field', crop: 'Maize', acres: 25),
  ];

  static final managers = <ManagerProfile>[
    const ManagerProfile(id: 'm1', name: 'Bilal Khan', loc: 'Multan', exp: 'Agronomy', rating: 4.8, parcels: 2, done: '48/52', overdue: 1, acc: '96%', assigned: true, initials: 'I'),
    const ManagerProfile(id: 'm2', name: 'Usman Ali', loc: 'Muzaffargarh', exp: 'Pest management', rating: 4.9, parcels: 1, done: '31/33', overdue: 0, acc: '99%', assigned: true, initials: 'II'),
    const ManagerProfile(id: 'm3', name: 'Sana Iqbal', loc: 'Bahawalpur', exp: 'Irrigation', rating: 4.6, parcels: 1, done: '40/47', overdue: 3, acc: '91%', assigned: true, initials: 'III'),
    const ManagerProfile(id: 'm4', name: 'Farhan Malik', loc: 'Multan', exp: 'Harvest operations', rating: 4.4, parcels: 0, done: '—', overdue: 0, acc: '—', assigned: false, initials: 'IV'),
  ];

  static List<TaskItem> freshTasks() => [
        TaskItem(id: 't1', title: 'Apply nitrogen fertilizer', parcel: 'Chak 12 North', mgr: 'Bilal Khan', status: TaskStatus.pendingReview, proof: 2, when: 'Today · 11:24 AM', gps: '30.19°N, 71.47°E', priority: Priority.high),
        TaskItem(id: 't3', title: 'Scout for pink bollworm', parcel: 'Riverside Block', mgr: 'Usman Ali', status: TaskStatus.pendingReview, proof: 3, when: 'Today · 9:02 AM', gps: '30.07°N, 71.19°E', priority: Priority.high),
        TaskItem(id: 't2', title: 'Repair tube-well pump', parcel: 'Green Acres', mgr: 'Sana Iqbal', status: TaskStatus.inProgress, proof: 0, priority: Priority.medium),
        TaskItem(id: 't4', title: 'Irrigate north section', parcel: 'Kot Addu Field', mgr: 'Bilal Khan', status: TaskStatus.done, proof: 1, priority: Priority.low),
      ];

  static List<ExpenseItem> freshExpenses() => [
        ExpenseItem(id: 'e1', cat: 'Fertilizer', title: 'Urea — 5 bags', amount: 42000, mgr: 'Bilal Khan', parcel: 'Chak 12 North', date: 'Aug 20', dup: false, status: 'Pending'),
        ExpenseItem(id: 'e2', cat: 'Fuel', title: 'Diesel for tractor', amount: 18500, mgr: 'Sana Iqbal', parcel: 'Green Acres', date: 'Aug 19', dup: false, status: 'Pending'),
        ExpenseItem(id: 'e3', cat: 'Labour', title: 'Labour wages — 12 workers', amount: 96000, mgr: 'Usman Ali', parcel: 'Riverside Block', date: 'Aug 18', dup: true, status: 'Pending'),
      ];

  static const activity = [
    ActivityEntry(who: 'Bilal Khan', act: 'submitted photo proof for "Apply nitrogen fertilizer".', t: '12 minutes ago', i: 'I'),
    ActivityEntry(who: 'Sana Iqbal', act: 'logged an expense of PKR 18,500 for diesel.', t: '1 hour ago', i: 'II'),
    ActivityEntry(who: 'Usman Ali', act: 'marked "Scout for pink bollworm" as done.', t: '2 hours ago', i: 'III'),
  ];

  /// Which manager owns each parcel, and what they have recently done in it —
  /// drives the "Manager" tab on parcel detail.
  static const parcelManagerId = {
    'Chak 12 North': 'm1',
    'Kot Addu Field': 'm1',
    'Riverside Block': 'm2',
    'Green Acres': 'm3',
  };

  static const parcelActivity = {
    'Chak 12 North': [
      HistoryEntry(t: 'Applied nitrogen fertilizer', d: 'Aug 20 · proof submitted'),
      HistoryEntry(t: 'Completed irrigation cycle', d: 'Aug 16'),
    ],
    'Green Acres': [
      HistoryEntry(t: 'Investigating SE-zone water stress', d: 'Today · in progress'),
      HistoryEntry(t: 'Logged diesel expense', d: 'Aug 19'),
    ],
    'Riverside Block': [
      HistoryEntry(t: 'Scouted for pink bollworm', d: 'Today · proof submitted'),
      HistoryEntry(t: 'Submitted labour expense', d: 'Aug 18'),
    ],
    'Kot Addu Field': [
      HistoryEntry(t: 'Irrigated north section', d: 'Yesterday · done'),
    ],
  };

  static const parcelHistory = [
    HistoryEntry(t: 'Nitrogen fertilizer applied', d: 'Aug 20 · Bilal Khan'),
    HistoryEntry(t: 'Irrigation cycle completed', d: 'Aug 16 · Bilal Khan'),
    HistoryEntry(t: 'NDVI reading recorded (0.72)', d: 'Aug 14 · Satellite'),
    HistoryEntry(t: 'Parcel registered & activated', d: 'Jun 02 · Ahmed Raza'),
  ];

  static const cropPlan = [
    CropPlanOption(num: 'I', crop: 'Sugarcane', price: 'PKR 400 / 40kg', cost: 198000, yld: '720 mnd/ac', profit: 520000, match: 94),
    CropPlanOption(num: 'II', crop: 'Wheat', price: 'PKR 3,900 / 40kg', cost: 128000, yld: '52 mnd/ac', profit: 410000, match: 88),
    CropPlanOption(num: 'III', crop: 'Cotton', price: 'PKR 8,500 / 40kg', cost: 156000, yld: '28 mnd/ac', profit: 365000, match: 82),
  ];

  static const anomalies = [
    Anomaly(zone: 'SE zone', area: '4.2 ac', ndvi: 0.38, cause: 'Water stress', sev: 'High', tone: AppColors.clay),
    Anomaly(zone: 'NW corner', area: '1.1 ac', ndvi: 0.44, cause: 'Pest signature', sev: 'High', tone: AppColors.clay),
    Anomaly(zone: 'Central strip', area: '2.6 ac', ndvi: 0.55, cause: 'Nutrient deficiency', sev: 'Medium', tone: AppColors.amber),
  ];

  static const forecast = [
    ForecastDay(d: 'Mon', t: 34),
    ForecastDay(d: 'Tue', t: 36),
    ForecastDay(d: 'Wed', t: 33),
    ForecastDay(d: 'Thu', t: 29, rain: true),
    ForecastDay(d: 'Fri', t: 28, rain: true),
    ForecastDay(d: 'Sat', t: 31),
    ForecastDay(d: 'Sun', t: 33),
  ];

  static const budgets = [
    BudgetLine(name: 'Chak 12 North', spent: 620000, cap: 720000, pct: 86),
    BudgetLine(name: 'Riverside Block', spent: 410000, cap: 540000, pct: 76),
    BudgetLine(name: 'Green Acres', spent: 520000, cap: 900000, pct: 58),
    BudgetLine(name: 'Kot Addu Field', spent: 82000, cap: 240000, pct: 34),
  ];

  static final donut = <DonutSlice>[
    const DonutSlice(label: 'Fertilizer', pct: 32, color: AppColors.forest),
    const DonutSlice(label: 'Labour', pct: 28, color: AppColors.brass),
    const DonutSlice(label: 'Seeds', pct: 18, color: AppColors.moss),
    const DonutSlice(label: 'Irrigation', pct: 12, color: AppColors.slate),
    const DonutSlice(label: 'Harvest', pct: 10, color: AppColors.stone),
  ];

  static const notifs = [
    NotifItem(title: 'Vegetation drop detected', body: 'Green Acres SE zone — investigate now.', time: '12m', unread: true, tag: 'Satellite', icon: Icons.satellite_alt_outlined, tone: AppColors.clay),
    NotifItem(title: 'Task awaiting your review', body: 'Apply nitrogen fertilizer — proof submitted.', time: '12m', unread: true, tag: 'Task', icon: Icons.fact_check_outlined, tone: AppColors.ink),
    NotifItem(title: 'Weather advisory', body: 'Heavy rain forecast for Muzaffargarh.', time: '1h', unread: true, tag: 'Weather', icon: Icons.water_drop_outlined, tone: AppColors.amber),
    NotifItem(title: 'Expense submitted', body: 'Diesel for tractor — PKR 18,500.', time: '1h', unread: false, tag: 'Ledger', icon: Icons.payments_outlined, tone: AppColors.ink),
    NotifItem(title: 'Manager rating due', body: 'Rate Sana Iqbal for August.', time: '3h', unread: false, tag: 'Managers', icon: Icons.groups_outlined, tone: AppColors.ink),
  ];

  static const settingsRows = [
    ('Language', 'English', Icons.language),
    ('Notifications', 'On', Icons.notifications_outlined),
    ('Offline & sync', 'Auto', Icons.sync),
    ('Security & devices', '3 active', Icons.shield_outlined),
    ('Billing & plan', 'Pro', Icons.credit_card),
    ('Help & support', '', Icons.help_outline),
  ];

  static const alerts = [
    (type: 'Satellite', sev: 'High', title: 'Vegetation down 18% on Green Acres', desc: 'SE zone · 4.2 ac · likely water stress', icon: Icons.satellite_alt_outlined, tone: AppColors.clay),
    (type: 'Satellite', sev: 'High', title: 'Anomaly on Riverside Block', desc: 'NW corner · pest signature detected', icon: Icons.satellite_alt_outlined, tone: AppColors.clay),
    (type: 'Weather', sev: 'Medium', title: 'Heavy rain near Muzaffargarh', desc: 'Forecast in 48h · secure equipment', icon: Icons.water_drop_outlined, tone: AppColors.amber),
  ];

  /// Headline health reading for the manager's Field tab.
  static const managerFieldHealth = (
    parcel: 'Chak 12 North',
    ndvi: 0.72,
    ndmi: 0.31,
    note: 'Vegetation healthy · moisture adequate',
  );

  // 5x6 NDVI-ish heat grid, mirrors the mock's baked-in cells.
  static const heatGrid = [
    [.72, .74, .70, .68, .55, .48],
    [.73, .75, .71, .60, .44, .40],
    [.71, .70, .66, .52, .41, .38],
    [.68, .67, .63, .58, .50, .46],
    [.70, .69, .65, .62, .59, .57],
  ];

  static Color heatColor(double v) {
    if (v >= 0.62) return AppColors.moss;
    if (v >= 0.54) return const Color(0xFF7C9A6E);
    if (v >= 0.46) return AppColors.amber;
    return AppColors.clay;
  }

  // ---- Manager role ----

  static final workers = <Worker>[
    Worker(id: 'w1', name: 'Imran Shah', role: 'Field hand', initials: 'IS', rating: 4.7, days: 24, wage: 1400, present: true, checkIn: '06:52 AM', gps: 'On-site · Chak 12 North'),
    Worker(id: 'w2', name: 'Rashid Ali', role: 'Irrigation', initials: 'RA', rating: 4.5, days: 22, wage: 1500, present: true, checkIn: '07:04 AM', gps: 'On-site · Kot Addu Field'),
    Worker(id: 'w3', name: 'Nadeem Akhtar', role: 'Field hand', initials: 'NA', rating: 4.8, days: 26, wage: 1400, present: true, checkIn: '06:48 AM', gps: 'On-site · Chak 12 North'),
    Worker(id: 'w4', name: 'Saleem Butt', role: 'Sprayer', initials: 'SB', rating: 4.2, days: 18, wage: 1600, present: false, checkIn: '—', gps: 'Not checked in'),
  ];

  static List<TaskItem> freshMgrTasks() => [
        TaskItem(
          id: 'mt1',
          title: 'Investigate SE-zone water stress',
          parcel: 'Green Acres',
          mgr: 'Auto agent',
          status: TaskStatus.assigned,
          proof: 0,
          priority: Priority.high,
          due: 'Today',
          from: 'Auto agent',
          worker: 'Unassigned',
          subtasks: [
            Subtask(title: 'Reach SE zone via marked GPS pin'),
            Subtask(title: 'Photograph affected rows (before)'),
            Subtask(title: 'Check soil moisture at 3 points'),
          ],
        ),
        TaskItem(
          id: 'mt2',
          title: 'Apply nitrogen fertilizer',
          parcel: 'Chak 12 North',
          mgr: 'You',
          status: TaskStatus.submitted,
          proof: 4,
          priority: Priority.high,
          due: 'Today',
          from: 'You',
          worker: 'Imran Shah',
          subtasks: [
            Subtask(title: 'Collect urea from store', done: true),
            Subtask(title: 'Apply to rows 1–14', done: true),
            Subtask(title: 'Apply to rows 15–28', done: true),
            Subtask(title: 'Photograph coverage', done: true),
          ],
        ),
        TaskItem(
          id: 'mt3',
          title: 'Repair tube-well pump',
          parcel: 'Kot Addu Field',
          mgr: 'You',
          status: TaskStatus.inProgress,
          proof: 0,
          priority: Priority.medium,
          due: 'Tomorrow',
          from: 'You',
          worker: 'Rashid Ali',
          subtasks: [
            Subtask(title: 'Diagnose motor fault', done: true),
            Subtask(title: 'Order replacement part'),
          ],
        ),
        TaskItem(
          id: 'mt4',
          title: 'Clear irrigation channel',
          parcel: 'Chak 12 North',
          mgr: 'You',
          status: TaskStatus.done,
          proof: 3,
          priority: Priority.low,
          due: 'Yesterday',
          from: 'You',
          worker: 'Nadeem Akhtar',
          subtasks: [
            Subtask(title: 'Clear debris', done: true),
            Subtask(title: 'Check flow rate', done: true),
            Subtask(title: 'Photograph result', done: true),
          ],
        ),
      ];

  static List<ExpenseItem> freshMgrExpenses() => [
        ExpenseItem(id: 'me1', cat: 'Fuel', title: 'Diesel for tractor', amount: 18500, mgr: 'You', parcel: 'Kot Addu Field', date: 'Aug 19', dup: false, status: 'Pending'),
        ExpenseItem(id: 'me2', cat: 'Repairs', title: 'Tube-well pump part', amount: 24000, mgr: 'You', parcel: 'Kot Addu Field', date: 'Aug 18', dup: false, status: 'Pending'),
        ExpenseItem(id: 'me3', cat: 'Labour', title: 'Day labour — 3 workers', amount: 12600, mgr: 'You', parcel: 'Chak 12 North', date: 'Aug 16', dup: false, status: 'Approved'),
      ];

  static const cropSchedules = {
    'Sugarcane': CropSchedule(duration: '12–13 months', harvest: 'Nov 2027', rows: [
      ScheduleRow(date: 'Sep 15, 2026', stage: 'Land preparation', note: 'Deep ploughing, levelling, farmyard manure'),
      ScheduleRow(date: 'Sep 28, 2026', stage: 'Sett planting', note: '3-bud setts · 75 cm rows · 40,000/acre'),
      ScheduleRow(date: 'Oct 20, 2026', stage: 'First irrigation', note: 'Light irrigation after germination'),
      ScheduleRow(date: 'Nov 25, 2026', stage: 'Nitrogen — 1st dose', note: 'Urea 1 bag/acre + inter-culturing'),
      ScheduleRow(date: 'Feb 15, 2027', stage: 'Earthing up', note: '2nd nitrogen dose + weeding'),
      ScheduleRow(date: 'Apr–Aug 2027', stage: 'Grand growth', note: 'Fortnightly irrigation, pest scouting'),
      ScheduleRow(date: 'Nov 10, 2027', stage: 'Harvest', note: 'Cut at ground level · ~720 mnd/acre'),
    ]),
    'Wheat': CropSchedule(duration: '5 months', harvest: 'Apr 2027', rows: [
      ScheduleRow(date: 'Nov 05, 2026', stage: 'Sowing', note: 'Seed rate 50 kg/acre · drill sowing'),
      ScheduleRow(date: 'Nov 25, 2026', stage: 'First irrigation', note: 'Crown-root stage (21 days)'),
      ScheduleRow(date: 'Dec 20, 2026', stage: 'Nitrogen top-dress', note: 'Urea 1 bag/acre before 2nd irrigation'),
      ScheduleRow(date: 'Jan 18, 2027', stage: 'Tillering irrigation', note: 'Watch for rust & aphids'),
      ScheduleRow(date: 'Feb 22, 2027', stage: 'Grain filling', note: 'Irrigation at booting & flowering'),
      ScheduleRow(date: 'Apr 15, 2027', stage: 'Harvest', note: 'Combine at 12% moisture · ~52 mnd/acre'),
    ]),
    'Cotton': CropSchedule(duration: '6 months', harvest: 'Nov 2026', rows: [
      ScheduleRow(date: 'May 15, 2026', stage: 'Sowing', note: 'BT seed · 4–5 kg/acre · 30 cm plants'),
      ScheduleRow(date: 'Jun 05, 2026', stage: 'Thinning & 1st irrigation', note: 'One plant per hole'),
      ScheduleRow(date: 'Jun 25, 2026', stage: 'Nitrogen — 1st dose', note: 'Urea + inter-culturing'),
      ScheduleRow(date: 'Jul–Aug 2026', stage: 'Flowering & bolls', note: 'Pink bollworm scouting, weekly'),
      ScheduleRow(date: 'Sep 10, 2026', stage: 'Boll development', note: 'Potassium spray, maintain moisture'),
      ScheduleRow(date: 'Oct–Nov 2026', stage: 'Picking', note: '3–4 pickings · ~28 mnd/acre'),
    ]),
  };


  /// Ledger lines booked against a parcel, shown on its budget detail screen.
  static const _parcelLedger = [
    (cat: 'Fertilizer', title: 'Urea — 5 bags', amount: 42000, date: 'Aug 20', status: 'Approved', parcel: 'Chak 12 North'),
    (cat: 'Labour', title: 'Sowing wages — 14 workers', amount: 112000, date: 'Aug 12', status: 'Approved', parcel: 'Chak 12 North'),
    (cat: 'Seeds', title: 'Certified wheat seed', amount: 88000, date: 'Aug 02', status: 'Approved', parcel: 'Chak 12 North'),
    (cat: 'Fuel', title: 'Diesel for tractor', amount: 18500, date: 'Aug 19', status: 'Pending', parcel: 'Green Acres'),
    (cat: 'Irrigation', title: 'Canal water charges', amount: 34000, date: 'Aug 10', status: 'Approved', parcel: 'Green Acres'),
    (cat: 'Repairs', title: 'Tube-well motor rewind', amount: 26000, date: 'Aug 07', status: 'Approved', parcel: 'Green Acres'),
    (cat: 'Labour', title: 'Scouting wages', amount: 96000, date: 'Aug 18', status: 'Pending', parcel: 'Riverside Block'),
    (cat: 'Seeds', title: 'Cotton seed — BT', amount: 64000, date: 'Jul 28', status: 'Approved', parcel: 'Riverside Block'),
    (cat: 'Fertilizer', title: 'DAP — 3 bags', amount: 33000, date: 'Aug 05', status: 'Approved', parcel: 'Kot Addu Field'),
  ];

  static List<({String cat, String title, int amount, String date, String status, String parcel})>
      parcelExpenses(String parcelName) =>
          _parcelLedger.where((x) => x.parcel == parcelName).toList();

  // ---- Worker role ----

  static List<WorkerTaskModel> freshWorkerTasks() => [
        WorkerTaskModel(
          id: 'wt1',
          titleEn: 'Apply nitrogen fertilizer',
          titleUr: 'نائٹروجن کھاد ڈالیں',
          parcelEn: 'Chak 12 North',
          parcelUr: 'چک 12 نارتھ',
          priority: Priority.high,
          status: TaskStatus.assigned,
          insEn: 'Apply urea evenly across rows 1–28. Wear gloves. Photograph before and after each section.',
          insUr: 'قطار 1 سے 28 تک یوریا کو یکساں طور پر ڈالیں۔ دستانے پہنیں۔ ہر حصے سے پہلے اور بعد میں تصویر لیں۔',
        ),
        WorkerTaskModel(
          id: 'wt2',
          titleEn: 'Clear irrigation channel',
          titleUr: 'آبپاشی کی نالی صاف کریں',
          parcelEn: 'Chak 12 North',
          parcelUr: 'چک 12 نارتھ',
          priority: Priority.medium,
          status: TaskStatus.inProgress,
          insEn: 'Remove debris along the north channel so water flows freely into section B.',
          insUr: 'شمالی نالی سے ملبہ ہٹائیں تاکہ پانی سیکشن بی میں آزادانہ طور پر بہہ سکے۔',
        ),
        WorkerTaskModel(
          id: 'wt3',
          titleEn: 'Repair tube-well pump',
          titleUr: 'ٹیوب ویل پمپ کی مرمت',
          parcelEn: 'Kot Addu Field',
          parcelUr: 'کوٹ ادو فیلڈ',
          priority: Priority.medium,
          status: TaskStatus.submitted,
          insEn: 'Diagnose the motor fault and report findings before ordering parts.',
          insUr: 'موٹر کی خرابی کی تشخیص کریں اور پرزے منگوانے سے پہلے نتائج کی اطلاع دیں۔',
          fbEn: null,
          fbUr: null,
        ),
        WorkerTaskModel(
          id: 'wt4',
          titleEn: 'Scout for pink bollworm',
          titleUr: 'گلابی سنڈی کی نگرانی',
          parcelEn: 'Riverside Block',
          parcelUr: 'ریورسائیڈ بلاک',
          priority: Priority.low,
          status: TaskStatus.approved,
          insEn: 'Inspect 20 plants per acre for boll damage and larvae.',
          insUr: 'فی ایکڑ 20 پودوں کا معائنہ کریں تاکہ ٹینڈوں کے نقصان اور سنڈیوں کا پتہ چل سکے۔',
          fbEn: 'Good coverage — thank you for the clear photos.',
          fbUr: 'اچھی کوریج — واضح تصاویر کے لیے شکریہ۔',
          fbBy: 'Ahmed Raza',
        ),
      ];

  // Dated rows with hour totals, matching the attendance list in the mock.
  static const attendance = [
    AttendanceDay(day: 'Mon 25', hrs: '8h 10m', present: true),
    AttendanceDay(day: 'Tue 26', hrs: '7h 50m', present: true),
    AttendanceDay(day: 'Wed 27', hrs: '8h 05m', present: true),
    AttendanceDay(day: 'Thu 28', hrs: '—', present: false),
    AttendanceDay(day: 'Fri 29', hrs: '8h 20m', present: true),
  ];

  static const payments = [
    PaymentEntry(labelEn: 'Weekly wages', labelUr: 'ہفتہ وار اجرت', date: 'Aug 24', amount: 9800, credit: true),
    PaymentEntry(labelEn: 'Cash advance', labelUr: 'پیشگی رقم', date: 'Aug 15', amount: 5000, credit: false),
    PaymentEntry(labelEn: 'Weekly wages', labelUr: 'ہفتہ وار اجرت', date: 'Aug 17', amount: 8400, credit: true),
  ];

  static final threads = <ThreadInfo>[
    ThreadInfo(id: 'th1', name: 'Bilal Khan', sub: 'Manager · Chak 12 North', initials: 'BK', unread: 1, messages: [
      const ChatBubble(me: false, text: 'Fertilizer application is done, sending photos now.'),
      const ChatBubble(me: false, voice: true, dur: '0:18'),
      const ChatBubble(me: true, text: 'Received, looks good. Approved.'),
    ]),
    ThreadInfo(id: 'th2', name: 'Ahmed Raza', sub: 'Landowner', initials: 'AR', messages: [
      const ChatBubble(me: false, text: 'Can you check the SE zone today?'),
      const ChatBubble(me: true, text: 'On it, heading there now.'),
    ]),
    ThreadInfo(id: 'th3', name: 'Sana Iqbal', sub: 'Manager · Green Acres', initials: 'SI', messages: [
      const ChatBubble(me: false, text: 'Tube-well part ordered, should arrive Thursday.'),
    ]),
  ];

}

class Lang {
  final String title;
  final String online;
  final String placeholder;
  final List<String> prompts;
  final String greeting;
  const Lang({required this.title, required this.online, required this.placeholder, required this.prompts, required this.greeting});
}

const langEn = Lang(
  title: 'Advisor',
  online: 'Online now',
  placeholder: 'Ask about your estate…',
  prompts: ['When should I irrigate Chak 12?', 'Best crop for Green Acres?', 'Explain the vegetation drop'],
  greeting: 'Assalam-o-alaikum, Ahmed. I am your Cropsify advisor. Ask me about crop plans, weather, irrigation, or any of your parcels.',
);

const langUr = Lang(
  title: 'مشیر',
  online: 'ابھی آن لائن',
  placeholder: 'اپنی زمین کے بارے میں پوچھیں…',
  prompts: ['چک 12 کو کب پانی دوں؟', 'گرین ایکڑز کے لیے بہترین فصل؟', 'سبزے کی کمی کی وضاحت کریں'],
  greeting: 'السلام علیکم احمد، میں آپ کا کراپسیفائی مشیر ہوں۔ فصل کی منصوبہ بندی، موسم، آبپاشی یا اپنی زمینوں کے بارے میں پوچھیں۔',
);

String aiReply(String q, String lang) {
  final l = q.toLowerCase();
  final ur = lang == 'ur';
  bool has(List<String> ks) => ks.any((k) => l.contains(k));

  if (has(['irrigat', 'chak', 'پانی', 'چک'])) {
    return ur
        ? 'چک 12 نارتھ (گندم، لوم مٹی): آج آبپاشی نہ کریں — زمین کی نمی 62% پر مناسب ہے۔ اگلا خشک ونڈو ہفتہ–اتوار ہے۔ جمعرات/جمعہ سے پرہیز کریں جب 24 ملی میٹر بارش متوقع ہے۔'
        : 'For Chak 12 North (wheat, loam soil): skip irrigation today — soil moisture is adequate at 62%. The next dry window is Saturday to Sunday. Avoid Thursday and Friday, when 24mm of rain is forecast.';
  }
  if (has(['green acres', 'crop', 'best', 'فصل', 'گرین'])) {
    return ur
        ? 'گرین ایکڑز (بہاولپور، کلے لوم) کے لیے گنا سب سے موزوں ہے — متوقع منافع PKR 520,000، 94% موزونیت۔ گندم کم لاگت کا اچھا متبادل ہے۔'
        : 'For Green Acres (Bahawalpur, clay loam), sugarcane ranks highest — projected profit PKR 520,000 at 94% suitability. Wheat is a strong lower-input alternative. Shall I show the full breakdown?';
  }
  if (has(['ndvi', 'drop', 'vegetation', 'سبز'])) {
    return ur
        ? 'گرین ایکڑز SE زون (4.2 ایکڑ) میں سبزے کی 18% کمی زیادہ تر پانی کی کمی ظاہر کرتی ہے۔ میں نے آپ کے منیجر کے لیے تحقیقاتی ٹاسک تیار کر دیا ہے۔ منظور کریں؟'
        : 'The 18% vegetation drop on Green Acres SE zone (4.2 ac) most likely indicates water stress — the pattern is uniform rather than patchy. I have pre-drafted an investigation task for your manager. Approve it?';
  }
  if (has(['weather', 'rain', 'موسم', 'بارش'])) {
    return ur
        ? 'مظفر گڑھ میں 48 گھنٹوں میں تیز بارش (~24 ملی میٹر) متوقع ہے۔ ریورسائیڈ بلاک پر اسپرے روکیں اور سامان محفوظ کریں۔'
        : 'Heavy rain (~24mm) is expected near Muzaffargarh within 48 hours. Hold off spraying Riverside Block and secure loose equipment. I can adjust the crop calendar automatically.';
  }
  return ur
      ? 'سمجھ گیا۔ آپ کے چار زمینوں کی بنیاد پر، میں پہلے گرین ایکڑز کے پانی کی کمی کے الرٹ کو ترجیح دوں گا۔ کیا میں ٹاسک بناؤں یا سیٹلائٹ میپ کھولوں؟'
      : 'Understood. Based on your four parcels this season, I would prioritise the Green Acres water-stress alert first. Would you like me to draft a task or open the satellite map?';
}

const wkrAiEn = Lang(
  title: 'Work Helper',
  online: 'Online now',
  placeholder: 'Ask about your tasks…',
  prompts: ['How do I apply urea evenly?', 'When is my next payment?', 'What time should I check in?'],
  greeting: 'Assalam-o-alaikum, Imran. I am your Work Helper. Ask me about your tasks, wages, or how to complete an assignment.',
);

const wkrAiUr = Lang(
  title: 'ورک ہیلپر',
  online: 'ابھی آن لائن',
  placeholder: 'اپنے کاموں کے بارے میں پوچھیں…',
  prompts: ['یوریا یکساں طور پر کیسے ڈالوں؟', 'میری اگلی ادائیگی کب ہے؟', 'مجھے کس وقت حاضری لگانی چاہیے؟'],
  greeting: 'السلام علیکم عمران، میں آپ کا ورک ہیلپر ہوں۔ اپنے کاموں، اجرت یا کسی ٹاسک کو مکمل کرنے کے طریقے کے بارے میں پوچھیں۔',
);

String workerAiReply(String q, String lang) {
  final l = q.toLowerCase();
  final ur = lang == 'ur';
  bool has(List<String> ks) => ks.any((k) => l.contains(k));

  if (has(['urea', 'fertil', 'apply', 'یوریا', 'کھاد'])) {
    return ur
        ? 'یوریا کو قطار 1 سے 28 تک یکساں طور پر ڈالیں۔ دستانے پہنیں اور ہر حصے کی پہلے اور بعد کی تصویر لیں۔'
        : 'Apply urea evenly across rows 1–28. Wear gloves, and photograph each section before and after so the manager can verify coverage.';
  }
  if (has(['pay', 'wage', 'money', 'ادائیگی', 'اجرت'])) {
    return ur
        ? 'آپ کی اگلی ہفتہ وار اجرت پیر کو جمع ہوگی۔ گزشتہ ادائیگی PKR 9,800 تھی۔'
        : 'Your next weekly wage lands on Monday. Your last payment was PKR 9,800 for Aug 12–18.';
  }
  if (has(['check', 'time', 'حاضری', 'وقت'])) {
    return ur
        ? 'حاضری صبح 7 بجے سے پہلے لگانی چاہیے۔ آج آپ نے 06:52 پر چیک ان کیا۔'
        : 'Check in before 7:00 AM. Today you checked in at 06:52 AM — right on time.';
  }
  return ur
      ? 'سمجھ گیا۔ آپ کے پاس آج 2 جاری کام ہیں۔ کیا میں تفصیلات دکھاؤں؟'
      : 'Understood. You have 2 active tasks today. Would you like me to walk you through the next one?';
}
