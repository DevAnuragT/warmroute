import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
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
                              ? 'Reset password'
                              : challenge
                              ? 'Complete sign in'
                              : 'Sign in',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          reset
                              ? 'Use the verification code sent to your email.'
                              : 'Access your approved relief workspace.',
                        ),
                        const SizedBox(height: 24),
                        if (!challenge) ...[
                          TextFormField(
                            controller: email,
                            enabled: !busy && !codeSent,
                            keyboardType: TextInputType.emailAddress,
                            autofillHints: const [AutofillHints.email],
                            decoration: const InputDecoration(
                              labelText: 'Email address',
                            ),
                            validator: (v) =>
                                v == null || !v.trim().contains('@')
                                ? 'Enter a valid email address'
                                : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (reset && codeSent) ...[
                          TextFormField(
                            controller: code,
                            decoration: const InputDecoration(
                              labelText: 'Verification code',
                            ),
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Enter the code'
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
                                  ? 'Challenge response'
                                  : reset
                                  ? 'New password'
                                  : 'Password',
                              suffixIcon: IconButton(
                                tooltip: hidden
                                    ? 'Show password'
                                    : 'Hide password',
                                onPressed: () =>
                                    setState(() => hidden = !hidden),
                                icon: Icon(
                                  hidden
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                            ),
                            validator: (v) =>
                                v == null || v.isEmpty ? 'Enter a value' : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if ((reset
                                ? resetMessage
                                : session.message ?? resetMessage)
                            case final msg?) ...[
                          Text(msg, style: const TextStyle(color: muted)),
                          const SizedBox(height: 12),
                        ],
                        FilledButton(
                          onPressed: busy ? null : submit,
                          child: Text(
                            busy
                                ? 'Please wait…'
                                : reset
                                ? (codeSent ? 'Set new password' : 'Send code')
                                : 'Sign in',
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
                                ? 'Back to sign in'
                                : 'Forgot password?',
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
                        const Text(
                          'Every blanket matters.',
                          style: TextStyle(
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
                    config ? 'Workspace setup required' : 'Access unavailable',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    config
                        ? 'Configure the Cognito user pool, client and API URL at build time.'
                        : session.message ??
                              'Contact your coordinator to request workspace access.',
                  ),
                  if (!config) ...[
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: session.loadProfile,
                      child: const Text('Check access again'),
                    ),
                    TextButton(
                      onPressed: session.signOut,
                      child: const Text('Sign out'),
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
