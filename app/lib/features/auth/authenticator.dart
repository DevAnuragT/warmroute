import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/preferences.dart';
import '../missions/handover_qr.dart';

class AuthenticatorSetup extends ConsumerStatefulWidget {
  const AuthenticatorSetup({super.key});
  @override
  ConsumerState<AuthenticatorSetup> createState() => _AuthenticatorSetupState();
}

class _AuthenticatorSetupState extends ConsumerState<AuthenticatorSetup> {
  bool busy = false;
  bool enabled = false;
  String? error;
  Future<void> setup() async {
    final s = ref.read(preferencesProvider).strings;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final plugin = Amplify.Auth.getPlugin(AmplifyAuthCognito.pluginKey);
      final current = await plugin.fetchMfaPreference();
      if (!mounted) return;
      if (!current.enabled.contains(MfaType.totp)) {
        final details = await Amplify.Auth.setUpTotp();
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _Verify(details),
        );
        if (ok != true) return;
        await plugin.updateMfaPreference(totp: MfaPreference.preferred);
      }
      enabled = true;
    } catch (_) {
      error = s.t(
        'Unable to check two-step sign-in. Keep your authenticator entry and try again.',
        'दो-चरणीय साइन इन की जाँच नहीं हुई। ऐप में प्रविष्टि रखें और पुनः प्रयास करें।',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.security_outlined),
          onPressed: busy || enabled ? null : setup,
          label: Text(
            enabled
                ? s.t('Authenticator enabled', 'प्रमाणक सक्रिय')
                : s.t('Set up two-step sign-in', 'दो-चरणीय साइन इन सेट करें'),
          ),
        ),
        if (error != null) Text(error!),
      ],
    );
  }
}

class _Verify extends ConsumerStatefulWidget {
  final TotpSetupDetails details;
  const _Verify(this.details);
  @override
  ConsumerState<_Verify> createState() => _VerifyState();
}

class _VerifyState extends ConsumerState<_Verify> {
  final code = TextEditingController();
  bool busy = false, failed = false;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> verify() async {
    setState(() => busy = true);
    try {
      await Amplify.Auth.verifyTotpSetup(code.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(s.t('Connect an authenticator', 'प्रमाणक जोड़ें')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.t(
                'Scan or enter the private key in your authenticator app. You will need the app each time you sign in.',
                'प्रमाणक ऐप से स्कैन करें या निजी कुंजी डालें। हर साइन इन पर ऐप की आवश्यकता होगी।',
              ),
            ),
            const SizedBox(height: 12),
            QrMatrixView(
              data: widget.details.getSetupUri(appName: 'WarmRoute').toString(),
              size: 156,
            ),
            SelectableText(widget.details.sharedSecret),
            TextField(
              controller: code,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: InputDecoration(
                labelText: s.t('6-digit code', '6 अंकों का कोड'),
                errorText: failed
                    ? s.t('Check the current code', 'वर्तमान कोड जाँचें')
                    : null,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context, false),
            child: Text(s.t('Cancel', 'रद्द करें')),
          ),
          FilledButton(
            onPressed: busy ? null : verify,
            child: Text(s.t('Verify', 'सत्यापित करें')),
          ),
        ],
      ),
    );
  }
}
