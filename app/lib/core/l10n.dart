import 'preferences.dart';

class AppStrings {
  final AppLanguage language;
  const AppStrings(this.language);

  bool get hi => language == AppLanguage.hi;
  String t(String en, String hindi) => hi ? hindi : en;

  LocaleCode get code => hi ? LocaleCode.hi : LocaleCode.en;

  static const _enumHi = <String, String>{
    'BLANKET': 'कंबल',
    'JACKET': 'जैकेट',
    'HIGH': 'उच्च',
    'MEDIUM': 'मध्यम',
    'LOW': 'निम्न',
    'AVAILABLE': 'उपलब्ध',
    'RESERVED': 'आरक्षित',
    'IN_TRANSIT': 'मार्ग में',
    'COMPLETED': 'पूर्ण',
    'COMPLETE': 'पूर्ण',
    'CANCELLED': 'रद्द',
    'DELIVERED': 'वितरित',
    'PENDING': 'लंबित',
    'CONFIRMED': 'पुष्ट',
    'READY': 'तैयार',
    'CLAIMED': 'आरक्षित',
    'PLAN_UPDATED': 'योजना अद्यतन',
    'ACKNOWLEDGED': 'स्वीकृत',
    'RECONCILING': 'पुनर्मिलान जारी',
    'VOLUNTEER': 'स्वयंसेवक',
    'COORDINATOR': 'समन्वयक',
    'SHELTER_MANAGER': 'आश्रय प्रबंधक',
    'RECEIPT_DISCREPANCY': 'प्राप्ति विसंगति',
    'RETURN_REQUESTED': 'वापसी अनुरोध',
    'RECEIPT_CONFIRMED': 'रसीद पुष्ट',
    'RECEIPT_RESOLVED': 'रसीद सुलझी',
    'CARGO_RETURNED': 'सामग्री वापस',
    'EXPIRE_RESERVATION': 'आरक्षण समाप्त',
  };

  String enumLabel(Object? value) {
    final raw = (value ?? '').toString();
    if (hi && _enumHi.containsKey(raw)) return _enumHi[raw]!;
    return (_enumHi.containsKey(raw) ? raw.replaceAll('_', ' ') : raw)
        .toLowerCase()
        .replaceFirstMapped(RegExp(r'^.'), (m) => m.group(0)!.toUpperCase());
  }

  String navTitle(String english) => switch (english) {
    'Home' => t('Home', 'होम'),
    'Map' => t('Map', 'मानचित्र'),
    'Missions' => t('Missions', 'मिशन'),
    'Overview' => t('Overview', 'अवलोकन'),
    'Inventory' => t('Inventory', 'इन्वेंटरी'),
    'Shelters' => t('Shelters', 'आश्रय'),
    'Approvals' => t('Approvals', 'अनुमोदन'),
    'Activity' => t('Activity', 'गतिविधि'),
    'Lab' => t('Lab', 'लैब'),
    'Incoming' => t('Incoming', 'आवक'),
    'Profile' => t('Profile', 'प्रोफ़ाइल'),
    _ => english,
  };

  // Sign-in & access
  String get signIn => t('Sign in', 'साइन इन');
  String get signInSubtitle => t(
    'Access your approved relief workspace.',
    'अपने स्वीकृत राहत कार्यक्षेत्र में प्रवेश करें।',
  );
  String get resetPassword => t('Reset password', 'पासवर्ड रीसेट');
  String get completeSignIn => t('Complete sign in', 'साइन इन पूरा करें');
  String get emailLabel => t('Email address', 'ईमेल पता');
  String get passwordLabel => t('Password', 'पासवर्ड');
  String get newPasswordLabel => t('New password', 'नया पासवर्ड');
  String get verificationCode => t('Verification code', 'सत्यापन कोड');
  String get forgotPassword => t('Forgot password?', 'पासवर्ड भूल गए?');
  String get backToSignIn => t('Back to sign in', 'साइन इन पर लौटें');
  String get pleaseWait => t('Please wait…', 'कृपया प्रतीक्षा करें…');
  String get sendCode => t('Send code', 'कोड भेजें');
  String get setNewPassword => t('Set new password', 'नया पासवर्ड सेट करें');
  String get tagline => t('Every blanket matters.', 'हर कंबल मायने रखता है।');
  String get workspaceSetupRequired =>
      t('Workspace setup required', 'कार्यक्षेत्र सेटअप आवश्यक');
  String get accessUnavailable => t('Access unavailable', 'पहुंच उपलब्ध नहीं');
  String get checkAccessAgain => t('Check access again', 'पहुंच पुनः जांचें');
  String get signOut => t('Sign out', 'साइन आउट');

  // Shared status & buttons
  String get workspace => t('WORKSPACE', 'कार्यक्षेत्र');
  String get myProfile => t('My profile', 'मेरी प्रोफ़ाइल');
  String get account => t('Account', 'खाता');
  String get profileSubtitle => t(
    'Your approved workspace membership.',
    'आपकी स्वीकृत कार्यक्षेत्र सदस्यता।',
  );
  String get pendingRequests => t('Pending requests', 'लंबित अनुरोध');
  String get noPendingRequests =>
      t('No pending requests.', 'कोई लंबित अनुरोध नहीं।');
  String get preferences => t('Preferences', 'प्राथमिकताएँ');
  String get languageLabel => t('Language', 'भाषा');
  String get appearanceLabel => t('Appearance', 'रूप');
  String get lightTheme => t('Light', 'लाइट');
  String get darkTheme => t('Dark', 'डार्क');
  String get refresh => t('Refresh', 'रीफ़्रेश');
  String get refreshing => t('Refreshing', 'रीफ़्रेश हो रहा है');
  String get loading => t('Loading', 'लोड हो रहा है');
  String get unableToUpdate => t('Unable to update', 'अपडेट करने में असमर्थ');
  String get unableToRefresh =>
      t('Unable to refresh', 'रीफ़्रेश करने में असमर्थ');
  String get close => t('Close', 'बंद करें');
  String get confirm => t('Confirm', 'पुष्टि करें');
  String get retry => t('Retry', 'पुनः प्रयास करें');
  String get working => t('Working…', 'प्रगति पर…');
  String get requestConfirmed =>
      t('Request confirmed.', 'अनुरोध की पुष्टि हुई।');
  String get reviewPendingRequest =>
      t('Review pending request', 'लंबित अनुरोध की समीक्षा करें');

  // Workspaces & screens
  String get volunteerWorkspace =>
      t('Volunteer workspace', 'स्वयंसेवक कार्यक्षेत्र');
  String get coordinatorWorkspace =>
      t('Coordinator workspace', 'समन्वयक कार्यक्षेत्र');
  String get shelterWorkspace => t('Shelter workspace', 'आश्रय कार्यक्षेत्र');
  String get nearbyMissions => t('Nearby missions', 'नज़दीकी मिशन');
  String get nearbyMissionsSub => t(
    'Browse available bundles and shelter needs in your workspace.',
    'अपने कार्यक्षेत्र में उपलब्ध बंडल और आश्रय आवश्यकताएँ देखें।',
  );
  String get allItems => t('All items', 'सभी सामग्री');
  String get allUrgency => t('All urgency', 'सभी प्राथमिकता');
  String get blankets => t('Blankets', 'कंबल');
  String get jackets => t('Jackets', 'जैकेट');
  String get viewMission => t('View mission', 'मिशन देखें');
  String get claimMission => t('Claim mission', 'मिशन आरक्षित करें');
  String get myMissions => t('My missions', 'मेरे मिशन');
  String get incomingDeliveries => t('Incoming deliveries', 'आवक वितरण');
  String get missionsSub => t(
    'Review custody, delivery plans and receipts.',
    'कस्टडी, वितरण योजना और रसीदें जांचें।',
  );
  String get active => t('Active', 'सक्रिय');
  String get history => t('History', 'इतिहास');
  String get exceptions => t('Exceptions', 'अपवाद');
  String get missionDetail => t('Mission detail', 'मिशन विवरण');
  String get physicalCustody => t('Physical custody', 'भौतिक कस्टडी');
  String get missionDetailSub => t(
    'Confirm physical handovers only when they occur.',
    'भौतिक सुपुर्दगी होने पर ही पुष्टि करें।',
  );
  String get planUpdated => t('Plan updated', 'योजना अद्यतन');
  String get planAckRequired => t(
    'Plan updated · acknowledgement required',
    'योजना अद्यतन · स्वीकृति आवश्यक',
  );
  String get coordinatorAttention =>
      t('Coordinator attention', 'समन्वयक ध्यान दें');
  String get acceptUpdatedPlan =>
      t('Accept updated plan', 'अद्यतन योजना स्वीकार करें');
  String get confirmPhysicalPickup =>
      t('Confirm physical pickup', 'भौतिक पिकअप की पुष्टि करें');
  String get cancelReservation => t('Cancel reservation', 'आरक्षण रद्द करें');
  String get requestReceipt => t('Request receipt', 'रसीद का अनुरोध करें');
  String get confirmReceipt => t('Confirm receipt', 'रसीद की पुष्टि करें');
  String get operationsOverview => t('Operations overview', 'संचालन अवलोकन');
  String get inventoryTitle => t('Inventory', 'इन्वेंटरी');
  String get sheltersTitle => t('Shelters', 'आश्रय');
  String get shelterOverview => t('Shelter overview', 'आश्रय अवलोकन');
  String get activityTitle => t('Activity', 'गतिविधि');
  String get operationsLab => t('Operations Lab', 'ऑपरेशंस लैब');
  String get impactAnalytics => t('Impact analytics', 'प्रभाव विश्लेषण');
  String get allDates => t('All dates', 'सभी तिथियाँ');
  String get todayUtc => t('Today (UTC)', 'आज (UTC)');
  String get last7DaysUtc => t('Last 7 days', 'पिछले 7 दिन');
  String get confirmedDelivered => t('Confirmed delivered', 'पुष्ट वितरण');
  String get uncoveredNeed => t('Uncovered need', 'अपूर्ण मांग');
  String get returnedCargo => t('Returned cargo', 'वापस सामग्री');
  String get expiredOrCancelled => t('Expired / cancelled', 'समाप्त / रद्द');
  String get dailyBreakdown =>
      t('Daily delivery summary', 'दैनिक वितरण सारांश');
  String get offlineReadOnly =>
      t('Offline — read only', 'ऑफ़लाइन · सिर्फ़ देखें');
  String get cachedSnapshotLabel =>
      t('Cached snapshot', 'कैश किया गया स्नैपशॉट');
  String get showHandoverQr =>
      t('Show / refresh handover QR', 'सुपुर्दगी QR दिखाएँ / रीफ़्रेश करें');
  String get handoverCodeOptional => t(
    'Handover QR / code (leave blank for manual fallback)',
    'सुपुर्दगी QR / कोड (मैनुअल पुष्टि के लिए खाली छोड़ें)',
  );
  String get handoverQrTitle =>
      t('Handover verification QR', 'सुपुर्दगी सत्यापन QR');
  String get handoverQrHint => t(
    'Single-use, 15-minute token. Shelter staff can scan or enter this code, or use manual fallback.',
    'एक-बार उपयोग होने वाला 15-मिनट टोकन। आश्रय कर्मचारी इसे स्कैन/दर्ज करें या मैनुअल पुष्टि चुनें।',
  );
  String get copyCode => t('Copy code', 'कोड कॉपी करें');
  String get qrCopied =>
      t('Handover code copied.', 'सुपुर्दगी कोड कॉपी किया गया।');
  String get networkMap =>
      t('Network map & proximity', 'नेटवर्क मानचित्र और दूरी');
  String get networkMapSub => t(
    'Straight-line pickup/shelter proximity with external navigation.',
    'सीधी दूरी के साथ पिकअप/आश्रय मानचित्र और बाहरी नेविगेशन।',
  );
  String get openInMaps => t('Open in Maps', 'मैप्स में खोलें');
  String get directions => t('Directions', 'दिशा-निर्देश');
  String get routeLeg => t('route leg', 'मार्ग दूरी');
  String get referenceOrigin => t('Reference hub', 'शुरुआत');
  String get urgentPlanAlert => t(
    'Delivery plan updated — tap to acknowledge',
    'वितरण योजना अद्यतन — स्वीकृति के लिए टैप करें',
  );
  String get urgentReceiptAlert => t(
    'Incoming handover awaiting confirmation',
    'आवक सुपुर्दगी पुष्टि की प्रतीक्षा में',
  );
  String get urgentExceptionAlert => t(
    'Mission requires coordinator attention',
    'मिशन को समन्वयक के ध्यान की आवश्यकता है',
  );
  String get southDelhiWeather =>
      t('South Delhi weather', 'दक्षिण दिल्ली मौसम');
  String get weatherAdvisoryNote => t(
    'Context only — dispatch follows reported shelter demand',
    'केवल संदर्भ — वितरण आश्रय मांग के अनुसार होता है',
  );
}

enum LocaleCode { en, hi }
