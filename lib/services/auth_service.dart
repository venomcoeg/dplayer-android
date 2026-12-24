import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

class AuthServiceException implements Exception {
  const AuthServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: '914038934558-es2f00eif41c68gdk6majhofdjmlaunp.apps.googleusercontent.com',
    scopes: [
      'email',
      'profile',
      'https://www.googleapis.com/auth/youtube',
      'https://www.googleapis.com/auth/youtube.force-ssl',
    ],
  );

  GoogleSignInAccount? get currentUser => _googleSignIn.currentUser;
  bool get isSignedIn => _googleSignIn.currentUser != null;

  Future<GoogleSignInAccount?> signIn() async {
    try {
      return await _googleSignIn.signIn();
    } on PlatformException catch (error) {
      throw AuthServiceException(_messageForPlatformError(error));
    } catch (_) {
      throw const AuthServiceException(
        'Login Google gagal. Periksa koneksi internet dan konfigurasi Google Sign-In, lalu coba lagi.',
      );
    }
  }

  Future<void> signOut() async {
    await _googleSignIn.signOut();
  }

  Future<String?> getAccessToken() async {
    final account = _googleSignIn.currentUser;
    if (account == null) return null;
    final auth = await account.authentication;
    return auth.accessToken;
  }

  Future<GoogleSignInAccount?> signInSilently() async {
    try {
      return await _googleSignIn.signInSilently();
    } on PlatformException catch (error) {
      throw AuthServiceException(_messageForPlatformError(error));
    } catch (_) {
      throw const AuthServiceException(
        'Sesi Google tidak dapat dipulihkan. Silakan login kembali.',
      );
    }
  }

  String _messageForPlatformError(PlatformException error) {
    final code = error.code.toLowerCase();
    if (code.contains('cancel')) {
      return 'Login Google dibatalkan. Silakan coba lagi.';
    }
    if (code.contains('network')) {
      return 'Tidak dapat terhubung ke Google. Periksa koneksi internet lalu coba lagi.';
    }
    if (code.contains('developer') || code.contains('sign_in_failed')) {
      return 'Login Google gagal karena konfigurasi aplikasi. Periksa OAuth Client ID, nama paket Android, dan SHA-1 aplikasi di Google Cloud Console.';
    }
    final details = error.message == null ? '' : ': ${error.message}';
    return 'Login Google gagal$details. Coba lagi atau periksa konfigurasi Google Sign-In.';
  }
}
