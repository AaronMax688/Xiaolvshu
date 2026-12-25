/// 内置 RSSHub 常用路由模板（用户只需配置公共/自建 RSSHub 域名即可订阅）
class RssHubTemplate {
  final String id;
  final String title;
  final String category;
  final String routeTemplate;
  final String? paramHint;
  final String description;

  const RssHubTemplate({
    required this.id,
    required this.title,
    required this.category,
    required this.routeTemplate,
    this.paramHint,
    required this.description,
  });

  bool get requiresParam => routeTemplate.contains('{');

  String buildUrl(String baseUrl, {String? paramValue}) {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    var route = routeTemplate;
    if (requiresParam && paramValue != null && paramValue.trim().isNotEmpty) {
      route = route.replaceAll(RegExp(r'\{[^}]+\}'), paramValue.trim());
    }
    if (!route.startsWith('/')) route = '/$route';
    return '$cleanBase$route';
  }
}

class RssHubTemplates {
  static const List<RssHubTemplate> builtin = [
    RssHubTemplate(
      id: 'zhihu_hot',
      title: '知乎热榜',
      category: '综合讨论',
      routeTemplate: '/zhihu/hot',
      description: '知乎实时热门讨论榜单',
    ),
    RssHubTemplate(
      id: '36kr_newsflashes',
      title: '36氪快讯',
      category: '科技商业',
      routeTemplate: '/36kr/newsflashes',
      description: '国内科技与创投实时快讯',
    ),
    RssHubTemplate(
      id: 'sspai_index',
      title: '少数派最新文章',
      category: '效率与数字生活',
      routeTemplate: '/sspai/index',
      description: '数字工具、效率方法与产品评测',
    ),
    RssHubTemplate(
      id: 'juejin_trending',
      title: '掘金每周热门',
      category: '开发工程',
      routeTemplate: '/juejin/trending/all/weekly',
      description: '中文开发者社区每周热门技术文',
    ),
    RssHubTemplate(
      id: 'bilibili_ranking',
      title: 'B站全站热门榜',
      category: '视频资讯',
      routeTemplate: '/bilibili/ranking/0/3/1',
      description: 'B站近 3 日全站热门内容',
    ),
    RssHubTemplate(
      id: 'bilibili_user',
      title: 'B站指定 UP 主投稿',
      category: '自定义订阅',
      routeTemplate: '/bilibili/user/video/{uid}',
      paramHint: '填写 UP 主 UID（例如 282994）',
      description: '订阅任意 B 站 UP 主最新动态',
    ),
    RssHubTemplate(
      id: 'weibo_user',
      title: '微博指定博主',
      category: '自定义订阅',
      routeTemplate: '/weibo/user/{uid}',
      paramHint: '填写博主 UID',
      description: '订阅指定微博账号最新发言',
    ),
    RssHubTemplate(
      id: 'github_trending_daily',
      title: 'GitHub 每日趋势',
      category: '开源生态',
      routeTemplate: '/github/trending/daily/any',
      description: '每日最受关注的开源项目',
    ),
  ];
}
