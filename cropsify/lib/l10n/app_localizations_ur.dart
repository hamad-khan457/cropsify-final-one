// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Urdu (`ur`).
class AppLocalizationsUr extends AppLocalizations {
  AppLocalizationsUr([String locale = 'ur']) : super(locale);

  @override
  String get jobStepDone => 'ہو گیا';

  @override
  String get jobStepLocked => 'پہلے اوپر والا مرحلہ مکمل کریں';

  @override
  String get jobTakePhoto => 'مکمل کام کی تصویر لیں';

  @override
  String get jobPhotoAfterSteps => 'تمام مراحل مکمل کریں، پھر تصویر لیں';

  @override
  String get jobPhotoSent => 'تصویر مقام کے ساتھ بھیج دی گئی';

  @override
  String get jobPhotoQueued => 'تصویر محفوظ — سگنل آنے پر بھیج دی جائے گی';

  @override
  String get jobPhotoOutside =>
      'یہ تصویر کھیت سے باہر لی گئی — مینیجر کو یہ نظر آئے گا';

  @override
  String get jobRetakePhoto => 'دوبارہ لیں';

  @override
  String get jobNeedsGps => 'مقام (جی پی ایس) آن کریں اور دوبارہ تصویر لیں';

  @override
  String get jobCameraFailed => 'کیمرہ نہیں کھل سکا';

  @override
  String get jobCompleteHint =>
      'کام ختم کرنے کے لیے تمام مراحل کریں اور تصویر لیں';

  @override
  String jobStepsProgress(int done, int total) {
    return '$total میں سے $done مراحل مکمل';
  }

  @override
  String get reportAction => 'رپورٹ کریں';

  @override
  String get reportMessageTitle => 'اس پیغام کی شکایت کریں';

  @override
  String get reportPhotoTitle => 'اس تصویر کی شکایت کریں';

  @override
  String get reportCommentTitle => 'اس تبصرے کی شکایت کریں';

  @override
  String get reportHint =>
      'ایک نگران اسے دیکھے گا۔ دوسرے شخص کو یہ نہیں بتایا جاتا کہ شکایت کس نے کی۔';

  @override
  String get reportReasonAbuse => 'گالی یا توہین';

  @override
  String get reportReasonThreat => 'دھمکی';

  @override
  String get reportReasonSpam => 'فضول یا دھوکہ';

  @override
  String get reportReasonOther => 'کچھ اور';

  @override
  String get reportDetailsHint => 'مزید تفصیل (اختیاری)';

  @override
  String get reportSend => 'شکایت بھیجیں';

  @override
  String get reportSent => 'شکریہ — ایک نگران اسے دیکھے گا';

  @override
  String get reportAlready => 'آپ پہلے ہی اس کی شکایت کر چکے ہیں';

  @override
  String get moderationHiddenMessage => 'نگران نے ہٹا دیا';

  @override
  String get moderationNoticesTitle => 'نگرانی کے نوٹس';

  @override
  String get moderationNoticesEmpty =>
      'یہاں کچھ نہیں۔ اگر نگران آپ کو تنبیہ کرے یا آپ کی لکھی کوئی چیز چھپا دے تو نوٹس یہاں آئے گا۔';

  @override
  String get moderationWarned => 'تنبیہ';

  @override
  String get moderationHidden => 'چھپا دیا گیا';

  @override
  String get moderationAppeal => 'اپیل کریں';

  @override
  String get moderationAppealHint =>
      'بتائیں کہ فیصلہ کیوں غلط ہے۔ آپ صرف ایک بار اپیل کر سکتے ہیں۔';

  @override
  String get moderationAppealSend => 'اپیل بھیجیں';

  @override
  String get moderationAppealSent =>
      'اپیل بھیج دی گئی — نگران اس کا جائزہ لے گا';

  @override
  String get moderationAppealWaiting => 'اپیل زیرِ غور ہے';

  @override
  String get moderationAppealUpheld => 'اپیل منظور نہیں ہوئی';

  @override
  String get moderationAppealOverturned => 'اپیل منظور ہو گئی';

  @override
  String get moderationTooShort => 'کم از کم ۵ حروف لکھیں';

  @override
  String get announcementDismiss => 'بند کریں';

  @override
  String get feedbackAboutMeTitle => 'میرے بارے میں رائے';

  @override
  String get feedbackEmpty => 'ابھی کوئی تحریری رائے نہیں۔';

  @override
  String get workerToday => 'آج';

  @override
  String get workerTasks => 'کام';

  @override
  String get workerAttend => 'حاضری';

  @override
  String get workerWallet => 'بٹوہ';

  @override
  String get workerMessages => 'پیغامات';

  @override
  String get workerKicker => 'ورکر';

  @override
  String get todayNoConnection => 'سگنل نہیں';

  @override
  String get todayNoManagerHasAdded =>
      'ابھی کسی مینیجر نے آپ کو رجسٹر نہیں کیا۔ مینیجر سے کہیں کہ آپ کو اس فون نمبر سے رجسٹر کرے، یا اپنی پروفائل میں علاقہ لکھیں تاکہ قریب کے مینیجر آپ کو ڈھونڈ سکیں۔';

  @override
  String get todayCheckedIn => 'حاضری لگ گئی';

  @override
  String get todayYouAreCheckedOut => 'آپ حاضر نہیں ہیں';

  @override
  String get todaySince => 'وقت';

  @override
  String todayInOut(Object workerSince, Object checkedOutAt) {
    return 'آج: $workerSince سے $checkedOutAt تک';
  }

  @override
  String get todayCheckOut => 'چھٹی کریں';

  @override
  String get todayCheckIn => 'حاضری لگائیں';

  @override
  String get todayTodaysTasks => 'آج کے کام';

  @override
  String get todayViewAll => 'سب دیکھیں';

  @override
  String get todayNoJobsGivenYet =>
      'آج کوئی کام نہیں دیا گیا۔ مینیجر کام دے گا تو یہاں نظر آئے گا۔';

  @override
  String get todayEarnedMonth => 'اس ماہ کمائی';

  @override
  String get todayDaysWorked => 'دن کام';

  @override
  String get todayNotCheckedIn => 'حاضری نہیں لگی';

  @override
  String get todayOnSiteSample => 'موقع پر · چک ۱۲ شمالی';

  @override
  String get todaySavedPhoneSentWhen =>
      'فون میں محفوظ — سگنل آنے پر بھیجی جائے گی';

  @override
  String get todayOnSite => 'موقع پر';

  @override
  String get todayOutsideFarmBoundaryManager =>
      'کھیت کی حد سے باہر — مینیجر کو اطلاع ہے';

  @override
  String get todayLocationNotVerified => 'مقام کی تصدیق نہیں ہو سکی';

  @override
  String get todayCheckedInVerified => 'حاضری لگ گئی — مقام تصدیق شدہ';

  @override
  String get todayCheckedInOutside =>
      'حاضری لگ گئی، مگر کھیت کی حد سے باہر — مینیجر کو اطلاع دے دی گئی';

  @override
  String get todayCheckedInNoGps => 'حاضری لگ گئی — جی پی ایس دستیاب نہیں تھا';

  @override
  String get todayQueuedIn =>
      'سگنل نہیں — حاضری فون میں محفوظ ہے، سگنل آتے ہی بھیج دی جائے گی';

  @override
  String get todayQueuedOut =>
      'سگنل نہیں — چھٹی کا وقت محفوظ ہے، بعد میں بھیج دیا جائے گا';

  @override
  String get todayCheckedOutToast => 'چھٹی ہو گئی';

  @override
  String get todayNotRegistered =>
      'آپ ابھی کسی فارم پر رجسٹر نہیں — مینیجر سے کہیں کہ آپ کو اس فون نمبر سے رجسٹر کرے';

  @override
  String get tasksMyTasks => 'میرے کام';

  @override
  String get tasksNoJobsGivenYet =>
      'ابھی کوئی کام نہیں دیا گیا۔ مینیجر کام دے گا تو یہاں نظر آئے گا۔';

  @override
  String get attendanceAttendance => 'حاضری';

  @override
  String get attendanceMarkedAutomaticallyGpsCheck =>
      'آج والی سکرین پر جی پی ایس حاضری سے خودکار درج ہوتی ہے۔';

  @override
  String get attendanceNoAttendanceRecordedMonth =>
      'اس ماہ ابھی کوئی حاضری درج نہیں۔';

  @override
  String get attendancePresent => 'حاضر';

  @override
  String get attendanceLeave => 'چھٹی';

  @override
  String get walletDailyWage => 'یومیہ اجرت';

  @override
  String get walletDaysWorked => 'دن کام';

  @override
  String get walletHowWasWorkedOut => 'حساب';

  @override
  String walletOutsideDays(Object wageLocationMismatches) {
    return 'اس ماہ $wageLocationMismatches دن جی پی ایس نے کھیت سے باہر دکھایا۔';
  }

  @override
  String get walletRecentPayments => 'حالیہ ادائیگیاں';

  @override
  String get walletNoPaymentsYet => 'ابھی کوئی ادائیگی نہیں۔';

  @override
  String get payoutCardTitle => 'اپنی اجرت وصول کریں';

  @override
  String get payoutCardNone =>
      'وہ جاز کیش، ایزی پیسہ یا بینک اکاؤنٹ درج کریں جس میں آپ کی اجرت آئے۔';

  @override
  String get payoutCardAdd => 'اکاؤنٹ شامل کریں';

  @override
  String get payoutCardChange => 'تبدیل کریں';

  @override
  String get payoutCardPending => 'آپ کے فون پر بھیجے گئے کوڈ کا انتظار ہے';

  @override
  String get payoutCardEnterCode => 'کوڈ درج کریں';

  @override
  String payoutCardOnHold(Object date) {
    return 'نئے اکاؤنٹ میں رقم $date سے آنا شروع ہوگی';
  }

  @override
  String get payoutScreenTitle => 'اجرت کا اکاؤنٹ';

  @override
  String get payoutChooseMethod => 'آپ کی اجرت کہاں بھیجی جائے؟';

  @override
  String get payoutMethodBank => 'بینک اکاؤنٹ';

  @override
  String get payoutAccountTitle => 'اکاؤنٹ پر درج نام';

  @override
  String get payoutAccountTitleHint =>
      'جیسا جاز کیش، ایزی پیسہ یا بینک میں درج ہے';

  @override
  String get payoutNumberWallet => 'اکاؤنٹ کا موبائل نمبر';

  @override
  String get payoutNumberBank => 'آئی بین (IBAN)';

  @override
  String get payoutNeedTitle => 'اکاؤنٹ پر درج نام لکھیں';

  @override
  String get payoutNeedNumber => 'پورا اکاؤنٹ نمبر لکھیں';

  @override
  String get payoutWhyCode =>
      'آپ کی اجرت کی حفاظت کے لیے آپ کے اپنے فون پر کوڈ بھیجا جاتا ہے۔ کوئی اور، حتیٰ کہ آپ کا مینیجر بھی، اجرت کا اکاؤنٹ نہیں بدل سکتا۔';

  @override
  String get payoutSendCode => 'میرے فون پر کوڈ بھیجیں';

  @override
  String payoutCodeSentTo(Object phone) {
    return 'آپ کے فون $phone پر بھیجا گیا 6 ہندسوں کا کوڈ درج کریں';
  }

  @override
  String get payoutCodeLabel => '6 ہندسوں کا کوڈ';

  @override
  String get payoutNeedCode => 'ایس ایم ایس والے 6 ہندسے لکھیں';

  @override
  String get payoutConfirm => 'تصدیق کریں';

  @override
  String get payoutResend => 'تفصیل بدلیں یا نیا کوڈ منگوائیں';

  @override
  String payoutTestCode(Object code) {
    return 'آزمائشی کوڈ (ابھی ایس ایم ایس سروس نہیں): $code';
  }

  @override
  String payoutSaved(Object account) {
    return 'محفوظ ہو گیا۔ آپ کی اجرت $account میں آئے گی۔';
  }

  @override
  String get payoutCurrent => 'موجودہ اکاؤنٹ';

  @override
  String get jobInstructions => 'ہدایات';

  @override
  String get jobGetDirections => 'راستہ دیکھیں';

  @override
  String get jobAddPhoto => 'تصویر شامل کریں';

  @override
  String get jobGpsTimeStampedAutomatically => 'جی پی ایس اور وقت خودکار درج';

  @override
  String get jobProofSubmittedWaitingReview =>
      'ثبوت بھیج دیا — جائزے کا انتظار';

  @override
  String get jobMarkedDoneManagerCheck => 'مکمل — مینیجر جانچ کرے گا';

  @override
  String get jobApprovedLandowner => 'مالک نے منظور کر لیا';

  @override
  String get jobManagerFeedback => 'مینیجر کی رائے';

  @override
  String get jobStartTask => 'کام شروع کریں';

  @override
  String get jobSubmitPhotoProof => 'تصویری ثبوت بھیجیں';

  @override
  String get jobCouldNotSaveTry => 'محفوظ نہیں ہوا';

  @override
  String get jobNotDoneYet => 'ابھی مکمل نہیں';

  @override
  String get jobMarkDone => 'مکمل کریں';

  @override
  String get menuOn => 'آن';

  @override
  String get menuOff => 'بند';

  @override
  String get menuOffline => 'آف لائن';

  @override
  String menuWaiting(Object outboxCount) {
    return '$outboxCount بھیجنے باقی';
  }

  @override
  String get menuUpToDate => 'سب بھیج دیا گیا';

  @override
  String get menuSignInToEditProfile => 'پروفائل بدلنے کے لیے سائن ان کریں';

  @override
  String get menuEditProfile => 'پروفائل میں تبدیلی';

  @override
  String get menuSignOut => 'سائن آؤٹ';

  @override
  String get profileEnterNameAtLeast => 'اپنا نام لکھیں (کم از کم 2 حروف)';

  @override
  String get profileKeepUnder120Characters => '120 حروف سے کم رکھیں';

  @override
  String get profileKeepUnder200Characters => '200 حروف سے کم رکھیں';

  @override
  String get profileEnterWholeYears0 => 'پورے سال لکھیں، 0 سے 80 تک';

  @override
  String get profileProfileSaved => 'پروفائل محفوظ ہو گئی';

  @override
  String get profileNoConnectionNothingWas => 'سگنل نہیں — کچھ محفوظ نہیں ہوا';

  @override
  String get profileProfilePicture => 'پروفائل تصویر';

  @override
  String get profileTakePhoto => 'تصویر کھینچیں';

  @override
  String get profileChooseFromGallery => 'گیلری سے چنیں';

  @override
  String get profileRemovePicture => 'تصویر ہٹائیں';

  @override
  String get profilePictureRemoved => 'تصویر ہٹا دی گئی';

  @override
  String get profileCouldNotOpenCamera => 'کیمرہ نہیں کھل سکا';

  @override
  String get profileCouldNotOpenGallery => 'گیلری نہیں کھل سکی';

  @override
  String get profilePictureUpdated => 'تصویر بدل گئی';

  @override
  String get profileNoConnectionPictureWas => 'سگنل نہیں — تصویر نہیں بدلی';

  @override
  String get profileAddPicture => 'تصویر لگائیں';

  @override
  String get profileChangePicture => 'تصویر بدلیں';

  @override
  String get profileFullName => 'پورا نام';

  @override
  String get profileYourName => 'آپ کا نام';

  @override
  String get profileQualification => 'تعلیم یا مہارت';

  @override
  String get profileEGBscHons => 'مثلاً میٹرک، ٹریکٹر چلانا';

  @override
  String get profileEducationFarmingExperienceOptional =>
      'آپ کی تعلیم یا کھیتی کا ہنر۔ اختیاری۔';

  @override
  String get profileArea => 'علاقہ';

  @override
  String get profileEGShujabadMultan => 'مثلاً شجاع آباد، ملتان';

  @override
  String get profileWhereLookWorkTown =>
      'جہاں آپ کام ڈھونڈتے ہیں — قصبہ اور ضلع۔ قریب کے مینیجر آپ کو اسی سے ڈھونڈتے ہیں۔';

  @override
  String get profileExperienceYears => 'تجربہ (سال)';

  @override
  String get profileEG5 => 'مثلاً 5';

  @override
  String get profileHowManyYearsHave =>
      'آپ نے کتنے سال کھیتوں میں کام کیا۔ کام دینے والے مینیجر یہ دیکھتے ہیں۔';

  @override
  String get profileSaving => 'محفوظ ہو رہا ہے';

  @override
  String get profileSaveChanges => 'محفوظ کریں';

  @override
  String get profileSignInDetails => 'سائن ان کی تفصیل';

  @override
  String get profileEmail => 'ای میل';

  @override
  String get profilePassword => 'پاس ورڈ';

  @override
  String get profileChange => 'بدلیں';

  @override
  String get settingsCouldNotLoadSaved => 'محفوظ ترتیبات نہیں مل سکیں';

  @override
  String get settingsCouldNotSaveCheck => 'محفوظ نہیں ہوا — سگنل دیکھیں';

  @override
  String get settingsSyncing => 'بھیج رہے ہیں…';

  @override
  String settingsWaiting(Object itemsCount) {
    return '$itemsCount بھیجنے باقی';
  }

  @override
  String settingsStatus(Object status) {
    return 'حالت — $status';
  }

  @override
  String get settingsNotSyncedYet => 'ابھی تک ہم آہنگ نہیں ہوا';

  @override
  String settingsLastSynced(Object value) {
    return 'آخری بار $value';
  }

  @override
  String settingsWaitingOnPhone(Object itemsCount) {
    return 'اس فون میں باقی · $itemsCount';
  }

  @override
  String settingsSavedWillSend(Object value) {
    return '$value محفوظ ہوا · خود بھیج دیا جائے گا';
  }

  @override
  String get settingsRetry => 'دوبارہ';

  @override
  String get settingsDiscard => 'ہٹا دیں';

  @override
  String get settingsSyncNow => 'ابھی بھیجیں';

  @override
  String get settingsSignInToLoad => 'معلومات کے لیے سائن ان کریں';

  @override
  String get settingsAlreadySyncing => 'پہلے سے بھیج رہے ہیں';

  @override
  String get settingsStillOfflineEverythingStays =>
      'ابھی بھی سگنل نہیں — سب کچھ فون میں محفوظ ہے';

  @override
  String get settingsUpToDateReloaded => 'سب تازہ ہے';

  @override
  String get settingsDiscardThis => 'اسے ہٹا دیں؟';

  @override
  String settingsDiscardWarning(Object label) {
    return '“$label” نہیں بھیجا جائے گا اور واپس نہیں آئے گا۔';
  }

  @override
  String get settingsKeep => 'رہنے دیں';

  @override
  String settingsTodayClock(Object clock) {
    return 'آج، $clock';
  }

  @override
  String settingsYesterdayClock(Object clock) {
    return 'کل، $clock';
  }

  @override
  String get settingsConnectInternetSeeDevices =>
      'اپنے اکاؤنٹ والے فون دیکھنے کے لیے انٹرنیٹ سے جڑیں۔';

  @override
  String get settingsWhereLoggedIn => 'آپ کہاں سائن ان ہیں';

  @override
  String get settingsTryAgain => 'دوبارہ کوشش کریں';

  @override
  String get settingsPhoneStaysLoggedOthers =>
      'یہ فون سائن ان رہے گا۔ باقی فون فوراً سائن آؤٹ ہو جائیں گے۔';

  @override
  String get settingsOnlyPhoneLoggedAccount =>
      'آپ کا اکاؤنٹ صرف اسی فون پر کھلا ہے۔';

  @override
  String get settingsLogOutDevice => 'اس فون سے سائن آؤٹ';

  @override
  String get settingsLocationUnknown => 'مقام معلوم نہیں';

  @override
  String get settingsThisDevice => 'یہ فون';

  @override
  String settingsLoggedInAt(Object value) {
    return 'سائن ان $value';
  }

  @override
  String settingsLastActive(Object value) {
    return 'آخری بار $value';
  }

  @override
  String get settingsNotLogOutChange =>
      'یہ آپ نہیں؟ اسے سائن آؤٹ کریں اور پاس ورڈ بدلیں۔';

  @override
  String get settingsLogOut => 'سائن آؤٹ';

  @override
  String settingsDeviceLoggedOut(Object model) {
    return '$model سائن آؤٹ ہو گیا';
  }

  @override
  String get settingsNoConnectionTryAgain => 'سگنل نہیں — بعد میں کوشش کریں';

  @override
  String get settingsEveryDeviceExceptPhone =>
      'اس فون کے سوا سب فون فوراً سائن آؤٹ ہو جائیں گے۔';

  @override
  String get settingsCancel => 'واپس';

  @override
  String get settingsActivityUnknown => 'معلوم نہیں';

  @override
  String get settingsActiveNow => 'ابھی فعال';

  @override
  String settingsMinutesAgo(Object inMinutes) {
    return '$inMinutes منٹ پہلے';
  }

  @override
  String settingsHoursAgo(Object inHours) {
    return '$inHours گھنٹے پہلے';
  }

  @override
  String get settingsYesterday => 'کل';

  @override
  String settingsDaysAgo(Object inDays) {
    return '$inDays دن پہلے';
  }

  @override
  String get passwordEnterCurrentPassword => 'اپنا موجودہ پاس ورڈ لکھیں۔';

  @override
  String get passwordChoosePasswordDifferentFrom =>
      'موجودہ پاس ورڈ سے مختلف پاس ورڈ چنیں۔';

  @override
  String get passwordPasswordChanged => 'پاس ورڈ بدل گیا';

  @override
  String get passwordNoConnectionPasswordWas => 'سگنل نہیں — پاس ورڈ نہیں بدلا';

  @override
  String get passwordChangePassword => 'پاس ورڈ بدلیں';

  @override
  String get passwordOnceHaveChosenNew =>
      'ای میل کے لنک سے نیا پاس ورڈ چن لیں، پھر اسے نیچے موجودہ پاس ورڈ کی جگہ لکھیں۔';

  @override
  String get passwordCurrentPassword => 'موجودہ پاس ورڈ';

  @override
  String get passwordForgotPassword => 'پاس ورڈ بھول گئے؟';

  @override
  String get passwordNewPassword => 'نیا پاس ورڈ';

  @override
  String get passwordAtLeast8Characters => 'کم از کم 8 حروف';

  @override
  String get passwordConfirmNewPassword => 'نیا پاس ورڈ دوبارہ';

  @override
  String get passwordTypeAgain => 'دوبارہ لکھیں';

  @override
  String get passwordUse8MoreCharacters =>
      '8 یا زیادہ حروف رکھیں، جن میں کم از کم ایک بڑا انگریزی حرف اور ایک ہندسہ ہو۔';

  @override
  String get emailThatAlreadyEmail => 'یہ پہلے سے آپ کی ای میل ہے۔';

  @override
  String get emailEnterPassword => 'اپنا پاس ورڈ لکھیں۔';

  @override
  String emailCodeSent(Object sentTo) {
    return 'کوڈ $sentTo پر بھیج دیا گیا';
  }

  @override
  String get emailEnter6DigitCode => '6 ہندسوں کا کوڈ لکھیں۔';

  @override
  String emailUpdated(Object sentTo) {
    return 'ای میل بدل گئی — اب $sentTo سے سائن ان کریں';
  }

  @override
  String get emailNoConnectionTryAgain =>
      'سگنل نہیں — سگنل آنے پر دوبارہ کوشش کریں';

  @override
  String get emailChangeEmail => 'ای میل بدلیں';

  @override
  String get emailNewEmail => 'نئی ای میل';

  @override
  String get emailYourCurrentPassword => 'آپ کا موجودہ پاس ورڈ';

  @override
  String get emailCode => 'کوڈ';

  @override
  String get emailSendNewCode => 'نیا کوڈ بھیجیں';

  @override
  String get emailUseDifferentEmail => 'دوسری ای میل';

  @override
  String get emailSending => 'بھیج رہے ہیں';

  @override
  String get emailChecking => 'جانچ رہے ہیں';

  @override
  String get emailSendCode => 'کوڈ بھیجیں';

  @override
  String get emailConfirmNewEmail => 'نئی ای میل پکی کریں';

  @override
  String get helpNoConnectionAnswersLoad =>
      'سگنل نہیں — سگنل آنے پر جواب نظر آئیں گے۔ آپ پھر بھی ہمیں فون یا ای میل کر سکتے ہیں۔';

  @override
  String helpNoPhoneAppFound(Object phone) {
    return 'فون ایپ نہیں ملی — اس نمبر پر کال کریں: $phone';
  }

  @override
  String helpNoEmailAppFound(Object email) {
    return 'ای میل ایپ نہیں ملی — یہاں لکھیں: $email';
  }

  @override
  String get helpSignInToSend =>
      'درخواست بھیجنے کے لیے سائن ان کریں — یا فون یا ای میل کریں';

  @override
  String get helpNoConnectionCallEmail => 'سگنل نہیں — فون یا ای میل کریں';

  @override
  String get helpMessageSupport => 'ہمیں پیغام بھیجیں';

  @override
  String get helpNeedsConnectionCallEmail => 'سگنل چاہیے — فون یا ای میل کریں';

  @override
  String get helpWeReplyHereApp => 'ہم یہیں ایپ میں جواب دیتے ہیں';

  @override
  String get helpCallUs => 'ہمیں فون کریں';

  @override
  String get helpEmailUs => 'ہمیں ای میل کریں';

  @override
  String get helpRequests => 'آپ کی درخواستیں';

  @override
  String get helpQuestionsHaveSentUs => 'آپ کے سوال اور ہمارے جواب';

  @override
  String helpOpenRequests(Object supportActive) {
    return '$supportActive کھلی — جواب دیکھنے کے لیے دبائیں';
  }

  @override
  String get helpStillNeedHelp => 'اور مدد چاہیے؟';

  @override
  String get helpReportProblem => 'مسئلہ بتائیں';

  @override
  String get helpSomethingNotWorkingPhones =>
      'کچھ کام نہیں کر رہا؟ آپ کے فون کی تفصیل ساتھ بھیجی جاتی ہے';

  @override
  String get helpSearchHelpEG => 'مدد تلاش کریں — مثلاً حاضری، اجرت';

  @override
  String helpNoAnswersQueryYet(Object query) {
    return '“$query” کا ابھی کوئی جواب نہیں۔ نیچے ہم سے پوچھیں — ہم عموماً ایک کاروباری دن میں جواب دیتے ہیں۔';
  }

  @override
  String get ticketChooseWhatAbout => 'چنیں کہ بات کس بارے میں ہے';

  @override
  String get ticketGiveShortTitle => 'ایک چھوٹا سا عنوان لکھیں';

  @override
  String get ticketTellUsLittleMore => 'تھوڑا اور بتائیں (کم از کم 10 حروف)';

  @override
  String ticketRequestRefSentWe(Object ref) {
    return 'درخواست #$ref بھیج دی گئی — جواب یہیں آئے گا';
  }

  @override
  String get ticketNoConnectionNothingWas =>
      'سگنل نہیں — کچھ نہیں بھیجا گیا۔ دوبارہ کوشش کریں، یا فون یا ای میل کریں۔';

  @override
  String get ticketWeUsuallyReplyWithin =>
      'ہم عموماً ایک کاروباری دن میں جواب دیتے ہیں';

  @override
  String get ticketWhatAbout => 'بات کس بارے میں ہے؟';

  @override
  String get ticketTitle => 'عنوان';

  @override
  String get ticketEGAppCloses => 'مثلاً حاضری لگاتے وقت ایپ بند ہو جاتی ہے';

  @override
  String get ticketEGCannotAdd => 'مثلاً میری اجرت غلط ہے';

  @override
  String get ticketTheseMightAnswer => 'شاید یہ جواب کام آئیں';

  @override
  String get ticketTellUsMore => 'تفصیل بتائیں';

  @override
  String get ticketWhatWereDoingWhat =>
      'آپ کیا کر رہے تھے، اور کیا ہوا؟ کیا ایسا ایک سے زیادہ بار ہوا؟';

  @override
  String get ticketWhatDoNeedHelp => 'آپ کو کس چیز میں مدد چاہیے؟';

  @override
  String get ticketPhotoScreenshotOptional => 'تصویر یا سکرین شاٹ (اختیاری)';

  @override
  String get ticketCamera => 'کیمرہ';

  @override
  String get ticketGallery => 'گیلری';

  @override
  String get ticketSending => 'بھیج رہے ہیں…';

  @override
  String get ticketSendCropsify => 'Cropsify کو بھیجیں';

  @override
  String get ticketNoConnectionShowingWhat =>
      'سگنل نہیں — آخری بار والی معلومات دکھا رہے ہیں۔';

  @override
  String get ticketNoConnectionMessageWas => 'سگنل نہیں — پیغام نہیں گیا';

  @override
  String get ticketThankThatHelpsUs =>
      'شکریہ — اس سے ہمیں بہتر ہونے میں مدد ملتی ہے';

  @override
  String get ticketRequest => 'درخواست';

  @override
  String ticketRequestRef(Object ref) {
    return 'درخواست #$ref';
  }

  @override
  String get ticketWeHaveRepliedAnswer =>
      'ہم نے جواب دے دیا — مزید مدد چاہیے تو نیچے لکھیں۔';

  @override
  String get ticketCropsifyTeamGetNotification =>
      'Cropsify ٹیم کے پاس ہے۔ جواب آنے پر آپ کو اطلاع ملے گی۔';

  @override
  String get ticketCropsifySupport => 'Cropsify مدد';

  @override
  String get ticketRating => 'آپ کی رائے';

  @override
  String get ticketHowDidWeDo => 'ہماری مدد کیسی رہی؟';

  @override
  String get ticketAnythingWeCouldDo => 'ہم کیا بہتر کر سکتے تھے؟ (اختیاری)';

  @override
  String get ticketSendRating => 'رائے بھیجیں';

  @override
  String get ticketPhotoAttached => 'تصویر لگ گئی';

  @override
  String get ticketWriteAgainReopen => 'دوبارہ کھولنے کے لیے لکھیں…';

  @override
  String get ticketWriteReply => 'جواب لکھیں…';

  @override
  String get ticketsConnectInternetSeeRequests =>
      'اپنی درخواستیں دیکھنے کے لیے انٹرنیٹ سے جڑیں۔';

  @override
  String get ticketsHelpSupport => 'مدد اور رابطہ';

  @override
  String get ticketsNoRequestsYet => 'ابھی کوئی درخواست نہیں';

  @override
  String get ticketsWhenMessageUsConversation =>
      'آپ ہمیں پیغام بھیجیں گے تو بات چیت یہاں نظر آئے گی۔';

  @override
  String get ticketsNewRequest => 'نئی درخواست';

  @override
  String get ticketsSupport => 'مدد: ';

  @override
  String get ticketsYou => 'آپ: ';

  @override
  String get ticketsYesterday => 'کل';

  @override
  String get workerSwitchLanguage => 'EN';

  @override
  String get statusAssigned => 'دیا گیا';

  @override
  String get statusPendingReview => 'جائزہ باقی';

  @override
  String get statusInProgress => 'جاری ہے';

  @override
  String get statusSubmitted => 'بھیج دیا';

  @override
  String get statusDone => 'مکمل';

  @override
  String get statusApproved => 'منظور';

  @override
  String get statusRejected => 'واپس کر دیا';

  @override
  String todayGreeting(String name) {
    return 'السلام علیکم، $name';
  }

  @override
  String get todayGreetingPlain => 'السلام علیکم';

  @override
  String get todayGpsAttendance => 'جی پی ایس حاضری';

  @override
  String get listenTooltip => 'سنیں';

  @override
  String get listenNoVoice => 'اس فون میں اردو آواز نہیں ہے';

  @override
  String get listenFailed => 'اس فون پر پڑھ کر سنایا نہیں جا سکا';

  @override
  String get listenNoUrduTitle => 'اس فون میں اردو آواز نہیں';

  @override
  String get listenNoUrduBody =>
      'اردو میں پڑھ کر سنانے کے لیے فون میں اردو آواز ہونی چاہیے۔ گوگل اسپیچ سروسز انسٹال کریں، پھر فون کی ترتیبات میں ٹیکسٹ ٹو اسپیچ کھول کر اردو آواز ڈاؤن لوڈ کریں۔ تب تک یہ بٹن کچھ نہیں پڑھے گا۔';

  @override
  String get listenNotNow => 'ابھی نہیں';

  @override
  String get listenInstallVoice => 'آواز انسٹال کریں';

  @override
  String speakTodayJobs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'آج $count کام ہیں',
      zero: 'آج کوئی کام نہیں',
    );
    return '$_temp0';
  }

  @override
  String speakTasks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'آپ کے پاس $count کام ہیں',
      zero: 'ابھی آپ کو کوئی کام نہیں دیا گیا',
    );
    return '$_temp0';
  }

  @override
  String speakDaysPresent(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'اس ماہ $count دن حاضری',
      zero: 'اس ماہ کوئی دن درج نہیں',
    );
    return '$_temp0';
  }

  @override
  String speakEarned(int amount) {
    return 'اس ماہ کمائی $amount روپے';
  }

  @override
  String speakDailyWage(int amount) {
    return 'یومیہ اجرت $amount روپے';
  }

  @override
  String speakDaysWorked(int count) {
    return 'کام کے دن $count';
  }

  @override
  String get passwordRule =>
      'کم از کم 8 حروف، جن میں ایک بڑا انگریزی حرف اور ایک ہندسہ ہو۔';

  @override
  String get passwordMismatch => 'دونوں پاس ورڈ ایک جیسے نہیں۔';

  @override
  String get emailInvalid => 'درست ای میل لکھیں۔';

  @override
  String settingsNotAccepted(String reason) {
    return 'قبول نہیں ہوا: $reason';
  }

  @override
  String get settingsRefusedByServer => 'سرور نے انکار کیا';

  @override
  String settingsSentItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count محفوظ چیزیں بھیج دی گئیں',
    );
    return '$_temp0';
  }

  @override
  String helpAnswerCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count جواب',
    );
    return '$_temp0';
  }

  @override
  String ticketResolved(String date) {
    return '$date حل ہو گیا۔ اگر ٹھیک نہیں ہوا تو نیچے دوبارہ لکھیں۔';
  }

  @override
  String menuDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count فون',
    );
    return '$_temp0';
  }

  @override
  String menuOpenRequests(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کھلی درخواست',
    );
    return '$_temp0';
  }

  @override
  String get logoutPhone => 'یہ فون';

  @override
  String logoutLoggedValue(Object value) {
    return 'سائن ان $value';
  }

  @override
  String get logoutSession => 'سیشن';

  @override
  String get logoutLogOut => 'سائن آؤٹ کریں؟';

  @override
  String get logoutSending => 'بھیج رہے ہیں…';

  @override
  String get logoutSendNow => 'ابھی بھیجیں';

  @override
  String get logoutLogOutDevice => 'اس فون سے سائن آؤٹ';

  @override
  String get logoutLoggedOut => 'سائن آؤٹ ہو گیا';

  @override
  String get logoutLogOutAllDevices => 'سب فونز سے سائن آؤٹ';

  @override
  String get logoutLoggedOutAllDevices => 'سب فونز سے سائن آؤٹ ہو گیا';

  @override
  String get logoutCancel => 'واپس';

  @override
  String logoutUnsentWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'فون میں محفوظ $count چیزیں ابھی نہیں بھیجی گئیں۔ ابھی سائن آؤٹ کیا تو یہ ضائع ہو جائیں گی۔',
    );
    return '$_temp0';
  }

  @override
  String logoutOtherDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'آپ کا اکاؤنٹ $count اور فون پر بھی کھلا ہے۔ آپ انہیں بھی سائن آؤٹ کر سکتے ہیں۔',
    );
    return '$_temp0';
  }

  @override
  String attendanceHours(String hours) {
    return '$hours گھنٹے';
  }

  @override
  String attendanceInSince(String time) {
    return '$time سے حاضر';
  }

  @override
  String get assistantSources => 'حوالے';

  @override
  String get assistantNewChat => 'نئی گفتگو';

  @override
  String get assistantFailed => 'معاون جواب نہیں دے سکا۔ دوبارہ کوشش کریں۔';

  @override
  String get assistantOffline => 'انٹرنیٹ نہیں۔ معاون کو انٹرنیٹ چاہیے۔';

  @override
  String get chatPhotoAttach => 'پودے کی تصویر لگائیں';

  @override
  String get chatPhotoTitle => 'پودے کی تصویر';

  @override
  String get chatPhotoHint =>
      'تصویر اسی فون پر بیماری کے ماڈل سے جانچی جاتی ہے۔ معاون کو صرف نتیجہ بھیجا جاتا ہے۔';

  @override
  String get chatPhotoCamera => 'تصویر کھینچیں';

  @override
  String get chatPhotoGallery => 'گیلری سے چنیں';

  @override
  String get chatPhotoCrop => 'کون سی فصل؟';

  @override
  String get chatPhotoNotSure => 'معلوم نہیں';

  @override
  String get chatPhotoChecking => 'تصویر جانچی جا رہی ہے…';

  @override
  String get chatPhotoNotSaved =>
      'تصویر جانچ لی گئی مگر محفوظ نہ ہو سکی۔ انٹرنیٹ دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String get chatPhotoUnreadable =>
      'یہ تصویر پڑھی نہ جا سکی۔ کوئی اور تصویر آزمائیں۔';

  @override
  String get chatPhotoNoCamera => 'کیمرہ یا گیلری نہیں کھل سکی۔';

  @override
  String get chatPhotoDefaultQuestion =>
      'اس پودے کو کیا مسئلہ ہے، اور مجھے کیا کرنا چاہیے؟';

  @override
  String get chatPhotoRemove => 'تصویر ہٹائیں';

  @override
  String get chatPhotoUnsure => 'غیر یقینی';

  @override
  String chatPhotoOtherCrop(String crop) {
    return 'بغیر فصل چنے ماڈل نے اسے $crop کی بیماری سمجھا۔ فصل دوبارہ دیکھیں۔';
  }

  @override
  String get priorityHigh => 'زیادہ ضروری';

  @override
  String get priorityMedium => 'درمیانہ';

  @override
  String get priorityLow => 'کم ضروری';

  @override
  String get msgTitle => 'پیغامات';

  @override
  String get msgNew => 'نیا پیغام';

  @override
  String get msgLoading => 'لوڈ ہو رہا ہے…';

  @override
  String get msgNoConversations => 'ابھی کوئی بات چیت نہیں۔';

  @override
  String get msgHintManager =>
      'جس زمیندار کے لیے آپ کام کرتے ہیں یا اپنے کھیتوں کے کسی مزدور کو لکھیں۔';

  @override
  String get msgHintWorker => 'اپنے کھیت کے منیجر کو لکھیں۔';

  @override
  String get msgHintLandowner => 'اپنے کسی کھیت پر لگائے گئے منیجر کو لکھیں۔';

  @override
  String get msgNoMessagesYet => 'ابھی کوئی پیغام نہیں';

  @override
  String get msgRoleLandowner => 'زمیندار';

  @override
  String get msgRoleManager => 'منیجر';

  @override
  String get msgRoleWorker => 'مزدور';

  @override
  String get msgPickPerson => 'نیا پیغام · کسی کو چنیں';

  @override
  String get msgNobodyYet =>
      'ابھی کسی کو پیغام نہیں بھیجا جا سکتا۔ جب کھیت پر منیجر لگے یا کوئی مزدور رجسٹر ہو تو بات چیت شروع ہو گی۔';

  @override
  String get chatAllowMic =>
      'آواز کا پیغام بھیجنے کے لیے مائیکروفون کی اجازت دیں';

  @override
  String get chatCouldNotRecord => 'ریکارڈنگ شروع نہیں ہو سکی';

  @override
  String get chatTooShort =>
      'تھوڑی دیر اور دبائیں — یہ بھیجنے کے لیے بہت چھوٹا تھا';

  @override
  String get chatEmpty =>
      'ابھی کوئی پیغام نہیں۔ سلام لکھیں — یا آواز کا پیغام بھیجیں۔';

  @override
  String get chatWriteHint => 'پیغام لکھیں…';

  @override
  String get chatSend => 'بھیجیں';

  @override
  String get chatRecordVoice => 'آواز کا پیغام ریکارڈ کریں';

  @override
  String get chatDiscard => 'مٹا دیں';

  @override
  String get chatRecording => 'ریکارڈنگ';

  @override
  String get chatBack => 'واپس';

  @override
  String get chatVoiceFailed => 'یہ آواز کا پیغام نہیں چل سکا';

  @override
  String get chatSending => 'بھیجا جا رہا ہے…';

  @override
  String get notifTitle => 'اطلاعات';

  @override
  String get notifNothingLeft => 'پڑھنے کو کچھ باقی نہیں';

  @override
  String get notifReadAll => 'سب پڑھ لیے';

  @override
  String get notifEmpty =>
      'ابھی کچھ نہیں۔ کام، خرچ، موسم اور فصل کی اطلاعات یہاں — اور فون پر — آئیں گی۔';

  @override
  String get notifNew => 'نئی';

  @override
  String get notifAllCaughtUp =>
      'سب اطلاعات پڑھ لی گئیں۔ نئے کام، خرچ، موسم اور فصل کی اطلاعات یہاں — اور فون پر — آئیں گی۔';

  @override
  String get notifEarlier => 'پہلے کی';

  @override
  String notifMarkedRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count اطلاعات پڑھ لی گئیں',
      one: '1 اطلاع پڑھ لی گئی',
    );
    return '$_temp0';
  }

  @override
  String get attendanceDayPresent => 'حاضر';

  @override
  String get attendanceDayLate => 'دیر سے';

  @override
  String get attendanceDayLeave => 'چھٹی';

  @override
  String get attendanceThisMonth => 'اس مہینے';

  @override
  String get walletReceived => 'ملے';

  @override
  String get walletDeducted => 'کٹوتی';
}
