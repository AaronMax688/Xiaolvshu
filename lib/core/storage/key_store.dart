import 'dart:convert';
import 'dart:io';

/// API 密钥槽位常量（统一由 KeyStore 托管，绝不落盘明文业务数据库）
class SecretKeyNames {
  static const deepSeekApiKey = 'deepseek_api_key';
  static const l1ApiKey = 'l1_api_key';
  static const l2ApiKey = 'l2_api_key';
  static const tavilyApiKey = 'tavily_api_key';
  static const exaApiKey = 'exa_api_key';
  static const braveApiKey = 'brave_api_key';
  static const bochaApiKey = 'bocha_api_key';
  static const githubToken = 'github_token';

  /// 本地电脑作为服务端时自动生成的访问鉴权 Token
  static const desktopServerToken = 'desktop_server_token';

  /// 手机端连接远程本地电脑服务端时使用的访问 Token
  static const remoteServerToken = 'remote_server_token';
}

/// 纯 Dart 密钥安全仓库抽象（支持手机 Keychain/Keystore、独立 CLI 文件/环境变量与测试内存）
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

/// 内存密钥仓库（用于单元测试与无 Keychain 环境的降级）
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

/// 纯 Dart 文件 + 环境变量密钥仓库（供独立 CLI 本地电脑服务端使用）
class FileKeyStore extends KeyStore {
  static const Map<String, String> _envMapping = {
    SecretKeyNames.deepSeekApiKey: 'DEEPSEEK_API_KEY',
    SecretKeyNames.l1ApiKey: 'L1_API_KEY',
    SecretKeyNames.l2ApiKey: 'L2_API_KEY',
    SecretKeyNames.tavilyApiKey: 'TAVILY_API_KEY',
    SecretKeyNames.exaApiKey: 'EXA_API_KEY',
    SecretKeyNames.braveApiKey: 'BRAVE_API_KEY',
    SecretKeyNames.bochaApiKey: 'BOCHA_API_KEY',
    SecretKeyNames.githubToken: 'GITHUB_TOKEN',
    SecretKeyNames.desktopServerToken: 'XIAOLVSHU_SERVER_TOKEN',
  };

  final File secretsFile;
  final Map<String, String> _cache = {};
  bool _loaded = false;

  FileKeyStore(this.secretsFile);

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    if (await secretsFile.exists()) {
      try {
        final raw = await secretsFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final v = entry.value?.toString().trim() ?? '';
            if (v.isNotEmpty) _cache[entry.key.toString()] = v;
          }
        }
      } catch (_) {}
    }
    _loaded = true;
  }

  @override
  Future<String?> read(String key) async {
    final envName = _envMapping[key];
    if (envName != null) {
      final fromEnv = Platform.environment[envName]?.trim();
      if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
    }
    await _ensureLoaded();
    return _cache[key];
  }

  @override
  Future<void> write(String key, String value) async {
    await _ensureLoaded();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _cache.remove(key);
    } else {
      _cache[key] = trimmed;
    }
    if (!await secretsFile.parent.exists()) {
      await secretsFile.parent.create(recursive: true);
    }
    await secretsFile.writeAsString(const JsonEncoder.withIndent('  ').convert(_cache));
  }

  @override
  Future<void> delete(String key) async {
    await write(key, '');
  }
}
