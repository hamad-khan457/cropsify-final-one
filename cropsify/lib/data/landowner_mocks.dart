import 'models/manager_model.dart';

/// Stand-in data for parts of the landowner screens the backend does not serve
/// yet. Everything here is shown only where the real source is missing; each
/// entry says what should replace it.
///
/// Nothing in this file may reach a request: the ids are not UUIDs.

/// What a manager on the directory asks for a month.
///
/// TODO(api): `/managers/search` has no expected-salary field. Add one
/// (`expected_salary_pkr`) to the manager profile and read it in
/// `ManagerModel.fromJson`; then delete this map. Until then a real manager
/// shows no asking price, and only the sample managers below do.
const Map<String, int> mockAskingSalaryPkr = {
  'mock-usman': 55000,
  'mock-sajid': 45000,
  'mock-kamran': 38000,
};

/// The Available tab before sign-in, when there is no directory to read.
///
/// TODO(api): signed in, the tab reads `AppState.allManagers`
/// (`GET /managers/search`); this list is only the offline/sample fallback.
const List<ManagerModel> mockAvailableManagers = [
  ManagerModel(
    id: 'mock-usman',
    fullName: 'Usman Tariq',
    location: 'Multan',
    yearsExperience: 6,
    specializations: ['Wheat', 'Cotton'],
    avgRating: 4.8,
    ratingCount: 21,
  ),
  ManagerModel(
    id: 'mock-sajid',
    fullName: 'Sajid Hussain',
    location: 'Muzaffargarh',
    yearsExperience: 4,
    specializations: ['Sugarcane'],
    avgRating: 4.3,
    ratingCount: 9,
  ),
  ManagerModel(
    id: 'mock-kamran',
    fullName: 'Kamran Iqbal',
    location: 'Layyah',
    yearsExperience: 2,
    specializations: ['Wheat', 'Rice'],
  ),
];

/// One line of a manager's payment history.
typedef MockPayment = ({String title, String detail, int amountPkr, bool upcoming});

/// Manager detail → Payments before sign-in.
///
/// TODO(api): signed in, the history is `ManagerPay.payments`
/// (`GET /managers/assignments/:id/pay`); this is the sample fallback only.
const List<MockPayment> mockPaymentHistory = [
  (title: 'December salary', detail: 'Due 1 Jan', amountPkr: 45000, upcoming: true),
  (title: 'November salary', detail: 'Paid 1 Dec · bank transfer', amountPkr: 45000, upcoming: false),
  (title: 'Wheat sowing bonus', detail: 'Paid 20 Nov · cash', amountPkr: 10000, upcoming: false),
  (title: 'October salary', detail: 'Paid 1 Nov · bank transfer', amountPkr: 45000, upcoming: false),
];

/// Manager detail → Rating: the per-category scores out of five.
///
/// TODO(api): the server rates a month as a whole (one star figure per
/// review); it has no per-category scores. "Finishes tasks on time" is worked
/// out from `ManagerPerformance` when it is loaded; the other three need new
/// fields on the monthly review (`POST /managers/:id/rate`) before they can be
/// real. Signed in, a category with no data reads "Not measured yet" rather
/// than showing these numbers.
const Map<String, double> mockCategoryScores = {
  'Finishes tasks on time': 4.5,
  'Photo proof quality': 4.8,
  'Expense records': 4.4,
  'Communication': 4.7,
};

/// Manager detail → Rating before sign-in: stars given each month, newest
/// first, with the comment.
///
/// TODO(api): signed in, these are `AppState.managerReviews(...)`.
const List<({String month, int stars, String? note})> mockReviews = [
  (month: 'Nov 2026', stars: 5, note: 'Done a day early, clear photos of every channel.'),
  (month: 'Oct 2026', stars: 4, note: 'Good month. Expense receipts came in late twice.'),
  (month: 'Sep 2026', stars: 5, note: null),
];
