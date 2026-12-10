import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ur.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ur')
  ];

  /// No description provided for @jobStepDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get jobStepDone;

  /// No description provided for @jobStepLocked.
  ///
  /// In en, this message translates to:
  /// **'Finish the step above first'**
  String get jobStepLocked;

  /// No description provided for @jobTakePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take a photo of the finished work'**
  String get jobTakePhoto;

  /// No description provided for @jobPhotoAfterSteps.
  ///
  /// In en, this message translates to:
  /// **'Finish every step, then take the photo'**
  String get jobPhotoAfterSteps;

  /// No description provided for @jobPhotoSent.
  ///
  /// In en, this message translates to:
  /// **'Photo sent with its location'**
  String get jobPhotoSent;

  /// No description provided for @jobPhotoQueued.
  ///
  /// In en, this message translates to:
  /// **'Photo saved — it will be sent when there is signal'**
  String get jobPhotoQueued;

  /// No description provided for @jobPhotoOutside.
  ///
  /// In en, this message translates to:
  /// **'This photo was taken outside the farm — your manager will see that'**
  String get jobPhotoOutside;

  /// No description provided for @jobRetakePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take again'**
  String get jobRetakePhoto;

  /// No description provided for @jobNeedsGps.
  ///
  /// In en, this message translates to:
  /// **'Turn on location (GPS) and take the photo again'**
  String get jobNeedsGps;

  /// No description provided for @jobCameraFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the camera'**
  String get jobCameraFailed;

  /// No description provided for @jobCompleteHint.
  ///
  /// In en, this message translates to:
  /// **'Do every step and take the photo to finish the job'**
  String get jobCompleteHint;

  /// No description provided for @jobStepsProgress.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total} steps done'**
  String jobStepsProgress(int done, int total);

  /// No description provided for @reportAction.
  ///
  /// In en, this message translates to:
  /// **'Report'**
  String get reportAction;

  /// No description provided for @reportMessageTitle.
  ///
  /// In en, this message translates to:
  /// **'Report this message'**
  String get reportMessageTitle;

  /// No description provided for @reportPhotoTitle.
  ///
  /// In en, this message translates to:
  /// **'Report this photo'**
  String get reportPhotoTitle;

  /// No description provided for @reportCommentTitle.
  ///
  /// In en, this message translates to:
  /// **'Report this comment'**
  String get reportCommentTitle;

  /// No description provided for @reportHint.
  ///
  /// In en, this message translates to:
  /// **'A moderator will look at it. The other person is not told who reported it.'**
  String get reportHint;

  /// No description provided for @reportReasonAbuse.
  ///
  /// In en, this message translates to:
  /// **'Abusive or insulting'**
  String get reportReasonAbuse;

  /// No description provided for @reportReasonThreat.
  ///
  /// In en, this message translates to:
  /// **'Threatening'**
  String get reportReasonThreat;

  /// No description provided for @reportReasonSpam.
  ///
  /// In en, this message translates to:
  /// **'Spam or a scam'**
  String get reportReasonSpam;

  /// No description provided for @reportReasonOther.
  ///
  /// In en, this message translates to:
  /// **'Something else'**
  String get reportReasonOther;

  /// No description provided for @reportDetailsHint.
  ///
  /// In en, this message translates to:
  /// **'Add details (optional)'**
  String get reportDetailsHint;

  /// No description provided for @reportSend.
  ///
  /// In en, this message translates to:
  /// **'Send report'**
  String get reportSend;

  /// No description provided for @reportSent.
  ///
  /// In en, this message translates to:
  /// **'Thanks — a moderator will look at it'**
  String get reportSent;

  /// No description provided for @reportAlready.
  ///
  /// In en, this message translates to:
  /// **'You have already reported this'**
  String get reportAlready;

  /// No description provided for @moderationHiddenMessage.
  ///
  /// In en, this message translates to:
  /// **'Removed by a moderator'**
  String get moderationHiddenMessage;

  /// No description provided for @moderationNoticesTitle.
  ///
  /// In en, this message translates to:
  /// **'Moderation notices'**
  String get moderationNoticesTitle;

  /// No description provided for @moderationNoticesEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing here. A notice appears if a moderator warns you or hides something you wrote.'**
  String get moderationNoticesEmpty;

  /// No description provided for @moderationWarned.
  ///
  /// In en, this message translates to:
  /// **'Warning'**
  String get moderationWarned;

  /// No description provided for @moderationHidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden'**
  String get moderationHidden;

  /// No description provided for @moderationAppeal.
  ///
  /// In en, this message translates to:
  /// **'Appeal'**
  String get moderationAppeal;

  /// No description provided for @moderationAppealHint.
  ///
  /// In en, this message translates to:
  /// **'Say why the decision is wrong. You can appeal only once.'**
  String get moderationAppealHint;

  /// No description provided for @moderationAppealSend.
  ///
  /// In en, this message translates to:
  /// **'Send appeal'**
  String get moderationAppealSend;

  /// No description provided for @moderationAppealSent.
  ///
  /// In en, this message translates to:
  /// **'Appeal sent — a moderator will review it'**
  String get moderationAppealSent;

  /// No description provided for @moderationAppealWaiting.
  ///
  /// In en, this message translates to:
  /// **'Appeal under review'**
  String get moderationAppealWaiting;

  /// No description provided for @moderationAppealUpheld.
  ///
  /// In en, this message translates to:
  /// **'Appeal not accepted'**
  String get moderationAppealUpheld;

  /// No description provided for @moderationAppealOverturned.
  ///
  /// In en, this message translates to:
  /// **'Appeal accepted'**
  String get moderationAppealOverturned;

  /// No description provided for @moderationTooShort.
  ///
  /// In en, this message translates to:
  /// **'Write at least 5 characters'**
  String get moderationTooShort;

  /// No description provided for @announcementDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get announcementDismiss;

  /// No description provided for @feedbackAboutMeTitle.
  ///
  /// In en, this message translates to:
  /// **'Feedback about me'**
  String get feedbackAboutMeTitle;

  /// No description provided for @feedbackEmpty.
  ///
  /// In en, this message translates to:
  /// **'No written feedback yet.'**
  String get feedbackEmpty;

  /// No description provided for @workerToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get workerToday;

  /// No description provided for @workerTasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get workerTasks;

  /// No description provided for @workerAttend.
  ///
  /// In en, this message translates to:
  /// **'Attend'**
  String get workerAttend;

  /// No description provided for @workerWallet.
  ///
  /// In en, this message translates to:
  /// **'Wallet'**
  String get workerWallet;

  /// No description provided for @workerMessages.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get workerMessages;

  /// No description provided for @workerKicker.
  ///
  /// In en, this message translates to:
  /// **'Worker'**
  String get workerKicker;

  /// No description provided for @todayNoConnection.
  ///
  /// In en, this message translates to:
  /// **'No connection'**
  String get todayNoConnection;

  /// No description provided for @todayNoManagerHasAdded.
  ///
  /// In en, this message translates to:
  /// **'No manager has added you to a farm yet. Ask your manager to register you with this phone number — or add your area in Edit profile so managers near you can find and hire you.'**
  String get todayNoManagerHasAdded;

  /// No description provided for @todayCheckedIn.
  ///
  /// In en, this message translates to:
  /// **'Checked in'**
  String get todayCheckedIn;

  /// No description provided for @todayYouAreCheckedOut.
  ///
  /// In en, this message translates to:
  /// **'You are checked out'**
  String get todayYouAreCheckedOut;

  /// No description provided for @todaySince.
  ///
  /// In en, this message translates to:
  /// **'Since'**
  String get todaySince;

  /// No description provided for @todayInOut.
  ///
  /// In en, this message translates to:
  /// **'Today: in {workerSince}, out {checkedOutAt}'**
  String todayInOut(Object workerSince, Object checkedOutAt);

  /// No description provided for @todayCheckOut.
  ///
  /// In en, this message translates to:
  /// **'Check out'**
  String get todayCheckOut;

  /// No description provided for @todayCheckIn.
  ///
  /// In en, this message translates to:
  /// **'Check in'**
  String get todayCheckIn;

  /// No description provided for @todayTodaysTasks.
  ///
  /// In en, this message translates to:
  /// **'Today\'s tasks'**
  String get todayTodaysTasks;

  /// No description provided for @todayViewAll.
  ///
  /// In en, this message translates to:
  /// **'VIEW ALL'**
  String get todayViewAll;

  /// No description provided for @todayNoJobsGivenYet.
  ///
  /// In en, this message translates to:
  /// **'No jobs given to you yet. When your manager assigns one, it appears here.'**
  String get todayNoJobsGivenYet;

  /// No description provided for @todayEarnedMonth.
  ///
  /// In en, this message translates to:
  /// **'EARNED THIS MONTH'**
  String get todayEarnedMonth;

  /// No description provided for @todayDaysWorked.
  ///
  /// In en, this message translates to:
  /// **'days worked'**
  String get todayDaysWorked;

  /// No description provided for @todayNotCheckedIn.
  ///
  /// In en, this message translates to:
  /// **'Not checked in'**
  String get todayNotCheckedIn;

  /// No description provided for @todayOnSiteSample.
  ///
  /// In en, this message translates to:
  /// **'On-site · Chak 12 North'**
  String get todayOnSiteSample;

  /// No description provided for @todaySavedPhoneSentWhen.
  ///
  /// In en, this message translates to:
  /// **'Saved on the phone — sent when there is signal'**
  String get todaySavedPhoneSentWhen;

  /// No description provided for @todayOnSite.
  ///
  /// In en, this message translates to:
  /// **'On-site'**
  String get todayOnSite;

  /// No description provided for @todayOutsideFarmBoundaryManager.
  ///
  /// In en, this message translates to:
  /// **'Outside the farm boundary — your manager can see it'**
  String get todayOutsideFarmBoundaryManager;

  /// No description provided for @todayLocationNotVerified.
  ///
  /// In en, this message translates to:
  /// **'Location not verified'**
  String get todayLocationNotVerified;

  /// No description provided for @todayCheckedInVerified.
  ///
  /// In en, this message translates to:
  /// **'Checked in — location verified'**
  String get todayCheckedInVerified;

  /// No description provided for @todayCheckedInOutside.
  ///
  /// In en, this message translates to:
  /// **'Checked in, but outside the farm boundary — your manager has been told'**
  String get todayCheckedInOutside;

  /// No description provided for @todayCheckedInNoGps.
  ///
  /// In en, this message translates to:
  /// **'Checked in — GPS was unavailable, so the location is unconfirmed'**
  String get todayCheckedInNoGps;

  /// No description provided for @todayQueuedIn.
  ///
  /// In en, this message translates to:
  /// **'No signal — check-in saved on the phone with this time, it will be sent when you are back online'**
  String get todayQueuedIn;

  /// No description provided for @todayQueuedOut.
  ///
  /// In en, this message translates to:
  /// **'No signal — check-out saved with this time, it will be sent when you are back online'**
  String get todayQueuedOut;

  /// No description provided for @todayCheckedOutToast.
  ///
  /// In en, this message translates to:
  /// **'Checked out'**
  String get todayCheckedOutToast;

  /// No description provided for @todayNotRegistered.
  ///
  /// In en, this message translates to:
  /// **'You are not on a farm’s roster yet — ask your manager to register you with this phone number'**
  String get todayNotRegistered;

  /// No description provided for @tasksMyTasks.
  ///
  /// In en, this message translates to:
  /// **'My Tasks'**
  String get tasksMyTasks;

  /// No description provided for @tasksNoJobsGivenYet.
  ///
  /// In en, this message translates to:
  /// **'No jobs given to you yet. When your manager assigns one, it appears here.'**
  String get tasksNoJobsGivenYet;

  /// No description provided for @attendanceAttendance.
  ///
  /// In en, this message translates to:
  /// **'Attendance'**
  String get attendanceAttendance;

  /// No description provided for @attendanceMarkedAutomaticallyGpsCheck.
  ///
  /// In en, this message translates to:
  /// **'Marked automatically by GPS check-in on the Today screen.'**
  String get attendanceMarkedAutomaticallyGpsCheck;

  /// No description provided for @attendanceNoAttendanceRecordedMonth.
  ///
  /// In en, this message translates to:
  /// **'No attendance recorded this month yet.'**
  String get attendanceNoAttendanceRecordedMonth;

  /// No description provided for @attendancePresent.
  ///
  /// In en, this message translates to:
  /// **'PRESENT'**
  String get attendancePresent;

  /// No description provided for @attendanceLeave.
  ///
  /// In en, this message translates to:
  /// **'LEAVE'**
  String get attendanceLeave;

  /// No description provided for @walletDailyWage.
  ///
  /// In en, this message translates to:
  /// **'DAILY WAGE'**
  String get walletDailyWage;

  /// No description provided for @walletDaysWorked.
  ///
  /// In en, this message translates to:
  /// **'DAYS WORKED'**
  String get walletDaysWorked;

  /// No description provided for @walletHowWasWorkedOut.
  ///
  /// In en, this message translates to:
  /// **'How this was worked out'**
  String get walletHowWasWorkedOut;

  /// No description provided for @walletOutsideDays.
  ///
  /// In en, this message translates to:
  /// **'{wageLocationMismatches} day(s) this month were recorded outside the farm boundary.'**
  String walletOutsideDays(Object wageLocationMismatches);

  /// No description provided for @walletRecentPayments.
  ///
  /// In en, this message translates to:
  /// **'Recent payments'**
  String get walletRecentPayments;

  /// No description provided for @walletNoPaymentsYet.
  ///
  /// In en, this message translates to:
  /// **'No payments yet.'**
  String get walletNoPaymentsYet;

  /// No description provided for @payoutCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Receive your wages'**
  String get payoutCardTitle;

  /// No description provided for @payoutCardNone.
  ///
  /// In en, this message translates to:
  /// **'Add the JazzCash, Easypaisa or bank account your wages should go to.'**
  String get payoutCardNone;

  /// No description provided for @payoutCardAdd.
  ///
  /// In en, this message translates to:
  /// **'Add account'**
  String get payoutCardAdd;

  /// No description provided for @payoutCardChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get payoutCardChange;

  /// No description provided for @payoutCardPending.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the code sent to your phone'**
  String get payoutCardPending;

  /// No description provided for @payoutCardEnterCode.
  ///
  /// In en, this message translates to:
  /// **'Enter code'**
  String get payoutCardEnterCode;

  /// No description provided for @payoutCardOnHold.
  ///
  /// In en, this message translates to:
  /// **'New account starts receiving money on {date}'**
  String payoutCardOnHold(Object date);

  /// No description provided for @payoutScreenTitle.
  ///
  /// In en, this message translates to:
  /// **'Wage account'**
  String get payoutScreenTitle;

  /// No description provided for @payoutChooseMethod.
  ///
  /// In en, this message translates to:
  /// **'Where should your wages go?'**
  String get payoutChooseMethod;

  /// No description provided for @payoutMethodBank.
  ///
  /// In en, this message translates to:
  /// **'Bank account'**
  String get payoutMethodBank;

  /// No description provided for @payoutAccountTitle.
  ///
  /// In en, this message translates to:
  /// **'Name on the account'**
  String get payoutAccountTitle;

  /// No description provided for @payoutAccountTitleHint.
  ///
  /// In en, this message translates to:
  /// **'As registered with JazzCash, Easypaisa or the bank'**
  String get payoutAccountTitleHint;

  /// No description provided for @payoutNumberWallet.
  ///
  /// In en, this message translates to:
  /// **'Mobile number of the account'**
  String get payoutNumberWallet;

  /// No description provided for @payoutNumberBank.
  ///
  /// In en, this message translates to:
  /// **'IBAN'**
  String get payoutNumberBank;

  /// No description provided for @payoutNeedTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter the name on the account'**
  String get payoutNeedTitle;

  /// No description provided for @payoutNeedNumber.
  ///
  /// In en, this message translates to:
  /// **'Enter the full account number'**
  String get payoutNeedNumber;

  /// No description provided for @payoutWhyCode.
  ///
  /// In en, this message translates to:
  /// **'To keep your wages safe, a code is sent to your own phone. Nobody else, not even your manager, can change where your wages go.'**
  String get payoutWhyCode;

  /// No description provided for @payoutSendCode.
  ///
  /// In en, this message translates to:
  /// **'Send code to my phone'**
  String get payoutSendCode;

  /// No description provided for @payoutCodeSentTo.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code sent to your phone {phone}'**
  String payoutCodeSentTo(Object phone);

  /// No description provided for @payoutCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'6-digit code'**
  String get payoutCodeLabel;

  /// No description provided for @payoutNeedCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6 digits from the SMS'**
  String get payoutNeedCode;

  /// No description provided for @payoutConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get payoutConfirm;

  /// No description provided for @payoutResend.
  ///
  /// In en, this message translates to:
  /// **'Change details or send a new code'**
  String get payoutResend;

  /// No description provided for @payoutTestCode.
  ///
  /// In en, this message translates to:
  /// **'Test code (no SMS service yet): {code}'**
  String payoutTestCode(Object code);

  /// No description provided for @payoutSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved. Your wages will go to {account}.'**
  String payoutSaved(Object account);

  /// No description provided for @payoutCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current account'**
  String get payoutCurrent;

  /// No description provided for @jobInstructions.
  ///
  /// In en, this message translates to:
  /// **'Instructions'**
  String get jobInstructions;

  /// No description provided for @jobGetDirections.
  ///
  /// In en, this message translates to:
  /// **'Get directions'**
  String get jobGetDirections;

  /// No description provided for @jobAddPhoto.
  ///
  /// In en, this message translates to:
  /// **'Add photo'**
  String get jobAddPhoto;

  /// No description provided for @jobGpsTimeStampedAutomatically.
  ///
  /// In en, this message translates to:
  /// **'GPS & TIME STAMPED AUTOMATICALLY'**
  String get jobGpsTimeStampedAutomatically;

  /// No description provided for @jobProofSubmittedWaitingReview.
  ///
  /// In en, this message translates to:
  /// **'Proof submitted — waiting for review'**
  String get jobProofSubmittedWaitingReview;

  /// No description provided for @jobMarkedDoneManagerCheck.
  ///
  /// In en, this message translates to:
  /// **'Marked done — your manager will check it'**
  String get jobMarkedDoneManagerCheck;

  /// No description provided for @jobApprovedLandowner.
  ///
  /// In en, this message translates to:
  /// **'Approved by landowner'**
  String get jobApprovedLandowner;

  /// No description provided for @jobManagerFeedback.
  ///
  /// In en, this message translates to:
  /// **'MANAGER FEEDBACK'**
  String get jobManagerFeedback;

  /// No description provided for @jobStartTask.
  ///
  /// In en, this message translates to:
  /// **'Start task'**
  String get jobStartTask;

  /// No description provided for @jobSubmitPhotoProof.
  ///
  /// In en, this message translates to:
  /// **'Submit photo proof'**
  String get jobSubmitPhotoProof;

  /// No description provided for @jobCouldNotSaveTry.
  ///
  /// In en, this message translates to:
  /// **'Could not save. Try again.'**
  String get jobCouldNotSaveTry;

  /// No description provided for @jobNotDoneYet.
  ///
  /// In en, this message translates to:
  /// **'Not done yet'**
  String get jobNotDoneYet;

  /// No description provided for @jobMarkDone.
  ///
  /// In en, this message translates to:
  /// **'Mark done'**
  String get jobMarkDone;

  /// No description provided for @menuOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get menuOn;

  /// No description provided for @menuOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get menuOff;

  /// No description provided for @menuOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get menuOffline;

  /// No description provided for @menuWaiting.
  ///
  /// In en, this message translates to:
  /// **'{outboxCount} waiting'**
  String menuWaiting(Object outboxCount);

  /// No description provided for @menuUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Up to date'**
  String get menuUpToDate;

  /// No description provided for @menuSignInToEditProfile.
  ///
  /// In en, this message translates to:
  /// **'Sign in to edit your profile'**
  String get menuSignInToEditProfile;

  /// No description provided for @menuEditProfile.
  ///
  /// In en, this message translates to:
  /// **'Edit profile'**
  String get menuEditProfile;

  /// No description provided for @menuSignOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get menuSignOut;

  /// No description provided for @profileEnterNameAtLeast.
  ///
  /// In en, this message translates to:
  /// **'Enter your name (at least 2 letters)'**
  String get profileEnterNameAtLeast;

  /// No description provided for @profileKeepUnder120Characters.
  ///
  /// In en, this message translates to:
  /// **'Keep it under 120 characters'**
  String get profileKeepUnder120Characters;

  /// No description provided for @profileKeepUnder200Characters.
  ///
  /// In en, this message translates to:
  /// **'Keep it under 200 characters'**
  String get profileKeepUnder200Characters;

  /// No description provided for @profileEnterWholeYears0.
  ///
  /// In en, this message translates to:
  /// **'Enter whole years, 0 to 80'**
  String get profileEnterWholeYears0;

  /// No description provided for @profileProfileSaved.
  ///
  /// In en, this message translates to:
  /// **'Profile saved'**
  String get profileProfileSaved;

  /// No description provided for @profileNoConnectionNothingWas.
  ///
  /// In en, this message translates to:
  /// **'No connection — nothing was saved'**
  String get profileNoConnectionNothingWas;

  /// No description provided for @profileProfilePicture.
  ///
  /// In en, this message translates to:
  /// **'Profile picture'**
  String get profileProfilePicture;

  /// No description provided for @profileTakePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get profileTakePhoto;

  /// No description provided for @profileChooseFromGallery.
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get profileChooseFromGallery;

  /// No description provided for @profileRemovePicture.
  ///
  /// In en, this message translates to:
  /// **'Remove picture'**
  String get profileRemovePicture;

  /// No description provided for @profilePictureRemoved.
  ///
  /// In en, this message translates to:
  /// **'Picture removed'**
  String get profilePictureRemoved;

  /// No description provided for @profileCouldNotOpenCamera.
  ///
  /// In en, this message translates to:
  /// **'Could not open the camera'**
  String get profileCouldNotOpenCamera;

  /// No description provided for @profileCouldNotOpenGallery.
  ///
  /// In en, this message translates to:
  /// **'Could not open the gallery'**
  String get profileCouldNotOpenGallery;

  /// No description provided for @profilePictureUpdated.
  ///
  /// In en, this message translates to:
  /// **'Picture updated'**
  String get profilePictureUpdated;

  /// No description provided for @profileNoConnectionPictureWas.
  ///
  /// In en, this message translates to:
  /// **'No connection — the picture was not changed'**
  String get profileNoConnectionPictureWas;

  /// No description provided for @profileAddPicture.
  ///
  /// In en, this message translates to:
  /// **'Add a picture'**
  String get profileAddPicture;

  /// No description provided for @profileChangePicture.
  ///
  /// In en, this message translates to:
  /// **'Change picture'**
  String get profileChangePicture;

  /// No description provided for @profileFullName.
  ///
  /// In en, this message translates to:
  /// **'Full name'**
  String get profileFullName;

  /// No description provided for @profileYourName.
  ///
  /// In en, this message translates to:
  /// **'Your name'**
  String get profileYourName;

  /// No description provided for @profileQualification.
  ///
  /// In en, this message translates to:
  /// **'Qualification'**
  String get profileQualification;

  /// No description provided for @profileEGBscHons.
  ///
  /// In en, this message translates to:
  /// **'e.g. BSc (Hons) Agriculture'**
  String get profileEGBscHons;

  /// No description provided for @profileEducationFarmingExperienceOptional.
  ///
  /// In en, this message translates to:
  /// **'Your education or farming experience. Optional.'**
  String get profileEducationFarmingExperienceOptional;

  /// No description provided for @profileArea.
  ///
  /// In en, this message translates to:
  /// **'Area'**
  String get profileArea;

  /// No description provided for @profileEGShujabadMultan.
  ///
  /// In en, this message translates to:
  /// **'e.g. Shujabad, Multan'**
  String get profileEGShujabadMultan;

  /// No description provided for @profileWhereLookWorkTown.
  ///
  /// In en, this message translates to:
  /// **'Where you look for work — town and district. Managers near you find you by it.'**
  String get profileWhereLookWorkTown;

  /// No description provided for @profileExperienceYears.
  ///
  /// In en, this message translates to:
  /// **'Experience (years)'**
  String get profileExperienceYears;

  /// No description provided for @profileEG5.
  ///
  /// In en, this message translates to:
  /// **'e.g. 5'**
  String get profileEG5;

  /// No description provided for @profileHowManyYearsHave.
  ///
  /// In en, this message translates to:
  /// **'How many years you have worked on farms. Shown to managers hiring.'**
  String get profileHowManyYearsHave;

  /// No description provided for @profileSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving'**
  String get profileSaving;

  /// No description provided for @profileSaveChanges.
  ///
  /// In en, this message translates to:
  /// **'Save changes'**
  String get profileSaveChanges;

  /// No description provided for @profileSignInDetails.
  ///
  /// In en, this message translates to:
  /// **'Sign-in details'**
  String get profileSignInDetails;

  /// No description provided for @profileEmail.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get profileEmail;

  /// No description provided for @profilePassword.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get profilePassword;

  /// No description provided for @profileChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get profileChange;

  /// No description provided for @settingsCouldNotLoadSaved.
  ///
  /// In en, this message translates to:
  /// **'Could not load your saved preferences'**
  String get settingsCouldNotLoadSaved;

  /// No description provided for @settingsCouldNotSaveCheck.
  ///
  /// In en, this message translates to:
  /// **'Could not save — check your connection'**
  String get settingsCouldNotSaveCheck;

  /// No description provided for @settingsSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get settingsSyncing;

  /// No description provided for @settingsWaiting.
  ///
  /// In en, this message translates to:
  /// **'{itemsCount} waiting'**
  String settingsWaiting(Object itemsCount);

  /// No description provided for @settingsStatus.
  ///
  /// In en, this message translates to:
  /// **'Status — {status}'**
  String settingsStatus(Object status);

  /// No description provided for @settingsNotSyncedYet.
  ///
  /// In en, this message translates to:
  /// **'Not synced yet'**
  String get settingsNotSyncedYet;

  /// No description provided for @settingsLastSynced.
  ///
  /// In en, this message translates to:
  /// **'Last synced {value}'**
  String settingsLastSynced(Object value);

  /// No description provided for @settingsWaitingOnPhone.
  ///
  /// In en, this message translates to:
  /// **'Waiting on this phone · {itemsCount}'**
  String settingsWaitingOnPhone(Object itemsCount);

  /// No description provided for @settingsSavedWillSend.
  ///
  /// In en, this message translates to:
  /// **'Saved {value} · will send automatically'**
  String settingsSavedWillSend(Object value);

  /// No description provided for @settingsRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get settingsRetry;

  /// No description provided for @settingsDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get settingsDiscard;

  /// No description provided for @settingsSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get settingsSyncNow;

  /// No description provided for @settingsSignInToLoad.
  ///
  /// In en, this message translates to:
  /// **'Sign in to load your farm’s data'**
  String get settingsSignInToLoad;

  /// No description provided for @settingsAlreadySyncing.
  ///
  /// In en, this message translates to:
  /// **'Already syncing'**
  String get settingsAlreadySyncing;

  /// No description provided for @settingsStillOfflineEverythingStays.
  ///
  /// In en, this message translates to:
  /// **'Still offline — everything stays saved on the phone'**
  String get settingsStillOfflineEverythingStays;

  /// No description provided for @settingsUpToDateReloaded.
  ///
  /// In en, this message translates to:
  /// **'Up to date — reloaded from the server'**
  String get settingsUpToDateReloaded;

  /// No description provided for @settingsDiscardThis.
  ///
  /// In en, this message translates to:
  /// **'Discard this?'**
  String get settingsDiscardThis;

  /// No description provided for @settingsDiscardWarning.
  ///
  /// In en, this message translates to:
  /// **'“{label}” will not be sent and cannot be recovered.'**
  String settingsDiscardWarning(Object label);

  /// No description provided for @settingsKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep'**
  String get settingsKeep;

  /// No description provided for @settingsTodayClock.
  ///
  /// In en, this message translates to:
  /// **'today, {clock}'**
  String settingsTodayClock(Object clock);

  /// No description provided for @settingsYesterdayClock.
  ///
  /// In en, this message translates to:
  /// **'yesterday, {clock}'**
  String settingsYesterdayClock(Object clock);

  /// No description provided for @settingsConnectInternetSeeDevices.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to see the devices logged in to your account.'**
  String get settingsConnectInternetSeeDevices;

  /// No description provided for @settingsWhereLoggedIn.
  ///
  /// In en, this message translates to:
  /// **'Where you’re logged in'**
  String get settingsWhereLoggedIn;

  /// No description provided for @settingsTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get settingsTryAgain;

  /// No description provided for @settingsPhoneStaysLoggedOthers.
  ///
  /// In en, this message translates to:
  /// **'This phone stays logged in. The others are sent to their login screen straight away.'**
  String get settingsPhoneStaysLoggedOthers;

  /// No description provided for @settingsOnlyPhoneLoggedAccount.
  ///
  /// In en, this message translates to:
  /// **'Only this phone is logged in to your account.'**
  String get settingsOnlyPhoneLoggedAccount;

  /// No description provided for @settingsLogOutDevice.
  ///
  /// In en, this message translates to:
  /// **'Log out of this device'**
  String get settingsLogOutDevice;

  /// No description provided for @settingsLocationUnknown.
  ///
  /// In en, this message translates to:
  /// **'Location unknown'**
  String get settingsLocationUnknown;

  /// No description provided for @settingsThisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get settingsThisDevice;

  /// No description provided for @settingsLoggedInAt.
  ///
  /// In en, this message translates to:
  /// **'Logged in {value}'**
  String settingsLoggedInAt(Object value);

  /// No description provided for @settingsLastActive.
  ///
  /// In en, this message translates to:
  /// **'Last active {value}'**
  String settingsLastActive(Object value);

  /// No description provided for @settingsNotLogOutChange.
  ///
  /// In en, this message translates to:
  /// **'Not you? Log it out and change your password.'**
  String get settingsNotLogOutChange;

  /// No description provided for @settingsLogOut.
  ///
  /// In en, this message translates to:
  /// **'Log out'**
  String get settingsLogOut;

  /// No description provided for @settingsDeviceLoggedOut.
  ///
  /// In en, this message translates to:
  /// **'{model} has been logged out'**
  String settingsDeviceLoggedOut(Object model);

  /// No description provided for @settingsNoConnectionTryAgain.
  ///
  /// In en, this message translates to:
  /// **'No connection — try again when online'**
  String get settingsNoConnectionTryAgain;

  /// No description provided for @settingsEveryDeviceExceptPhone.
  ///
  /// In en, this message translates to:
  /// **'Every device except this phone will be logged out straight away.'**
  String get settingsEveryDeviceExceptPhone;

  /// No description provided for @settingsCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get settingsCancel;

  /// No description provided for @settingsActivityUnknown.
  ///
  /// In en, this message translates to:
  /// **'activity unknown'**
  String get settingsActivityUnknown;

  /// No description provided for @settingsActiveNow.
  ///
  /// In en, this message translates to:
  /// **'Active now'**
  String get settingsActiveNow;

  /// No description provided for @settingsMinutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{inMinutes} min ago'**
  String settingsMinutesAgo(Object inMinutes);

  /// No description provided for @settingsHoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{inHours} h ago'**
  String settingsHoursAgo(Object inHours);

  /// No description provided for @settingsYesterday.
  ///
  /// In en, this message translates to:
  /// **'yesterday'**
  String get settingsYesterday;

  /// No description provided for @settingsDaysAgo.
  ///
  /// In en, this message translates to:
  /// **'{inDays} days ago'**
  String settingsDaysAgo(Object inDays);

  /// No description provided for @passwordEnterCurrentPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your current password.'**
  String get passwordEnterCurrentPassword;

  /// No description provided for @passwordChoosePasswordDifferentFrom.
  ///
  /// In en, this message translates to:
  /// **'Choose a password different from your current one.'**
  String get passwordChoosePasswordDifferentFrom;

  /// No description provided for @passwordPasswordChanged.
  ///
  /// In en, this message translates to:
  /// **'Password changed'**
  String get passwordPasswordChanged;

  /// No description provided for @passwordNoConnectionPasswordWas.
  ///
  /// In en, this message translates to:
  /// **'No connection — the password was not changed'**
  String get passwordNoConnectionPasswordWas;

  /// No description provided for @passwordChangePassword.
  ///
  /// In en, this message translates to:
  /// **'Change password'**
  String get passwordChangePassword;

  /// No description provided for @passwordOnceHaveChosenNew.
  ///
  /// In en, this message translates to:
  /// **'Once you have chosen a new password from the email link, enter it below as your current password.'**
  String get passwordOnceHaveChosenNew;

  /// No description provided for @passwordCurrentPassword.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get passwordCurrentPassword;

  /// No description provided for @passwordForgotPassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot password?'**
  String get passwordForgotPassword;

  /// No description provided for @passwordNewPassword.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get passwordNewPassword;

  /// No description provided for @passwordAtLeast8Characters.
  ///
  /// In en, this message translates to:
  /// **'At least 8 characters'**
  String get passwordAtLeast8Characters;

  /// No description provided for @passwordConfirmNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm new password'**
  String get passwordConfirmNewPassword;

  /// No description provided for @passwordTypeAgain.
  ///
  /// In en, this message translates to:
  /// **'Type it again'**
  String get passwordTypeAgain;

  /// No description provided for @passwordUse8MoreCharacters.
  ///
  /// In en, this message translates to:
  /// **'Use 8 or more characters with at least one capital letter and one number.'**
  String get passwordUse8MoreCharacters;

  /// No description provided for @emailThatAlreadyEmail.
  ///
  /// In en, this message translates to:
  /// **'That is already your email.'**
  String get emailThatAlreadyEmail;

  /// No description provided for @emailEnterPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your password.'**
  String get emailEnterPassword;

  /// No description provided for @emailCodeSent.
  ///
  /// In en, this message translates to:
  /// **'Code sent to {sentTo}'**
  String emailCodeSent(Object sentTo);

  /// No description provided for @emailEnter6DigitCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code.'**
  String get emailEnter6DigitCode;

  /// No description provided for @emailUpdated.
  ///
  /// In en, this message translates to:
  /// **'Email updated — sign in with {sentTo} from now on'**
  String emailUpdated(Object sentTo);

  /// No description provided for @emailNoConnectionTryAgain.
  ///
  /// In en, this message translates to:
  /// **'No connection — try again when you have signal'**
  String get emailNoConnectionTryAgain;

  /// No description provided for @emailChangeEmail.
  ///
  /// In en, this message translates to:
  /// **'Change email'**
  String get emailChangeEmail;

  /// No description provided for @emailNewEmail.
  ///
  /// In en, this message translates to:
  /// **'New email'**
  String get emailNewEmail;

  /// No description provided for @emailYourCurrentPassword.
  ///
  /// In en, this message translates to:
  /// **'Your current password'**
  String get emailYourCurrentPassword;

  /// No description provided for @emailCode.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get emailCode;

  /// No description provided for @emailSendNewCode.
  ///
  /// In en, this message translates to:
  /// **'Send a new code'**
  String get emailSendNewCode;

  /// No description provided for @emailUseDifferentEmail.
  ///
  /// In en, this message translates to:
  /// **'Use a different email'**
  String get emailUseDifferentEmail;

  /// No description provided for @emailSending.
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get emailSending;

  /// No description provided for @emailChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking'**
  String get emailChecking;

  /// No description provided for @emailSendCode.
  ///
  /// In en, this message translates to:
  /// **'Send code'**
  String get emailSendCode;

  /// No description provided for @emailConfirmNewEmail.
  ///
  /// In en, this message translates to:
  /// **'Confirm new email'**
  String get emailConfirmNewEmail;

  /// No description provided for @helpNoConnectionAnswersLoad.
  ///
  /// In en, this message translates to:
  /// **'No connection — the answers will load when you are back online. You can still call or email us.'**
  String get helpNoConnectionAnswersLoad;

  /// No description provided for @helpNoPhoneAppFound.
  ///
  /// In en, this message translates to:
  /// **'No phone app found — call {phone}'**
  String helpNoPhoneAppFound(Object phone);

  /// No description provided for @helpNoEmailAppFound.
  ///
  /// In en, this message translates to:
  /// **'No email app found — write to {email}'**
  String helpNoEmailAppFound(Object email);

  /// No description provided for @helpSignInToSend.
  ///
  /// In en, this message translates to:
  /// **'Sign in to send us a request — or call or email us'**
  String get helpSignInToSend;

  /// No description provided for @helpNoConnectionCallEmail.
  ///
  /// In en, this message translates to:
  /// **'No connection — call or email us instead'**
  String get helpNoConnectionCallEmail;

  /// No description provided for @helpMessageSupport.
  ///
  /// In en, this message translates to:
  /// **'Message support'**
  String get helpMessageSupport;

  /// No description provided for @helpNeedsConnectionCallEmail.
  ///
  /// In en, this message translates to:
  /// **'Needs a connection — call or email instead'**
  String get helpNeedsConnectionCallEmail;

  /// No description provided for @helpWeReplyHereApp.
  ///
  /// In en, this message translates to:
  /// **'We reply here in the app'**
  String get helpWeReplyHereApp;

  /// No description provided for @helpCallUs.
  ///
  /// In en, this message translates to:
  /// **'Call us'**
  String get helpCallUs;

  /// No description provided for @helpEmailUs.
  ///
  /// In en, this message translates to:
  /// **'Email us'**
  String get helpEmailUs;

  /// No description provided for @helpRequests.
  ///
  /// In en, this message translates to:
  /// **'Your requests'**
  String get helpRequests;

  /// No description provided for @helpQuestionsHaveSentUs.
  ///
  /// In en, this message translates to:
  /// **'Questions you have sent us, and our replies'**
  String get helpQuestionsHaveSentUs;

  /// No description provided for @helpOpenRequests.
  ///
  /// In en, this message translates to:
  /// **'{supportActive} open — tap to see replies'**
  String helpOpenRequests(Object supportActive);

  /// No description provided for @helpStillNeedHelp.
  ///
  /// In en, this message translates to:
  /// **'Still need help?'**
  String get helpStillNeedHelp;

  /// No description provided for @helpReportProblem.
  ///
  /// In en, this message translates to:
  /// **'Report a problem'**
  String get helpReportProblem;

  /// No description provided for @helpSomethingNotWorkingPhones.
  ///
  /// In en, this message translates to:
  /// **'Something not working? Your phone’s details are sent with it'**
  String get helpSomethingNotWorkingPhones;

  /// No description provided for @helpSearchHelpEG.
  ///
  /// In en, this message translates to:
  /// **'Search help — e.g. password, attendance'**
  String get helpSearchHelpEG;

  /// No description provided for @helpNoAnswersQueryYet.
  ///
  /// In en, this message translates to:
  /// **'No answers for “{query}” yet. Ask us below — we usually reply within a working day.'**
  String helpNoAnswersQueryYet(Object query);

  /// No description provided for @ticketChooseWhatAbout.
  ///
  /// In en, this message translates to:
  /// **'Choose what this is about'**
  String get ticketChooseWhatAbout;

  /// No description provided for @ticketGiveShortTitle.
  ///
  /// In en, this message translates to:
  /// **'Give it a short title'**
  String get ticketGiveShortTitle;

  /// No description provided for @ticketTellUsLittleMore.
  ///
  /// In en, this message translates to:
  /// **'Tell us a little more (at least 10 characters)'**
  String get ticketTellUsLittleMore;

  /// No description provided for @ticketRequestRefSentWe.
  ///
  /// In en, this message translates to:
  /// **'Request #{ref} sent — we will reply here'**
  String ticketRequestRefSentWe(Object ref);

  /// No description provided for @ticketNoConnectionNothingWas.
  ///
  /// In en, this message translates to:
  /// **'No connection — nothing was sent. Try again, or call or email us.'**
  String get ticketNoConnectionNothingWas;

  /// No description provided for @ticketWeUsuallyReplyWithin.
  ///
  /// In en, this message translates to:
  /// **'We usually reply within a working day'**
  String get ticketWeUsuallyReplyWithin;

  /// No description provided for @ticketWhatAbout.
  ///
  /// In en, this message translates to:
  /// **'What is it about?'**
  String get ticketWhatAbout;

  /// No description provided for @ticketTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get ticketTitle;

  /// No description provided for @ticketEGAppCloses.
  ///
  /// In en, this message translates to:
  /// **'e.g. App closes when I open the map'**
  String get ticketEGAppCloses;

  /// No description provided for @ticketEGCannotAdd.
  ///
  /// In en, this message translates to:
  /// **'e.g. Cannot add a worker'**
  String get ticketEGCannotAdd;

  /// No description provided for @ticketTheseMightAnswer.
  ///
  /// In en, this message translates to:
  /// **'These might answer it'**
  String get ticketTheseMightAnswer;

  /// No description provided for @ticketTellUsMore.
  ///
  /// In en, this message translates to:
  /// **'Tell us more'**
  String get ticketTellUsMore;

  /// No description provided for @ticketWhatWereDoingWhat.
  ///
  /// In en, this message translates to:
  /// **'What were you doing, and what happened? Did it happen more than once?'**
  String get ticketWhatWereDoingWhat;

  /// No description provided for @ticketWhatDoNeedHelp.
  ///
  /// In en, this message translates to:
  /// **'What do you need help with?'**
  String get ticketWhatDoNeedHelp;

  /// No description provided for @ticketPhotoScreenshotOptional.
  ///
  /// In en, this message translates to:
  /// **'Photo or screenshot (optional)'**
  String get ticketPhotoScreenshotOptional;

  /// No description provided for @ticketCamera.
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get ticketCamera;

  /// No description provided for @ticketGallery.
  ///
  /// In en, this message translates to:
  /// **'Gallery'**
  String get ticketGallery;

  /// No description provided for @ticketSending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get ticketSending;

  /// No description provided for @ticketSendCropsify.
  ///
  /// In en, this message translates to:
  /// **'Send to Cropsify'**
  String get ticketSendCropsify;

  /// No description provided for @ticketNoConnectionShowingWhat.
  ///
  /// In en, this message translates to:
  /// **'No connection — showing what was last loaded.'**
  String get ticketNoConnectionShowingWhat;

  /// No description provided for @ticketNoConnectionMessageWas.
  ///
  /// In en, this message translates to:
  /// **'No connection — your message was not sent'**
  String get ticketNoConnectionMessageWas;

  /// No description provided for @ticketThankThatHelpsUs.
  ///
  /// In en, this message translates to:
  /// **'Thank you — that helps us improve'**
  String get ticketThankThatHelpsUs;

  /// No description provided for @ticketRequest.
  ///
  /// In en, this message translates to:
  /// **'Request'**
  String get ticketRequest;

  /// No description provided for @ticketRequestRef.
  ///
  /// In en, this message translates to:
  /// **'Request #{ref}'**
  String ticketRequestRef(Object ref);

  /// No description provided for @ticketWeHaveRepliedAnswer.
  ///
  /// In en, this message translates to:
  /// **'We have replied — answer below if you need more help.'**
  String get ticketWeHaveRepliedAnswer;

  /// No description provided for @ticketCropsifyTeamGetNotification.
  ///
  /// In en, this message translates to:
  /// **'With the Cropsify team. You will get a notification when we reply.'**
  String get ticketCropsifyTeamGetNotification;

  /// No description provided for @ticketCropsifySupport.
  ///
  /// In en, this message translates to:
  /// **'Cropsify support'**
  String get ticketCropsifySupport;

  /// No description provided for @ticketRating.
  ///
  /// In en, this message translates to:
  /// **'Your rating'**
  String get ticketRating;

  /// No description provided for @ticketHowDidWeDo.
  ///
  /// In en, this message translates to:
  /// **'How did we do?'**
  String get ticketHowDidWeDo;

  /// No description provided for @ticketAnythingWeCouldDo.
  ///
  /// In en, this message translates to:
  /// **'Anything we could do better? (optional)'**
  String get ticketAnythingWeCouldDo;

  /// No description provided for @ticketSendRating.
  ///
  /// In en, this message translates to:
  /// **'Send rating'**
  String get ticketSendRating;

  /// No description provided for @ticketPhotoAttached.
  ///
  /// In en, this message translates to:
  /// **'Photo attached'**
  String get ticketPhotoAttached;

  /// No description provided for @ticketWriteAgainReopen.
  ///
  /// In en, this message translates to:
  /// **'Write again to reopen…'**
  String get ticketWriteAgainReopen;

  /// No description provided for @ticketWriteReply.
  ///
  /// In en, this message translates to:
  /// **'Write a reply…'**
  String get ticketWriteReply;

  /// No description provided for @ticketsConnectInternetSeeRequests.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to see your requests.'**
  String get ticketsConnectInternetSeeRequests;

  /// No description provided for @ticketsHelpSupport.
  ///
  /// In en, this message translates to:
  /// **'Help & support'**
  String get ticketsHelpSupport;

  /// No description provided for @ticketsNoRequestsYet.
  ///
  /// In en, this message translates to:
  /// **'No requests yet'**
  String get ticketsNoRequestsYet;

  /// No description provided for @ticketsWhenMessageUsConversation.
  ///
  /// In en, this message translates to:
  /// **'When you message us, the conversation appears here.'**
  String get ticketsWhenMessageUsConversation;

  /// No description provided for @ticketsNewRequest.
  ///
  /// In en, this message translates to:
  /// **'New request'**
  String get ticketsNewRequest;

  /// No description provided for @ticketsSupport.
  ///
  /// In en, this message translates to:
  /// **'Support: '**
  String get ticketsSupport;

  /// No description provided for @ticketsYou.
  ///
  /// In en, this message translates to:
  /// **'You: '**
  String get ticketsYou;

  /// No description provided for @ticketsYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get ticketsYesterday;

  /// No description provided for @workerSwitchLanguage.
  ///
  /// In en, this message translates to:
  /// **'اردو'**
  String get workerSwitchLanguage;

  /// No description provided for @statusAssigned.
  ///
  /// In en, this message translates to:
  /// **'Assigned'**
  String get statusAssigned;

  /// No description provided for @statusPendingReview.
  ///
  /// In en, this message translates to:
  /// **'Pending review'**
  String get statusPendingReview;

  /// No description provided for @statusInProgress.
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get statusInProgress;

  /// No description provided for @statusSubmitted.
  ///
  /// In en, this message translates to:
  /// **'Submitted'**
  String get statusSubmitted;

  /// No description provided for @statusDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get statusDone;

  /// No description provided for @statusApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get statusApproved;

  /// No description provided for @statusRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected'**
  String get statusRejected;

  /// No description provided for @todayGreeting.
  ///
  /// In en, this message translates to:
  /// **'Assalam-o-alaikum, {name}'**
  String todayGreeting(String name);

  /// No description provided for @todayGreetingPlain.
  ///
  /// In en, this message translates to:
  /// **'Assalam-o-alaikum'**
  String get todayGreetingPlain;

  /// No description provided for @todayGpsAttendance.
  ///
  /// In en, this message translates to:
  /// **'GPS ATTENDANCE'**
  String get todayGpsAttendance;

  /// No description provided for @listenTooltip.
  ///
  /// In en, this message translates to:
  /// **'Listen'**
  String get listenTooltip;

  /// No description provided for @listenNoVoice.
  ///
  /// In en, this message translates to:
  /// **'This phone has no voice for this language'**
  String get listenNoVoice;

  /// No description provided for @listenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not read aloud on this phone'**
  String get listenFailed;

  /// No description provided for @listenNoUrduTitle.
  ///
  /// In en, this message translates to:
  /// **'This phone has no Urdu voice'**
  String get listenNoUrduTitle;

  /// No description provided for @listenNoUrduBody.
  ///
  /// In en, this message translates to:
  /// **'To read aloud in Urdu, the phone needs an Urdu voice. Install Google Speech Services, then open Text-to-speech in the phone\'s settings and download the Urdu voice. Until then this button reads nothing.'**
  String get listenNoUrduBody;

  /// No description provided for @listenNotNow.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get listenNotNow;

  /// No description provided for @listenInstallVoice.
  ///
  /// In en, this message translates to:
  /// **'Install voice'**
  String get listenInstallVoice;

  /// No description provided for @speakTodayJobs.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No jobs today} =1{One job today} other{{count} jobs today}}'**
  String speakTodayJobs(int count);

  /// No description provided for @speakTasks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{You have no jobs yet} =1{You have one job} other{You have {count} jobs}}'**
  String speakTasks(int count);

  /// No description provided for @speakDaysPresent.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No days recorded this month} =1{One day present this month} other{{count} days present this month}}'**
  String speakDaysPresent(int count);

  /// No description provided for @speakEarned.
  ///
  /// In en, this message translates to:
  /// **'Earned this month: {amount} rupees'**
  String speakEarned(int amount);

  /// No description provided for @speakDailyWage.
  ///
  /// In en, this message translates to:
  /// **'Daily wage: {amount} rupees'**
  String speakDailyWage(int amount);

  /// No description provided for @speakDaysWorked.
  ///
  /// In en, this message translates to:
  /// **'Days worked: {count}'**
  String speakDaysWorked(int count);

  /// No description provided for @passwordRule.
  ///
  /// In en, this message translates to:
  /// **'At least 8 characters, with one capital letter and one number.'**
  String get passwordRule;

  /// No description provided for @passwordMismatch.
  ///
  /// In en, this message translates to:
  /// **'The two passwords do not match.'**
  String get passwordMismatch;

  /// No description provided for @emailInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email.'**
  String get emailInvalid;

  /// No description provided for @settingsNotAccepted.
  ///
  /// In en, this message translates to:
  /// **'Not accepted: {reason}'**
  String settingsNotAccepted(String reason);

  /// No description provided for @settingsRefusedByServer.
  ///
  /// In en, this message translates to:
  /// **'refused by the server'**
  String get settingsRefusedByServer;

  /// No description provided for @settingsSentItems.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Sent 1 saved item and reloaded} other{Sent {count} saved items and reloaded}}'**
  String settingsSentItems(int count);

  /// No description provided for @helpAnswerCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 answer} other{{count} answers}}'**
  String helpAnswerCount(int count);

  /// No description provided for @ticketResolved.
  ///
  /// In en, this message translates to:
  /// **'Resolved {date}. Write again below if it is not fixed.'**
  String ticketResolved(String date);

  /// No description provided for @menuDevices.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 device} other{{count} devices}}'**
  String menuDevices(int count);

  /// No description provided for @menuOpenRequests.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 open request} other{{count} open requests}}'**
  String menuOpenRequests(int count);

  /// No description provided for @logoutPhone.
  ///
  /// In en, this message translates to:
  /// **'This phone'**
  String get logoutPhone;

  /// No description provided for @logoutLoggedValue.
  ///
  /// In en, this message translates to:
  /// **'logged in {value}'**
  String logoutLoggedValue(Object value);

  /// No description provided for @logoutSession.
  ///
  /// In en, this message translates to:
  /// **'Session'**
  String get logoutSession;

  /// No description provided for @logoutLogOut.
  ///
  /// In en, this message translates to:
  /// **'Log out?'**
  String get logoutLogOut;

  /// No description provided for @logoutSending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get logoutSending;

  /// No description provided for @logoutSendNow.
  ///
  /// In en, this message translates to:
  /// **'Send now'**
  String get logoutSendNow;

  /// No description provided for @logoutLogOutDevice.
  ///
  /// In en, this message translates to:
  /// **'Log out of this device'**
  String get logoutLogOutDevice;

  /// No description provided for @logoutLoggedOut.
  ///
  /// In en, this message translates to:
  /// **'Logged out'**
  String get logoutLoggedOut;

  /// No description provided for @logoutLogOutAllDevices.
  ///
  /// In en, this message translates to:
  /// **'Log out of all devices'**
  String get logoutLogOutAllDevices;

  /// No description provided for @logoutLoggedOutAllDevices.
  ///
  /// In en, this message translates to:
  /// **'Logged out of all devices'**
  String get logoutLoggedOutAllDevices;

  /// No description provided for @logoutCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get logoutCancel;

  /// No description provided for @logoutUnsentWarning.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item saved offline has not been sent yet and will be lost if you log out now.} other{{count} items saved offline have not been sent yet and will be lost if you log out now.}}'**
  String logoutUnsentWarning(int count);

  /// No description provided for @logoutOtherDevices.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{One other device is also logged in to your account. You can log it out as well.} other{{count} other devices are also logged in to your account. You can log them out as well.}}'**
  String logoutOtherDevices(int count);

  /// No description provided for @attendanceHours.
  ///
  /// In en, this message translates to:
  /// **'{hours}h'**
  String attendanceHours(String hours);

  /// No description provided for @attendanceInSince.
  ///
  /// In en, this message translates to:
  /// **'In since {time}'**
  String attendanceInSince(String time);

  /// No description provided for @assistantSources.
  ///
  /// In en, this message translates to:
  /// **'Sources'**
  String get assistantSources;

  /// No description provided for @assistantNewChat.
  ///
  /// In en, this message translates to:
  /// **'New conversation'**
  String get assistantNewChat;

  /// No description provided for @assistantFailed.
  ///
  /// In en, this message translates to:
  /// **'The assistant could not answer. Please try again.'**
  String get assistantFailed;

  /// No description provided for @assistantOffline.
  ///
  /// In en, this message translates to:
  /// **'No connection. The assistant needs the internet.'**
  String get assistantOffline;

  /// No description provided for @chatPhotoAttach.
  ///
  /// In en, this message translates to:
  /// **'Attach a plant photo'**
  String get chatPhotoAttach;

  /// No description provided for @chatPhotoTitle.
  ///
  /// In en, this message translates to:
  /// **'Photo of the plant'**
  String get chatPhotoTitle;

  /// No description provided for @chatPhotoHint.
  ///
  /// In en, this message translates to:
  /// **'The photo is checked on this phone by the disease model. Only the result is sent to the assistant.'**
  String get chatPhotoHint;

  /// No description provided for @chatPhotoCamera.
  ///
  /// In en, this message translates to:
  /// **'Take photo'**
  String get chatPhotoCamera;

  /// No description provided for @chatPhotoGallery.
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get chatPhotoGallery;

  /// No description provided for @chatPhotoCrop.
  ///
  /// In en, this message translates to:
  /// **'Which crop?'**
  String get chatPhotoCrop;

  /// No description provided for @chatPhotoNotSure.
  ///
  /// In en, this message translates to:
  /// **'Not sure'**
  String get chatPhotoNotSure;

  /// No description provided for @chatPhotoChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking the photo…'**
  String get chatPhotoChecking;

  /// No description provided for @chatPhotoNotSaved.
  ///
  /// In en, this message translates to:
  /// **'The photo was checked but could not be saved. Check your connection and try again.'**
  String get chatPhotoNotSaved;

  /// No description provided for @chatPhotoUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Could not read that photo. Try another one.'**
  String get chatPhotoUnreadable;

  /// No description provided for @chatPhotoNoCamera.
  ///
  /// In en, this message translates to:
  /// **'Could not open the camera or gallery.'**
  String get chatPhotoNoCamera;

  /// No description provided for @chatPhotoDefaultQuestion.
  ///
  /// In en, this message translates to:
  /// **'What is wrong with this plant, and what should I do?'**
  String get chatPhotoDefaultQuestion;

  /// No description provided for @chatPhotoRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove photo'**
  String get chatPhotoRemove;

  /// No description provided for @chatPhotoUnsure.
  ///
  /// In en, this message translates to:
  /// **'unsure'**
  String get chatPhotoUnsure;

  /// No description provided for @chatPhotoOtherCrop.
  ///
  /// In en, this message translates to:
  /// **'Left to itself the model read this as a {crop} disease. Check the crop.'**
  String chatPhotoOtherCrop(String crop);

  /// No description provided for @priorityHigh.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get priorityHigh;

  /// No description provided for @priorityMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get priorityMedium;

  /// No description provided for @priorityLow.
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get priorityLow;

  /// No description provided for @msgTitle.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get msgTitle;

  /// No description provided for @msgNew.
  ///
  /// In en, this message translates to:
  /// **'New message'**
  String get msgNew;

  /// No description provided for @msgLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get msgLoading;

  /// No description provided for @msgNoConversations.
  ///
  /// In en, this message translates to:
  /// **'No conversations yet.'**
  String get msgNoConversations;

  /// No description provided for @msgHintManager.
  ///
  /// In en, this message translates to:
  /// **'Write to a landowner you work for, or to a worker on your parcels.'**
  String get msgHintManager;

  /// No description provided for @msgHintWorker.
  ///
  /// In en, this message translates to:
  /// **'Write to the manager of your parcel.'**
  String get msgHintWorker;

  /// No description provided for @msgHintLandowner.
  ///
  /// In en, this message translates to:
  /// **'Write to a manager you have assigned to one of your parcels.'**
  String get msgHintLandowner;

  /// No description provided for @msgNoMessagesYet.
  ///
  /// In en, this message translates to:
  /// **'No messages yet'**
  String get msgNoMessagesYet;

  /// No description provided for @msgRoleLandowner.
  ///
  /// In en, this message translates to:
  /// **'Landowner'**
  String get msgRoleLandowner;

  /// No description provided for @msgRoleManager.
  ///
  /// In en, this message translates to:
  /// **'Manager'**
  String get msgRoleManager;

  /// No description provided for @msgRoleWorker.
  ///
  /// In en, this message translates to:
  /// **'Worker'**
  String get msgRoleWorker;

  /// No description provided for @msgPickPerson.
  ///
  /// In en, this message translates to:
  /// **'New message · pick a person'**
  String get msgPickPerson;

  /// No description provided for @msgNobodyYet.
  ///
  /// In en, this message translates to:
  /// **'There is nobody to message yet. Conversations open once a manager is assigned to a parcel, or a worker with a Cropsify account is registered on it.'**
  String get msgNobodyYet;

  /// No description provided for @chatAllowMic.
  ///
  /// In en, this message translates to:
  /// **'Allow the microphone to send voice messages'**
  String get chatAllowMic;

  /// No description provided for @chatCouldNotRecord.
  ///
  /// In en, this message translates to:
  /// **'Could not start recording'**
  String get chatCouldNotRecord;

  /// No description provided for @chatTooShort.
  ///
  /// In en, this message translates to:
  /// **'Hold on a little longer — that was too short to send'**
  String get chatTooShort;

  /// No description provided for @chatEmpty.
  ///
  /// In en, this message translates to:
  /// **'No messages yet. Say hello — or hold a quick voice note.'**
  String get chatEmpty;

  /// No description provided for @chatWriteHint.
  ///
  /// In en, this message translates to:
  /// **'Write a message…'**
  String get chatWriteHint;

  /// No description provided for @chatSend.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get chatSend;

  /// No description provided for @chatRecordVoice.
  ///
  /// In en, this message translates to:
  /// **'Record a voice message'**
  String get chatRecordVoice;

  /// No description provided for @chatDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get chatDiscard;

  /// No description provided for @chatRecording.
  ///
  /// In en, this message translates to:
  /// **'Recording'**
  String get chatRecording;

  /// No description provided for @chatBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get chatBack;

  /// No description provided for @chatVoiceFailed.
  ///
  /// In en, this message translates to:
  /// **'This voice message could not be played'**
  String get chatVoiceFailed;

  /// No description provided for @chatSending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get chatSending;

  /// No description provided for @notifTitle.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifTitle;

  /// No description provided for @notifNothingLeft.
  ///
  /// In en, this message translates to:
  /// **'Nothing left to read'**
  String get notifNothingLeft;

  /// No description provided for @notifReadAll.
  ///
  /// In en, this message translates to:
  /// **'Read all'**
  String get notifReadAll;

  /// No description provided for @notifEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing yet. Tasks, expenses, weather and crop alerts will appear here — and on your phone as they happen.'**
  String get notifEmpty;

  /// No description provided for @notifNew.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get notifNew;

  /// No description provided for @notifAllCaughtUp.
  ///
  /// In en, this message translates to:
  /// **'You\'re all caught up. New task, expense, weather and crop alerts will appear here — and on your phone as they happen.'**
  String get notifAllCaughtUp;

  /// No description provided for @notifEarlier.
  ///
  /// In en, this message translates to:
  /// **'Earlier'**
  String get notifEarlier;

  /// No description provided for @notifMarkedRead.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Marked 1 notification as read} other{Marked {count} notifications as read}}'**
  String notifMarkedRead(int count);

  /// No description provided for @attendanceDayPresent.
  ///
  /// In en, this message translates to:
  /// **'Present'**
  String get attendanceDayPresent;

  /// No description provided for @attendanceDayLate.
  ///
  /// In en, this message translates to:
  /// **'Late'**
  String get attendanceDayLate;

  /// No description provided for @attendanceDayLeave.
  ///
  /// In en, this message translates to:
  /// **'Leave'**
  String get attendanceDayLeave;

  /// No description provided for @attendanceThisMonth.
  ///
  /// In en, this message translates to:
  /// **'This month'**
  String get attendanceThisMonth;

  /// No description provided for @walletReceived.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get walletReceived;

  /// No description provided for @walletDeducted.
  ///
  /// In en, this message translates to:
  /// **'Deducted'**
  String get walletDeducted;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ur'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ur':
      return AppLocalizationsUr();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
