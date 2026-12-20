import 'dart:async';
import 'package:amplify_flutter/amplify_flutter.dart' show AuthSignInStep;
import '../../app/night.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/preferences.dart';
import 'session.dart';
import 'sign_up.dart';

bool validSignInEmail(String input) {
  final email = input.trim();
  final parts = email.split('@');
  if (email.length > 254 || parts.length != 2) return false;
  final local = parts.first;
  if (local.isEmpty ||
      local.length > 64 ||
      local.startsWith('.') ||
      local.endsWith('.') ||
      local.contains('..') ||
      RegExp(r'\s').hasMatch(local)) {
    return false;
  }
  final labels = parts.last.split('.');
  final label = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$');
  return labels.length >= 2 &&
      labels.last.length >= 2 &&
      labels.every(label.hasMatch);
}

class SignInPage extends ConsumerStatefulWidget {
  const SignInPage({super.key});
  @override
  ConsumerState<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends ConsumerState<SignInPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  final code = TextEditingController();
  final form = GlobalKey<FormState>();
  bool hidden = true;
  bool registering = false;
  bool reset = false;
  bool codeSent = false;
  bool resetting = false;
  String? resetMessage;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (!(form.currentState?.validate() ?? false)) return;
    final session = ref.read(sessionProvider);
    if (!reset) {
      await session.signIn(email.text.trim(), password.text);
      if (mounted) password.clear();
      return;
    }
    setState(() {
      resetting = true;
      resetMessage = null;
    });
    final result = await session.reset(
      email.text.trim(),
      code: codeSent ? code.text.trim() : null,
      password: codeSent ? password.text : null,
    );
    if (!mounted) return;
    setState(() {
      resetting = false;
      if (!codeSent &&
          result != null &&
          result.startsWith('Enter the verification')) {
        codeSent = true;
        resetMessage = result;
      } else if (result == null) {
        reset = false;
        codeSent = false;
        password.clear();
        code.clear();
        resetMessage = 'Password updated. Sign in with your new password.';
      } else {
        resetMessage = result;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final s = ref.watch(preferencesProvider).strings;
    if (registering || session.confirmationEmail != null) {
      return SignUpPage(
        initialEmail: session.confirmationEmail ?? email.text.trim(),
        onVerified: (address) {
          if (mounted) {
            setState(() {
              email.text = address;
              registering = false;
            });
          }
        },
        onBack: () async {
          await session.cancelConfirmation();
          if (mounted) setState(() => registering = false);
        },
      );
    }
    final challenge = session.challenge != null;
    final totp =
        session.challenge == AuthSignInStep.confirmSignInWithTotpMfaCode.name;
    final busy = session.busy || resetting;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final wide =
                box.maxWidth >= 850 &&
                box.maxHeight >= 430 &&
                MediaQuery.textScalerOf(context).scale(16) <= 24;
            final panel = SingleChildScrollView(
              padding: EdgeInsets.all(wide ? 40 : 20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Form(
                    key: form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!wide) ...[
                          const NightScene(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(16, 18, 16, 108),
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: Brand(light: true),
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),
                        ],
                        Text(
                          reset
                              ? s.resetPassword
                              : challenge
                              ? s.completeSignIn
                              : s.signIn,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          reset
                              ? s.t(
                                  'Use the verification code sent to your email.',
                                  'अपने ईमेल पर भेजा गया सत्यापन कोड उपयोग करें।',
                                )
                              : totp
                              ? s.t(
                                  'Open your authenticator app for the current code.',
                                  'वर्तमान कोड के लिए प्रमाणक ऐप खोलें।',
                                )
                              : s.signInSubtitle,
                        ),
                        const SizedBox(height: 24),
                        if (!challenge) ...[
                          TextFormField(
                            controller: email,
                            enabled: !busy && !codeSent,
                            keyboardType: TextInputType.emailAddress,
                            autofillHints: const [AutofillHints.email],
                            decoration: InputDecoration(
                              labelText: s.emailLabel,
                            ),
                            validator: (v) => v == null || !validSignInEmail(v)
                                ? s.t(
                                    'Enter a valid email address',
                                    'मान्य ईमेल पता दर्ज करें',
                                  )
                                : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (reset && codeSent) ...[
                          Text(
                            s.t(
                              'Missing the code? Check your spam folder for no-reply@verificationemail.com.',
                              'कोड नहीं मिला? स्पैम फ़ोल्डर में no-reply@verificationemail.com का ईमेल देखें।',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: code,
                            decoration: InputDecoration(
                              labelText: s.verificationCode,
                            ),
                            validator: (v) => v == null || v.trim().isEmpty
                                ? s.t('Enter the code', 'कोड दर्ज करें')
                                : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (!reset || codeSent) ...[
                          TextFormField(
                            controller: password,
                            keyboardType: totp ? TextInputType.number : null,
                            obscureText: hidden,
                            autofillHints: [
                              totp
                                  ? AutofillHints.oneTimeCode
                                  : reset
                                  ? AutofillHints.newPassword
                                  : AutofillHints.password,
                            ],
                            decoration: InputDecoration(
                              labelText: totp
                                  ? s.t('Authenticator code', 'प्रमाणक कोड')
                                  : challenge
                                  ? s.t('Challenge response', 'चुनौती उत्तर')
                                  : reset
                                  ? s.newPasswordLabel
                                  : s.passwordLabel,
                              suffixIcon: IconButton(
                                tooltip: hidden
                                    ? s.t('Show password', 'पासवर्ड दिखाएँ')
                                    : s.t('Hide password', 'पासवर्ड छिपाएँ'),
                                onPressed: () =>
                                    setState(() => hidden = !hidden),
                                icon: Icon(
                                  hidden
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                            ),
                            validator: (v) => v == null || v.isEmpty
                                ? s.t('Enter a value', 'मान दर्ज करें')
                                : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if ((reset
                                ? resetMessage
                                : session.message ?? resetMessage)
                            case final msg?) ...[
                          Text(
                            msg,
                            style: TextStyle(color: mutedColor(context)),
                          ),
                          const SizedBox(height: 12),
                        ],
                        FilledButton(
                          onPressed: busy ? null : submit,
                          child: Text(
                            busy
                                ? s.pleaseWait
                                : reset
                                ? (codeSent ? s.setNewPassword : s.sendCode)
                                : s.signIn,
                          ),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () {
                                  if (challenge) {
                                    session.cancelChallenge();
                                  }
                                  setState(() {
                                    reset = !reset && !challenge;
                                    codeSent = false;
                                    resetMessage = null;
                                    password.clear();
                                  });
                                },
                          child: Text(
                            challenge || reset
                                ? s.backToSignIn
                                : s.forgotPassword,
                          ),
                        ),
                        if (!reset && !challenge) ...[
                          const Divider(),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.person_add_alt_1_outlined),
                            label: Text(s.t('Create an account', 'खाता बनाएँ')),
                            onPressed: busy
                                ? null
                                : () => setState(() {
                                    session.message = null;
                                    registering = true;
                                  }),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
            if (!wide) return panel;
            return Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: const BoxDecoration(
                      image: DecorationImage(
                        image: AssetImage('assets/night/delhi.png'),
                        fit: BoxFit.cover,
                        alignment: Alignment(.62, 0),
                        colorFilter: ColorFilter.mode(
                          Color(0x55041d17),
                          BlendMode.darken,
                        ),
                      ),
                    ),
                    padding: const EdgeInsets.all(48),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        const Brand(light: true),
                        const SizedBox(height: 48),
                        Text(
                          s.t(
                            'SOUTH DELHI  /  WINTER RELIEF',
                            'दक्षिण दिल्ली  /  शीतकालीन राहत',
                          ),
                          style: TextStyle(
                            color: orange,
                            letterSpacing: 1.6,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          s.tagline,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 34,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
                Expanded(child: panel),
              ],
            );
          },
        ),
      ),
    );
  }
}

class AccessPage extends ConsumerStatefulWidget {
  const AccessPage({super.key});
  @override
  ConsumerState<AccessPage> createState() => _AccessPageState();
}

class _AccessPageState extends ConsumerState<AccessPage> {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final session = ref.read(sessionProvider);
      if (session.accessStatus == 'PENDING' && !session.busy) {
        unawaited(session.loadProfile());
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final s = ref.watch(preferencesProvider).strings;
    final config = session.phase == SessionPhase.unconfigured;
    final pending = session.accessStatus == 'PENDING';
    final denied = session.accessStatus == 'DENIED';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Brand(),
                  const SizedBox(height: 24),
                  Text(
                    config
                        ? s.workspaceSetupRequired
                        : pending
                        ? s.t('Approval pending', 'स्वीकृति लंबित')
                        : denied
                        ? s.t(
                            'Access request declined',
                            'पहुंच अनुरोध अस्वीकृत',
                          )
                        : s.accessUnavailable,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    config
                        ? s.t(
                            'Configure the Cognito user pool, client and API URL at build time.',
                            'बिल्ड समय पर Cognito यूज़र पूल, क्लाइंट और API URL कॉन्फ़िगर करें।',
                          )
                        : session.message ??
                              (pending
                                  ? s.t(
                                      'Your email is verified and your request has been sent. A coordinator will review it before you can access the relief workspace.',
                                      'आपका ईमेल सत्यापित है और अनुरोध भेज दिया गया है। राहत कार्यक्षेत्र की पहुंच देने से पहले समन्वयक इसकी समीक्षा करेंगे।',
                                    )
                                  : denied
                                  ? s.t(
                                      'A coordinator declined your access request.',
                                      'समन्वयक ने आपका पहुंच अनुरोध अस्वीकार कर दिया है।',
                                    )
                                  : s.t(
                                      'Check your workspace access again.',
                                      'अपने कार्यक्षेत्र की पहुंच दोबारा जाँचें।',
                                    )),
                  ),
                  if (!config) ...[
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: session.busy ? null : session.loadProfile,
                      child: Text(
                        session.busy ? s.pleaseWait : s.checkAccessAgain,
                      ),
                    ),
                    TextButton(
                      onPressed: session.busy ? null : session.signOut,
                      child: Text(s.signOut),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
