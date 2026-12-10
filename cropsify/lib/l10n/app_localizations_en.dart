// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get jobStepDone => 'Done';

  @override
  String get jobStepLocked => 'Finish the step above first';

  @override
  String get jobTakePhoto => 'Take a photo of the finished work';

  @override
  String get jobPhotoAfterSteps => 'Finish every step, then take the photo';

  @override
  String get jobPhotoSent => 'Photo sent with its location';

  @override
  String get jobPhotoQueued =>
      'Photo saved — it will be sent when there is signal';

  @override
  String get jobPhotoOutside =>
      'This photo was taken outside the farm — your manager will see that';

  @override
  String get jobRetakePhoto => 'Take again';

  @override
  String get jobNeedsGps => 'Turn on location (GPS) and take the photo again';

  @override
  String get jobCameraFailed => 'Could not open the camera';

  @override
  String get jobCompleteHint =>
      'Do every step and take the photo to finish the job';

  @override
  String jobStepsProgress(int done, int total) {
    return '$done of $total steps done';
  }

  @override
  String get reportAction => 'Report';

  @override
  String get reportMessageTitle => 'Report this message';

  @override
  String get reportPhotoTitle => 'Report this photo';

  @override
  String get reportCommentTitle => 'Report this comment';

  @override
  String get reportHint =>
      'A moderator will look at it. The other person is not told who reported it.';

  @override
  String get reportReasonAbuse => 'Abusive or insulting';

  @override
  String get reportReasonThreat => 'Threatening';

  @override
  String get reportReasonSpam => 'Spam or a scam';

  @override
  String get reportReasonOther => 'Something else';

  @override
  String get reportDetailsHint => 'Add details (optional)';

  @override
  String get reportSend => 'Send report';

  @override
  String get reportSent => 'Thanks — a moderator will look at it';

  @override
  String get reportAlready => 'You have already reported this';

  @override
  String get moderationHiddenMessage => 'Removed by a moderator';

  @override
  String get moderationNoticesTitle => 'Moderation notices';

  @override
  String get moderationNoticesEmpty =>
      'Nothing here. A notice appears if a moderator warns you or hides something you wrote.';

  @override
  String get moderationWarned => 'Warning';

  @override
  String get moderationHidden => 'Hidden';

  @override
  String get moderationAppeal => 'Appeal';

  @override
  String get moderationAppealHint =>
      'Say why the decision is wrong. You can appeal only once.';

  @override
  String get moderationAppealSend => 'Send appeal';

  @override
  String get moderationAppealSent => 'Appeal sent — a moderator will review it';

  @override
  String get moderationAppealWaiting => 'Appeal under review';

  @override
  String get moderationAppealUpheld => 'Appeal not accepted';

  @override
  String get moderationAppealOverturned => 'Appeal accepted';

  @override
  String get moderationTooShort => 'Write at least 5 characters';

  @override
  String get announcementDismiss => 'Dismiss';

  @override
  String get feedbackAboutMeTitle => 'Feedback about me';

  @override
  String get feedbackEmpty => 'No written feedback yet.';

  @override
  String get workerToday => 'Today';

  @override
  String get workerTasks => 'Tasks';

  @override
  String get workerAttend => 'Attend';

  @override
  String get workerWallet => 'Wallet';

  @override
  String get workerMessages => 'Messages';

  @override
  String get workerKicker => 'Worker';

  @override
  String get todayNoConnection => 'No connection';

  @override
  String get todayNoManagerHasAdded =>
      'No manager has added you to a farm yet. Ask your manager to register you with this phone number — or add your area in Edit profile so managers near you can find and hire you.';

  @override
  String get todayCheckedIn => 'Checked in';

  @override
  String get todayYouAreCheckedOut => 'You are checked out';

  @override
  String get todaySince => 'Since';

  @override
  String todayInOut(Object workerSince, Object checkedOutAt) {
    return 'Today: in $workerSince, out $checkedOutAt';
  }

  @override
  String get todayCheckOut => 'Check out';

  @override
  String get todayCheckIn => 'Check in';

  @override
  String get todayTodaysTasks => 'Today\'s tasks';

  @override
  String get todayViewAll => 'VIEW ALL';

  @override
  String get todayNoJobsGivenYet =>
      'No jobs given to you yet. When your manager assigns one, it appears here.';

  @override
  String get todayEarnedMonth => 'EARNED THIS MONTH';

  @override
  String get todayDaysWorked => 'days worked';

  @override
  String get todayNotCheckedIn => 'Not checked in';

  @override
  String get todayOnSiteSample => 'On-site · Chak 12 North';

  @override
  String get todaySavedPhoneSentWhen =>
      'Saved on the phone — sent when there is signal';

  @override
  String get todayOnSite => 'On-site';

  @override
  String get todayOutsideFarmBoundaryManager =>
      'Outside the farm boundary — your manager can see it';

  @override
  String get todayLocationNotVerified => 'Location not verified';

  @override
  String get todayCheckedInVerified => 'Checked in — location verified';

  @override
  String get todayCheckedInOutside =>
      'Checked in, but outside the farm boundary — your manager has been told';

  @override
  String get todayCheckedInNoGps =>
      'Checked in — GPS was unavailable, so the location is unconfirmed';

  @override
  String get todayQueuedIn =>
      'No signal — check-in saved on the phone with this time, it will be sent when you are back online';

  @override
  String get todayQueuedOut =>
      'No signal — check-out saved with this time, it will be sent when you are back online';

  @override
  String get todayCheckedOutToast => 'Checked out';

  @override
  String get todayNotRegistered =>
      'You are not on a farm’s roster yet — ask your manager to register you with this phone number';

  @override
  String get tasksMyTasks => 'My Tasks';

  @override
  String get tasksNoJobsGivenYet =>
      'No jobs given to you yet. When your manager assigns one, it appears here.';

  @override
  String get attendanceAttendance => 'Attendance';

  @override
  String get attendanceMarkedAutomaticallyGpsCheck =>
      'Marked automatically by GPS check-in on the Today screen.';

  @override
  String get attendanceNoAttendanceRecordedMonth =>
      'No attendance recorded this month yet.';

  @override
  String get attendancePresent => 'PRESENT';

  @override
  String get attendanceLeave => 'LEAVE';

  @override
  String get walletDailyWage => 'DAILY WAGE';

  @override
  String get walletDaysWorked => 'DAYS WORKED';

  @override
  String get walletHowWasWorkedOut => 'How this was worked out';

  @override
  String walletOutsideDays(Object wageLocationMismatches) {
    return '$wageLocationMismatches day(s) this month were recorded outside the farm boundary.';
  }

  @override
  String get walletRecentPayments => 'Recent payments';

  @override
  String get walletNoPaymentsYet => 'No payments yet.';

  @override
  String get payoutCardTitle => 'Receive your wages';

  @override
  String get payoutCardNone =>
      'Add the JazzCash, Easypaisa or bank account your wages should go to.';

  @override
  String get payoutCardAdd => 'Add account';

  @override
  String get payoutCardChange => 'Change';

  @override
  String get payoutCardPending => 'Waiting for the code sent to your phone';

  @override
  String get payoutCardEnterCode => 'Enter code';

  @override
  String payoutCardOnHold(Object date) {
    return 'New account starts receiving money on $date';
  }

  @override
  String get payoutScreenTitle => 'Wage account';

  @override
  String get payoutChooseMethod => 'Where should your wages go?';

  @override
  String get payoutMethodBank => 'Bank account';

  @override
  String get payoutAccountTitle => 'Name on the account';

  @override
  String get payoutAccountTitleHint =>
      'As registered with JazzCash, Easypaisa or the bank';

  @override
  String get payoutNumberWallet => 'Mobile number of the account';

  @override
  String get payoutNumberBank => 'IBAN';

  @override
  String get payoutNeedTitle => 'Enter the name on the account';

  @override
  String get payoutNeedNumber => 'Enter the full account number';

  @override
  String get payoutWhyCode =>
      'To keep your wages safe, a code is sent to your own phone. Nobody else, not even your manager, can change where your wages go.';

  @override
  String get payoutSendCode => 'Send code to my phone';

  @override
  String payoutCodeSentTo(Object phone) {
    return 'Enter the 6-digit code sent to your phone $phone';
  }

  @override
  String get payoutCodeLabel => '6-digit code';

  @override
  String get payoutNeedCode => 'Enter the 6 digits from the SMS';

  @override
  String get payoutConfirm => 'Confirm';

  @override
  String get payoutResend => 'Change details or send a new code';

  @override
  String payoutTestCode(Object code) {
    return 'Test code (no SMS service yet): $code';
  }

  @override
  String payoutSaved(Object account) {
    return 'Saved. Your wages will go to $account.';
  }

  @override
  String get payoutCurrent => 'Current account';

  @override
  String get jobInstructions => 'Instructions';

  @override
  String get jobGetDirections => 'Get directions';

  @override
  String get jobAddPhoto => 'Add photo';

  @override
  String get jobGpsTimeStampedAutomatically =>
      'GPS & TIME STAMPED AUTOMATICALLY';

  @override
  String get jobProofSubmittedWaitingReview =>
      'Proof submitted — waiting for review';

  @override
  String get jobMarkedDoneManagerCheck =>
      'Marked done — your manager will check it';

  @override
  String get jobApprovedLandowner => 'Approved by landowner';

  @override
  String get jobManagerFeedback => 'MANAGER FEEDBACK';

  @override
  String get jobStartTask => 'Start task';

  @override
  String get jobSubmitPhotoProof => 'Submit photo proof';

  @override
  String get jobCouldNotSaveTry => 'Could not save. Try again.';

  @override
  String get jobNotDoneYet => 'Not done yet';

  @override
  String get jobMarkDone => 'Mark done';

  @override
  String get menuOn => 'On';

  @override
  String get menuOff => 'Off';

  @override
  String get menuOffline => 'Offline';

  @override
  String menuWaiting(Object outboxCount) {
    return '$outboxCount waiting';
  }

  @override
  String get menuUpToDate => 'Up to date';

  @override
  String get menuSignInToEditProfile => 'Sign in to edit your profile';

  @override
  String get menuEditProfile => 'Edit profile';

  @override
  String get menuSignOut => 'Sign out';

  @override
  String get profileEnterNameAtLeast => 'Enter your name (at least 2 letters)';

  @override
  String get profileKeepUnder120Characters => 'Keep it under 120 characters';

  @override
  String get profileKeepUnder200Characters => 'Keep it under 200 characters';

  @override
  String get profileEnterWholeYears0 => 'Enter whole years, 0 to 80';

  @override
  String get profileProfileSaved => 'Profile saved';

  @override
  String get profileNoConnectionNothingWas =>
      'No connection — nothing was saved';

  @override
  String get profileProfilePicture => 'Profile picture';

  @override
  String get profileTakePhoto => 'Take a photo';

  @override
  String get profileChooseFromGallery => 'Choose from gallery';

  @override
  String get profileRemovePicture => 'Remove picture';

  @override
  String get profilePictureRemoved => 'Picture removed';

  @override
  String get profileCouldNotOpenCamera => 'Could not open the camera';

  @override
  String get profileCouldNotOpenGallery => 'Could not open the gallery';

  @override
  String get profilePictureUpdated => 'Picture updated';

  @override
  String get profileNoConnectionPictureWas =>
      'No connection — the picture was not changed';

  @override
  String get profileAddPicture => 'Add a picture';

  @override
  String get profileChangePicture => 'Change picture';

  @override
  String get profileFullName => 'Full name';

  @override
  String get profileYourName => 'Your name';

  @override
  String get profileQualification => 'Qualification';

  @override
  String get profileEGBscHons => 'e.g. BSc (Hons) Agriculture';

  @override
  String get profileEducationFarmingExperienceOptional =>
      'Your education or farming experience. Optional.';

  @override
  String get profileArea => 'Area';

  @override
  String get profileEGShujabadMultan => 'e.g. Shujabad, Multan';

  @override
  String get profileWhereLookWorkTown =>
      'Where you look for work — town and district. Managers near you find you by it.';

  @override
  String get profileExperienceYears => 'Experience (years)';

  @override
  String get profileEG5 => 'e.g. 5';

  @override
  String get profileHowManyYearsHave =>
      'How many years you have worked on farms. Shown to managers hiring.';

  @override
  String get profileSaving => 'Saving';

  @override
  String get profileSaveChanges => 'Save changes';

  @override
  String get profileSignInDetails => 'Sign-in details';

  @override
  String get profileEmail => 'Email';

  @override
  String get profilePassword => 'Password';

  @override
  String get profileChange => 'Change';

  @override
  String get settingsCouldNotLoadSaved =>
      'Could not load your saved preferences';

  @override
  String get settingsCouldNotSaveCheck =>
      'Could not save — check your connection';

  @override
  String get settingsSyncing => 'Syncing…';

  @override
  String settingsWaiting(Object itemsCount) {
    return '$itemsCount waiting';
  }

  @override
  String settingsStatus(Object status) {
    return 'Status — $status';
  }

  @override
  String get settingsNotSyncedYet => 'Not synced yet';

  @override
  String settingsLastSynced(Object value) {
    return 'Last synced $value';
  }

  @override
  String settingsWaitingOnPhone(Object itemsCount) {
    return 'Waiting on this phone · $itemsCount';
  }

  @override
  String settingsSavedWillSend(Object value) {
    return 'Saved $value · will send automatically';
  }

  @override
  String get settingsRetry => 'Retry';

  @override
  String get settingsDiscard => 'Discard';

  @override
  String get settingsSyncNow => 'Sync now';

  @override
  String get settingsSignInToLoad => 'Sign in to load your farm’s data';

  @override
  String get settingsAlreadySyncing => 'Already syncing';

  @override
  String get settingsStillOfflineEverythingStays =>
      'Still offline — everything stays saved on the phone';

  @override
  String get settingsUpToDateReloaded =>
      'Up to date — reloaded from the server';

  @override
  String get settingsDiscardThis => 'Discard this?';

  @override
  String settingsDiscardWarning(Object label) {
    return '“$label” will not be sent and cannot be recovered.';
  }

  @override
  String get settingsKeep => 'Keep';

  @override
  String settingsTodayClock(Object clock) {
    return 'today, $clock';
  }

  @override
  String settingsYesterdayClock(Object clock) {
    return 'yesterday, $clock';
  }

  @override
  String get settingsConnectInternetSeeDevices =>
      'Connect to the internet to see the devices logged in to your account.';

  @override
  String get settingsWhereLoggedIn => 'Where you’re logged in';

  @override
  String get settingsTryAgain => 'Try again';

  @override
  String get settingsPhoneStaysLoggedOthers =>
      'This phone stays logged in. The others are sent to their login screen straight away.';

  @override
  String get settingsOnlyPhoneLoggedAccount =>
      'Only this phone is logged in to your account.';

  @override
  String get settingsLogOutDevice => 'Log out of this device';

  @override
  String get settingsLocationUnknown => 'Location unknown';

  @override
  String get settingsThisDevice => 'This device';

  @override
  String settingsLoggedInAt(Object value) {
    return 'Logged in $value';
  }

  @override
  String settingsLastActive(Object value) {
    return 'Last active $value';
  }

  @override
  String get settingsNotLogOutChange =>
      'Not you? Log it out and change your password.';

  @override
  String get settingsLogOut => 'Log out';

  @override
  String settingsDeviceLoggedOut(Object model) {
    return '$model has been logged out';
  }

  @override
  String get settingsNoConnectionTryAgain =>
      'No connection — try again when online';

  @override
  String get settingsEveryDeviceExceptPhone =>
      'Every device except this phone will be logged out straight away.';

  @override
  String get settingsCancel => 'Cancel';

  @override
  String get settingsActivityUnknown => 'activity unknown';

  @override
  String get settingsActiveNow => 'Active now';

  @override
  String settingsMinutesAgo(Object inMinutes) {
    return '$inMinutes min ago';
  }

  @override
  String settingsHoursAgo(Object inHours) {
    return '$inHours h ago';
  }

  @override
  String get settingsYesterday => 'yesterday';

  @override
  String settingsDaysAgo(Object inDays) {
    return '$inDays days ago';
  }

  @override
  String get passwordEnterCurrentPassword => 'Enter your current password.';

  @override
  String get passwordChoosePasswordDifferentFrom =>
      'Choose a password different from your current one.';

  @override
  String get passwordPasswordChanged => 'Password changed';

  @override
  String get passwordNoConnectionPasswordWas =>
      'No connection — the password was not changed';

  @override
  String get passwordChangePassword => 'Change password';

  @override
  String get passwordOnceHaveChosenNew =>
      'Once you have chosen a new password from the email link, enter it below as your current password.';

  @override
  String get passwordCurrentPassword => 'Current password';

  @override
  String get passwordForgotPassword => 'Forgot password?';

  @override
  String get passwordNewPassword => 'New password';

  @override
  String get passwordAtLeast8Characters => 'At least 8 characters';

  @override
  String get passwordConfirmNewPassword => 'Confirm new password';

  @override
  String get passwordTypeAgain => 'Type it again';

  @override
  String get passwordUse8MoreCharacters =>
      'Use 8 or more characters with at least one capital letter and one number.';

  @override
  String get emailThatAlreadyEmail => 'That is already your email.';

  @override
  String get emailEnterPassword => 'Enter your password.';

  @override
  String emailCodeSent(Object sentTo) {
    return 'Code sent to $sentTo';
  }

  @override
  String get emailEnter6DigitCode => 'Enter the 6-digit code.';

  @override
  String emailUpdated(Object sentTo) {
    return 'Email updated — sign in with $sentTo from now on';
  }

  @override
  String get emailNoConnectionTryAgain =>
      'No connection — try again when you have signal';

  @override
  String get emailChangeEmail => 'Change email';

  @override
  String get emailNewEmail => 'New email';

  @override
  String get emailYourCurrentPassword => 'Your current password';

  @override
  String get emailCode => 'Code';

  @override
  String get emailSendNewCode => 'Send a new code';

  @override
  String get emailUseDifferentEmail => 'Use a different email';

  @override
  String get emailSending => 'Sending';

  @override
  String get emailChecking => 'Checking';

  @override
  String get emailSendCode => 'Send code';

  @override
  String get emailConfirmNewEmail => 'Confirm new email';

  @override
  String get helpNoConnectionAnswersLoad =>
      'No connection — the answers will load when you are back online. You can still call or email us.';

  @override
  String helpNoPhoneAppFound(Object phone) {
    return 'No phone app found — call $phone';
  }

  @override
  String helpNoEmailAppFound(Object email) {
    return 'No email app found — write to $email';
  }

  @override
  String get helpSignInToSend =>
      'Sign in to send us a request — or call or email us';

  @override
  String get helpNoConnectionCallEmail =>
      'No connection — call or email us instead';

  @override
  String get helpMessageSupport => 'Message support';

  @override
  String get helpNeedsConnectionCallEmail =>
      'Needs a connection — call or email instead';

  @override
  String get helpWeReplyHereApp => 'We reply here in the app';

  @override
  String get helpCallUs => 'Call us';

  @override
  String get helpEmailUs => 'Email us';

  @override
  String get helpRequests => 'Your requests';

  @override
  String get helpQuestionsHaveSentUs =>
      'Questions you have sent us, and our replies';

  @override
  String helpOpenRequests(Object supportActive) {
    return '$supportActive open — tap to see replies';
  }

  @override
  String get helpStillNeedHelp => 'Still need help?';

  @override
  String get helpReportProblem => 'Report a problem';

  @override
  String get helpSomethingNotWorkingPhones =>
      'Something not working? Your phone’s details are sent with it';

  @override
  String get helpSearchHelpEG => 'Search help — e.g. password, attendance';

  @override
  String helpNoAnswersQueryYet(Object query) {
    return 'No answers for “$query” yet. Ask us below — we usually reply within a working day.';
  }

  @override
  String get ticketChooseWhatAbout => 'Choose what this is about';

  @override
  String get ticketGiveShortTitle => 'Give it a short title';

  @override
  String get ticketTellUsLittleMore =>
      'Tell us a little more (at least 10 characters)';

  @override
  String ticketRequestRefSentWe(Object ref) {
    return 'Request #$ref sent — we will reply here';
  }

  @override
  String get ticketNoConnectionNothingWas =>
      'No connection — nothing was sent. Try again, or call or email us.';

  @override
  String get ticketWeUsuallyReplyWithin =>
      'We usually reply within a working day';

  @override
  String get ticketWhatAbout => 'What is it about?';

  @override
  String get ticketTitle => 'Title';

  @override
  String get ticketEGAppCloses => 'e.g. App closes when I open the map';

  @override
  String get ticketEGCannotAdd => 'e.g. Cannot add a worker';

  @override
  String get ticketTheseMightAnswer => 'These might answer it';

  @override
  String get ticketTellUsMore => 'Tell us more';

  @override
  String get ticketWhatWereDoingWhat =>
      'What were you doing, and what happened? Did it happen more than once?';

  @override
  String get ticketWhatDoNeedHelp => 'What do you need help with?';

  @override
  String get ticketPhotoScreenshotOptional => 'Photo or screenshot (optional)';

  @override
  String get ticketCamera => 'Camera';

  @override
  String get ticketGallery => 'Gallery';

  @override
  String get ticketSending => 'Sending…';

  @override
  String get ticketSendCropsify => 'Send to Cropsify';

  @override
  String get ticketNoConnectionShowingWhat =>
      'No connection — showing what was last loaded.';

  @override
  String get ticketNoConnectionMessageWas =>
      'No connection — your message was not sent';

  @override
  String get ticketThankThatHelpsUs => 'Thank you — that helps us improve';

  @override
  String get ticketRequest => 'Request';

  @override
  String ticketRequestRef(Object ref) {
    return 'Request #$ref';
  }

  @override
  String get ticketWeHaveRepliedAnswer =>
      'We have replied — answer below if you need more help.';

  @override
  String get ticketCropsifyTeamGetNotification =>
      'With the Cropsify team. You will get a notification when we reply.';

  @override
  String get ticketCropsifySupport => 'Cropsify support';

  @override
  String get ticketRating => 'Your rating';

  @override
  String get ticketHowDidWeDo => 'How did we do?';

  @override
  String get ticketAnythingWeCouldDo =>
      'Anything we could do better? (optional)';

  @override
  String get ticketSendRating => 'Send rating';

  @override
  String get ticketPhotoAttached => 'Photo attached';

  @override
  String get ticketWriteAgainReopen => 'Write again to reopen…';

  @override
  String get ticketWriteReply => 'Write a reply…';

  @override
  String get ticketsConnectInternetSeeRequests =>
      'Connect to the internet to see your requests.';

  @override
  String get ticketsHelpSupport => 'Help & support';

  @override
  String get ticketsNoRequestsYet => 'No requests yet';

  @override
  String get ticketsWhenMessageUsConversation =>
      'When you message us, the conversation appears here.';

  @override
  String get ticketsNewRequest => 'New request';

  @override
  String get ticketsSupport => 'Support: ';

  @override
  String get ticketsYou => 'You: ';

  @override
  String get ticketsYesterday => 'Yesterday';

  @override
  String get workerSwitchLanguage => 'اردو';

  @override
  String get statusAssigned => 'Assigned';

  @override
  String get statusPendingReview => 'Pending review';

  @override
  String get statusInProgress => 'In progress';

  @override
  String get statusSubmitted => 'Submitted';

  @override
  String get statusDone => 'Done';

  @override
  String get statusApproved => 'Approved';

  @override
  String get statusRejected => 'Rejected';

  @override
  String todayGreeting(String name) {
    return 'Assalam-o-alaikum, $name';
  }

  @override
  String get todayGreetingPlain => 'Assalam-o-alaikum';

  @override
  String get todayGpsAttendance => 'GPS ATTENDANCE';

  @override
  String get listenTooltip => 'Listen';

  @override
  String get listenNoVoice => 'This phone has no voice for this language';

  @override
  String get listenFailed => 'Could not read aloud on this phone';

  @override
  String get listenNoUrduTitle => 'This phone has no Urdu voice';

  @override
  String get listenNoUrduBody =>
      'To read aloud in Urdu, the phone needs an Urdu voice. Install Google Speech Services, then open Text-to-speech in the phone\'s settings and download the Urdu voice. Until then this button reads nothing.';

  @override
  String get listenNotNow => 'Not now';

  @override
  String get listenInstallVoice => 'Install voice';

  @override
  String speakTodayJobs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count jobs today',
      one: 'One job today',
      zero: 'No jobs today',
    );
    return '$_temp0';
  }

  @override
  String speakTasks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'You have $count jobs',
      one: 'You have one job',
      zero: 'You have no jobs yet',
    );
    return '$_temp0';
  }

  @override
  String speakDaysPresent(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days present this month',
      one: 'One day present this month',
      zero: 'No days recorded this month',
    );
    return '$_temp0';
  }

  @override
  String speakEarned(int amount) {
    return 'Earned this month: $amount rupees';
  }

  @override
  String speakDailyWage(int amount) {
    return 'Daily wage: $amount rupees';
  }

  @override
  String speakDaysWorked(int count) {
    return 'Days worked: $count';
  }

  @override
  String get passwordRule =>
      'At least 8 characters, with one capital letter and one number.';

  @override
  String get passwordMismatch => 'The two passwords do not match.';

  @override
  String get emailInvalid => 'Enter a valid email.';

  @override
  String settingsNotAccepted(String reason) {
    return 'Not accepted: $reason';
  }

  @override
  String get settingsRefusedByServer => 'refused by the server';

  @override
  String settingsSentItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sent $count saved items and reloaded',
      one: 'Sent 1 saved item and reloaded',
    );
    return '$_temp0';
  }

  @override
  String helpAnswerCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count answers',
      one: '1 answer',
    );
    return '$_temp0';
  }

  @override
  String ticketResolved(String date) {
    return 'Resolved $date. Write again below if it is not fixed.';
  }

  @override
  String menuDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count devices',
      one: '1 device',
    );
    return '$_temp0';
  }

  @override
  String menuOpenRequests(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count open requests',
      one: '1 open request',
    );
    return '$_temp0';
  }

  @override
  String get logoutPhone => 'This phone';

  @override
  String logoutLoggedValue(Object value) {
    return 'logged in $value';
  }

  @override
  String get logoutSession => 'Session';

  @override
  String get logoutLogOut => 'Log out?';

  @override
  String get logoutSending => 'Sending…';

  @override
  String get logoutSendNow => 'Send now';

  @override
  String get logoutLogOutDevice => 'Log out of this device';

  @override
  String get logoutLoggedOut => 'Logged out';

  @override
  String get logoutLogOutAllDevices => 'Log out of all devices';

  @override
  String get logoutLoggedOutAllDevices => 'Logged out of all devices';

  @override
  String get logoutCancel => 'Cancel';

  @override
  String logoutUnsentWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count items saved offline have not been sent yet and will be lost if you log out now.',
      one:
          '1 item saved offline has not been sent yet and will be lost if you log out now.',
    );
    return '$_temp0';
  }

  @override
  String logoutOtherDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count other devices are also logged in to your account. You can log them out as well.',
      one:
          'One other device is also logged in to your account. You can log it out as well.',
    );
    return '$_temp0';
  }

  @override
  String attendanceHours(String hours) {
    return '${hours}h';
  }

  @override
  String attendanceInSince(String time) {
    return 'In since $time';
  }

  @override
  String get assistantSources => 'Sources';

  @override
  String get assistantNewChat => 'New conversation';

  @override
  String get assistantFailed =>
      'The assistant could not answer. Please try again.';

  @override
  String get assistantOffline =>
      'No connection. The assistant needs the internet.';

  @override
  String get chatPhotoAttach => 'Attach a plant photo';

  @override
  String get chatPhotoTitle => 'Photo of the plant';

  @override
  String get chatPhotoHint =>
      'The photo is checked on this phone by the disease model. Only the result is sent to the assistant.';

  @override
  String get chatPhotoCamera => 'Take photo';

  @override
  String get chatPhotoGallery => 'Choose from gallery';

  @override
  String get chatPhotoCrop => 'Which crop?';

  @override
  String get chatPhotoNotSure => 'Not sure';

  @override
  String get chatPhotoChecking => 'Checking the photo…';

  @override
  String get chatPhotoNotSaved =>
      'The photo was checked but could not be saved. Check your connection and try again.';

  @override
  String get chatPhotoUnreadable =>
      'Could not read that photo. Try another one.';

  @override
  String get chatPhotoNoCamera => 'Could not open the camera or gallery.';

  @override
  String get chatPhotoDefaultQuestion =>
      'What is wrong with this plant, and what should I do?';

  @override
  String get chatPhotoRemove => 'Remove photo';

  @override
  String get chatPhotoUnsure => 'unsure';

  @override
  String chatPhotoOtherCrop(String crop) {
    return 'Left to itself the model read this as a $crop disease. Check the crop.';
  }

  @override
  String get priorityHigh => 'High';

  @override
  String get priorityMedium => 'Medium';

  @override
  String get priorityLow => 'Low';

  @override
  String get msgTitle => 'Messages';

  @override
  String get msgNew => 'New message';

  @override
  String get msgLoading => 'Loading…';

  @override
  String get msgNoConversations => 'No conversations yet.';

  @override
  String get msgHintManager =>
      'Write to a landowner you work for, or to a worker on your parcels.';

  @override
  String get msgHintWorker => 'Write to the manager of your parcel.';

  @override
  String get msgHintLandowner =>
      'Write to a manager you have assigned to one of your parcels.';

  @override
  String get msgNoMessagesYet => 'No messages yet';

  @override
  String get msgRoleLandowner => 'Landowner';

  @override
  String get msgRoleManager => 'Manager';

  @override
  String get msgRoleWorker => 'Worker';

  @override
  String get msgPickPerson => 'New message · pick a person';

  @override
  String get msgNobodyYet =>
      'There is nobody to message yet. Conversations open once a manager is assigned to a parcel, or a worker with a Cropsify account is registered on it.';

  @override
  String get chatAllowMic => 'Allow the microphone to send voice messages';

  @override
  String get chatCouldNotRecord => 'Could not start recording';

  @override
  String get chatTooShort =>
      'Hold on a little longer — that was too short to send';

  @override
  String get chatEmpty =>
      'No messages yet. Say hello — or hold a quick voice note.';

  @override
  String get chatWriteHint => 'Write a message…';

  @override
  String get chatSend => 'Send';

  @override
  String get chatRecordVoice => 'Record a voice message';

  @override
  String get chatDiscard => 'Discard';

  @override
  String get chatRecording => 'Recording';

  @override
  String get chatBack => 'Back';

  @override
  String get chatVoiceFailed => 'This voice message could not be played';

  @override
  String get chatSending => 'Sending…';

  @override
  String get notifTitle => 'Notifications';

  @override
  String get notifNothingLeft => 'Nothing left to read';

  @override
  String get notifReadAll => 'Read all';

  @override
  String get notifEmpty =>
      'Nothing yet. Tasks, expenses, weather and crop alerts will appear here — and on your phone as they happen.';

  @override
  String get notifNew => 'New';

  @override
  String get notifAllCaughtUp =>
      'You\'re all caught up. New task, expense, weather and crop alerts will appear here — and on your phone as they happen.';

  @override
  String get notifEarlier => 'Earlier';

  @override
  String notifMarkedRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Marked $count notifications as read',
      one: 'Marked 1 notification as read',
    );
    return '$_temp0';
  }

  @override
  String get attendanceDayPresent => 'Present';

  @override
  String get attendanceDayLate => 'Late';

  @override
  String get attendanceDayLeave => 'Leave';

  @override
  String get attendanceThisMonth => 'This month';

  @override
  String get walletReceived => 'Received';

  @override
  String get walletDeducted => 'Deducted';
}
