import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/feed_item.dart';

/// 网页正文提取结果
class ExtractedArticle {
  final String title;
  final String text;
  final String? author;
  final CoverImage? cover;
  final bool isBlockedOrShell;
  final String? blockReason;

  const ExtractedArticle({
    required this.title,
    required this.text,
    this.author,
    this.cover,
    this.isBlockedOrShell = false,
    this.blockReason,
  });
}

/// Dart 原生轻量正文提取器（借鉴 Defuddle / Mozilla Readability 算法思路，纯 Dart 无 JS 引擎开销）
class ArticleExtractor {
  static const _removeTags = {
    'script',
    'style',
    'noscript',
    'iframe',
    'svg',
    'canvas',
    'nav',
    'header',
    'footer',
    'aside',
    'form',
    'button',
    'input',
    'select',
    'textarea',
    'dialog',
  };

  static final _noisePattern = RegExp(
    r'(comment|sidebar|footer|header|nav|menu|breadcrumb|banner|advert|promo|popup|modal|cookie|related|recommend|share|social)',
    caseSensitive: false,
  );

  static final _blockTitlePattern = RegExp(
    r'(请登录|登录后查看|安全验证|访问验证|just a moment|attention required|access denied|403 forbidden|verify you are human|captcha)',
    caseSensitive: false,
  );

  static final _blockBodyPattern = RegExp(
    r'^(请先?登录|扫码登录|立即登录|verify you are human|enable javascript and cookies)',
    caseSensitive: false,
  );

  /// 从 HTML 提取标题、正文、作者、封面图与登录墙/空壳判定
  static ExtractedArticle extract(String htmlContent, {String? pageUrl}) {
    final doc = html_parser.parse(htmlContent);

    final ogTitle = _metaContent(doc, 'property', 'og:title') ??
        _metaContent(doc, 'name', 'twitter:title');
    final title = (ogTitle ?? doc.querySelector('title')?.text ?? '').trim();
    final author = _metaContent(doc, 'name', 'author') ??
        _metaContent(doc, 'property', 'article:author');

    final cover = _extractCover(doc, pageUrl: pageUrl);

    // 移除噪声节点
    final body = doc.body;
    if (body == null) {
      return ExtractedArticle(
        title: title,
        text: '',
        author: author,
        cover: cover,
        isBlockedOrShell: true,
        blockReason: '页面缺少主体内容（空壳页面）',
      );
    }

    for (final tag in _removeTags) {
      for (final el in body.querySelectorAll(tag)) {
        el.remove();
      }
    }

    // 按内容密度打分寻找最佳正文容器
    dom.Element bestNode = body;
    double bestScore = -1;

    final candidates = <dom.Element>[
      ...body.querySelectorAll('article, main, [role="main"], section, div'),
    ];
    if (candidates.isEmpty) candidates.add(body);

    for (final node in candidates) {
      final clsId = '${node.className} ${node.id}';
      final text = _normalizeWhitespace(node.text);
      if (text.length < 80) continue;

      final linkTextLen = node
          .querySelectorAll('a')
          .fold<int>(0, (sum, a) => sum + a.text.trim().length);
      final linkDensity = linkTextLen / (text.length + 1);
      if (linkDensity > 0.55) continue;

      final pCount = node.querySelectorAll('p').length;
      final punctuationCount = RegExp(r'[，。！？；,.!?;]').allMatches(text).length;

      var score = text.length * (1.0 - linkDensity) + pCount * 45 + punctuationCount * 8;
      if (node.localName == 'article' || node.localName == 'main') {
        score *= 1.35;
      }
      if (_noisePattern.hasMatch(clsId)) {
        score *= 0.35;
      }

      if (score > bestScore) {
        bestScore = score;
        bestNode = node;
      }
    }

    final extractedText = _extractParagraphs(bestNode);
    final check = _checkReadable(title: title, text: extractedText);

    return ExtractedArticle(
      title: title,
      text: extractedText,
      author: author?.trim().isEmpty == true ? null : author?.trim(),
      cover: cover,
      isBlockedOrShell: !check.readable,
      blockReason: check.reason,
    );
  }

  /// 检查正文可读性（借鉴 agent-reach `_readable()`，拦截登录墙与空壳页）
  static ({bool readable, String? reason}) _checkReadable({
    required String title,
    required String text,
  }) {
    final cleanText = text.trim();
    if (cleanText.length < 40) {
      return (readable: false, reason: '提取正文过短（可能为 JS 渲染空壳页或需登录）');
    }
    if (_blockTitlePattern.hasMatch(title)) {
      return (readable: false, reason: '页面标题触发登录墙/安全验证：$title');
    }
    if (cleanText.length < 180 && _blockBodyPattern.hasMatch(cleanText)) {
      return (readable: false, reason: '页面正文仅包含登录或验证提示');
    }
    if (title.isNotEmpty &&
        cleanText.length <= title.length + 20 &&
        cleanText.contains(title)) {
      return (readable: false, reason: '正文与标题几乎一致，疑似空壳页');
    }
    return (readable: true, reason: null);
  }

  static String _extractParagraphs(dom.Element root) {
    final blocks = root.querySelectorAll('h1, h2, h3, p, li, blockquote, pre');
    final lines = <String>[];
    final seen = <String>{};

    if (blocks.isNotEmpty) {
      for (final el in blocks) {
        final line = _normalizeWhitespace(el.text);
        if (line.length < 8) continue;
        if (seen.add(line)) {
          if (el.localName == 'h1' || el.localName == 'h2' || el.localName == 'h3') {
            lines.add('## $line');
          } else if (el.localName == 'blockquote') {
            lines.add('> $line');
          } else {
            lines.add(line);
          }
        }
      }
    }

    if (lines.isEmpty) {
      return _normalizeWhitespace(root.text);
    }
    return lines.join('\n\n');
  }

  static CoverImage? _extractCover(dom.Document doc, {String? pageUrl}) {
    final ogImage = _metaContent(doc, 'property', 'og:image') ??
        _metaContent(doc, 'name', 'twitter:image');
    final ogWidth = int.tryParse(_metaContent(doc, 'property', 'og:image:width') ?? '');
    final ogHeight = int.tryParse(_metaContent(doc, 'property', 'og:image:height') ?? '');

    String? imageUrl = ogImage;
    int? w = ogWidth;
    int? h = ogHeight;

    if (imageUrl == null || imageUrl.trim().isEmpty) {
      for (final img in doc.querySelectorAll('img')) {
        final src = (img.attributes['src'] ?? img.attributes['data-src'] ?? '').trim();
        if (src.isEmpty || src.startsWith('data:')) continue;
        final iw = int.tryParse(img.attributes['width'] ?? '');
        final ih = int.tryParse(img.attributes['height'] ?? '');
        if ((iw != null && iw < 120) || (ih != null && ih < 120)) continue;
        imageUrl = src;
        w = iw;
        h = ih;
        break;
      }
    }

    if (imageUrl == null || imageUrl.trim().isEmpty) return null;
    final resolved = _resolveUrl(imageUrl.trim(), pageUrl);
    if (resolved == null) return null;

    return CoverImage(
      url: resolved,
      width: (w != null && w > 0) ? w : 640,
      height: (h != null && h > 0) ? h : 420,
    );
  }

  static String? _resolveUrl(String url, String? base) {
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    if (base == null || base.isEmpty) return null;
    try {
      return Uri.parse(base).resolve(url).toString();
    } catch (_) {
      return null;
    }
  }

  static String? _metaContent(dom.Document doc, String attr, String value) {
    final el = doc.querySelector('meta[$attr="$value"]');
    final content = el?.attributes['content']?.trim();
    return (content == null || content.isEmpty) ? null : content;
  }

  static String _normalizeWhitespace(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
