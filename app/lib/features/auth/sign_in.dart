import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/preferences.dart';
import 'session.dart';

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
    final challenge = session.challenge != null;
    final busy = session.busy || resetting;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 850;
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
                          const Brand(),
                          const SizedBox(height: 32),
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
                            validator: (v) =>
                                v == null || !v.trim().contains('@')
                                ? s.t(
                                    'Enter a valid email address',
                                    'मान्य ईमेल पता दर्ज करें',
                                  )
                                : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (reset && codeSent) ...[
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
                            obscureText: hidden,
                            autofillHints: [
                              reset
                                  ? AutofillHints.newPassword
                                  : AutofillHints.password,
                            ],
                            decoration: InputDecoration(
                              labelText: challenge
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
                    color: forest,
                    padding: const EdgeInsets.all(48),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Brand(light: true),
                        const SizedBox(height: 48),
                        const Text(
                          'SOUTH DELHI  /  WINTER RELIEF',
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
                            fontSize: 44,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'A shared workspace for winter relief pickups, deliveries and shelter needs.',
                          style: TextStyle(
                            color: Color(0xffd5e5dc),
                            fontSize: 18,
                            height: 1.4,
                          ),
                        ),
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

class AccessPage extends ConsumerWidget {
  const AccessPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final s = ref.watch(preferencesProvider).strings;
    final config = session.phase == SessionPhase.unconfigured;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Brand(),
                  const SizedBox(height: 24),
                  Text(
                    config ? s.workspaceSetupRequired : s.accessUnavailable,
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
                              s.t(
                                'Contact your coordinator to request workspace access.',
                                'कार्यक्षेत्र पहुंच के लिए अपने समन्वयक से संपर्क करें।',
                              ),
                  ),
                  if (!config) ...[
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: session.loadProfile,
                      child: Text(s.checkAccessAgain),
                    ),
                    TextButton(
                      onPressed: session.signOut,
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
