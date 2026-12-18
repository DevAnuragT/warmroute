import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/night.dart';
import '../../app/theme.dart';
import '../../core/preferences.dart';
import 'session.dart';
import 'sign_in.dart' show validSignInEmail;

class SignUpPage extends ConsumerStatefulWidget {
  const SignUpPage({
    super.key,
    required this.initialEmail,
    required this.onBack,
    required this.onVerified,
  });
  final String initialEmail;
  final Future<void> Function() onBack;
  final ValueChanged<String> onVerified;

  @override
  ConsumerState<SignUpPage> createState() => _SignUpPageState();
}

class _SignUpPageState extends ConsumerState<SignUpPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  late final email = TextEditingController(text: widget.initialEmail);
  final password = TextEditingController();
  final code = TextEditingController();
  bool hidden = true;
  bool resent = false;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(sessionProvider).confirmationEmail != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    name.dispose();
    email.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (!(form.currentState?.validate() ?? false)) return;
    final session = ref.read(sessionProvider);
    final address = session.confirmationEmail;
    if (address != null) {
      await session.confirmRegistration(code.text.trim(), password.text);
      if (mounted &&
          session.confirmationEmail == null &&
          session.phase == SessionPhase.signedOut) {
        widget.onVerified(address);
      }
    } else {
      await session.signUp(name.text.trim(), email.text.trim(), password.text);
      if (mounted && session.confirmationEmail != null) password.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final s = ref.watch(preferencesProvider).strings;
    final confirming = session.confirmationEmail != null;
    final showPassword = !confirming || !session.hasConfirmationPassword;
    final seconds =
        (session.resendAvailableAt?.difference(DateTime.now()).inMilliseconds ??
            0) /
        1000;
    final remaining = seconds > 0 ? seconds.ceil() : 0;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Form(
                  key: form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const NightScene(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 18, 16, 80),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Brand(light: true),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        confirming
                            ? s.t(
                                'Verify your email',
                                'अपना ईमेल सत्यापित करें',
                              )
                            : s.t('Create an account', 'खाता बनाएँ'),
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        confirming
                            ? s.t(
                                'Enter the six-digit code sent to ${session.confirmationEmail}.',
                                '${session.confirmationEmail} पर भेजा गया छह अंकों का कोड दर्ज करें।',
                              )
                            : s.t(
                                'Join WarmRoute as a volunteer. Verify your email to start volunteering right away.',
                                'WarmRoute में स्वयंसेवक के रूप में जुड़ें। तुरंत स्वयंसेवा शुरू करने के लिए अपना ईमेल सत्यापित करें।',
                              ),
                      ),
                      if (confirming) ...[
                        const SizedBox(height: 8),
                        Text(
                          s.t(
                            'Missing the code? Check your spam folder for no-reply@verificationemail.com.',
                            'कोड नहीं मिला? स्पैम फ़ोल्डर में no-reply@verificationemail.com का ईमेल देखें।',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 24),
                      if (!confirming) ...[
                        TextFormField(
                          controller: name,
                          enabled: !session.busy,
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          decoration: InputDecoration(
                            labelText: s.t('Full name', 'पूरा नाम'),
                          ),
                          validator: (v) =>
                              v == null ||
                                  v.trim().isEmpty ||
                                  v.trim().length > 100
                              ? s.t(
                                  'Enter a name (up to 100 characters)',
                                  'नाम दर्ज करें (100 अक्षरों तक)',
                                )
                              : null,
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: email,
                          enabled: !session.busy,
                          autocorrect: false,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: InputDecoration(labelText: s.emailLabel),
                          validator: (v) => validSignInEmail(v ?? '')
                              ? null
                              : s.t(
                                  'Enter a valid email address',
                                  'मान्य ईमेल पता दर्ज करें',
                                ),
                        ),
                      ] else
                        TextFormField(
                          controller: code,
                          enabled: !session.busy,
                          keyboardType: TextInputType.number,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          decoration: InputDecoration(
                            labelText: s.verificationCode,
                          ),
                          validator: (v) => v?.length == 6
                              ? null
                              : s.t(
                                  'Enter a six-digit code',
                                  'छह अंकों का कोड दर्ज करें',
                                ),
                        ),
                      if (showPassword) ...[
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: password,
                          enabled: !session.busy,
                          obscureText: hidden,
                          autofillHints: [
                            confirming
                                ? AutofillHints.password
                                : AutofillHints.newPassword,
                          ],
                          decoration: InputDecoration(
                            labelText: s.passwordLabel,
                            suffixIcon: IconButton(
                              tooltip: hidden
                                  ? s.t('Show password', 'पासवर्ड दिखाएँ')
                                  : s.t('Hide password', 'पासवर्ड छिपाएँ'),
                              onPressed: () => setState(() => hidden = !hidden),
                              icon: Icon(
                                hidden
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                          validator: (v) {
                            if (v == null || v.isEmpty) {
                              return s.t(
                                'Enter your password',
                                'अपना पासवर्ड दर्ज करें',
                              );
                            }
                            if (!confirming &&
                                (v.length < 8 ||
                                    !RegExp(r'[A-Z]').hasMatch(v) ||
                                    !RegExp(r'[a-z]').hasMatch(v) ||
                                    !RegExp(r'[0-9]').hasMatch(v) ||
                                    !RegExp(r'[^a-zA-Z0-9\s]').hasMatch(v))) {
                              return s.t(
                                'Use 8+ characters with uppercase, lowercase, number and symbol.',
                                '8+ अक्षर, बड़े और छोटे अक्षर, अंक और चिह्न का उपयोग करें।',
                              );
                            }
                            return null;
                          },
                        ),
                        if (!confirming) ...[
                          const SizedBox(height: 8),
                          Text(
                            s.t(
                              'At least 8 characters, including uppercase and lowercase letters, a number and a symbol.',
                              'कम से कम 8 अक्षर, बड़े और छोटे अक्षर, एक अंक और एक चिह्न।',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ],
                      if (session.message != null || resent) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            session.message ??
                                s.t(
                                  'A new code was sent to your email.',
                                  'आपके ईमेल पर नया कोड भेजा गया है।',
                                ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: session.busy ? null : submit,
                        child: Text(
                          session.busy
                              ? s.pleaseWait
                              : confirming
                              ? s.t('Verify email', 'ईमेल सत्यापित करें')
                              : s.t('Create account', 'खाता बनाएँ'),
                        ),
                      ),
                      if (confirming)
                        TextButton(
                          onPressed: session.busy || remaining > 0
                              ? null
                              : () async {
                                  final sent = await session
                                      .resendConfirmation();
                                  if (mounted) setState(() => resent = sent);
                                },
                          child: Text(
                            remaining > 0
                                ? s.t(
                                    'Resend code in ${remaining}s',
                                    '$remaining सेकंड में कोड दोबारा भेजें',
                                  )
                                : s.t('Resend code', 'कोड दोबारा भेजें'),
                          ),
                        ),
                      TextButton(
                        onPressed: session.busy ? null : widget.onBack,
                        child: Text(s.backToSignIn),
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
