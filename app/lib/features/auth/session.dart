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
  String? accessStatus;
  String? shelterManagerRequestStatus;
  String? shelterManagerRequestError;
  String? confirmationEmail;
  DateTime? resendAvailableAt;
  String? _confirmationPassword;
  bool get hasConfirmationPassword => _confirmationPassword != null;
  static const _signupDraftSlot = 'warmroute.signup.v1';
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
        await _restoreConfirmation();
      }
    } catch (_) {
      phase = SessionPhase.signedOut;
      message = 'Unable to restore the session. Please sign in.';
    }
    _changed();
  }

  Future<void> loadProfile() async {
    busy = true;
    _changed();
    accessStatus = null;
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
      message = e.message;
      if (e.status == 403 && e.code == 'ACCESS_NOT_APPROVED') {
        try {
          final request = await api.request(
            '/access-requests',
            method: 'POST',
            body: {},
            useIdToken: true,
          );
          accessStatus = request['status']?.toString();
          message = null;
          if (accessStatus == 'APPROVED') {
            // Verified registration grants volunteer access immediately.
            final approved = await api.request('/me');
            if ([
              'VOLUNTEER',
              'COORDINATOR',
              'SHELTER_MANAGER',
            ].contains(approved['role'])) {
              profile = approved;
              phase = SessionPhase.approved;
            }
          }
        } on ApiFailure catch (error) {
          message = error.message;
          if (error.status == 401) phase = SessionPhase.signedOut;
        }
      }
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> requestShelterManagerRole() async {
    if (role != 'VOLUNTEER' || busy) return;
    busy = true;
    shelterManagerRequestError = null;
    _changed();
    try {
      final result = await api.request(
        '/access-requests/shelter-manager',
        method: 'POST',
        body: {},
        useIdToken: true,
      );
      shelterManagerRequestStatus = result['status']?.toString();
      if (shelterManagerRequestStatus == 'APPROVED') {
        await loadProfile();
      }
    } on ApiFailure catch (e) {
      shelterManagerRequestError = e.message;
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> refreshRole() async {
    if (busy) return;
    await loadProfile();
    if (role == 'VOLUNTEER' && shelterManagerRequestStatus != null) {
      await requestShelterManagerRole();
    }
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
      } else if (result.nextStep.signInStep == AuthSignInStep.confirmSignUp) {
        challenge = null;
        await _beginConfirmation(email, password, codeSent: false);
      } else {
        challenge = result.nextStep.signInStep.name;
        message =
            result.nextStep.signInStep ==
                AuthSignInStep.confirmSignInWithTotpMfaCode
            ? null
            : 'Complete the sign-in challenge to continue.';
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

  Future<void> _restoreConfirmation() async {
    try {
      final raw = await _cacheStore.read(_signupDraftSlot);
      if (raw == null) return;
      final saved = jsonDecode(raw) as Json;
      confirmationEmail = saved['email'] as String?;
      resendAvailableAt = DateTime.tryParse(saved['resendAt'] as String? ?? '');
    } catch (_) {
      // Users can also recover an unconfirmed account by signing in.
    }
  }

  Future<void> _saveConfirmation() async {
    try {
      await _cacheStore.write(
        _signupDraftSlot,
        jsonEncode({
          'email': confirmationEmail,
          'resendAt': resendAvailableAt?.toIso8601String(),
        }),
      );
    } catch (_) {
      // Continue the in-memory verification flow if storage is unavailable.
    }
  }

  Future<void> _beginConfirmation(
    String email,
    String password, {
    required bool codeSent,
  }) async {
    confirmationEmail = email;
    _confirmationPassword = password;
    if (codeSent) {
      resendAvailableAt = DateTime.now().add(const Duration(seconds: 60));
    }
    await _saveConfirmation();
  }

  Future<void> cancelConfirmation() async {
    confirmationEmail = null;
    resendAvailableAt = null;
    _confirmationPassword = null;
    message = null;
    try {
      await _cacheStore.delete(_signupDraftSlot);
    } catch (_) {}
    _changed();
  }

  Future<void> signUp(String name, String email, String password) async {
    busy = true;
    message = null;
    _changed();
    try {
      final result = await Amplify.Auth.signUp(
        username: email,
        password: password,
        options: SignUpOptions(
          userAttributes: {
            AuthUserAttributeKey.name: name,
            AuthUserAttributeKey.email: email,
          },
        ),
      );
      if (result.isSignUpComplete) {
        await signIn(email, password);
      } else {
        await _beginConfirmation(email, password, codeSent: true);
      }
    } on AuthException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Unable to create your account. Please try again.';
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> confirmRegistration(String code, String password) async {
    final email = confirmationEmail;
    if (email == null) return;
    busy = true;
    message = null;
    _changed();
    try {
      final result = await Amplify.Auth.confirmSignUp(
        username: email,
        confirmationCode: code,
      );
      if (result.isSignUpComplete) {
        final signInPassword = _confirmationPassword ?? password;
        await cancelConfirmation();
        await signIn(email, signInPassword);
      }
    } on AuthException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Unable to verify your email. Please try again.';
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<bool> resendConfirmation() async {
    final email = confirmationEmail;
    if (email == null ||
        busy ||
        (resendAvailableAt?.isAfter(DateTime.now()) ?? false)) {
      return false;
    }
    busy = true;
    message = null;
    _changed();
    try {
      await Amplify.Auth.resendSignUpCode(username: email);
      resendAvailableAt = DateTime.now().add(const Duration(seconds: 60));
      await _saveConfirmation();
      return true;
    } on AuthException catch (e) {
      message = e.message;
      return false;
    } catch (_) {
      message = 'Unable to send a new verification code. Please try again.';
      return false;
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
    accessStatus = null;
    shelterManagerRequestStatus = null;
    shelterManagerRequestError = null;
    await cancelConfirmation();
    challenge = null;
    message = null;
    phase = SessionPhase.signedOut;
    busy = false;
    _changed();
  }
}
