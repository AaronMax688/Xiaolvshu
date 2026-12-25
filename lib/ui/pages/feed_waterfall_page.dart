import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../core/app_container.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/feed_item.dart';
import '../../core/models/interest_profile.dart';
import '../theme/app_theme.dart';
import '../widgets/feed_card.dart';
import 'item_detail_page.dart';

/// 加载更多四态状态机（借鉴小红书 LoadMoreController）
enum LoadMoreState {
  idle,
  loading,
  noMore,
  error,
}

/// 类小红书双列瀑布流发现页（支持双列/单列切换、FTS5 检索、低库存自动静默补货与四态加载更多）
class FeedWaterfallPage extends StatefulWidget {
  final AppContainer container;
  final bool bookmarkedOnly;

  const FeedWaterfallPage({
    super.key,
    required this.container,
    this.bookmarkedOnly = false,
  });

  @override
  State<FeedWaterfallPage> createState() => FeedWaterfallPageState();
}

class FeedWaterfallPageState extends State<FeedWaterfallPage> with AutomaticKeepAliveClientMixin {
  static const int _pageSize = 20;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  List<FeedItem> _items = [];
  InterestProfile _profile = InterestProfile.defaultProfile();
  AppSettings _settings = AppSettings.defaults();

  LoadMoreState _loadMoreState = LoadMoreState.idle;
  bool _initialLoadFinished = false;
  bool _isRefilling = false;
  bool _inFlightPageLoad = false;
  String? _selectedTag;
  String _searchQuery = '';
  String? _bannerNotice;
  String? _lastLoadError;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _bootstrapLoad();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// 供外部（例如网络恢复 netRecover / 后台 tick）调用的静默刷新入口
  Future<void> triggerRemoteRefill(RefreshReason reason) async {
    if (_isRefilling) return;
    setState(() {
      _isRefilling = true;
      _bannerNotice = null;
    });
    try {
      final report = await widget.container.feedCoordinator.refillCandidates(reason: reason);
      if (!mounted) return;
      if (report.warningMessage != null) {
        _bannerNotice = report.warningMessage;
      } else if (report.newlyInsertedCount > 0) {
        _bannerNotice = '已补充 ${report.newlyInsertedCount} 条精选内容（未读池 ${report.unreadStockAfter} 条）';
      }
      await _reloadLocalFirstPage();
    } catch (e) {
      if (!mounted) return;
      setState(() => _bannerNotice = '补货失败：$e');
    } finally {
      if (mounted) setState(() => _isRefilling = false);
    }
  }

  Future<void> _bootstrapLoad() async {
    _settings = await widget.container.database.loadSettings();
    _profile = await widget.container.database.loadInterestProfile();
    await _reloadLocalFirstPage();
    _initialLoadFinished = true;

    // 冷启动不阻塞首帧：先显示本地缓存，再在未读库存不足时静默补货
    if (!widget.bookmarkedOnly) {
      unawaited(_checkLowStockAndRefill());
    }
  }

  Future<void> _reloadLocalFirstPage() async {
    if (_inFlightPageLoad) return;
    _inFlightPageLoad = true;
    try {
      List<FeedItem> page;
      if (_searchQuery.trim().isNotEmpty) {
        page = await widget.container.database.searchFeedFts(_searchQuery, limit: 40);
      } else {
        page = await widget.container.database.queryFeedPage(
          limit: _pageSize,
          offset: 0,
          bookmarkedOnly: widget.bookmarkedOnly,
          tagFilter: _selectedTag,
        );
      }
      if (!mounted) return;
      setState(() {
        _items = page;
        _loadMoreState =
            (_searchQuery.isNotEmpty || page.length < _pageSize) ? LoadMoreState.noMore : LoadMoreState.idle;
        _lastLoadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadMoreState = LoadMoreState.error;
        _lastLoadError = '读取本地列表失败：$e';
      });
    } finally {
      _inFlightPageLoad = false;
    }
  }

  Future<void> _loadNextPage() async {
    // 借鉴小红书防重入锁 + 首屏未完成禁翻页
    if (!_initialLoadFinished || _inFlightPageLoad || _searchQuery.isNotEmpty) return;
    if (_loadMoreState == LoadMoreState.loading || _loadMoreState == LoadMoreState.noMore) return;

    _inFlightPageLoad = true;
    setState(() => _loadMoreState = LoadMoreState.loading);

    try {
      final more = await widget.container.database.queryFeedPage(
        limit: _pageSize,
        offset: _items.length,
        bookmarkedOnly: widget.bookmarkedOnly,
        tagFilter: _selectedTag,
      );
      if (!mounted) return;

      if (more.isEmpty) {
        setState(() => _loadMoreState = LoadMoreState.noMore);
        if (!widget.bookmarkedOnly) {
          unawaited(_checkLowStockAndRefill());
        }
      } else {
        setState(() {
          _items = [..._items, ...more];
          _loadMoreState = more.length < _pageSize ? LoadMoreState.noMore : LoadMoreState.idle;
        });
        if (!widget.bookmarkedOnly) {
          unawaited(_checkLowStockAndRefill());
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadMoreState = LoadMoreState.error;
        _lastLoadError = '加载下一页失败：$e';
      });
    } finally {
      _inFlightPageLoad = false;
    }
  }

  Future<void> _checkLowStockAndRefill() async {
    if (_isRefilling) return;
    final report = await widget.container.feedCoordinator.ensureStockIfLow();
    if (report == null || !mounted) return;
    if (report.warningMessage != null) {
      setState(() => _bannerNotice = report.warningMessage);
    }
    if (report.newlyInsertedCount > 0) {
      await _reloadLocalFirstPage();
    }
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    // 只在向下滚动且距离底部 <= 420px 时触发分页（对应小红书阈值预加载）
    if (pos.pixels >= pos.maxScrollExtent - 420) {
      _loadNextPage();
    }
  }

  Future<void> _toggleViewMode() async {
    final next = _settings.copyWith(masonryView: !_settings.masonryView);
    await widget.container.database.saveSettings(next);
    if (!mounted) return;
    setState(() => _settings = next);
  }

  Future<void> _openDetail(FeedItem item, int index) async {
    final updated = await Navigator.of(context).push<FeedItem>(
      MaterialPageRoute(
        builder: (_) => ItemDetailPage(container: widget.container, initialItem: item),
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        if (updated.feedback < 0) {
          _items.removeAt(index);
        } else {
          _items[index] = updated;
        }
      });
    }
  }

  Future<void> _toggleBookmark(int index) async {
    final item = _items[index];
    final nextVal = !item.isBookmarked;
    await widget.container.database.toggleBookmark(item.id, nextVal);
    if (!mounted) return;
    setState(() {
      if (widget.bookmarkedOnly && !nextVal) {
        _items.removeAt(index);
      } else {
        _items[index] = item.copyWith(isBookmarked: nextVal);
      }
    });
  }

  Future<void> _applyFeedback(int index, int feedback) async {
    final item = _items[index];
    final updatedProfile = await widget.container.feedCoordinator.applyItemFeedback(
      item: item,
      feedback: feedback,
    );
    if (!mounted) return;
    setState(() {
      _profile = updatedProfile;
      if (feedback < 0) {
        _items.removeAt(index);
      } else {
        _items[index] = item.copyWith(feedback: feedback);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          feedback < 0
              ? '已减少此类内容推荐并更新关注点画像'
              : '已强化此类内容权重，后续将优先筛选相关资讯',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tags = _profile.cachedTags.map((t) => t.name).toList();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Icon(Icons.menu_book_rounded, color: XiaolvshuTheme.brandGreen, size: 22),
            const SizedBox(width: 8),
            Text(
              widget.bookmarkedOnly ? '收藏与检索' : '效率书 · 发现',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
          ],
        ),
        actions: [
          if (_isRefilling)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (!widget.bookmarkedOnly)
            IconButton(
              tooltip: '立即从平行信息源补货',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => triggerRemoteRefill(RefreshReason.pullRefresh),
            ),
          IconButton(
            tooltip: _settings.masonryView ? '切换为单列阅读视图' : '切换为双列瀑布流',
            icon: Icon(
              _settings.masonryView ? Icons.view_agenda_outlined : Icons.grid_view_rounded,
            ),
            onPressed: _toggleViewMode,
          ),
        ],
      ),
      body: Column(
        children: [
          // FTS5 本地全文检索栏
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '端侧 FTS5 全文搜索标题、摘要与正文...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                          _reloadLocalFirstPage();
                        },
                      ),
                filled: true,
                fillColor: const Color(0xFFF3F4F6),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (val) {
                setState(() => _searchQuery = val.trim());
                _reloadLocalFirstPage();
              },
            ),
          ),

          // 兴趣标签筛选栏
          if (!widget.bookmarkedOnly && tags.isNotEmpty)
            Container(
              height: 44,
              color: Colors.white,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('全部精选'),
                      selected: _selectedTag == null,
                      onSelected: (_) {
                        setState(() => _selectedTag = null);
                        _reloadLocalFirstPage();
                      },
                    ),
                  ),
                  ...tags.map(
                    (tag) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(tag),
                        selected: _selectedTag == tag,
                        onSelected: (_) {
                          setState(() => _selectedTag = _selectedTag == tag ? null : tag);
                          _reloadLocalFirstPage();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),

          if (_bannerNotice != null)
            MaterialBanner(
              backgroundColor: const Color(0xFFF0FDF4),
              content: Text(_bannerNotice!, style: const TextStyle(fontSize: 12.5)),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _bannerNotice = null),
                  child: const Text('知道了'),
                ),
              ],
            ),

          Expanded(
            child: RefreshIndicator(
              onRefresh: () => widget.bookmarkedOnly
                  ? _reloadLocalFirstPage()
                  : triggerRemoteRefill(RefreshReason.pullRefresh),
              child: _items.isEmpty ? _buildEmptyState() : _buildFeedBody(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeedBody() {
    final columns = _settings.masonryView ? 2 : 1;
    return CustomScrollView(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          sliver: SliverMasonryGrid.count(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childCount: _items.length,
            itemBuilder: (context, index) {
              final item = _items[index];
              return FeedCard(
                item: item,
                compactMasonry: _settings.masonryView,
                onTap: () => _openDetail(item, index),
                onToggleBookmark: () => _toggleBookmark(index),
                onLikeMore: () => _applyFeedback(index, 1),
                onDislike: () => _applyFeedback(index, -1),
              );
            },
          ),
        ),
        // 底部全宽 footer 哨兵（四态展示）
        SliverToBoxAdapter(child: _buildFooter()),
      ],
    );
  }

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: switch (_loadMoreState) {
          LoadMoreState.loading => const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text('正在加载更多精选...', style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280))),
              ],
            ),
          LoadMoreState.error => TextButton.icon(
              onPressed: _loadNextPage,
              icon: const Icon(Icons.error_outline, size: 18),
              label: Text(_lastLoadError ?? '加载失败，点击重试'),
            ),
          LoadMoreState.noMore => Column(
              children: [
                Text(
                  widget.bookmarkedOnly ? '已展示全部收藏条目' : '本地候选池已滑到底部',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
                ),
                if (!widget.bookmarkedOnly)
                  TextButton.icon(
                    onPressed: _isRefilling
                        ? null
                        : () => triggerRemoteRefill(RefreshReason.loadMore),
                    icon: const Icon(Icons.auto_awesome, size: 16),
                    label: const Text('立即从平行信息源再拉一批'),
                  ),
              ],
            ),
          LoadMoreState.idle => const SizedBox(height: 16),
        },
      ),
    );
  }

  Widget _buildEmptyState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 64),
      children: [
        const Icon(Icons.eco_outlined, size: 54, color: XiaolvshuTheme.brandGreen),
        const SizedBox(height: 14),
        Text(
          widget.bookmarkedOnly ? '暂无收藏内容' : '候选池暂时为空',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          widget.bookmarkedOnly
              ? '在发现页点击卡片右下角书签即可收藏，并支持端侧 FTS5 全文搜索。'
              : '下拉或点击下方按钮，从已启用的平行信息源拉取并通过两级 AI 漏斗筛选资讯。',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280), height: 1.5),
        ),
        if (!widget.bookmarkedOnly) ...[
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _isRefilling
                ? null
                : () => triggerRemoteRefill(RefreshReason.coldStart),
            icon: const Icon(Icons.bolt_rounded),
            label: Text(_isRefilling ? '正在抓取并筛选...' : '立即拉取首批精选'),
          ),
        ],
      ],
    );
  }
}
