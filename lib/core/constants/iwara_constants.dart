/// Iwara 站点、排序、分级与协议常量定义。
enum IwaraSite { main, ai }

extension IwaraSiteX on IwaraSite {
  String get host {
    switch (this) {
      case IwaraSite.main:
        return 'www.iwara.tv';
      case IwaraSite.ai:
        return 'www.iwara.ai';
    }
  }

  String get baseUrl {
    switch (this) {
      case IwaraSite.main:
        return 'https://www.iwara.tv';
      case IwaraSite.ai:
        return 'https://www.iwara.ai';
    }
  }

  String get label {
    switch (this) {
      case IwaraSite.main:
        return '主站';
      case IwaraSite.ai:
        return 'AI 站';
    }
  }

  String get storageKey => name;

  Map<String, String> get requestHeaders => <String, String>{
    'x-site': host,
    'Referer': baseUrl,
    'Origin': baseUrl,
  };
}

enum VideoSort { trending, date, likes, views, popularity }

extension VideoSortX on VideoSort {
  String get apiValue => name;

  String get label {
    switch (this) {
      case VideoSort.trending:
        return '热门';
      case VideoSort.date:
        return '最新';
      case VideoSort.likes:
        return '高赞';
      case VideoSort.views:
        return '播放量';
      case VideoSort.popularity:
        return '人气';
    }
  }
}

enum SearchSort { relevance, date, likes, views }

extension SearchSortX on SearchSort {
  String get apiValue => name;

  String get label {
    switch (this) {
      case SearchSort.relevance:
        return '相关度';
      case SearchSort.date:
        return '最新';
      case SearchSort.likes:
        return '高赞';
      case SearchSort.views:
        return '播放量';
    }
  }
}

enum ContentRating { all, general, ecchi }

extension ContentRatingX on ContentRating {
  String? get apiValue {
    switch (this) {
      case ContentRating.all:
        return null;
      case ContentRating.general:
        return 'general';
      case ContentRating.ecchi:
        return 'ecchi';
    }
  }

  String get label {
    switch (this) {
      case ContentRating.all:
        return '全部';
      case ContentRating.general:
        return '全年龄';
      case ContentRating.ecchi:
        return 'R18';
    }
  }
}

enum MediaContentType { videos, images }

extension MediaContentTypeX on MediaContentType {
  String get label => switch (this) {
    MediaContentType.videos => '视频',
    MediaContentType.images => '图片',
  };
}

class IwaraCategory {
  const IwaraCategory({required this.tagId, required this.label});
  final String tagId;
  final String label;
}

enum DiscoverFeedTab {
  recommended,
  following,
  trending,
  date,
  likes,
  views,
  popularity;

  VideoSort? get videoSort => switch (this) {
    recommended || following => null,
    _ => VideoSort.values.byName(name),
  };
  String get label => switch (this) {
    recommended => '推荐',
    following => '关注',
    _ => videoSort!.label,
  };
}

class IwaraConstants {
  static const String appVersion = '1.0.5';
  static const int appBuildNumber = 6;
  static const String githubOwner = 'sakiko0901';
  static const String githubRepo = 'IwaraFlow';
  static const String githubRepoUrl =
      'https://github.com/$githubOwner/$githubRepo';
  static const String githubLatestReleaseApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static const sidebarCategories = [
    IwaraCategory(tagId: 'ai_generated', label: 'AI 生成'),
    IwaraCategory(tagId: 'blender', label: 'Blender'),
    IwaraCategory(tagId: 'hmv', label: 'HMV'),
    IwaraCategory(tagId: 'honey_select', label: 'Honey Select'),
    IwaraCategory(tagId: 'koikatsu', label: '恋活'),
    IwaraCategory(tagId: 'mikumikudance', label: 'MikuMikuDance'),
    IwaraCategory(tagId: 'sfm', label: 'Source Filmmaker'),
    IwaraCategory(tagId: 'uncategorized', label: '未分类'),
    IwaraCategory(tagId: 'virt_a_mate', label: '虚拟伴侣'),
  ];

  const IwaraConstants._();

  static const String defaultApiBaseUrl = 'https://apiq.iwara.tv';
  static const String imageBaseUrl = 'https://i.iwara.tv';
  static const String fileBaseUrl = 'https://files.iwara.tv';

  /// 从新版官网前端提取的 `X-Version` 盐值，可在设置中手动覆盖。
  static const String defaultXVersionSalt = 'mSvL05GfEmeEmsEYfGCnVpEjYgTJraJN';

  /// 社区 MIT 开源标签词典 CDN（支持联网同步 3000+ 多语言标签）。
  static const String communityTagDictCdnUrl =
      'https://cdn.jsdelivr.net/gh/FoxSensei001/LoveIwara@master/tool/data/iwara_tags/iwara_tags.min.json';

  static const String bundledTagDictAsset = 'assets/data/tags_zh_en.json';

  static const List<String> qualityPriority = <String>[
    'Source',
    '720',
    '540',
    '360',
    'preview',
  ];

  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
}
