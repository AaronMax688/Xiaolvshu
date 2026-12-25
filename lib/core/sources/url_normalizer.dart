import 'dart:convert';
import 'package:crypto/crypto.dart';

/// 跨源 URL 规范化与去重指纹生成（借鉴 Horizon 追踪参数清理逻辑）
class UrlNormalizer {
  static const Set<String> _trackingParams = {
    '_ga',
    '_gl',
    'dclid',
    'fbclid',
    'gclid',
    'igshid',
    'li_fat_id',
    'mc_cid',
    'mc_eid',
    'msclkid',
    'spm',
    'from',
    'ttclid',
    'twclid',
    'vero_id',
    'vd_source',
  };

  /// 规范化 URL：统一小写 scheme/host、去掉默认端口、剔除追踪参数与片段
  static String normalize(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return trimmed.toLowerCase();
    }

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    final port = (scheme == 'http' && uri.port == 80) || (scheme == 'https' && uri.port == 443)
        ? null
        : (uri.hasPort ? uri.port : null);
    var path = uri.path.isEmpty ? '/' : uri.path;
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }

    final filteredQuery = <String, String>{};
    final keys = uri.queryParameters.keys.toList()..sort();
    for (final k in keys) {
      final lower = k.toLowerCase();
      if (lower.startsWith('utm_') || _trackingParams.contains(lower)) continue;
      filteredQuery[k] = uri.queryParameters[k] ?? '';
    }

    final normalized = Uri(
      scheme: scheme,
      host: host,
      port: port,
      path: path,
      queryParameters: filteredQuery.isEmpty ? null : filteredQuery,
    );
    return normalized.toString();
  }

  /// 生成跨源稳定的去重键（相同规范 URL 必产生相同 key）
  static String dedupeKey({required String url, String? fallbackTitle, String? sourceId}) {
    final normUrl = normalize(url);
    final seed = normUrl.isNotEmpty
        ? 'url:$normUrl'
        : 'title:${sourceId ?? ""}:${(fallbackTitle ?? "").trim().toLowerCase()}';
    return sha256.convert(utf8.encode(seed)).toString().substring(0, 24);
  }
}
