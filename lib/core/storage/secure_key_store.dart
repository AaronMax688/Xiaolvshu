import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'key_store.dart';

export 'key_store.dart';

/// 基于系统 Keychain / Android Keystore 的安全存储实现（供 Flutter App 使用）
class SecureKeyStore extends KeyStore {
  final FlutterSecureStorage _storage;

  SecureKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await delete(key);
      return;
    }
    await _storage.write(key: key, value: trimmed);
  }

  @override
  Future<void> delete(String key) async {
    await _storage.delete(key: key);
  }
}
