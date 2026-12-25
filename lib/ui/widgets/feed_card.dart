import 'package:material_ui/material_ui.dart';

import '../../core/models/feed_item.dart';
import '../theme/app_theme.dart';

/// 瀑布流卡片组件（预置宽高比防跳动 + 弱网旧缓存视觉弱化 + 局部反馈闭环操作）
class FeedCard extends StatelessWidget {
  final FeedItem item;
  final bool compactMasonry;
  final VoidCallback onTap;
  final VoidCallback onToggleBookmark;
  final VoidCallback onLikeMore;
  final VoidCallback onDislike;

  const FeedCard({
    super.key,
    required this.item,
    required this.compactMasonry,
    required this.onTap,
    required this.onToggleBookmark,
    required this.onLikeMore,
    required this.onDislike,
  });

  @override
  Widget build(BuildContext context) {
    // 借鉴小红书 WKCache 弱化逻辑：过期旧缓存降低不透明度提示
    final opacity = item.origin == FeedItemOrigin.stale ? 0.68 : 1.0;

    return Opacity(
      opacity: opacity,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.cover != null && item.cover!.url.isNotEmpty)
                AspectRatio(
                  aspectRatio: item.cover!.aspectRatio,
                  child: Image.network(
                    item.cover!.url,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => _buildFallbackBanner(),
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return Container(
                        color: const Color(0xFFF0FDF4),
                        alignment: Alignment.center,
                        child: const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 顶部来源 + AI 评分徽章
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.sourceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF4B5563),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: item.score >= 8.0
                                ? XiaolvshuTheme.softGreen
                                : const Color(0xFFF3F4F6),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            item.score.toStringAsFixed(1),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: item.score >= 8.0
                                  ? XiaolvshuTheme.deepGreen
                                  : const Color(0xFF4B5563),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.title,
                      maxLines: compactMasonry ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                        color: item.isRead ? const Color(0xFF6B7280) : const Color(0xFF111827),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.summary,
                      maxLines: compactMasonry ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.2,
                        height: 1.42,
                        color: Color(0xFF4B5563),
                      ),
                    ),
                    if (item.tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: item.tags.take(2).map((tag) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '#$tag',
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: XiaolvshuTheme.deepGreen,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          _relativeTime(item.publishedAt),
                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF9CA3AF)),
                        ),
                        if (item.origin == FeedItemOrigin.stale) ...[
                          const SizedBox(width: 4),
                          const Text(
                            '· 缓存',
                            style: TextStyle(fontSize: 10.5, color: Color(0xFF9CA3AF)),
                          ),
                        ],
                        const Spacer(),
                        _MiniIconButton(
                          icon: item.isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                          active: item.isBookmarked,
                          tooltip: '收藏',
                          onTap: onToggleBookmark,
                        ),
                        _MiniIconButton(
                          icon: item.feedback > 0 ? Icons.thumb_up : Icons.thumb_up_outlined,
                          active: item.feedback > 0,
                          tooltip: '多看这类',
                          onTap: onLikeMore,
                        ),
                        _MiniIconButton(
                          icon: Icons.close_rounded,
                          active: false,
                          tooltip: '不感兴趣（降低推荐权重）',
                          onTap: onDislike,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackBanner() {
    return Container(
      color: const Color(0xFFF0FDF4),
      alignment: Alignment.center,
      child: const Icon(Icons.article_outlined, color: XiaolvshuTheme.brandGreen, size: 28),
    );
  }

  String _relativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${dt.month}/${dt.day}';
  }
}

class _MiniIconButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  const _MiniIconButton({
    required this.icon,
    required this.active,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            icon,
            size: 16,
            color: active ? XiaolvshuTheme.brandGreen : const Color(0xFF9CA3AF),
          ),
        ),
      ),
    );
  }
}
