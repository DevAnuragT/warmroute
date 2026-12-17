import 'dart:convert';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/config.dart';
import '../../core/pending_writes.dart';
import '../../core/read_cache.dart';

final apiProvider = Provider((ref) => ApiClient());
final sessionProvider = ChangeNotifierProvider<SessionController>(
  (ref) => SessionController(
    ref.read(apiProvider),
    cacheStore: ref.read(readCacheStoreProvider),
  ),
);

enum SessionPhase { loading, signedOut, approved, access, unconfigured }

class SessionController extends ChangeNotifier {
  final ApiClient api;
  final PendingStore _cacheStore;
  SessionController(this.api, {PendingStore? cacheStore})
    : _cacheStore = cacheStore ?? const SecurePendingStore();
  SessionPhase phase = SessionPhase.loading;
  Json? profile;
  String? message;
  String? challenge;
  bool busy = false;
  String get role => profile?['role']?.toString() ?? '';
  void _changed() => notifyListeners();

  Future<void> initialize() async {
    if (!AppConfig.configured) {
      phase = SessionPhase.unconfigured;
      _changed();
      return;
    }
    try {
      await Amplify.addPlugin(AmplifyAuthCognito());
      await Amplify.configure(jsonEncode(jsonDecode(AppConfig.amplifyConfig)));
      final session = await Amplify.Auth.fetchAuthSession();
      if (session.isSignedIn) {
        await loadProfile();
      } else {
        phase = SessionPhase.signedOut;
      }
    } catch (_) {
      phase = SessionPhase.signedOut;
      message = 'Unable to restore the session. Please sign in.';
    }
    _changed();
  }

  Future<void> loadProfile() async {
    try {
      final result = await api.request('/me');
      if (![
        'VOLUNTEER',
        'COORDINATOR',
        'SHELTER_MANAGER',
      ].contains(result['role'])) {
        profile = null;
        phase = SessionPhase.access;
        message = 'Your account has no approved role.';
      } else {
        profile = result;
        phase = SessionPhase.approved;
        message = null;
      }
    } on ApiFailure catch (e) {
      profile = null;
      phase = e.status == 401 ? SessionPhase.signedOut : SessionPhase.access;
      message = e.status == 403
          ? 'Your account is awaiting approval or access was denied.'
          : e.message;
    }
    _changed();
  }

  Future<void> signIn(String email, String password) async {
    busy = true;
    message = null;
    _changed();
    try {
      final result = challenge != null
          ? await Amplify.Auth.confirmSignIn(confirmationValue: password)
          : await Amplify.Auth.signIn(username: email, password: password);
      if (result.isSignedIn) {
        challenge = null;
        await loadProfile();
      } else {
        challenge = result.nextStep.signInStep.name;
        message = 'Complete the sign-in challenge to continue.';
      }
    } on AuthException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Sign in failed. Please try again.';
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<String?> reset(String email, {String? code, String? password}) async {
    try {
      if (code == null) {
        final result = await Amplify.Auth.resetPassword(username: email);
        return result.isPasswordReset
            ? 'Password reset complete.'
            : 'Enter the verification code sent to your email.';
      }
      await Amplify.Auth.confirmResetPassword(
        username: email,
        newPassword: password!,
        confirmationCode: code,
      );
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (_) {
      return 'Password reset failed. Please try again.';
    }
  }

  void cancelChallenge() {
    challenge = null;
    message = null;
    _changed();
  }

  Future<void> signOut() async {
    busy = true;
    _changed();
    await ReadCache.clearForProfile(profile, store: _cacheStore);
    try {
      await Amplify.Auth.signOut();
    } catch (_) {
      // Clear local UI access even if remote sign-out fails.
    }
    profile = null;
    challenge = null;
    message = null;
    phase = SessionPhase.signedOut;
    busy = false;
    _changed();
  }
}
