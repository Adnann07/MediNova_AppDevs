import 'package:flutter/material.dart';

import 'api_client.dart';
import 'coswara_screen.dart';
import 'cpr_coach_screen.dart';
import 'feature_screens.dart';
import 'genecg_screen.dart';
import 'wound_screen.dart';

void main() {
  runApp(const MediNovaApp());
}

class MediNovaApp extends StatefulWidget {
  const MediNovaApp({super.key});

  @override
  State<MediNovaApp> createState() => _MediNovaAppState();
}

class _MediNovaAppState extends State<MediNovaApp> {
  final _api = MediNovaApi();
  Map<String, dynamic>? _session;
  String? _connectionError;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _loadSession();
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _loadSession() async {
    setState(() {
      _checking = true;
      _connectionError = null;
    });
    try {
      final session = await _api.get('subscription/session');
      if (!mounted) return;
      setState(() {
        _session = session;
        _checking = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _connectionError = error.toString();
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MediNova',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff087f78),
          surface: const Color(0xfff8faf9),
        ),
        scaffoldBackgroundColor: const Color(0xfff8faf9),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xfff8faf9),
          surfaceTintColor: Colors.transparent,
          titleTextStyle: TextStyle(
            color: Color(0xff173b3a),
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          filled: true,
          fillColor: Colors.white,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xffe6ece9)),
          ),
        ),
      ),
      home: _checking
          ? const _StatusPage(
              icon: Icons.health_and_safety_outlined,
              title: 'Connecting to MediNova',
              message: 'Checking your subscription…',
              loading: true,
            )
          : _connectionError != null
          ? _StatusPage(
              icon: Icons.cloud_off_outlined,
              title: 'Could not connect',
              message: _connectionError!,
              onRetry: _loadSession,
            )
          : _session?['authenticated'] == true
          ? _AppShell(api: _api, session: _session!, onSignOut: _loadSession)
          : SubscriptionAccessScreen(
              api: _api,
              onAuthenticated: (session) {
                setState(() => _session = session);
              },
            ),
    );
  }
}

class _StatusPage extends StatelessWidget {
  const _StatusPage({
    required this.icon,
    required this.title,
    required this.message,
    this.loading = false,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String message;
  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 52, color: const Color(0xff087f78)),
                const SizedBox(height: 18),
                Text(title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                if (loading) ...[
                  const SizedBox(height: 22),
                  const CircularProgressIndicator(),
                ],
                if (onRetry != null) ...[
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try again'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum BillingPlan {
  daily(
    apiValue: 'daily',
    priceTitle: 'Tk 5 / day',
    subtitle: 'Daily subscription via Banglalink Subscription API',
    consentText:
        'I agree to Tk 5 per day plus VAT. Confirming activates a recurring daily Banglalink subscription.',
    actionLabel: 'Subscribe (Tk 5/day)',
  ),
  monthly(
    apiValue: 'monthly',
    priceTitle: 'Tk 50 / 1 month',
    subtitle: 'One-time 30-day purchase via Banglalink CaaS',
    consentText:
        'I agree to a one-time charge of Tk 50 plus VAT for 1 month access via Banglalink CaaS OTP.',
    actionLabel: 'Send OTP (Tk 50)',
  );

  const BillingPlan({
    required this.apiValue,
    required this.priceTitle,
    required this.subtitle,
    required this.consentText,
    required this.actionLabel,
  });

  final String apiValue;
  final String priceTitle;
  final String subtitle;
  final String consentText;
  final String actionLabel;

  static BillingPlan fromApi(Object? value) {
    final normalized = value?.toString().trim().toLowerCase();
    return normalized == 'daily' ? BillingPlan.daily : BillingPlan.monthly;
  }
}

class SubscriptionAccessScreen extends StatefulWidget {
  const SubscriptionAccessScreen({
    required this.api,
    required this.onAuthenticated,
    super.key,
  });

  final MediNovaApi api;
  final ValueChanged<Map<String, dynamic>> onAuthenticated;

  @override
  State<SubscriptionAccessScreen> createState() =>
      _SubscriptionAccessScreenState();
}

class _SubscriptionAccessScreenState extends State<SubscriptionAccessScreen> {
  static const String _bypassCode = '6767';

  final _phone = TextEditingController();
  final _otp = TextEditingController();
  BillingPlan _selectedPlan = BillingPlan.daily;
  bool _acceptedPrice = false;
  bool _busy = false;
  String? _challengeId;
  bool _awaitingSubscriptionConfirm = false;
  String? _error;
  String? _notice;

  bool get _isBypassCode => _phone.text.trim() == _bypassCode;

  @override
  void dispose() {
    _phone.dispose();
    _otp.dispose();
    super.dispose();
  }

  Future<void> _requestOtp() async {
    final phone = _phone.text.trim();
    if (!_isBypassCode && !_acceptedPrice) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = await widget.api.post('subscription/otp/request', {
        'phone': phone,
        'plan': _selectedPlan.apiValue,
      });
      if (result['authenticated'] == true) {
        widget.onAuthenticated({
          'authenticated': true,
          'plan': result['plan'] ?? _selectedPlan.apiValue,
          'phoneSuffix': result['phoneSuffix'] ?? _bypassCode,
        });
        return;
      }
      final flow = result['flow'] as String?;
      setState(() {
        _challengeId = result['challengeId'] as String?;
        _awaitingSubscriptionConfirm =
            flow == 'subscription_confirm' ||
            result['pendingConfirmation'] == true;
        _notice =
            result['statusDetail'] as String? ??
            (_awaitingSubscriptionConfirm
                ? 'Confirm the subscription request on your Banglalink phone, then check status.'
                : 'Enter the OTP sent to your phone.');
      });
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkSubscriptionStatus() async {
    final phone = _phone.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('subscription/status', {
        if (_challengeId != null) 'challengeId': _challengeId,
        if (phone.isNotEmpty) 'phone': phone,
      });
      if (result['authenticated'] == true) {
        widget.onAuthenticated({
          'authenticated': true,
          'plan': result['plan'] ?? BillingPlan.daily.apiValue,
          'phoneSuffix': result['phoneSuffix'],
        });
        return;
      }
      setState(() {
        _notice =
            result['statusDetail'] as String? ??
            'Subscription status: ${result['subscriptionStatus'] ?? 'PENDING'}.';
      });
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    final challengeId = _challengeId;
    if (challengeId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('subscription/otp/verify', {
        'challengeId': challengeId,
        'otp': _otp.text.trim(),
      });
      widget.onAuthenticated({
        'authenticated': true,
        'plan': result['plan'] ?? _selectedPlan.apiValue,
        'phoneSuffix': result['phoneSuffix'],
      });
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _resetFlow() {
    setState(() {
      _challengeId = null;
      _awaitingSubscriptionConfirm = false;
      _otp.clear();
      _notice = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final verifyingOtp = _challengeId != null && !_awaitingSubscriptionConfirm;
    final confirmingSub = _awaitingSubscriptionConfirm;
    final inFollowUpStep = verifyingOtp || confirmingSub;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _Brand(),
                      const SizedBox(height: 24),
                      Text(
                        verifyingOtp
                            ? 'Verify CaaS OTP'
                            : confirmingSub
                            ? 'Confirm subscription'
                            : 'Unlock MediNova',
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              color: const Color(0xff173b3a),
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        verifyingOtp
                            ? 'Enter the 1-month CaaS verification code sent to ${_phone.text.trim()}.'
                            : confirmingSub
                            ? 'Complete the Banglalink daily subscription confirmation sent to ${_phone.text.trim()}, then tap Check status.'
                            : 'Choose your Banglalink plan and sign in with your mobile number to access MediNova.',
                      ),
                      const SizedBox(height: 18),
                      if (!inFollowUpStep)
                        _PlanSelector(
                          selected: _selectedPlan,
                          enabled: !_busy,
                          onChanged: (plan) =>
                              setState(() => _selectedPlan = plan),
                        )
                      else
                        _PriceCard(plan: _selectedPlan),
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        _MessageCard(message: _error!, isError: true),
                      ],
                      if (_notice != null) ...[
                        const SizedBox(height: 16),
                        _MessageCard(message: _notice!),
                      ],
                      const SizedBox(height: 18),
                      if (verifyingOtp)
                        TextField(
                          controller: _otp,
                          onChanged: (_) => setState(() {}),
                          keyboardType: TextInputType.number,
                          maxLength: 8,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          decoration: const InputDecoration(
                            labelText: 'Verification code',
                            hintText: 'Enter OTP',
                            counterText: '',
                          ),
                        )
                      else if (!confirmingSub) ...[
                        TextField(
                          controller: _phone,
                          onChanged: (_) => setState(() {}),
                          keyboardType: TextInputType.phone,
                          autofillHints: const [AutofillHints.telephoneNumber],
                          decoration: const InputDecoration(
                            labelText: 'Banglalink mobile number',
                            hintText: '019XXXXXXXX',
                          ),
                        ),
                        const SizedBox(height: 12),
                        CheckboxListTile(
                          value: _acceptedPrice,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: _busy
                              ? null
                              : (value) => setState(
                                  () => _acceptedPrice = value ?? false,
                                ),
                          title: Text(_selectedPlan.consentText),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (confirmingSub)
                        FilledButton.icon(
                          onPressed: _busy ? null : _checkSubscriptionStatus,
                          icon: const Icon(Icons.verified_user_outlined),
                          label: Text(
                            _busy ? 'Checking…' : 'Check subscription status',
                          ),
                        )
                      else
                        FilledButton(
                          onPressed:
                              _busy ||
                                  (verifyingOtp
                                      ? _otp.text.trim().length < 4
                                      : !_isBypassCode &&
                                            (!_acceptedPrice ||
                                                _phone.text.trim().isEmpty))
                              ? null
                              : verifyingOtp
                              ? _verifyOtp
                              : _requestOtp,
                          child: Text(
                            _busy
                                ? 'Please wait…'
                                : verifyingOtp
                                ? 'Verify & unlock (Tk 50)'
                                : _isBypassCode
                                ? 'Continue'
                                : _selectedPlan.actionLabel,
                          ),
                        ),
                      if (inFollowUpStep)
                        TextButton(
                          onPressed: _busy ? null : _resetFlow,
                          child: const Text('Use a different number or plan'),
                        ),
                      const SizedBox(height: 14),
                      const Text(
                        'Your number uses Banglalink AppLink Subscription (Tk 5/day) or CaaS (Tk 50/month). AppLink credentials remain on the MediNova server.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xff526764),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppShell extends StatefulWidget {
  const _AppShell({
    required this.api,
    required this.session,
    required this.onSignOut,
  });

  final MediNovaApi api;
  final Map<String, dynamic> session;
  final VoidCallback onSignOut;

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  int _index = 0;
  String? _caseRequestId;

  static const _destinations = [
    NavigationDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home),
      label: 'Home',
    ),
    NavigationDestination(
      icon: Icon(Icons.medical_services_outlined),
      selectedIcon: Icon(Icons.medical_services),
      label: 'Practice',
    ),
    NavigationDestination(
      icon: Icon(Icons.groups_outlined),
      selectedIcon: Icon(Icons.groups),
      label: 'Discuss',
    ),
    NavigationDestination(
      icon: Icon(Icons.graphic_eq_outlined),
      selectedIcon: Icon(Icons.graphic_eq),
      label: 'Coughs',
    ),
    NavigationDestination(
      icon: Icon(Icons.biotech_outlined),
      selectedIcon: Icon(Icons.biotech),
      label: 'Labs',
    ),
  ];

  void _openTab(int index) => setState(() => _index = index);

  Widget _page() {
    switch (_index) {
      case 1:
        return PracticeScreen(api: widget.api, requestedCaseId: _caseRequestId);
      case 2:
        return DiscussionScreen(api: widget.api);
      case 3:
        return const CoswaraScreen();
      case 4:
        return ReportAssessmentScreen(api: widget.api);
      case 5:
        return MaterialCaseScreen(
          api: widget.api,
          onPractice: (caseId) => setState(() {
            _caseRequestId = caseId;
            _index = 1;
          }),
        );
      case 6:
        return ImageAssessmentScreen(api: widget.api);
      case 7:
        return const GenEcgScreen();
      case 8:
        return const WoundAssessmentBrowserScreen();
      case 9:
        return const CprCoachScreen();
      default:
        return _HomeScreen(
          api: widget.api,
          session: widget.session,
          onOpenFeature: _openTab,
          onOpenAccount: _showAccount,
        );
    }
  }

  Future<void> _showAccount() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => AccountSheet(
        api: widget.api,
        session: widget.session,
        onSignedOut: widget.onSignOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => _openTab(0),
          child: const _Brand(compact: true),
        ),
        actions: [
          if (_index != 0)
            IconButton(
              onPressed: () => _openTab(0),
              tooltip: 'Back to Home',
              icon: const Icon(Icons.home_outlined),
            ),
          IconButton(
            onPressed: _showAccount,
            tooltip: 'Subscription account',
            icon: const Icon(Icons.account_circle_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const _EducationBanner(),
            Expanded(child: _page()),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index < _destinations.length ? _index : 0,
        destinations: _destinations,
        onDestinationSelected: _openTab,
      ),
    );
  }
}

class _HomeFeatureItem {
  const _HomeFeatureItem({
    required this.tabIndex,
    required this.kicker,
    required this.title,
    required this.description,
    required this.icon,
    required this.accent,
  });

  final int tabIndex;
  final String kicker;
  final String title;
  final String description;
  final IconData icon;
  final Color accent;
}

class _HomeScreen extends StatefulWidget {
  const _HomeScreen({
    required this.api,
    required this.session,
    required this.onOpenFeature,
    required this.onOpenAccount,
  });

  final MediNovaApi api;
  final Map<String, dynamic> session;
  final ValueChanged<int> onOpenFeature;
  final VoidCallback onOpenAccount;

  @override
  State<_HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<_HomeScreen> {
  static const _features = [
    _HomeFeatureItem(
      tabIndex: 1,
      kicker: 'Simulated patient',
      title: 'Clinical Interview Practice',
      description:
          'Interview AI patients by text or voice, order simulated labs and medicines, and receive evidence-cited debriefs.',
      icon: Icons.medical_services_outlined,
      accent: Color(0xff087f78),
    ),
    _HomeFeatureItem(
      tabIndex: 2,
      kicker: 'Roundtable & literature',
      title: 'AI Doctor Discussion & PubMed',
      description:
          'Upload de-identified PDFs, ask questions to three AI doctors, and look up related PubMed & OpenAlex papers.',
      icon: Icons.groups_outlined,
      accent: Color(0xff2a6f97),
    ),
    _HomeFeatureItem(
      tabIndex: 3,
      kicker: 'Respiratory auscultation',
      title: 'Coswara Cough Audio Lab',
      description:
          'Play real Coswara cough & breathing recordings with reported symptoms and COVID status metadata.',
      icon: Icons.graphic_eq_outlined,
      accent: Color(0xff0b5d7a),
    ),
    _HomeFeatureItem(
      tabIndex: 5,
      kicker: 'Study material to case',
      title: 'PDF Case Builder',
      description:
          'Extract text or OCR scanned PDFs on-device and generate custom fictional patient cases with simulated tests.',
      icon: Icons.picture_as_pdf_outlined,
      accent: Color(0xff6b4e9b),
    ),
    _HomeFeatureItem(
      tabIndex: 6,
      kicker: 'Open-i radiology & photos',
      title: 'Medical Image Interpretation',
      description:
          'Search Open-i clinical images and submit your written interpretation for structured AI educational feedback.',
      icon: Icons.image_search_outlined,
      accent: Color(0xffb5651d),
    ),
    _HomeFeatureItem(
      tabIndex: 4,
      kicker: 'HL7 FHIR laboratory',
      title: 'Lab Report Practice',
      description:
          'Inspect HL7 FHIR CBC observations against reference ranges and check your laboratory reasoning.',
      icon: Icons.biotech_outlined,
      accent: Color(0xff1b6b4f),
    ),
    _HomeFeatureItem(
      tabIndex: 7,
      kicker: '12-lead ECG atlas',
      title: 'GenECG Recordings',
      description:
          'Browse and zoom 12-lead ECG images from edcci/GenECG with original dataset labels and PTB-XL IDs.',
      icon: Icons.monitor_heart_outlined,
      accent: Color(0xffa63446),
    ),
    _HomeFeatureItem(
      tabIndex: 8,
      kicker: 'NIH Open-i · wounds',
      title: 'Wound Assessment Training',
      description:
          'Explore surgical, diabetic, pressure, burn, chronic, and infected wounds directly from NIH Open-i and test your assessment.',
      icon: Icons.healing_outlined,
      accent: Color(0xff8c4a27),
    ),
    _HomeFeatureItem(
      tabIndex: 9,
      kicker: 'MediaPipe · বাংলা ভয়েস',
      title: 'Bangla CPR Camera Coach',
      description:
          'On-device pose & hand camera coaching with real-time Bangla audio cues and 2025 adult CPR targets.',
      icon: Icons.favorite_outline_rounded,
      accent: Color(0xffb42318),
    ),
  ];

  Map<String, dynamic>? _health;
  String? _healthError;
  bool _checkingHealth = true;

  @override
  void initState() {
    super.initState();
    _checkHealth();
  }

  Future<void> _checkHealth() async {
    setState(() {
      _checkingHealth = true;
      _healthError = null;
    });
    try {
      final result = await widget.api.get('health');
      if (!mounted) return;
      setState(() {
        _health = result;
        _checkingHealth = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _healthError = error.toString();
        _checkingHealth = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final phoneSuffix = widget.session['phoneSuffix']?.toString() ?? '••••';
    final providers = _health?['providers'] as Map<String, dynamic>?;
    final groqReady = providers?['groq'] == true;
    final applinkReady = providers?['applink'] == true;
    final healthy = _health?['status'] == 'ok';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'MEDINOVA WORKSPACE',
                style: TextStyle(
                  color: Color(0xff087f78),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Choose a learning tool.',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: const Color(0xff173b3a),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Signed in with access ending in $phoneSuffix. Select any module below to begin.',
              ),
              const SizedBox(height: 16),
              Card(
                margin: const EdgeInsets.only(bottom: 14),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(
                        _checkingHealth
                            ? Icons.sync
                            : healthy
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        color: _checkingHealth
                            ? const Color(0xff526764)
                            : healthy
                            ? const Color(0xff176c52)
                            : const Color(0xff9f3434),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _checkingHealth
                                  ? 'Checking API status…'
                                  : _healthError != null
                                  ? 'API status unavailable'
                                  : 'API connected',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: Color(0xff173b3a),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _healthError ??
                                  (_checkingHealth
                                      ? 'Contacting MediNova backend'
                                      : 'AI: ${groqReady ? 'Ready' : 'Off'} · AppLink: ${applinkReady ? 'Ready' : 'Off'} · PubMed, Open-i, Coswara & GenECG'),
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xff526764),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _checkingHealth ? null : _checkHealth,
                        tooltip: 'Refresh API status',
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                ),
              ),
              ..._features.map(
                (item) => Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => widget.onOpenFeature(item.tabIndex),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: item.accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(item.icon, color: item.accent),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.kicker.toUpperCase(),
                                  style: TextStyle(
                                    color: item.accent,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.9,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  item.title,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        color: const Color(0xff173b3a),
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.description,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xff425754),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Padding(
                            padding: EdgeInsets.only(top: 10),
                            child: Icon(
                              Icons.arrow_forward_ios,
                              size: 16,
                              color: Color(0xff526764),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Card(
                margin: const EdgeInsets.only(top: 2),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(
                    Icons.account_circle_outlined,
                    color: Color(0xff087f78),
                  ),
                  title: const Text(
                    'Subscription & session settings',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xff173b3a),
                    ),
                  ),
                  subtitle: Text('Active suffix: $phoneSuffix · tap to sign out'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: widget.onOpenAccount,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class AccountSheet extends StatefulWidget {
  const AccountSheet({
    required this.api,
    required this.session,
    required this.onSignedOut,
    super.key,
  });

  final MediNovaApi api;
  final Map<String, dynamic> session;
  final VoidCallback onSignedOut;

  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  bool _busy = false;
  String? _error;
  String? _notice;

  Future<void> _signOut() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.post('subscription/logout', {});
      if (!mounted) return;
      Navigator.pop(context);
      widget.onSignedOut();
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unsubscribe() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unsubscribe from MediNova?'),
        content: const Text(
          'This sends an unsubscribe request to AppLink and may stop your access.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep subscription'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = await widget.api.post('subscription/unsubscribe', {});
      await widget.api.clearSession();
      if (!mounted) return;
      setState(
        () => _notice =
            result['statusDetail'] as String? ?? 'Unsubscribe request sent.',
      );
      widget.onSignedOut();
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Subscription settings',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              'Signed in with the phone number ending in ${widget.session['phoneSuffix'] ?? '••••'}.',
            ),
            const SizedBox(height: 16),
            _PriceCard(plan: BillingPlan.fromApi(widget.session['plan'])),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _MessageCard(message: _error!, isError: true),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 12),
              _MessageCard(message: _notice!),
            ],
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _busy ? null : _signOut,
              child: const Text('Sign out'),
            ),
            TextButton(
              onPressed: _busy ? null : _unsubscribe,
              child: Text(_busy ? 'Please wait…' : 'Unsubscribe'),
            ),
            const Text(
              'AppLink confirms subscription status during OTP verification. Manage billing with your mobile operator if your status changes outside MediNova.',
              style: TextStyle(fontSize: 12, color: Color(0xff526764)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Container(
          width: compact ? 34 : 40,
          height: compact ? 34 : 40,
          decoration: BoxDecoration(
            color: const Color(0xff087f78),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.add, color: Colors.white, size: 28),
        ),
        const SizedBox(width: 10),
        const Text(
          'MediNova',
          style: TextStyle(
            color: Color(0xff173b3a),
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _PlanSelector extends StatelessWidget {
  const _PlanSelector({
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final BillingPlan selected;
  final bool enabled;
  final ValueChanged<BillingPlan> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final plan in BillingPlan.values) ...[
          InkWell(
            onTap: enabled ? () => onChanged(plan) : null,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: selected == plan
                    ? const Color(0xffe6f4f0)
                    : const Color(0xfff6f9f8),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected == plan
                      ? const Color(0xff087f78)
                      : const Color(0xffd7e3df),
                  width: selected == plan ? 1.8 : 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    selected == plan
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: selected == plan
                        ? const Color(0xff087f78)
                        : const Color(0xff6b807d),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          plan.priceTitle,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xff12645e),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          plan.subtitle,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xff425754),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (plan == BillingPlan.daily) const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _PriceCard extends StatelessWidget {
  const _PriceCard({this.plan = BillingPlan.daily});

  final BillingPlan plan;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xffeef7f4),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            plan.priceTitle,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: Color(0xff12645e),
            ),
          ),
          const SizedBox(height: 4),
          Text('${plan.subtitle}. Plus VAT via Banglalink.'),
        ],
      ),
    );
  }
}

class _EducationBanner extends StatelessWidget {
  const _EducationBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xffeaf4f1),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: const Row(
        children: [
          Icon(Icons.school_outlined, size: 17, color: Color(0xff087f78)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'EDUCATION MODE · Not for diagnosis or treatment',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xff315b56),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? const Color(0xff9f3434) : const Color(0xff176c52);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError ? const Color(0xffffefed) : const Color(0xffeaf7ef),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(message, style: TextStyle(color: color)),
    );
  }
}
