import 'package:flutter/widgets.dart';

/// All user-facing text, English and Arabic side by side.
///
/// Hand-written instead of gen-l10n/ARB so no `intl` dependency is needed and
/// every string is compile-checked. Usage: `S.of(context).checkDestination`.
///
/// Technical values (IPs, ports, URLs, paths, commands) are wrapped with [v]
/// so they keep left-to-right order inside Arabic sentences.
class S {
  const S._(this.isAr);

  final bool isAr;

  static const en = S._(false);
  static const ar = S._(true);

  static const supportedLocales = [Locale('en'), Locale('ar')];

  static S forLocale(Locale locale) => locale.languageCode == 'ar' ? ar : en;

  static S of(BuildContext context) => forLocale(Localizations.localeOf(context));

  String t(String en, String ar) => isAr ? ar : en;

  /// Left-to-right isolate for technical values inside Arabic text.
  String v(Object value) => isAr ? '\u2066$value\u2069' : '$value';

  // ---- App / common --------------------------------------------------------
  String get appTitle => t('Port Forwarding Manager', 'مدير توجيه المنافذ');
  String get language => t('Language', 'اللغة');
  String get english => 'English';
  String get arabic => 'العربية';
  String get refreshStatus => t('Refresh status', 'تحديث الحالة');
  String get cancel => t('Cancel', 'إلغاء');
  String get save => t('Save', 'حفظ');
  String copied(String url) => t('Copied ${v(url)}', 'تم نسخ ${v(url)}');
  String get copyUrl => t('Copy URL', 'نسخ الرابط');
  String get notChecked => t('Not checked', 'لم يتم الفحص');
  String get checking => t('Checking…', 'جارٍ الفحص…');
  String get skipped => t('Skipped', 'تم التخطي');
  String footer(int year) => '© $year etolv software solutions';
  String get windowsOnly => t('Windows only', 'ويندوز فقط');
  String get trayOpen => t('Open', 'فتح');
  String get trayDisconnectAll => t('Disconnect all', 'قطع كل الاتصالات');
  String get trayExit => t('Exit', 'خروج');
  String get minimizeToTray => t('Minimize to tray', 'تصغير إلى شريط المهام');
  String get closeConfirmTitle => t('Close with active connections?', 'إغلاق مع وجود اتصالات نشطة؟');
  String closeConfirmSsh(int n) => t(
    '${v(n)} SSH connection(s) are running. Closing the app stops them.',
    'يوجد ${v(n)} اتصال SSH قيد التشغيل. إغلاق التطبيق سيوقفها.',
  );
  String closeConfirmDirect(int n) => t(
    '${v(n)} Direct forwarding rule(s) are enabled. They are system rules and keep working after the app closes.',
    'يوجد ${v(n)} قاعدة توجيه مباشر مفعّلة. هي قواعد على مستوى النظام وتستمر في العمل بعد إغلاق التطبيق.',
  );
  String get closeConfirmTrayHint => t(
    'Minimize to tray keeps everything running in the background.',
    'التصغير إلى شريط المهام يُبقي كل شيء يعمل في الخلفية.',
  );
  String get closeAnyway => t('Close app', 'إغلاق التطبيق');

  // ---- Modes ---------------------------------------------------------------
  String get modeDirect => t('Direct Port Forwarding', 'توجيه المنافذ المباشر');
  String get modeDirectHint => t(
    'Run on PC A — forwards with Windows netsh portproxy',
    'يُشغَّل على الجهاز A — يوجّه عبر netsh portproxy في ويندوز',
  );
  String get modeSsh => t('SSH Tunnel (Multi-Forwarding)', 'نفق SSH (توجيه متعدد)');
  String get modeSshHint => t(
    'Run on PC B — forwards many ports through one SSH connection to PC A',
    'يُشغَّل على الجهاز B — يوجّه عدة منافذ عبر اتصال SSH واحد بالجهاز A',
  );
  String get subtitleDirect =>
      t('Expose LAN services to VPN clients through this PC', 'إتاحة خدمات الشبكة المحلية لعملاء VPN عبر هذا الجهاز');
  String get subtitleSsh =>
      t('Reach services in Network A through an SSH tunnel', 'الوصول إلى خدمات الشبكة A عبر نفق SSH');

  // ---- Header chips --------------------------------------------------------
  String get administrator => t('Administrator', 'مسؤول');
  String get notElevated => t('Not elevated', 'بدون صلاحيات مسؤول');
  String get checkingRights => t('Checking rights…', 'جارٍ فحص الصلاحيات…');
  String get ipHelperRunning => t('IP Helper running', 'IP Helper يعمل');
  String get ipHelperStopped => t('IP Helper stopped', 'IP Helper متوقف');
  String get ipHelperMissing => t('IP Helper missing', 'IP Helper غير موجود');
  String get ipHelperUnknown => t('IP Helper ?', 'IP Helper ؟');
  String get restartAsAdmin => t('Restart as administrator', 'إعادة التشغيل كمسؤول');
  String sshClientVersion(String version) => v('OpenSSH $version');
  String sshSession(String state) => '${v('SSH')}: $state';
  String get sshClientMissing => t('OpenSSH not found', 'OpenSSH غير موجود');

  // ---- Direct mode: stages ------------------------------------------------
  String get stage1Title => t('Destination', 'الوجهة');
  String get stage1Subtitle => t(
    'The device on the LAN (PC C) and the port of the service it runs',
    'الجهاز على الشبكة المحلية (الجهاز C) ومنفذ الخدمة التي يشغّلها',
  );
  String get stage2Title => t('Listen address & availability', 'عنوان الاستماع والإتاحة');
  String get stage2Subtitle => t(
    'Where this PC accepts connections from VPN clients (PC B)',
    'المكان الذي يستقبل فيه هذا الجهاز الاتصالات من عملاء VPN (الجهاز B)',
  );
  String get stage2Locked =>
      t('Verify that the destination port is open first.', 'تحقّق أولاً من أن منفذ الوجهة مفتوح.');
  String get stage3Title => t('Confirm & start forwarding', 'التأكيد وبدء التوجيه');
  String get stage3Subtitle =>
      t('Create the Windows portproxy and firewall rules', 'إنشاء قواعد portproxy والجدار الناري في ويندوز');
  String get stage3Locked => t(
    'Run "Check Forwarding Availability" with all checks passing first.',
    'شغّل «فحص إتاحة التوجيه» مع نجاح جميع الفحوصات أولاً.',
  );
  String get destIpLabel => t('Destination IP address', 'عنوان IP للوجهة');
  String get destPortLabel => t('Destination port', 'منفذ الوجهة');
  String get checkDestination => t('Check Destination', 'فحص الوجهة');
  String get device => t('Device', 'الجهاز');
  String get tcpPort => t('TCP port', 'منفذ TCP');
  String get forwardOnlyWhenOpen => t(
    'Forwarding is only allowed once the destination port accepts TCP connections.',
    'لا يُسمح بالتوجيه إلا بعد أن يقبل منفذ الوجهة اتصالات TCP.',
  );
  String get probing => t('Probing ICMP and TCP…', 'جارٍ الفحص عبر ICMP وTCP…');
  String connectingTo(String ep) => t('Connecting to ${v(ep)}…', 'جارٍ الاتصال بـ ${v(ep)}…');
  String portOpen(Object ms) => t('Open — accepted connection in $ms ms', 'مفتوح — قُبل الاتصال خلال $ms مللي ثانية');
  String portClosed(String ip, int port) => t(
    'Closed — ${v(ip)} refused the connection. Is the service running on port ${v(port)}?',
    'مغلق — رفض ${v(ip)} الاتصال. هل الخدمة تعمل على المنفذ ${v(port)}؟',
  );
  String portTimeout(String ep) => t(
    'Connection timeout — no answer from ${v(ep)}. A firewall on the device may be dropping traffic.',
    'انتهت مهلة الاتصال — لا رد من ${v(ep)}. ربما يحجب جدار ناري على الجهاز الحركة.',
  );
  String networkUnreachable(String d) => t('Network unreachable: $d', 'الشبكة غير قابلة للوصول: $d');
  String errorDetail(String d) => t('Error: $d', 'خطأ: $d');
  String get reachableTcp => t('Reachable — answered on TCP', 'قابل للوصول — استجاب عبر TCP');
  String reachableVia(String method) => t('Reachable ($method)', 'قابل للوصول ($method)');
  String get methodPing => t('ICMP ping', 'ping عبر ICMP');
  String methodTcp(int port) => t('TCP response on port ${v(port)}', 'استجابة TCP على المنفذ ${v(port)}');
  String get unreachableDevice => t(
    'Unreachable — no response to ICMP or common TCP ports. Check the IP and that the device is on.',
    'غير قابل للوصول — لا استجابة لـ ICMP أو لمنافذ TCP الشائعة. تحقّق من العنوان ومن تشغيل الجهاز.',
  );
  String get listenIpManual => t('Listen IP address (manual)', 'عنوان IP للاستماع (يدوي)');
  String get listenIpVpn => t('Listen IP address (VPN interface)', 'عنوان IP للاستماع (واجهة VPN)');
  String get pickInterface => t('Pick a detected interface', 'اختيار واجهة مكتشفة');
  String get noInterfaces => t('No IPv4 interfaces detected', 'لم يتم اكتشاف واجهات IPv4');
  String get detectingInterfaces => t('Detecting interfaces…', 'جارٍ اكتشاف الواجهات…');
  String get selectInterface => t('Select interface', 'اختر الواجهة');
  String get selectInterfaceError =>
      t('Select the interface PC B connects through', 'اختر الواجهة التي يتصل عبرها الجهاز B');
  String get listenPort => t('Listen port', 'منفذ الاستماع');
  String get redetect => t('Re-detect interfaces', 'إعادة اكتشاف الواجهات');
  String get enterManually => t('Enter IP manually', 'إدخال العنوان يدوياً');
  String subnet(String cidr) => t('subnet ${v(cidr)}', 'الشبكة الفرعية ${v(cidr)}');
  String networkCategory(String cat) => switch (cat.toLowerCase()) {
    'public' => t('Public network', 'شبكة عامة'),
    'private' => t('Private network', 'شبكة خاصة'),
    'domainauthenticated' => t('Domain network', 'شبكة نطاق'),
    _ => cat,
  };
  String get vpnTag => 'VPN';
  String get downTag => t('down', 'غير متصلة');
  String get whoMayConnect => t('Who may connect (Windows Firewall)', 'من يُسمح له بالاتصال (جدار حماية ويندوز)');
  String scopeSubnet(String? cidr) => cidr == null
      ? t('VPN subnet', 'شبكة VPN الفرعية')
      : t('VPN subnet (${v(cidr)})', 'شبكة VPN الفرعية (${v(cidr)})');
  String get scopeSingle => t('Single client', 'عميل واحد');
  String get scopeCustom => t('Custom', 'مخصص');
  String get pcbIp => t('PC B VPN IP address', 'عنوان IP للجهاز B على VPN');
  String get allowedAddresses => t('Allowed addresses', 'العناوين المسموح بها');
  String get checkAvailability => t('Check Forwarding Availability', 'فحص إتاحة التوجيه');
  String get scopeUnknownSubnet => t(
    'Subnet of the selected interface is unknown — choose "Single client" or "Custom".',
    'الشبكة الفرعية للواجهة المحددة غير معروفة — اختر «عميل واحد» أو «مخصص».',
  );
  String get creatingRule => t('Creating rule…', 'جارٍ إنشاء القاعدة…');
  String get reviewAndStart => t('Review & Start Forwarding', 'المراجعة وبدء التوجيه');
  String pcbWillUse(String url) => t('PC B will use ${v(url)}', 'سيستخدم الجهاز B الرابط ${v(url)}');
  String get notStarted => t('Forwarding was not started', 'لم يبدأ التوجيه');
  String get forwardingActive => t('Forwarding is active', 'التوجيه نشط');
  String get onPcbOpen => t('On PC B (connected to the VPN), open:', 'على الجهاز B (المتصل بـ VPN)، افتح:');
  String get newRule => t('New forwarding rule', 'قاعدة توجيه جديدة');
  String get flowPcb => t('PC B', 'الجهاز B');
  String get flowVpnClient => t('VPN client', 'عميل VPN');
  String get flowListen => t('This PC (listen)', 'هذا الجهاز (استماع)');
  String get flowDest => t('Destination (LAN)', 'الوجهة (الشبكة المحلية)');

  // ---- Availability checks -------------------------------------------------
  String get avAdmin => t('Administrator privileges', 'صلاحيات المسؤول');
  String get avIpHelper => t('IP Helper service', 'خدمة IP Helper');
  String get avListenIp => t('Listen IP on a local interface', 'عنوان الاستماع على واجهة محلية');
  String get avPort => t('Listen port free', 'منفذ الاستماع متاح');
  String get avRules => t('No conflicting forwarding rule', 'لا توجد قاعدة توجيه متعارضة');
  String get avScope => t('Firewall exposure', 'نطاق الإتاحة في الجدار الناري');
  String get availabilityCheck => t('Availability check', 'فحص الإتاحة');
  String get runningElevated => t('Running elevated', 'يعمل بصلاحيات مرتفعة');
  String get needsAdmin => t(
    'Creating portproxy and firewall rules needs administrator rights. Use "Restart as administrator".',
    'يتطلب إنشاء قواعد portproxy والجدار الناري صلاحيات المسؤول. استخدم «إعادة التشغيل كمسؤول».',
  );
  String ipHelperRunningType(String type) => t('Running ($type)', 'تعمل ($type)');
  String get ipHelperWillStart =>
      t('Stopped — it will be started and set to Automatic.', 'متوقفة — سيتم تشغيلها وضبطها على التشغيل التلقائي.');
  String get ipHelperNotFound => t(
    'The IP Helper service (iphlpsvc) was not found. portproxy cannot work without it.',
    'لم يتم العثور على خدمة IP Helper (iphlpsvc). لا يعمل portproxy بدونها.',
  );
  String get ipHelperUnknownStatus => t('Status could not be determined.', 'تعذّر تحديد الحالة.');
  String get listenUnspecified => t(
    '0.0.0.0 would listen on every interface, including public ones. Select the VPN interface IP.',
    'العنوان ${v('0.0.0.0')} يستمع على كل الواجهات بما فيها العامة. اختر عنوان واجهة VPN.',
  );
  String notLocal(String ip) =>
      t('${v(ip)} is not assigned to any local interface.', 'العنوان ${v(ip)} غير مُعيَّن لأي واجهة محلية.');
  String loop(String ip) => t(
    'The destination ${v(ip)} is this PC. Forwarding to itself would create a loop.',
    'الوجهة ${v(ip)} هي هذا الجهاز. التوجيه إلى نفسه يسبب حلقة.',
  );
  String nicDown(String name) => t('$name is disconnected.', 'الواجهة $name غير متصلة.');
  String notVpn(String name) => t(
    '$name was not detected as a VPN adapter — make sure this is the interface PC B connects through.',
    'لم يتم التعرف على $name كمحوّل VPN — تأكد أنها الواجهة التي يتصل عبرها الجهاز B.',
  );
  String get publicProfile => t(
    'Windows marks this network as Public; the firewall rule is still limited to the allowed addresses.',
    'يصنّف ويندوز هذه الشبكة كشبكة عامة؛ ومع ذلك تظل قاعدة الجدار الناري مقتصرة على العناوين المسموح بها.',
  );
  String publicAddress(String ip) => t(
    '${v(ip)} is a public address — the port may be reachable from the internet.',
    'العنوان ${v(ip)} عنوان عام — قد يكون المنفذ متاحاً من الإنترنت.',
  );
  String nicVpnOk(String name) => '$name (VPN)';
  String cannotBind(int port, String ip) => t(
    'Port ${v(port)} cannot be bound on ${v(ip)}. It may be reserved by Windows '
        '(see "netsh int ipv4 show excludedportrange protocol=tcp") or in use.',
    'لا يمكن حجز المنفذ ${v(port)} على ${v(ip)}. قد يكون محجوزاً من ويندوز '
        '(راجع ${v('netsh int ipv4 show excludedportrange protocol=tcp')}) أو مستخدماً.',
  );
  String portFree(int port, String ip) =>
      t('Port ${v(port)} is free on ${v(ip)}', 'المنفذ ${v(port)} متاح على ${v(ip)}');
  String get heldByIpHelper => t(
    'Held by the IP Helper service for an existing forwarding rule.',
    'محجوز من خدمة IP Helper لقاعدة توجيه موجودة.',
  );
  String portInUse(String detail) => t(
    '$detail. Choose another listen port or stop that program.',
    '$detail. اختر منفذ استماع آخر أو أوقف ذلك البرنامج.',
  );
  String listenerOwner(String? process, int pid) => process == null ? 'PID ${v(pid)}' : '${v(process)} (PID ${v(pid)})';
  String listenerDescribe(String who, String address, bool all, int port) {
    final where = all ? t('all interfaces (${v(address)})', 'كل الواجهات (${v(address)})') : v(address);
    return t('$who is listening on $where:${v(port)}', '$who يستمع على $where:${v(port)}');
  }

  String existingRuleConflict(String rules) => t(
    'Existing rule ${v(rules)} already uses this listen address. It will not be replaced — delete it first if you really want to change it.',
    'القاعدة الموجودة ${v(rules)} تستخدم عنوان الاستماع هذا بالفعل. لن يتم استبدالها — احذفها أولاً إن كنت تريد تغييرها فعلاً.',
  );
  String get identicalAdopt => t(
    'An identical rule already exists. It will be adopted and managed, not recreated.',
    'توجد قاعدة مطابقة بالفعل. ستتم إدارتها دون إعادة إنشائها.',
  );
  String noExistingRule(String ep) => t('No existing rule on ${v(ep)}', 'لا توجد قاعدة على ${v(ep)}');
  String publicScope(String scope) => t(
    'Allowed addresses include public IPs (${v(scope)}). Double-check this is intended.',
    'العناوين المسموح بها تتضمن عناوين عامة (${v(scope)}). تأكد أن هذا مقصود.',
  );
  String scopeOk(String scope, String ip) =>
      t('Only ${v(scope)} may connect, and only via ${v(ip)}', 'يُسمح بالاتصال فقط من ${v(scope)} وعبر ${v(ip)} فقط');

  // ---- Creation steps ------------------------------------------------------
  String get stepIpHelper => t('IP Helper service running', 'تشغيل خدمة IP Helper');
  String get stepPortproxy => t('Create portproxy rule', 'إنشاء قاعدة portproxy');
  String get stepFirewall => t('Create firewall rule', 'إنشاء قاعدة الجدار الناري');
  String get stepVerifyRule => t('Verify rule in Windows', 'التحقق من القاعدة في ويندوز');
  String get stepVerifyListener => t('Verify listener accepts connections', 'التحقق من قبول المستمع للاتصالات');
  String get stepSave => t('Save configuration', 'حفظ الإعدادات');
  String get identicalAdopted => t('Identical rule already existed — adopted', 'كانت هناك قاعدة مطابقة — تمت إدارتها');
  String firewallRuleInfo(String name, String remote) =>
      t('${v(name)} (remote: ${v(remote)})', '${v(name)} (البعيد: ${v(remote)})');
  String get ruleNotFoundAfter => t(
    'The rule was not found in "netsh interface portproxy show all".',
    'لم يتم العثور على القاعدة في ${v('netsh interface portproxy show all')}.',
  );
  String get fwNotFoundAfter =>
      t('The firewall rule was not found after creation.', 'لم يتم العثور على قاعدة الجدار الناري بعد إنشائها.');
  String get presentBoth => t('Present in portproxy and firewall', 'موجودة في portproxy والجدار الناري');
  String listeningOn(String ep) => t('Listening on ${v(ep)}', 'يستمع على ${v(ep)}');
  String listenerNotYet(String ep) => t(
    'Rule created but ${v(ep)} is not accepting yet. Restarting the IP Helper service usually fixes this.',
    'تم إنشاء القاعدة لكن ${v(ep)} لا يقبل الاتصالات بعد. إعادة تشغيل خدمة IP Helper تحل ذلك عادةً.',
  );
  String get rolledBack => t('Changes were rolled back.', 'تم التراجع عن التغييرات.');
  String get rollbackFailed =>
      t('Rollback failed — check the Active rules table.', 'فشل التراجع — راجع جدول القواعد النشطة.');
  String get adminRequired => t(
    'Administrator privileges are required. Restart the app as administrator.',
    'صلاحيات المسؤول مطلوبة. أعد تشغيل التطبيق كمسؤول.',
  );

  // ---- Direct rule status --------------------------------------------------
  String get statusWindowsOnly => t('Status checks require Windows', 'فحص الحالة يتطلب ويندوز');
  String stillExists(String ep) =>
      t('A portproxy rule still exists on ${v(ep)}', 'لا تزال هناك قاعدة portproxy على ${v(ep)}');
  String get forwardingStopped => t('Forwarding is stopped', 'التوجيه متوقف');
  String get ruleMissing => t(
    'The portproxy rule no longer exists in Windows (removed externally?)',
    'قاعدة portproxy لم تعد موجودة في ويندوز (هل حُذفت من خارج التطبيق؟)',
  );
  String pointsTo(String ep) => t('Windows rule now points to ${v(ep)}', 'قاعدة ويندوز تشير الآن إلى ${v(ep)}');
  String get fwMissing => t('Firewall rule missing', 'قاعدة الجدار الناري مفقودة');
  String get ipHelperNotRunning => t('IP Helper service not running', 'خدمة IP Helper لا تعمل');
  String listenerNotAccepting(String ep) =>
      t('Listener ${v(ep)} not accepting connections', 'المستمع ${v(ep)} لا يقبل الاتصالات');
  String destNotReachable(String ep) => t('Destination ${v(ep)} not reachable', 'الوجهة ${v(ep)} غير قابلة للوصول');
  String get allOk =>
      t('Forwarding, firewall, listener and destination OK', 'التوجيه والجدار الناري والمستمع والوجهة تعمل بشكل سليم');
  String couldNotLoad(String e) => t('Could not load saved rules: $e', 'تعذّر تحميل القواعد المحفوظة: $e');

  // ---- Direct rules table --------------------------------------------------
  String get activeRules => t('Active forwarding rules', 'قواعد التوجيه النشطة');
  String get refreshAll => t('Refresh all', 'تحديث الكل');
  String get couldNotReadRules => t('Could not read Windows rules', 'تعذّرت قراءة قواعد ويندوز');
  String get colListenIp => t('Listen IP', 'عنوان الاستماع');
  String get colListenPort => t('Listen Port', 'منفذ الاستماع');
  String get colDestIp => t('Destination IP', 'عنوان الوجهة');
  String get colDestPort => t('Destination Port', 'منفذ الوجهة');
  String get colStatus => t('Status', 'الحالة');
  String get colActions => t('Actions', 'الإجراءات');
  String get externalDetail => t(
    'Created outside this app. Shown read-only and never modified.',
    'أُنشئت خارج هذا التطبيق. تُعرض للقراءة فقط ولا يتم تعديلها.',
  );
  String get loadingRules => t('Loading rules…', 'جارٍ تحميل القواعد…');
  String get noRulesYet => t('No forwarding rules yet', 'لا توجد قواعد توجيه بعد');
  String get rulesRestored => t(
    'Rules you create above appear here and are restored when the app restarts.',
    'تظهر هنا القواعد التي تنشئها أعلاه وتُستعاد عند إعادة تشغيل التطبيق.',
  );
  String get stActive => t('Active', 'نشط');
  String get stDegraded => t('Degraded', 'متدهور');
  String get stMissing => t('Missing', 'مفقود');
  String get stStopped => t('Stopped', 'متوقف');
  String get stExternal => t('External', 'خارجي');
  String get stUnknown => t('Unknown', 'غير معروف');
  String get stDisabled => t('Disabled', 'معطّل');
  String get stStarting => t('Starting…', 'جارٍ البدء…');
  String get stError => t('Error', 'خطأ');
  String get checkStatus => t('Check status', 'فحص الحالة');
  String get stopForwarding => t('Stop forwarding', 'إيقاف التوجيه');
  String get startForwarding => t('Start forwarding', 'بدء التوجيه');
  String get deleteRule => t('Delete rule', 'حذف القاعدة');

  // ---- Direct dialogs ------------------------------------------------------
  String get startForwardingQ => t('Start port forwarding?', 'بدء توجيه المنفذ؟');
  String get dlgListen => t('Listen IP and port', 'عنوان ومنفذ الاستماع');
  String get dlgDest => t('Destination IP and port', 'عنوان ومنفذ الوجهة');
  String get dlgAllowed => t('Allowed remote addresses', 'العناوين البعيدة المسموح بها');
  String get dlgFwRule => t('Firewall rule', 'قاعدة الجدار الناري');
  String get expectedUrl => t('Expected access URL for PC B', 'رابط الوصول المتوقع للجهاز B');
  String exposureWarning(int port, String ip, String scope, String dest) => t(
    'Port ${v(port)} on ${v(ip)} will be exposed to every device the firewall allows (${v(scope)}). '
        'Anyone who can reach it gets direct access to ${v(dest)}. A Windows Firewall inbound rule will be '
        'created and the IP Helper service set to start automatically.',
    'سيُتاح المنفذ ${v(port)} على ${v(ip)} لكل جهاز يسمح به الجدار الناري (${v(scope)}). '
        'كل من يصل إليه يحصل على وصول مباشر إلى ${v(dest)}. سيتم إنشاء قاعدة واردة في جدار حماية ويندوز '
        'وضبط خدمة IP Helper على التشغيل التلقائي.',
  );
  String get adoptNote => t(
    'An identical portproxy rule already exists; it will be adopted rather than recreated.',
    'توجد قاعدة portproxy مطابقة بالفعل؛ ستتم إدارتها بدلاً من إعادة إنشائها.',
  );
  String get confirmStart => t('Confirm & Start Forwarding', 'تأكيد وبدء التوجيه');
  String get stopQ => t('Stop forwarding?', 'إيقاف التوجيه؟');
  String stopMsg(String mapping, String url) => t(
    'This removes the Windows portproxy rule ${v(mapping)} and its firewall rule. PC B will lose access to '
        '${v(url)}. The configuration stays saved so you can start it again.',
    'سيؤدي هذا إلى إزالة قاعدة portproxy ${v(mapping)} وقاعدة الجدار الناري الخاصة بها. سيفقد الجهاز B الوصول إلى '
        '${v(url)}. تبقى الإعدادات محفوظة لتتمكن من تشغيلها مجدداً.',
  );
  String get deleteQ => t('Delete rule?', 'حذف القاعدة؟');
  String deleteMsg(String mapping, bool enabled) => t(
    'This permanently deletes ${v(mapping)}${enabled ? ', removes the Windows portproxy and firewall rules,' : ''} '
        'and forgets the saved configuration. This cannot be undone.',
    'سيؤدي هذا إلى حذف ${v(mapping)} نهائياً${enabled ? ' وإزالة قواعد portproxy والجدار الناري في ويندوز' : ''} '
        'ونسيان الإعدادات المحفوظة. لا يمكن التراجع عن ذلك.',
  );
  String stoppedEp(String ep) => t('Stopped ${v(ep)}', 'تم إيقاف ${v(ep)}');
  String startedEp(String ep) => t('Started ${v(ep)}', 'تم تشغيل ${v(ep)}');
  String deletedEp(String ep) => t('Deleted ${v(ep)}', 'تم حذف ${v(ep)}');
  String get windowsOnlyBanner => t(
    'Forwarding uses Windows "netsh interface portproxy" and is only available on Windows. '
        'Destination checks still work on this platform.',
    'يعتمد التوجيه على ${v('netsh interface portproxy')} في ويندوز ومتاح على ويندوز فقط. '
        'لا يزال فحص الوجهة يعمل على هذا النظام.',
  );

  // ---- Direct mode on Linux (nftables) -----------------------------------
  String get platformUnsupported => t('Windows / Linux only', 'ويندوز / لينكس فقط');
  String get unsupportedBanner => t(
    'Direct forwarding uses Windows "netsh interface portproxy" or Linux nftables and is not available on this '
        'platform. Destination checks still work.',
    'يعتمد التوجيه المباشر على ${v('netsh interface portproxy')} في ويندوز أو nftables في لينكس، وهو غير متاح '
        'على هذا النظام. لا يزال فحص الوجهة يعمل.',
  );
  String get directUnsupported =>
      t('Direct forwarding is only available on Windows and Linux.', 'التوجيه المباشر متاح على ويندوز ولينكس فقط.');
  String get modeDirectHintLinux => t(
    'Run on PC A — forwards with Linux nftables (kernel DNAT)',
    'يُشغَّل على الجهاز A — يوجّه عبر nftables في لينكس (DNAT في النواة)',
  );
  String get rootUser => t('root', 'root');
  String get passwordPrompt => t('Asks for password (polkit)', 'يطلب كلمة المرور (polkit)');
  String get noPkexec => t('No root / pkexec', 'لا يوجد root أو pkexec');
  String get ipForwardPillOn => t('IP forwarding on', 'تمرير IP مفعّل');
  String get ipForwardPillOff => t('IP forwarding off', 'تمرير IP معطّل');
  String get nftMissingPill => t('nftables missing', 'nftables غير موجود');
  String get ipForwardPillUnknown => t('IP forwarding ?', 'تمرير IP ؟');
  String get stage3SubtitleLinux => t(
    'Create the nftables forwarding rule (restricted to the allowed sources)',
    'إنشاء قاعدة توجيه nftables (مقصورة على المصادر المسموح بها)',
  );
  String get whoMayConnectLinux =>
      t('Who may connect (enforced by the nftables rule)', 'من يُسمح له بالاتصال (تفرضه قاعدة nftables)');
  String get avAdminLinux => t('Root privileges', 'صلاحيات root');
  String get avIpForward => t('nftables & IP forwarding', 'nftables وتمرير IP');
  String get avScopeLinux => t('Allowed sources', 'المصادر المسموح بها');
  String get runningAsRoot => t('Running as root', 'يعمل بصلاحيات root');
  String get linuxWillPrompt => t(
    'You will be asked for your password (polkit) when a rule is created, started or removed.',
    'ستُطلب كلمة المرور (polkit) عند إنشاء قاعدة أو تشغيلها أو إزالتها.',
  );
  String get linuxNoPkexec => t(
    'Root privileges are required. Install polkit (pkexec) or start the app as root.',
    'صلاحيات root مطلوبة. ثبّت polkit (${v('pkexec')}) أو شغّل التطبيق بصلاحيات root.',
  );
  String linuxAuthCancelled(String action) =>
      t('$action: authentication was cancelled or failed.', '$action: تم إلغاء المصادقة أو فشلت.');
  String get linuxNoNft => t(
    'nftables (nft) was not found. Install it: sudo apt install nftables  /  sudo dnf install nftables',
    'لم يتم العثور على nftables (${v('nft')}). ثبّته: ${v('sudo apt install nftables')}  /  ${v('sudo dnf install nftables')}',
  );
  String get ipForwardOn => t('IPv4 forwarding is enabled.', 'تمرير IPv4 مفعّل.');
  String get ipForwardWillEnable => t(
    'IPv4 forwarding is off — it will be enabled (net.ipv4.ip_forward=1) until the next reboot.',
    'تمرير IPv4 معطّل — سيتم تفعيله (${v('net.ipv4.ip_forward=1')}) حتى إعادة التشغيل التالية.',
  );
  String get ipForwardOff =>
      t('IPv4 forwarding is off (net.ipv4.ip_forward=0)', 'تمرير IPv4 معطّل (${v('net.ipv4.ip_forward=0')})');
  String linuxOtherFirewall(String names, String scope, String ip, int port) => t(
    '$names detected: it may drop forwarded traffic. If PC B cannot connect, allow forwarding from '
        '${v(scope)} to ${v('$ip:$port')} there (e.g. ${v('sudo ufw route allow from $scope to $ip port $port proto tcp')}).',
    'تم اكتشاف $names: قد يحجب الحركة المُمرَّرة. إن لم يتمكن الجهاز B من الاتصال، اسمح بالتمرير من '
        '${v(scope)} إلى ${v('$ip:$port')} هناك (مثل ${v('sudo ufw route allow from $scope to $ip port $port proto tcp')}).',
  );
  String linuxRulesUnreadable(String ep) => t(
    'Existing nftables rules can only be read as root. A rule already using ${v(ep)} will be refused, never replaced.',
    'لا يمكن قراءة قواعد nftables الحالية إلا بصلاحيات root. أي قاعدة تستخدم ${v(ep)} بالفعل سيتم رفضها ولن تُستبدل.',
  );
  String get stepIpForward => t('Enable IPv4 forwarding', 'تفعيل تمرير IPv4');
  String get stepNftRule => t('Create nftables rule', 'إنشاء قاعدة nftables');
  String get stepVerifyRuleLinux => t('Verify rule in nftables', 'التحقق من القاعدة في nftables');
  String get nftRuleNotFoundAfter => t(
    'The rule was not confirmed by nftables (table ip etolv_portforward).',
    'لم يؤكد nftables وجود القاعدة (${v('table ip etolv_portforward')}).',
  );
  String presentNft(String scope) => t(
    'Committed to table ip etolv_portforward, sources ${v(scope)}',
    'تم حفظها في ${v('table ip etolv_portforward')}، المصادر ${v(scope)}',
  );
  String listenerNotYetLinux(String ep) => t(
    'Rule created but ${v(ep)} does not answer yet. Check that the destination accepts connections from this PC.',
    'تم إنشاء القاعدة لكن ${v(ep)} لا يستجيب بعد. تأكد أن الوجهة تقبل الاتصالات من هذا الجهاز.',
  );
  String nftScopeChanged(String scope) =>
      t('nftables rule now allows ${v(scope)}', 'قاعدة nftables تسمح الآن بـ ${v(scope)}');
  String get allOkLinux => t(
    'nftables rule, IP forwarding, listener and destination OK',
    'قاعدة nftables وتمرير IP والمستمع والوجهة تعمل بشكل سليم',
  );
  String get allOkLinuxProbe => t(
    'Listener and destination answer (nftables is checked in detail when running as root)',
    'المستمع والوجهة يستجيبان (يُفحص nftables بالتفصيل عند التشغيل بصلاحيات root)',
  );
  String stillExistsLinux(String ep) => t(
    '${v(ep)} still forwards — the nftables rule may still exist',
    '${v(ep)} لا يزال يوجّه — ربما لا تزال قاعدة nftables موجودة',
  );
  String get ruleMissingLinux => t(
    'The nftables rule is not active (cleared by a reboot?). Use "Re-apply forwarding".',
    'قاعدة nftables غير نشطة (هل مُسحت بإعادة التشغيل؟). استخدم «إعادة تطبيق التوجيه».',
  );
  String get reapplyForwarding => t('Re-apply forwarding', 'إعادة تطبيق التوجيه');
  String get couldNotReadRulesLinux => t('Could not read nftables rules', 'تعذّرت قراءة قواعد nftables');
  String get dlgNftTable => t('nftables table', 'جدول nftables');
  String exposureWarningLinux(int port, String ip, String scope, String dest) => t(
    'Port ${v(port)} on ${v(ip)} will forward every connection from ${v(scope)} to ${v(dest)}. '
        'An nftables DNAT rule is added to its own table (ip etolv_portforward) and IPv4 forwarding is enabled. '
        'Rules are not kept across reboots; re-apply them from the table below.',
    'سيوجّه المنفذ ${v(port)} على ${v(ip)} كل اتصال من ${v(scope)} إلى ${v(dest)}. '
        'تُضاف قاعدة DNAT في nftables داخل جدول خاص (${v('ip etolv_portforward')}) ويُفعَّل تمرير IPv4. '
        'لا تبقى القواعد بعد إعادة التشغيل؛ أعد تطبيقها من الجدول أدناه.',
  );
  String get adoptNoteLinux => t(
    'An identical nftables rule already exists; it will be adopted rather than recreated.',
    'توجد قاعدة nftables مطابقة بالفعل؛ ستتم إدارتها بدلاً من إعادة إنشائها.',
  );
  String stopMsgLinux(String mapping, String url) => t(
    'This removes the nftables rule ${v(mapping)}. PC B will lose access to ${v(url)}. '
        'The configuration stays saved so you can start it again.',
    'سيؤدي هذا إلى إزالة قاعدة nftables ${v(mapping)}. سيفقد الجهاز B الوصول إلى ${v(url)}. '
        'تبقى الإعدادات محفوظة لتتمكن من تشغيلها مجدداً.',
  );
  String deleteMsgLinux(String mapping, bool enabled) => t(
    'This permanently deletes ${v(mapping)}${enabled ? ', removes its nftables rule,' : ''} '
        'and forgets the saved configuration. This cannot be undone.',
    'سيؤدي هذا إلى حذف ${v(mapping)} نهائياً${enabled ? ' وإزالة قاعدة nftables الخاصة بها' : ''} '
        'ونسيان الإعدادات المحفوظة. لا يمكن التراجع عن ذلك.',
  );
  String get actEnableIpForward => t('Enabling IPv4 forwarding', 'تفعيل تمرير IPv4');

  // ---- Validation ----------------------------------------------------------
  String get ipRequired => t('IP address is required', 'عنوان IP مطلوب');
  String get ipInvalid =>
      t('Enter a valid IPv4 address (e.g. 192.168.1.100)', 'أدخل عنوان IPv4 صالحاً (مثل ${v('192.168.1.100')})');
  String get unspecifiedNotAllowed => t('0.0.0.0 is not allowed here', 'العنوان ${v('0.0.0.0')} غير مسموح هنا');
  String get multicastNotAllowed =>
      t('Multicast/reserved addresses are not allowed', 'عناوين البث المتعدد/المحجوزة غير مسموحة');
  String get loopbackNotDest =>
      t('Loopback cannot be a LAN destination', 'عنوان الاسترجاع لا يمكن أن يكون وجهة على الشبكة');
  String get portRequired => t('Port is required', 'المنفذ مطلوب');
  String get portNumber => t('Port must be a number', 'يجب أن يكون المنفذ رقماً');
  String get portRange => t('Port must be between 1 and 65535', 'يجب أن يكون المنفذ بين 1 و65535');
  String get scopeRequired => t('Allowed remote addresses are required', 'العناوين البعيدة المسموح بها مطلوبة');
  String scopeEntryInvalid(String e) =>
      t('"$e" is not an IPv4 address or CIDR block', '«${v(e)}» ليس عنوان IPv4 أو نطاق CIDR');
  String get scopeAny =>
      t('Exposing to any address (0.0.0.0) is not allowed', 'الإتاحة لأي عنوان (${v('0.0.0.0')}) غير مسموحة');
  String scopePrefix(String e) => t(
    'CIDR prefix in "$e" must be between /8 and /32',
    'بادئة CIDR في «${v(e)}» يجب أن تكون بين ${v('/8')} و${v('/32')}',
  );
  String get hostRequired => t('SSH server IP is required', 'عنوان خادم SSH مطلوب');
  String get userRequired => t('Username is required', 'اسم المستخدم مطلوب');
  String get userInvalid => t(
    'Letters, digits, spaces, ".", "_", "-" (optionally DOMAIN\\user)',
    'أحرف وأرقام ومسافات و«.» و«_» و«-» (اختيارياً ${v('DOMAIN\\user')})',
  );
  String get timeoutInvalid => t('Timeout must be 1–120 seconds', 'يجب أن تكون المهلة بين 1 و120 ثانية');
  String get keyRequired => t('Private key path is required', 'مسار المفتاح الخاص مطلوب');
  String get pathInvalid => t('Invalid path', 'مسار غير صالح');
  String get pathDash => t('Path must not start with "-"', 'يجب ألا يبدأ المسار بـ «-»');

  // ---- Windows command errors ----------------------------------------------
  String get actListRules => t('Listing port forwarding rules', 'عرض قواعد التوجيه');
  String get actCreateRule => t('Creating the forwarding rule', 'إنشاء قاعدة التوجيه');
  String get actDeleteRule => t('Deleting the forwarding rule', 'حذف قاعدة التوجيه');
  String get actStartIpHelper => t('Starting the IP Helper service', 'تشغيل خدمة IP Helper');
  String get actCreateFw => t('Creating the firewall rule', 'إنشاء قاعدة الجدار الناري');
  String get actRemoveFw => t('Removing the firewall rule', 'إزالة قاعدة الجدار الناري');
  String get actSaveCredential => t('Saving the password', 'حفظ كلمة المرور');
  String get actDeleteCredential => t('Removing the saved password', 'حذف كلمة المرور المحفوظة');
  String errNeedsAdmin(String action) => t(
    '$action requires administrator privileges. Restart the app as administrator.',
    '$action يتطلب صلاحيات المسؤول. أعد تشغيل التطبيق كمسؤول.',
  );
  String errTimedOut(String action) => t('$action timed out.', 'انتهت مهلة $action.');
  String errToolStart(String action) => t(
    '$action failed: the required system tool could not be started.',
    'فشل $action: تعذّر تشغيل أداة النظام المطلوبة.',
  );
  String errFailed(String action) => t('$action failed.', 'فشل $action.');
  String get portproxyWindowsOnly => t(
    'Port forwarding uses netsh portproxy and is only available on Windows.',
    'يعتمد التوجيه على netsh portproxy ومتاح على ويندوز فقط.',
  );
  String get firewallWindowsOnly =>
      t('Firewall configuration is only available on Windows.', 'إعداد الجدار الناري متاح على ويندوز فقط.');
  String get elevationWindowsOnly => t('Elevation is only available on Windows.', 'رفع الصلاحيات متاح على ويندوز فقط.');
  String get elevationCancelled => t(
    'Elevation was cancelled or failed. Administrator rights are needed to create forwarding rules.',
    'تم إلغاء رفع الصلاحيات أو فشل. صلاحيات المسؤول مطلوبة لإنشاء قواعد التوجيه.',
  );
  String conflictMsg(String ep, String rules) => t(
    'An existing forwarding rule already uses ${v(ep)}: ${v(rules)}. It was not replaced. '
        'Remove it explicitly before creating a new rule.',
    'توجد قاعدة توجيه تستخدم ${v(ep)} بالفعل: ${v(rules)}. لم يتم استبدالها. '
        'احذفها صراحةً قبل إنشاء قاعدة جديدة.',
  );

  // ---- SSH mode: sections --------------------------------------------------
  String get sshSection1 => t('SSH server connection', 'الاتصال بخادم SSH');
  String get sshSection1Sub => t('PC A, reached through its VPN IP', 'الجهاز A، عبر عنوان VPN الخاص به');
  String get sshSection2 => t('Port forwarding rules', 'قواعد توجيه المنافذ');
  String get sshSection2Sub => t(
    'Each local port on this PC (PC B) maps to a device and port inside Network A',
    'كل منفذ محلي على هذا الجهاز (الجهاز B) يقابله جهاز ومنفذ داخل الشبكة A',
  );
  String get sshSection3 => t('Active tunnels', 'الأنفاق النشطة');
  String get sshSection3Sub =>
      t('One SSH connection carries all enabled rules', 'اتصال SSH واحد يحمل جميع القواعد المفعّلة');

  // ---- SSH connection form --------------------------------------------------
  String get sshServerIp => t('SSH server IP (PC A VPN IP)', 'عنوان خادم SSH (عنوان VPN للجهاز A)');
  String get sshPort => t('SSH port', 'منفذ SSH');
  String get sshUser => t('Username on PC A', 'اسم المستخدم على الجهاز A');
  String get authMethod => t('Authentication', 'المصادقة');
  String get authPassword => t('Password', 'كلمة المرور');
  String get authKey => t('Private key', 'مفتاح خاص');
  String get password => t('Password', 'كلمة المرور');
  String passwordSavedIn(String store) => t('Password saved in $store', 'كلمة المرور محفوظة في $store');
  String get storeWindows => t(
    'Windows secure storage (encrypted, key in Credential Manager)',
    'التخزين الآمن في ويندوز (مشفّر، والمفتاح في مدير بيانات الاعتماد)',
  );
  String get storeLinux => t('the system keyring (libsecret)', 'حلقة مفاتيح النظام (libsecret)');
  String get forgetPassword => t('Forget saved password', 'حذف كلمة المرور المحفوظة');
  String get passwordKeepHint =>
      t('Leave empty to keep the saved password', 'اتركه فارغاً للإبقاء على كلمة المرور المحفوظة');
  String get passwordNotStoredHint => t(
    'Stored securely in the OS credential store — never in plain text',
    'تُحفظ بأمان في مخزن بيانات الاعتماد بالنظام — وليس كنص صريح',
  );
  String get privateKeyPath => t('Private key path', 'مسار المفتاح الخاص');
  String keyNotFound(String path) => t('Private key not found: ${v(path)}', 'المفتاح الخاص غير موجود: ${v(path)}');
  String get keyPassphraseNote => t(
    'If the key is protected by a passphrase, a passphrase field appears below.',
    'إذا كان المفتاح محمياً بعبارة مرور، سيظهر حقل عبارة المرور بالأسفل.',
  );
  String get keyIsEncrypted => t('This key is protected by a passphrase', 'هذا المفتاح محمي بعبارة مرور');
  String get keyPassphrase => t('Key passphrase', 'عبارة مرور المفتاح');
  String passphraseSavedIn(String store) => t('Passphrase saved in $store', 'عبارة المرور محفوظة في $store');
  String get forgetPassphrase => t('Forget saved passphrase', 'حذف عبارة المرور المحفوظة');
  String get passphraseKeepHint =>
      t('Leave empty to keep the saved passphrase', 'اتركه فارغاً للإبقاء على عبارة المرور المحفوظة');
  String get timeoutLabel => t('Connection timeout (s)', 'مهلة الاتصال (ث)');
  String get autoReconnect => t('Reconnect automatically after a disconnection', 'إعادة الاتصال تلقائياً بعد الانقطاع');
  String get openTerminal => t('Open Terminal', 'فتح الطرفية');
  String get openTerminalHint => t(
    'Opens an interactive SSH session in a new terminal window.',
    'يفتح جلسة SSH تفاعلية في نافذة طرفية جديدة.',
  );
  String get terminalOpened => t('Terminal opened', 'تم فتح الطرفية');
  String get noTerminalFound => t(
    'No supported terminal emulator was found. Install one (e.g. gnome-terminal, konsole or xterm) and try again.',
    'لم يتم العثور على محاكي طرفية مدعوم. ثبّت واحداً (مثل gnome-terminal أو konsole أو xterm) ثم أعد المحاولة.',
  );
  String get shellSection => t('Server Terminal', 'طرفية الخادم');
  String get shellSectionSub => t(
    'Run commands on the SSH server directly from here. Click inside the terminal to type.',
    'نفّذ أوامر على خادم SSH مباشرة من هنا. انقر داخل الطرفية للكتابة.',
  );
  String get shellLocked => t(
    'Test the connection successfully first (section 1).',
    'اختبر الاتصال بنجاح أولاً (القسم 1).',
  );
  String get shellConnect => t('Connect Terminal', 'توصيل الطرفية');
  String get shellReconnect => t('Reconnect', 'إعادة الاتصال');
  String get shellDisconnect => t('Disconnect', 'قطع الاتصال');
  String get shellClear => t('Clear', 'مسح');
  String get shellInterrupt => t('Ctrl+C', 'Ctrl+C');
  String get shellInterruptHint => t('Interrupt the running command', 'إيقاف الأمر الجاري');
  String get shellIdle => t('Not connected', 'غير متصل');
  String get shellConnecting => t('Connecting…', 'جارٍ الاتصال…');
  String get shellRunning => t('Connected', 'متصل');
  String shellExited(int? code) => t('Session ended (${v(code ?? '?')})', 'انتهت الجلسة (${v(code ?? '?')})');
  String get shellCommandHint => t('Type a command and press Enter', 'اكتب أمراً واضغط Enter');
  String get shellSend => t('Send', 'إرسال');
  String get shellHistory => t('Recent commands', 'الأوامر الأخيرة');
  String get shellCopyPasteHint => t(
    'Right-click: copy selection / paste',
    'زر الفأرة الأيمن: نسخ التحديد / لصق',
  );
  String get testConnection => t('Test SSH Connection', 'اختبار اتصال SSH');
  String get chkServerReachable => t('SSH server reachable', 'خادم SSH قابل للوصول');
  String get chkHostKey => t('Host key trusted', 'مفتاح المضيف موثوق');
  String get chkAuth => t('Authentication', 'المصادقة');
  String get chkDestFromA => t('Destination reachable from PC A', 'الوجهة قابلة للوصول من الجهاز A');
  String serverAnswered(String banner) => t('Answered: ${v(banner)}', 'استجاب: ${v(banner)}');
  String get serverNotSsh =>
      t('The port is open but did not answer with an SSH banner', 'المنفذ مفتوح لكنه لم يرد بتعريف SSH');
  String serverUnreachable(String ep, String detail) =>
      t('Cannot reach ${v(ep)}: $detail', 'تعذّر الوصول إلى ${v(ep)}: $detail');
  String get hostKeyKnown => t('Matches known_hosts', 'مطابق لملف known_hosts');
  String get authOk => t('Authenticated', 'تمت المصادقة');
  String get reviewHostKey => t('Review host key…', 'مراجعة مفتاح المضيف…');
  String get hostKeyDialogTitle => t('Trust SSH host key?', 'الثقة بمفتاح مضيف SSH؟');
  String hostKeyDialogIntro(String host) => t(
    '${v(host)} presented the keys below. Compare a fingerprint with the one shown on PC A before trusting it. '
        'Never trust a key you cannot verify.',
    'قدّم ${v(host)} المفاتيح أدناه. قارن البصمة بالبصمة الظاهرة على الجهاز A قبل الوثوق بها. '
        'لا تثق أبداً بمفتاح لا يمكنك التحقق منه.',
  );
  String get hostKeyVerifyOnPcA => t('On PC A, run:', 'على الجهاز A، شغّل:');
  String get trustAndSave => t('Trust & save to known_hosts', 'الوثوق والحفظ في known_hosts');
  String hostKeyScanFailed(String d) => t('Could not retrieve the host key: $d', 'تعذّر جلب مفتاح المضيف: $d');
  String hostKeyTrusted(String host) =>
      t('Host key for ${v(host)} saved to known_hosts', 'تم حفظ مفتاح المضيف ${v(host)} في known_hosts');
  String get fetchingHostKey => t('Fetching host key…', 'جارٍ جلب مفتاح المضيف…');

  // ---- SSH rules -----------------------------------------------------------
  String get addRule => t('Add rule', 'إضافة قاعدة');
  String get editRule => t('Edit rule', 'تعديل القاعدة');
  String get removeRule => t('Remove rule', 'إزالة القاعدة');
  String get verifyFromA => t('Verify from PC A', 'تحقق من الجهاز A');
  String get verifyAll => t('Verify all', 'تحقق من الكل');
  String get checkLocalPorts => t('Check local ports', 'فحص المنافذ المحلية');
  String get localPort => t('Local port', 'المنفذ المحلي');
  String get localPortHint => t('Port exposed on this PC (PC B)', 'المنفذ المتاح على هذا الجهاز (الجهاز B)');
  String get destInNetworkA => t('Destination IP (inside Network A)', 'عنوان الوجهة (داخل الشبكة A)');
  String get loopbackHint => t('127.0.0.1 targets PC A itself', 'العنوان ${v('127.0.0.1')} يشير إلى الجهاز A نفسه');
  String duplicateLocalPort(int p) =>
      t('Local port ${v(p)} is already used by another rule', 'المنفذ المحلي ${v(p)} مستخدم في قاعدة أخرى');
  String get noSshRules => t(
    'No forwarding rules yet. Add one to map a local port to a device in Network A.',
    'لا توجد قواعد توجيه بعد. أضف قاعدة لربط منفذ محلي بجهاز في الشبكة A.',
  );
  String get removeRuleQ => t('Remove forwarding rule?', 'إزالة قاعدة التوجيه؟');
  String removeRuleMsg(String local, String dest, bool running) => t(
    'Remove ${v(local)} → ${v(dest)} from the saved configuration?'
        '${running ? ' The SSH connection will restart with the remaining rules.' : ''}',
    'هل تريد إزالة ${v('$local → $dest')} من الإعدادات المحفوظة؟'
        '${running ? ' سيُعاد تشغيل اتصال SSH بالقواعد المتبقية.' : ''}',
  );
  String get colLocal => t('Local port', 'المنفذ المحلي');
  String get colDestination => t('Destination', 'الوجهة');
  String get colLocalCheck => t('On this PC', 'على هذا الجهاز');
  String get colRemoteCheck => t('From PC A', 'من الجهاز A');
  String get colLocalUrl => t('Local URL', 'الرابط المحلي');
  String get enabledLabel => t('Enabled', 'مفعّلة');
  String get localPortFree => t('Free', 'متاح');
  String localPortInUse(String detail) => t('In use: $detail', 'مستخدم: $detail');
  String localPortCannotBind(int p) =>
      t('Cannot bind ${v('127.0.0.1:$p')} (reserved or in use)', 'لا يمكن حجز ${v('127.0.0.1:$p')} (محجوز أو مستخدم)');
  String get localPortOwnTunnel => t('Used by this app\'s tunnel', 'مستخدم من نفق هذا التطبيق');
  String get destOpenFromA => t('Open — PC A connected to it', 'مفتوح — اتصل به الجهاز A');
  String destFailFromA(String reason) => t('PC A could not connect: $reason', 'تعذّر على الجهاز A الاتصال: $reason');
  String destTimeoutFromA(int s) => t('No answer from PC A\'s side within $s s', 'لا رد من جهة الجهاز A خلال $s ث');
  String get prerequisiteFailed => t('Not checked — the SSH connection failed', 'لم يتم الفحص — فشل اتصال SSH');

  // ---- SSH session / tunnels -----------------------------------------------
  String get sessStopped => t('Stopped', 'متوقف');
  String get sessConnecting => t('Connecting…', 'جارٍ الاتصال…');
  String get sessActive => t('Connected', 'متصل');
  String get sessReconnecting => t('Reconnecting…', 'جارٍ إعادة الاتصال…');
  String get sessFailed => t('Failed', 'فشل');
  String get startAll => t('Start All Tunnels', 'تشغيل جميع الأنفاق');
  String get stopAll => t('Stop All Tunnels', 'إيقاف جميع الأنفاق');
  String get restartConnection => t('Restart SSH connection', 'إعادة تشغيل اتصال SSH');
  String get stopAllQ => t('Stop all tunnels?', 'إيقاف جميع الأنفاق؟');
  String get stopAllMsg => t(
    'The SSH connection will be closed and every local URL stops working until you start the tunnels again.',
    'سيُغلق اتصال SSH وتتوقف جميع الروابط المحلية عن العمل حتى تشغّل الأنفاق مجدداً.',
  );
  String connectedSince(String time) => t('Connected since ${v(time)}', 'متصل منذ ${v(time)}');
  String pid(int p) => 'PID ${v(p)}';
  String reconnectIn(int s, int attempt, int max) =>
      t('Reconnecting in $s s (attempt $attempt of $max)', 'إعادة الاتصال خلال $s ث (المحاولة $attempt من $max)');
  String get stopTunnel => t('Stop this tunnel', 'إيقاف هذا النفق');
  String get startTunnel => t('Start this tunnel', 'تشغيل هذا النفق');
  String get stopTunnelQ => t('Stop tunnel?', 'إيقاف النفق؟');
  String stopTunnelMsg(String url) => t(
    'All tunnels share one SSH process, and SSH cannot remove a single forward from a running connection. '
        'To stop ${v(url)}, the SSH connection is restarted with the remaining rules — other tunnels drop for a moment.',
    'تشترك جميع الأنفاق في عملية SSH واحدة، ولا يمكن لـ SSH إزالة توجيه واحد من اتصال قائم. '
        'لإيقاف ${v(url)} سيُعاد تشغيل اتصال SSH بالقواعد المتبقية — وتنقطع الأنفاق الأخرى للحظة.',
  );
  String get restartNote =>
      t('Changes apply by restarting the single SSH connection.', 'تُطبَّق التغييرات بإعادة تشغيل اتصال SSH الواحد.');
  String get commandPreview => t('Equivalent command', 'الأمر المكافئ');
  String get connectionLog => t('Connection log', 'سجل الاتصال');
  String get noLog => t('No output yet', 'لا توجد مخرجات بعد');
  String get noEnabledRules => t('Enable at least one forwarding rule.', 'فعّل قاعدة توجيه واحدة على الأقل.');
  String localPortsBusy(String ports) => t(
    'Local ports unavailable: ${v(ports)}. Change them or stop the programs using them.',
    'منافذ محلية غير متاحة: ${v(ports)}. غيّرها أو أوقف البرامج التي تستخدمها.',
  );
  String get fixConnection => t('Complete the SSH connection settings first.', 'أكمل إعدادات اتصال SSH أولاً.');
  String localPortUsedByProfile(int port, String profile) => t(
    'Local port ${v(port)} is already used by connection "$profile".',
    'المنفذ المحلي ${v(port)} مستخدم بالفعل في الاتصال «$profile».',
  );
  String get needPassword => t('Enter the SSH password.', 'أدخل كلمة مرور SSH.');
  String get needPassphrase => t(
    'This private key is protected by a passphrase — enter it in the Key passphrase field.',
    'هذا المفتاح الخاص محمي بعبارة مرور — أدخلها في حقل عبارة مرور المفتاح.',
  );
  String get noTunnelsRunning => t('No tunnels running', 'لا توجد أنفاق قيد التشغيل');
  String get tunnelListening => t('Listening on localhost', 'يستمع على localhost');
  String get tunnelNotListening => t('Local listener not responding', 'المستمع المحلي لا يستجيب');
  String lastConnectionFailed(String reason) =>
      t('Last connection attempt failed: $reason', 'فشلت آخر محاولة اتصال: $reason');

  // ---- SSH failures --------------------------------------------------------
  String fUnreachable(String host) => t(
    'Cannot connect to ${v(host)} — check the VPN connection and that the SSH server is running.',
    'تعذّر الاتصال بـ ${v(host)} — تحقّق من اتصال VPN ومن تشغيل خادم SSH.',
  );
  String fTimeout(String host) => t('Connection to ${v(host)} timed out.', 'انتهت مهلة الاتصال بـ ${v(host)}.');
  String get fNotSsh => t(
    'The server closed the connection before the SSH handshake — is this really an SSH port?',
    'أغلق الخادم الاتصال قبل مصافحة SSH — هل هذا منفذ SSH فعلاً؟',
  );
  String get fAuth => t(
    'Authentication failed (permission denied) — check the username and password/key.',
    'فشلت المصادقة (تم رفض الإذن) — تحقّق من اسم المستخدم وكلمة المرور/المفتاح.',
  );
  String get fHostUnknown => t(
    'The host key is not in known_hosts. Review and trust it first.',
    'مفتاح المضيف غير موجود في known_hosts. راجعه ووثّق به أولاً.',
  );
  String fHostChanged(String hostSpec) => t(
    'WARNING: the host key has CHANGED. This may be a man-in-the-middle attack, so the connection was blocked. '
        'If PC A was legitimately reinstalled, remove the old key with: ssh-keygen -R "$hostSpec"',
    'تحذير: تغيّر مفتاح المضيف. قد يكون هذا هجوم وسيط، لذلك تم حظر الاتصال. '
        'إذا أُعيد تثبيت الجهاز A فعلاً، احذف المفتاح القديم بالأمر: ${v('ssh-keygen -R "$hostSpec"')}',
  );
  String fForward(int port) => t(
    'Could not open local port ${v(port)} (already in use?).',
    'تعذّر فتح المنفذ المحلي ${v(port)} (هل هو مستخدم؟).',
  );
  String get fProhibited => t(
    'PC A refuses TCP forwarding (AllowTcpForwarding is disabled in its sshd_config).',
    'يرفض الجهاز A توجيه TCP (الخيار AllowTcpForwarding معطّل في sshd_config).',
  );
  String get fDisconnected => t('The SSH connection was lost.', 'انقطع اتصال SSH.');
  String get fAskpass => t(
    'ssh could not obtain the password. Password authentication needs OpenSSH 8.4+ and a working credential store.',
    'تعذّر على ssh الحصول على كلمة المرور. تتطلب المصادقة بكلمة المرور OpenSSH 8.4 أو أحدث ومخزن بيانات اعتماد يعمل.',
  );
  String fMissingKey(String path) =>
      t('Private key file is not accessible: ${v(path)}', 'ملف المفتاح الخاص غير قابل للوصول: ${v(path)}');
  String get fAuthEncryptedKey => t(
    'Authentication failed — the key passphrase may be wrong, or the key is not authorized on PC A '
        '(~/.ssh/authorized_keys).',
    'فشلت المصادقة — قد تكون عبارة مرور المفتاح خاطئة، أو أن المفتاح غير مصرّح به على الجهاز A '
        '(${v('~/.ssh/authorized_keys')}).',
  );
  String get fWrongPassphrase => t(
    'Wrong passphrase for the private key. Enter the correct passphrase and try again.',
    'عبارة مرور المفتاح الخاص غير صحيحة. أدخل العبارة الصحيحة وحاول مجدداً.',
  );
  String fUnknown(String line) => t('SSH error: $line', 'خطأ SSH: $line');
  String fExit(int code) => t('SSH exited with code $code', 'خرج SSH بالرمز $code');

  // ---- Automatic OpenSSH install ---------------------------------------------
  String get installSshClient => t('Install OpenSSH client', 'تثبيت عميل OpenSSH');
  String get installSshServer => t('Install OpenSSH Server', 'تثبيت خادم OpenSSH');
  String get installing => t('Installing…', 'جارٍ التثبيت…');
  String get installAutoHint => t(
    'Install it automatically (asks for the administrator password), or run the command yourself:',
    'ثبّته تلقائياً (سيُطلب كلمة مرور المسؤول)، أو شغّل الأمر بنفسك:',
  );
  String get installClientDone => t('OpenSSH client installed', 'تم تثبيت عميل OpenSSH');
  String get installServerDone => t('OpenSSH Server installed', 'تم تثبيت خادم OpenSSH');
  String get installNotDetected => t(
    'The installer finished, but OpenSSH is still not detected. Restart the app and check again.',
    'انتهى التثبيت لكن OpenSSH ما زال غير مكتشف. أعد تشغيل التطبيق وتحقق مجدداً.',
  );
  String installCancelled(String action) =>
      t('$action was cancelled: administrator rights were not granted.', 'تم إلغاء $action: لم تُمنح صلاحيات المسؤول.');
  String get installRebootPending => t(
    'Windows has a pending update or restart (error 0x800f0806), so it cannot add features now. '
        'Restart Windows (finish any pending updates), then click Install again.',
    'يوجد تحديث أو إعادة تشغيل معلّقة في Windows (الخطأ 0x800f0806)، لذلك لا يمكن إضافة ميزات الآن. '
        'أعد تشغيل Windows (وأكمل التحديثات المعلّقة)، ثم اضغط تثبيت مرة أخرى.',
  );
  String get installSourceBlocked => t(
    'Windows could not download OpenSSH: no internet, or the PC gets updates from WSUS / group policy that blocks optional features. '
        'Connect to the internet or ask your administrator, or install OpenSSH from github.com/PowerShell/Win32-OpenSSH/releases.',
    'تعذّر على Windows تنزيل OpenSSH: لا يوجد إنترنت، أو أن الجهاز يحصل على التحديثات من WSUS / نهج مجموعة يمنع الميزات الاختيارية. '
        'اتصل بالإنترنت أو راجع مسؤول الشبكة، أو ثبّت OpenSSH من github.com/PowerShell/Win32-OpenSSH/releases.',
  );
  String get installNoPackageManager => t(
    'No supported package manager (apt, dnf, yum, zypper, pacman, apk) was found. Install OpenSSH manually.',
    'لم يتم العثور على مدير حزم مدعوم (apt, dnf, yum, zypper, pacman, apk). ثبّت OpenSSH يدوياً.',
  );

  // ---- SSH client availability ----------------------------------------------
  String get sshMissingTitle => t('OpenSSH client not found', 'لم يتم العثور على عميل OpenSSH');
  String get sshInstallWindows => t(
    'Install it from Settings → System → Optional features → "OpenSSH Client", or run in an administrator PowerShell:',
    'ثبّته من الإعدادات ← النظام ← الميزات الاختيارية ← «OpenSSH Client»، أو شغّل في PowerShell كمسؤول:',
  );
  String get sshInstallWindowsCmd => 'Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0';
  String get sshInstallLinux =>
      t('Install the OpenSSH client with your package manager:', 'ثبّت عميل OpenSSH عبر مدير الحزم:');
  String get sshInstallLinuxCmd =>
      'sudo apt install openssh-client   # Debian/Ubuntu\nsudo dnf install openssh-clients  # Fedora/RHEL';
  String passwordNeedsNewer(String version) => t(
    'Password authentication needs OpenSSH 8.4 or newer (found ${v(version)}). Use a private key, or update OpenSSH.',
    'تتطلب المصادقة بكلمة المرور OpenSSH 8.4 أو أحدث (الموجود ${v(version)}). استخدم مفتاحاً خاصاً أو حدّث OpenSSH.',
  );
  String passphraseNeedsNewer(String version) => t(
    'Passphrase-protected keys need OpenSSH 8.4 or newer (found ${v(version)}). '
        'Update OpenSSH, remove the passphrase, or load the key into ssh-agent.',
    'تتطلب المفاتيح المحمية بعبارة مرور OpenSSH 8.4 أو أحدث (الموجود ${v(version)}). '
        'حدّث OpenSSH أو أزل عبارة المرور أو حمّل المفتاح في ssh-agent.',
  );
  String get keyringMissingLinux => t(
    'Secure storage needs libsecret and a running keyring (GNOME Keyring / KWallet). Install libsecret-1-0 or use a key without a passphrase.',
    'يتطلب التخزين الآمن مكتبة libsecret وحلقة مفاتيح تعمل (GNOME Keyring / KWallet). ثبّت libsecret-1-0 أو استخدم مفتاحاً بدون عبارة مرور.',
  );
  String get credentialStoreUnavailable => t(
    'No secure credential store is available on this system.',
    'لا يتوفر مخزن آمن لبيانات الاعتماد على هذا النظام.',
  );

  // ---- SSH connection profiles ----------------------------------------------
  String get sshViewConnections => t('Connections', 'الاتصالات');
  String get sshViewThisPc => t('This PC — SSH client & server', 'هذا الجهاز — عميل وخادم SSH');
  String get addConnection => t('Add connection', 'إضافة اتصال');
  String get connectionName => t('Connection name', 'اسم الاتصال');
  String get connectionNameHint => t('e.g. Office server', 'مثال: سيرفر المكتب');
  String get duplicateConnection => t('Duplicate', 'تكرار');
  String get deleteConnection => t('Delete connection', 'حذف الاتصال');
  String get delete => t('Delete', 'حذف');
  String deleteConnectionConfirm(String name) => t(
    'Delete connection "$name"? Its tunnels are stopped and its forwards removed. Saved passwords are kept.',
    'حذف الاتصال «$name»؟ سيتم إيقاف أنفاقه وحذف قواعده. كلمات المرور المحفوظة لا تُحذف.',
  );
  String sshConnectionsSummary(int active, int total) =>
      t('${v(active)} of ${v(total)} connected', '${v(active)} من ${v(total)} متصل');

  // ---- This PC: SSH client ---------------------------------------------------
  String get thisPcClientTitle => t('SSH client on this PC', 'عميل SSH على هذا الجهاز');
  String get thisPcClientSub => t('Used to connect to SSH servers (PC A)', 'يُستخدم للاتصال بخوادم SSH (الجهاز A)');
  String get clientSupported => t('OpenSSH client installed', 'عميل OpenSSH مثبّت');
  String get askpassSupported => t(
    'Passwords and key passphrases supported (OpenSSH 8.4+)',
    'كلمات المرور وعبارات مرور المفاتيح مدعومة (OpenSSH 8.4+)',
  );
  String get askpassNotSupported => t(
    'Older than OpenSSH 8.4: only keys without a passphrase (or ssh-agent) work',
    'أقدم من OpenSSH 8.4: تعمل فقط المفاتيح بدون عبارة مرور (أو عبر ssh-agent)',
  );
  String get toolMissing => t('missing', 'غير موجود');
  String get localKeysTitle => t('Private keys in ~/.ssh', 'المفاتيح الخاصة في ~/.ssh');
  String get noLocalKeys => t('No private keys found in ~/.ssh', 'لا توجد مفاتيح خاصة في ~/.ssh');
  String get keyHasPassphrase => t('passphrase', 'بعبارة مرور');
  String get keyNoPassphrase => t('no passphrase', 'بدون عبارة مرور');
  String useKeyIn(String profile) => t('Use in "$profile"', 'استخدمه في «$profile»');
  String keySetFor(String profile) => t('Key set for "$profile"', 'تم تعيين المفتاح للاتصال «$profile»');
  String get openSshFolder => t('Open .ssh folder', 'فتح مجلد ‎.ssh');
  String get browse => t('Browse…', 'استعراض…');
  String get chooseKeyTitle => t('Choose private key', 'اختر المفتاح الخاص');

  // ---- This PC: SSH server ---------------------------------------------------
  String get thisPcServerTitle => t('SSH server on this PC', 'خادم SSH على هذا الجهاز');
  String get thisPcServerSub => t(
    'Lets other PCs connect to this one (this PC as PC A)',
    'يسمح للأجهزة الأخرى بالاتصال بهذا الجهاز (هذا الجهاز بدور الجهاز A)',
  );
  String get serverNotInstalled => t('OpenSSH Server not installed', 'خادم OpenSSH غير مثبّت');
  String get serverRunning => t('SSH server running', 'خادم SSH يعمل');
  String get serverStopped => t('Installed, not running', 'مثبّت ولا يعمل');
  String get serverStateUnknown => t('SSH server state unknown', 'حالة خادم SSH غير معروفة');
  String serverListening(String banner) => t('Answers locally: ${v(banner)}', 'يستجيب محلياً: ${v(banner)}');
  String serverStartup(String type) => t('Startup: $type', 'بدء التشغيل: $type');
  String get serverPorts => t('Port', 'المنفذ');
  String get authPubkeyLogin => t('Public key login', 'الدخول بالمفتاح العام');
  String get authPasswordLogin => t('Password login', 'الدخول بكلمة المرور');
  String get tcpForwardingLabel => t('TCP forwarding (needed for tunnels)', 'توجيه TCP (مطلوب للأنفاق)');
  String get enabled => t('enabled', 'مفعّل');
  String get disabled => t('disabled', 'معطّل');
  String configFileAt(String path) => t('Config: ${v(path)}', 'ملف الإعدادات: ${v(path)}');
  String get configDefaults => t(
    'sshd_config is created on the first start — showing OpenSSH defaults',
    'يُنشأ sshd_config عند أول تشغيل — يتم عرض الإعدادات الافتراضية',
  );
  String configUnreadable(String e) => t('Could not read sshd_config: $e', 'تعذّرت قراءة sshd_config: $e');
  String authorizedKeysAt(String path, String count) =>
      t('Authorized keys: $count in ${v(path)}', 'المفاتيح المصرّح بها: $count في ${v(path)}');
  String get adminKeysNote => t(
    'Your account is an administrator, so sshd reads keys from administrators_authorized_keys. '
        'Adding keys there needs the app to run as administrator.',
    'حسابك مسؤول، لذلك يقرأ sshd المفاتيح من administrators_authorized_keys. '
        'إضافة مفاتيح هناك تتطلب تشغيل التطبيق كمسؤول.',
  );
  String get serverInstallHintWindows => t(
    'Install it from Settings → System → Optional features → "OpenSSH Server", or run in an administrator PowerShell:',
    'ثبّته من الإعدادات ← النظام ← الميزات الاختيارية ← «OpenSSH Server»، أو شغّل في PowerShell كمسؤول:',
  );
  String get serverInstallHintLinux => t('Install it with your package manager:', 'ثبّته عبر مدير الحزم:');
  String get serverStartHint => t('Start it (and start it with the PC):', 'شغّله (واجعله يبدأ مع تشغيل الجهاز):');
  String get serverControlTitle => t('Server control', 'التحكم في الخادم');
  String get startServer => t('Start server', 'تشغيل الخادم');
  String get stopServer => t('Stop server', 'إيقاف الخادم');
  String get serverStarted => t('SSH server started', 'تم تشغيل خادم SSH');
  String get serverStoppedDone => t('SSH server stopped', 'تم إيقاف خادم SSH');
  String get loginSettingsSaved => t('Login settings saved and applied', 'تم حفظ إعدادات الدخول وتطبيقها');
  String get serverPolkitHint =>
      t('Changes ask for your password (polkit).', 'تطلب التغييرات كلمة المرور (${v('polkit')}).');
  String get serverNeedsAdminWindows => t(
    'Starting, stopping or changing the SSH server needs the app to run as administrator.',
    'تشغيل خادم SSH أو إيقافه أو تغيير إعداداته يتطلب تشغيل التطبيق كمسؤول.',
  );
  String get serverControlUnavailable => t(
    'Cannot control the SSH server here: systemd or polkit (pkexec) was not found. Start the app as root, or use the commands below.',
    'لا يمكن التحكم في خادم SSH هنا: لم يتم العثور على ${v('systemd')} أو ${v('polkit (pkexec)')}. شغّل التطبيق بصلاحيات root، أو استخدم الأوامر أدناه.',
  );
  String get serverNoServiceUnit => t(
    'No SSH server service (ssh / sshd) was found on this PC.',
    'لم يتم العثور على خدمة خادم SSH (${v('ssh / sshd')}) على هذا الجهاز.',
  );
  String get serverLockoutRefused => t(
    'Password and public key login cannot both be turned off — nobody could log in.',
    'لا يمكن تعطيل الدخول بكلمة المرور والمفتاح العام معاً — لن يتمكن أحد من الدخول.',
  );
  String get serverConfigRejected => t(
    'sshd rejected the new configuration, so nothing was changed.',
    'رفض ${v('sshd')} الإعدادات الجديدة، لذلك لم يتم تغيير أي شيء.',
  );
  String get confirmStopServerTitle => t('Stop the SSH server?', 'إيقاف خادم SSH؟');
  String get confirmStopServerBody => t(
    'Other PCs will not be able to connect to this PC over SSH, and their tunnels to it will drop.',
    'لن تتمكن الأجهزة الأخرى من الاتصال بهذا الجهاز عبر SSH، وستنقطع أنفاقها إليه.',
  );
  String get confirmDisablePasswordTitle => t('Turn off password login?', 'تعطيل الدخول بكلمة المرور؟');
  String get confirmDisablePasswordBody => t(
    'Only public key login will work. Make sure the client PCs have a key in authorized_keys first.',
    'سيعمل الدخول بالمفتاح العام فقط. تأكد أولاً من وجود مفتاح للأجهزة العميلة في ${v('authorized_keys')}.',
  );
  String get confirmDisablePasswordNoKeys => t(
    'Warning: authorized_keys has no keys for your account — you would not be able to log in to this PC over SSH.',
    'تحذير: لا يحتوي ${v('authorized_keys')} على أي مفتاح لحسابك — لن تتمكن من الدخول إلى هذا الجهاز عبر SSH.',
  );
  String get confirmDisablePubkeyTitle => t('Turn off public key login?', 'تعطيل الدخول بالمفتاح العام؟');
  String get confirmDisablePubkeyBody => t(
    'Only password login will work. Keys in authorized_keys will be ignored.',
    'سيعمل الدخول بكلمة المرور فقط. سيتم تجاهل المفاتيح في ${v('authorized_keys')}.',
  );
  String get loginSettingsNote => t(
    'Changes are written at the top of sshd_config (a backup is kept as sshd_config.etolv.bak), checked with sshd -t, then the server is reloaded.',
    'تُكتب التغييرات في بداية ${v('sshd_config')} (مع نسخة احتياطية ${v('sshd_config.etolv.bak')})، ويتم فحصها بـ ${v('sshd -t')}، ثم يُعاد تحميل الخادم.',
  );
  String get serverUsersTitle => t('Who can log in', 'من يمكنه الدخول');
  String get serverLoginUser => t('Log in as (this account)', 'الدخول باسم (هذا الحساب)');
  String get serverConnectCommand => t('Connect from PC B', 'الاتصال من الجهاز B');
  String get serverRootLogin => t('Root login (PermitRootLogin)', 'دخول root (${v('PermitRootLogin')})');
  String get serverAllowUsers => t('Allowed users', 'المستخدمون المسموح لهم');
  String get serverAllowGroups => t('Allowed groups', 'المجموعات المسموح لها');
  String get serverDenyUsers => t('Denied users', 'المستخدمون الممنوعون');
  String get serverDenyGroups => t('Denied groups', 'المجموعات الممنوعة');
  String get serverAnyUser => t('Any account on this PC', 'أي حساب على هذا الجهاز');
  String serverUserBlocked(String user) => t(
    'sshd_config does not allow ${v(user)} to log in (AllowUsers / DenyUsers).',
    'لا يسمح ${v('sshd_config')} للمستخدم ${v(user)} بالدخول (${v('AllowUsers / DenyUsers')}).',
  );
  String get serverUserDependsOnGroup => t(
    'Login is limited by group (AllowGroups / DenyGroups) — make sure this account is in an allowed group.',
    'الدخول مقيّد بالمجموعات (${v('AllowGroups / DenyGroups')}) — تأكد أن هذا الحساب ضمن مجموعة مسموح لها.',
  );
  String get serverUseOtherAccounts => t(
    'Other local accounts can log in too, with their own password or their own authorized_keys.',
    'يمكن للحسابات المحلية الأخرى الدخول أيضاً، بكلمة مرورها أو بملف ${v('authorized_keys')} الخاص بها.',
  );

  // ---- Pasted private key ----------------------------------------------------
  String get pasteKey => t('Paste…', 'لصق…');
  String get pasteKeyTitle => t('Paste private key', 'لصق المفتاح الخاص');
  String get pasteKeyHint => t(
    'Paste the whole private key, including the BEGIN and END lines. It is saved in your .ssh folder, readable only by you.',
    'الصق المفتاح الخاص كاملاً، بما في ذلك سطري ${v('BEGIN')} و${v('END')}. يُحفظ في مجلد ${v('.ssh')} ولا يقرؤه أحد غيرك.',
  );
  String get pasteFromClipboard => t('Paste from clipboard', 'لصق من الحافظة');
  String get pastedKeyFileName => t('File name', 'اسم الملف');
  String pastedKeySavedAs(String path) => t('Saved as ${v(path)}', 'سيُحفظ باسم ${v(path)}');
  String get saveAndUseKey => t('Save and use', 'حفظ واستخدام');
  String pastedKeySaved(String path) => t('Key saved to ${v(path)}', 'تم حفظ المفتاح في ${v(path)}');
  String get pastedKeyInvalid => t(
    'This is not a private key. Copy the whole file, from -----BEGIN … PRIVATE KEY----- to -----END … PRIVATE KEY-----.',
    'هذا ليس مفتاحاً خاصاً. انسخ الملف كاملاً، من ${v('-----BEGIN … PRIVATE KEY-----')} إلى ${v('-----END … PRIVATE KEY-----')}.',
  );
  String get pastedKeyIsPublic => t(
    'This is a public key (ssh-…). The connection needs the private key; the public key goes into authorized_keys on PC A.',
    'هذا مفتاح عام (${v('ssh-…')}). يحتاج الاتصال إلى المفتاح الخاص؛ أما المفتاح العام فيوضع في ${v('authorized_keys')} على الجهاز A.',
  );
  String get pastedKeyPutty => t(
    'This is a PuTTY key (.ppk). Convert it in PuTTYgen: Conversions → Export OpenSSH key, then paste that.',
    'هذا مفتاح PuTTY (${v('.ppk')}). حوّله في PuTTYgen: ${v('Conversions → Export OpenSSH key')} ثم الصقه.',
  );
  String get actSavePastedKey => t('Saving the private key', 'حفظ المفتاح الخاص');
  String get turnOff => t('Turn off', 'تعطيل');
  String get stop => t('Stop', 'إيقاف');
  String get actStartSshServer => t('Starting the SSH server', 'تشغيل خادم SSH');
  String get actStopSshServer => t('Stopping the SSH server', 'إيقاف خادم SSH');
  String get actInstallSshClient => t('Installing the OpenSSH client', 'تثبيت عميل OpenSSH');
  String get actInstallSshServer => t('Installing the OpenSSH Server', 'تثبيت خادم OpenSSH');
  String get actChangeSshLogin => t('Changing SSH login settings', 'تغيير إعدادات الدخول إلى SSH');
  String get copy => t('Copy', 'نسخ');
  String get copiedToClipboard => t('Copied to clipboard', 'تم النسخ');

  // ---- Key pair / password generation ----------------------------------------
  String get generateKeyPair => t('Generate key pair…', 'إنشاء زوج مفاتيح…');
  String get generatePassword => t('Generate strong password…', 'إنشاء كلمة مرور قوية…');
  String get keyType => t('Key type', 'نوع المفتاح');
  String get keyComment => t('Key name (comment)', 'اسم المفتاح (تعليق)');
  String get keyPassphraseOptional => t('Passphrase (optional, recommended)', 'عبارة المرور (اختيارية، ويُنصح بها)');
  String get generateStrong => t('Generate strong', 'إنشاء قوية');
  String get generate => t('Generate', 'إنشاء');
  String get regenerate => t('New', 'جديدة');
  String get authorizeOnThisPc => t(
    'Allow this key to log in to this PC (add to authorized_keys)',
    'السماح لهذا المفتاح بالدخول إلى هذا الجهاز (إضافته إلى authorized_keys)',
  );
  String get keyPairGenerated => t('Key pair generated', 'تم إنشاء زوج المفاتيح');
  String get fingerprint => t('Fingerprint', 'البصمة');
  String get publicKeyLabel => t('Public key', 'المفتاح العام');
  String get exportPrivateKey => t('Export private key…', 'تصدير المفتاح الخاص…');
  String get exportPublicKey => t('Export public key…', 'تصدير المفتاح العام…');
  String exportedTo(String path) => t('Saved to ${v(path)}', 'تم الحفظ في ${v(path)}');
  String keyAuthorized(String path) => t('Key added to ${v(path)}', 'تمت إضافة المفتاح إلى ${v(path)}');
  String get keyAlreadyAuthorized =>
      t('This key is already in authorized_keys', 'هذا المفتاح موجود بالفعل في authorized_keys');
  String get keyNotKeptWarning => t(
    'The app does not keep this private key. Export it now, copy it to the client PC (PC B) and keep it secret.',
    'لا يحتفظ التطبيق بهذا المفتاح الخاص. صدّره الآن وانسخه إلى الجهاز العميل (الجهاز B) واحتفظ به بشكل سري.',
  );
  String get useForSelectedConnection =>
      t('Export and use for the selected connection', 'تصدير واستخدامه للاتصال المحدد');
  String get done => t('Done', 'تم');
  String get strongPassword => t('Strong password', 'كلمة مرور قوية');
  String passwordLength(int n) => t('Length: ${v(n)}', 'الطول: ${v(n)}');
  String get includeSymbols => t('Include symbols', 'تضمين رموز');
  String get passwordUseHint => t(
    'Use it as a key passphrase, or as the account password for SSH password logins.',
    'استخدمها كعبارة مرور للمفتاح، أو ككلمة مرور الحساب لتسجيل الدخول عبر SSH بكلمة المرور.',
  );
  String get keyGenFailed => t('Could not generate the key pair', 'تعذّر إنشاء زوج المفاتيح');
  String get keygenMissing =>
      t('ssh-keygen not found — install the OpenSSH client.', 'لم يتم العثور على ssh-keygen — ثبّت عميل OpenSSH.');
  String get keygenRequiredHint => t(
    'ssh-keygen must exist to generate a key pair — install the OpenSSH client (section 1).',
    'يجب توفر ssh-keygen لإنشاء زوج مفاتيح — ثبّت عميل OpenSSH (القسم 1).',
  );
  String get copyPrivateKey => t('Copy private key', 'نسخ المفتاح الخاص');
  String get privateKeyCopied => t(
    'Private key copied — paste it on the client PC with "Paste…". The clipboard is cleared in 2 minutes.',
    'تم نسخ المفتاح الخاص — الصقه على الجهاز العميل عبر «لصق…». سيتم مسح الحافظة خلال دقيقتين.',
  );
  String get privateKeyCopiedDone => t('Private key copied to the clipboard', 'تم نسخ المفتاح الخاص إلى الحافظة');
  String get actAuthorizeKey => t('Adding the key to authorized_keys', 'إضافة المفتاح إلى authorized_keys');
}
