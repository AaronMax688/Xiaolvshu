import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// API 密钥槽位常量（统一由系统安全存储托管，绝不落盘明文数据库）
class SecretKeyNames {
  static const deepSeekApiKey = 'deepseek_api_key';
  static const l1ApiKey = 'l1_api_key';
  static const l2ApiKey = 'l2_api_key';
  static const tavilyApiKey = 'tavily_api_key';
  static const exaApiKey = 'exa_api_key';
  static const braveApiKey = 'brave_api_key';
  static const bochaApiKey = 'bocha_api_key';
  static const githubToken = 'github_token';
}

/// 密钥安全仓库抽象（便于单元测试注入内存实现）
abstract class KeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);

  /// 读取指定槽位，若为空则回退到 DeepSeek 通用 Key（单 Key 即可跑通全链路）
  Future<String?> readModelKey(String slotKey) async {
    final direct = (await read(slotKey))?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final ds = (await read(SecretKeyNames.deepSeekApiKey))?.trim();
    if (ds != null && ds.isNotEmpty) return ds;
    return null;
  }
}

/// 基于系统 Keychain / Android Keystore 的安全存储实现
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

/// 内存密钥仓库（用于测试与无 Keychain 环境的降级）
class InMemoryKeyStore extends KeyStore {
  final Map<String, String> _map;

  InMemoryKeyStore([Map<String, String>? initial]) : _map = {...?initial};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _map.remove(key);
    } else {
      _map[key] = trimmed;
    }
  }

  @override
  Future<void> delete(String key) async {
    _map.remove(key);
  }
}
