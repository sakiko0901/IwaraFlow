import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/exceptions.dart';
import 'package:iwara_flow/core/network/x_version_signer.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/data/models/comment.dart';
import 'package:iwara_flow/data/models/image_post.dart';
import 'package:iwara_flow/data/models/timeline_filter.dart';
import 'package:iwara_flow/data/models/user_profile.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/models/video_source.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 封装新版 Iwara REST API、视频流签名、代理配置与用户会话 Cookie 同步。
class IwaraApiClient {
  IwaraApiClient({
    required SettingsStore settings,
    Dio? dio,
    CookieJar? cookieJar,
  }) : _settings = settings,
       _ownsDio = dio == null,
       _cookieJar = cookieJar ?? CookieJar(),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 25),
               sendTimeout: const Duration(seconds: 15),
               headers: const <String, dynamic>{
                 'Accept': 'application/json, text/plain, */*',
               },
             ),
           ) {
    if (_ownsDio) {
      _dio.interceptors.add(CookieManager(_cookieJar));
      _configureHttpAdapter();
      _lastAppliedProxy = _settings.proxyAddress;
      _settings.addListener(_onSettingsChanged);
    }
  }

  /// 初始化带持久化 CookieJar 的客户端实例。
  static Future<IwaraApiClient> create({
    required SettingsStore settings,
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final cookiePath = p.join(supportDir.path, 'cookies');
    await Directory(cookiePath).create(recursive: true);
    final jar = PersistCookieJar(storage: FileStorage(cookiePath));
    final client = IwaraApiClient(settings: settings, cookieJar: jar);
    await client.refreshCachedCookieHeader();
    return client;
  }

  final SettingsStore _settings;
  final bool _ownsDio;
  final CookieJar _cookieJar;
  final Dio _dio;
  String _lastAppliedProxy = '';
  String _cachedCookieHeader = '';

  Dio get rawDio => _dio;

  void _onSettingsChanged() {
    if (!_ownsDio) return;
    if (_settings.proxyAddress != _lastAppliedProxy) {
      _lastAppliedProxy = _settings.proxyAddress;
      _dio.httpClientAdapter.close();
      _configureHttpAdapter();
    }
  }

  HttpClientAdapter _buildIoAdapter() {
    return IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        final proxy = _settings.proxyAddress.trim();
        if (proxy.isNotEmpty) {
          client.findProxy = (Uri _) => 'PROXY $proxy; DIRECT';
        }
        return client;
      },
    );
  }

  void _configureHttpAdapter() {
    final hasProxy = _settings.proxyAddress.trim().isNotEmpty;
    if (!hasProxy && (Platform.isAndroid || Platform.isIOS)) {
      _dio.httpClientAdapter = NativeAdapter(
        createFallbackAdapter: (_, _) => _buildIoAdapter(),
      );
      return;
    }
    _dio.httpClientAdapter = _buildIoAdapter();
  }

  void dispose() {
    if (_ownsDio) {
      _settings.removeListener(_onSettingsChanged);
    }
  }

  Map<String, String> _siteHeaders(IwaraSite? site) {
    final targetSite = site ?? _settings.site;
    return <String, String>{
      ...targetSite.requestHeaders,
      'User-Agent': _settings.userAgent,
      'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
    };
  }

  Uri _apiUri(String path) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('${_settings.effectiveApiBaseUrl}$normalizedPath');
  }

  String? Function()? _accessTokenProvider;
  Future<String?> Function()? _tokenRefresher;
  void configureAuth({
    String? Function()? accessTokenProvider,
    Future<String?> Function()? tokenRefresher,
  }) {
    _accessTokenProvider = accessTokenProvider;
    _tokenRefresher = tokenRefresher;
  }

  Future<Response<dynamic>> _get(
    Uri uri, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? extraHeaders,
    IwaraSite? site,
    CancelToken? cancelToken,
    bool attachAuth = true,
  }) => _request(
    'GET',
    uri,
    queryParameters: queryParameters,
    extraHeaders: extraHeaders,
    site: site,
    cancelToken: cancelToken,
    attachAuth: attachAuth,
  );

  Future<Response<dynamic>> _post(
    Uri uri, {
    Object? data,
    Map<String, String>? extraHeaders,
    IwaraSite? site,
    CancelToken? cancelToken,
    bool attachAuth = true,
    bool allowAuthRefresh = true,
  }) => _request(
    'POST',
    uri,
    data: data,
    extraHeaders: extraHeaders,
    site: site,
    cancelToken: cancelToken,
    attachAuth: attachAuth,
    allowAuthRefresh: allowAuthRefresh,
  );

  Future<Response<dynamic>> _put(
    Uri uri, {
    Object? data,
    Map<String, String>? extraHeaders,
    IwaraSite? site,
    CancelToken? cancelToken,
    bool attachAuth = true,
    bool allowAuthRefresh = true,
  }) => _request(
    'PUT',
    uri,
    data: data,
    extraHeaders: extraHeaders,
    site: site,
    cancelToken: cancelToken,
    attachAuth: attachAuth,
    allowAuthRefresh: allowAuthRefresh,
  );

  Future<Response<dynamic>> _delete(
    Uri uri, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) => _request('DELETE', uri, site: site, cancelToken: cancelToken);

  Future<Response<dynamic>> _request(
    String method,
    Uri uri, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? extraHeaders,
    IwaraSite? site,
    CancelToken? cancelToken,
    bool attachAuth = true,
    bool allowAuthRefresh = true,
  }) async {
    final apiHost = Uri.parse(_settings.effectiveApiBaseUrl).host;
    final headers = <String, String>{..._siteHeaders(site), ...?extraHeaders};
    final canAuthenticate =
        attachAuth &&
        uri.host == apiHost &&
        !headers.keys.any((key) => key.toLowerCase() == 'authorization');
    final access = canAuthenticate ? _accessTokenProvider?.call() : null;
    if (access != null && access.isNotEmpty) {
      headers['Authorization'] = 'Bearer $access';
    }
    final sanitizedQuery = queryParameters == null
        ? null
        : (Map<String, dynamic>.from(queryParameters)
            ..removeWhere((_, value) => value == null || value == ''));

    try {
      final response = await _dio.requestUri<dynamic>(
        uri.replace(
          queryParameters: sanitizedQuery == null || sanitizedQuery.isEmpty
              ? uri.queryParameters.isEmpty
                    ? null
                    : uri.queryParameters
              : <String, String>{
                  ...uri.queryParameters,
                  for (final entry in sanitizedQuery.entries)
                    entry.key: entry.value.toString(),
                },
        ),
        data: data,
        options: Options(
          method: method,
          headers: headers,
          followRedirects:
              !headers.containsKey('Authorization') && data == null,
        ),
        cancelToken: cancelToken,
      );

      if (_isCloudflareChallenge(response)) {
        throw CloudflareChallengeException(uri);
      }

      if ((response.statusCode ?? 0) >= 400) {
        throw DioException.badResponse(
          statusCode: response.statusCode!,
          requestOptions: response.requestOptions,
          response: response,
        );
      }
      await _refreshCachedCookiesQuietly(uri);
      return response;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        rethrow;
      }
      final res = e.response;
      if (res != null && _isCloudflareChallenge(res)) {
        throw CloudflareChallengeException(uri);
      }
      if (res?.statusCode == 401 &&
          canAuthenticate &&
          allowAuthRefresh &&
          _tokenRefresher != null &&
          uri.host == Uri.parse(_settings.effectiveApiBaseUrl).host) {
        final current = _accessTokenProvider?.call();
        final next = current != null && current != access
            ? current
            : await _tokenRefresher!();
        if (next != null &&
            next.isNotEmpty &&
            uri.host == Uri.parse(_settings.effectiveApiBaseUrl).host) {
          return _request(
            method,
            uri,
            data: data,
            queryParameters: queryParameters,
            extraHeaders: {...?extraHeaders, 'Authorization': 'Bearer $next'},
            site: site,
            cancelToken: cancelToken,
            allowAuthRefresh: false,
          );
        }
      }
      throw IwaraApiException(
        _extractErrorMessage(e),
        statusCode: res?.statusCode,
        cause: e,
      );
    }
  }

  bool _isCloudflareChallenge(Response<dynamic> response) {
    final cfMitigated =
        response.headers.value('cf-mitigated')?.toLowerCase() ?? '';
    if (cfMitigated == 'challenge') {
      return true;
    }
    final data = response.data;
    if (data is String) {
      if (data.contains('Just a moment...') ||
          data.contains('cf_chl_opt') ||
          data.contains('/cdn-cgi/challenge-platform/')) {
        return true;
      }
    }
    return false;
  }

  String _localizeApiError(String code, int? statusCode) {
    switch (code.trim()) {
      case 'errors.invalidLogin':
        return '邮箱/用户名或密码错误';
      case 'errors.invalidCaptcha':
        return '需要人机验证，请尝试使用网页登录';
      case 'errors.invalidToken':
        return '登录态已过期，请重新登录';
      case 'errors.rulesNotAccepted':
        return '请先同意社区评论规范后再发送';
      case 'errors.commentTooShort':
      case 'errors.bodyTooShort':
        return '评论内容过短';
      case 'errors.commentTooLong':
      case 'errors.bodyTooLong':
        return '评论内容超出长度限制';
      case 'errors.invalidName':
        return '昵称格式不符合要求';
      case 'errors.serverError':
        return '服务器内部错误 (${statusCode ?? 500})';
      case 'errors.notFound':
        return '请求的资源不存在 (${statusCode ?? 404})';
      case 'errors.badRequest':
        return '请求参数无效 (${statusCode ?? 400})';
      case 'errors.unauthorized':
        return '未授权或登录态已失效 (${statusCode ?? 401})';
      case 'errors.forbidden':
        return '访问被拒绝 (${statusCode ?? 403})';
      case 'errors.tooManyRequests':
        return '请求过于频繁，请稍后再试 (${statusCode ?? 429})';
      default:
        return statusCode != null ? '$code (HTTP $statusCode)' : code;
    }
  }

  String _extractErrorMessage(DioException e) {
    final data = e.response?.data;
    final statusCode = e.response?.statusCode;
    if (data is Map) {
      final msg = data['message']?.toString();
      if (msg != null && msg.isNotEmpty) {
        return _localizeApiError(msg, statusCode);
      }
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '网络请求超时，请检查连接或代理设置';
      case DioExceptionType.connectionError:
        return '无法连接到服务器，请检查网络、代理或镜像地址';
      case DioExceptionType.badCertificate:
        return 'SSL 证书校验失败';
      case DioExceptionType.badResponse:
        return '服务器返回错误 ($statusCode)';
      default:
        return e.message ?? '请求失败';
    }
  }

  String _token(dynamic data, String field) {
    final token = data is Map ? data[field] : null;
    if (token is! String || token.trim().isEmpty) {
      throw IwaraApiException('登录响应缺少令牌');
    }
    return token.trim();
  }

  Future<String> loginWithCredentials({
    required String email,
    required String password,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _post(
      _apiUri('/user/login'),
      data: {'email': email, 'password': password},
      attachAuth: false,
      allowAuthRefresh: false,
      site: site,
      cancelToken: cancelToken,
    );
    return _token(response.data, 'token');
  }

  Future<String> refreshAccessToken(
    String refreshToken, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _post(
      _apiUri('/user/token'),
      extraHeaders: {'Authorization': 'Bearer $refreshToken'},
      attachAuth: false,
      allowAuthRefresh: false,
      site: site,
      cancelToken: cancelToken,
    );
    return _token(response.data, 'accessToken');
  }

  IwaraUser _parseUser(Map<String, dynamic> data) {
    final user = data['user'];
    return IwaraUser.fromJson(user is Map<String, dynamic> ? user : data);
  }

  Future<IwaraUser> fetchCurrentUser({
    String? accessTokenOverride,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/user'),
      extraHeaders: accessTokenOverride == null
          ? null
          : {'Authorization': 'Bearer $accessTokenOverride'},
      site: site,
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data is Map<String, dynamic>) {
      final user = _parseUser(data);
      if (user.id.isNotEmpty) return user;
    }
    throw IwaraApiException('账号信息响应格式无效');
  }

  Future<void> followUser(
    String userId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _post(
      _apiUri('/user/$userId/followers'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  Future<void> unfollowUser(
    String userId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _delete(
      _apiUri('/user/$userId/followers'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  Future<PageResult<IwaraUser>> fetchFollowing(
    String userId, {
    int page = 0,
    int limit = 36,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/user/$userId/following'),
      queryParameters: {'page': page, 'limit': limit},
      site: site,
      cancelToken: cancelToken,
    );
    return _parsePage(response.data, page, limit, _parseUser);
  }

  /// 获取指定用户名的完整个人主页资料。
  Future<UserProfile> fetchUserProfile(
    String username, {
    String? accessTokenOverride,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final normalized = username.trim();
    if (normalized.isEmpty) {
      throw IwaraApiException('用户名为空，无法读取主页资料');
    }
    final response = await _get(
      _apiUri('/profile/${Uri.encodeComponent(normalized)}'),
      extraHeaders: accessTokenOverride == null
          ? null
          : {'Authorization': 'Bearer $accessTokenOverride'},
      site: site,
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw IwaraApiException('用户主页响应格式无效');
    }
    return UserProfile.fromJson(data);
  }

  /// 更新当前账号的昵称或个人简介。
  Future<IwaraUser?> updateUserProfile({
    required String userId,
    String? name,
    String? body,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final payload = <String, dynamic>{
      if (name != null) 'name': name.trim(),
      if (body != null) 'body': body.trim(),
    };
    if (payload.isEmpty) return null;
    final response = await _put(
      _apiUri('/user/${Uri.encodeComponent(userId.trim())}'),
      data: payload,
      site: site,
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data is Map<String, dynamic>) {
      final parsed = _parseUser(data);
      if (parsed.id.isNotEmpty) return parsed;
    }
    return null;
  }

  /// 关键词搜索图库（`type` 必须为复数 `images`，排序必须使用 `SearchSort`）。
  Future<PageResult<ImagePostItem>> searchImages({
    required String query,
    int page = 0,
    int limit = 24,
    SearchSort sort = SearchSort.relevance,
    List<String> tags = const <String>[],
    ContentRating rating = ContentRating.all,
    TimelineFilter? timeline,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final effectiveQuery = buildSearchQuery(
      query,
      tags: tags,
      rating: rating,
      timeline: timeline,
    );
    final response = await _get(
      _apiUri('/search'),
      queryParameters: <String, dynamic>{
        'type': 'images',
        'query': effectiveQuery,
        'page': page,
        'limit': limit,
        'sort': sort.apiValue,
      },
      site: site,
      cancelToken: cancelToken,
    );
    return _parsePage(response.data, page, limit, ImagePostItem.fromJson);
  }

  /// 获取相关推荐图片。
  Future<PageResult<ImagePostItem>> fetchRelatedImages(
    String imageId, {
    int page = 0,
    int limit = 12,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/image/$imageId/related'),
      queryParameters: <String, dynamic>{'page': page, 'limit': limit},
      site: site,
      cancelToken: cancelToken,
    );
    return _parsePage(response.data, page, limit, ImagePostItem.fromJson);
  }

  /// 获取图集评论列表。
  Future<PageResult<CommentItem>> fetchImageComments(
    String imageId, {
    String? parentId,
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final normalizedParent = parentId?.trim();
    final response = await _get(
      _apiUri('/image/$imageId/comments'),
      queryParameters: <String, dynamic>{
        'page': page,
        'limit': limit,
        if (normalizedParent != null && normalizedParent.isNotEmpty)
          'parent': normalizedParent,
      },
      site: site,
      cancelToken: cancelToken,
    );
    return _parseCommentPage(response.data, fallbackPage: page, fallbackLimit: limit);
  }

  /// 发表视频评论或回复。
  Future<CommentItem> postVideoComment(
    String videoId, {
    required String body,
    String? parentId,
    bool rulesAgreement = true,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final trimmedParent = parentId?.trim();
    final response = await _post(
      _apiUri('/video/$videoId/comments'),
      data: <String, dynamic>{
        'body': body.trim(),
        'rulesAgreement': rulesAgreement,
        if (trimmedParent != null && trimmedParent.isNotEmpty)
          'parent': trimmedParent,
      },
      site: site,
      cancelToken: cancelToken,
    );
    return _parseSingleComment(response.data);
  }

  /// 发表图片评论或回复。
  Future<CommentItem> postImageComment(
    String imageId, {
    required String body,
    String? parentId,
    bool rulesAgreement = true,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final trimmedParent = parentId?.trim();
    final response = await _post(
      _apiUri('/image/$imageId/comments'),
      data: <String, dynamic>{
        'body': body.trim(),
        'rulesAgreement': rulesAgreement,
        if (trimmedParent != null && trimmedParent.isNotEmpty)
          'parent': trimmedParent,
      },
      site: site,
      cancelToken: cancelToken,
    );
    return _parseSingleComment(response.data);
  }

  /// 编辑自己发表的评论。
  Future<CommentItem> editComment(
    String commentId, {
    required String body,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _put(
      _apiUri('/comment/${Uri.encodeComponent(commentId.trim())}'),
      data: <String, dynamic>{'body': body.trim()},
      site: site,
      cancelToken: cancelToken,
    );
    return _parseSingleComment(response.data);
  }

  /// 取消点赞视频。
  Future<void> unlikeVideo(
    String videoId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _delete(
      _apiUri('/video/${Uri.encodeComponent(videoId.trim())}/like'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  /// 点赞视频。
  Future<void> likeVideo(
    String videoId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _post(
      _apiUri('/video/${Uri.encodeComponent(videoId.trim())}/like'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  /// 点赞图片。
  Future<void> likeImage(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _post(
      _apiUri('/image/${Uri.encodeComponent(imageId.trim())}/like'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  /// 取消点赞图片。
  Future<void> unlikeImage(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _delete(
      _apiUri('/image/${Uri.encodeComponent(imageId.trim())}/like'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  /// 删除自己发表的评论。
  Future<void> deleteComment(
    String commentId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    await _delete(
      _apiUri('/comment/${Uri.encodeComponent(commentId.trim())}'),
      site: site,
      cancelToken: cancelToken,
    );
  }

  CommentItem _parseSingleComment(dynamic data) {
    if (data is Map<String, dynamic>) {
      final nested = data['comment'];
      return CommentItem.fromJson(
        nested is Map<String, dynamic> ? nested : data,
      );
    }
    return const CommentItem(id: '');
  }

  PageResult<CommentItem> _parseCommentPage(
    dynamic data, {
    required int fallbackPage,
    required int fallbackLimit,
  }) {
    if (data is! Map<String, dynamic>) {
      throw IwaraApiException('评论列表响应格式无效');
    }
    final rawResults = data['results'];
    final items = rawResults is List
        ? rawResults
              .whereType<Map<String, dynamic>>()
              .map(CommentItem.fromJson)
              .where((c) => c.id.isNotEmpty)
              .toList()
        : const <CommentItem>[];

    return PageResult<CommentItem>(
      page: (data['page'] as num?)?.toInt() ?? fallbackPage,
      limit: (data['limit'] as num?)?.toInt() ?? fallbackLimit,
      count: (data['count'] as num?)?.toInt() ?? items.length,
      results: items,
    );
  }

  Future<ImagePostItem> fetchImageDetail(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/image/$imageId'),
      site: site,
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) throw IwaraApiException('图片详情响应格式无效');
    return ImagePostItem.fromJson(data);
  }

  PageResult<T> _parsePage<T>(
    dynamic data,
    int page,
    int limit,
    T Function(Map<String, dynamic>) parse,
  ) {
    if (data is! Map<String, dynamic>) throw IwaraApiException('列表响应格式无效');
    final raw = data['results'];
    final items = raw is List
        ? raw
              .whereType<Map<String, dynamic>>()
              .map(parse)
              .where(
                (item) => switch (item) {
                  IwaraUser u => u.id.isNotEmpty,
                  ImagePostItem i => i.id.isNotEmpty,
                  _ => true,
                },
              )
              .toList()
        : <T>[];
    return PageResult<T>(
      page: int.tryParse('${data['page']}') ?? page,
      limit: int.tryParse('${data['limit']}') ?? limit,
      count: int.tryParse('${data['count']}') ?? items.length,
      results: items,
    );
  }

  /// 获取图片列表。
  Future<PageResult<ImagePostItem>> fetchImages({
    int page = 0,
    int limit = 24,
    VideoSort sort = VideoSort.trending,
    ContentRating rating = ContentRating.all,
    List<String> tags = const <String>[],
    String? date,
    String? userId,
    bool subscribed = false,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit,
      'sort': sort.apiValue,
      if (subscribed) 'subscribed': 'true',
      if (rating.apiValue != null) 'rating': rating.apiValue,
      if (tags.isNotEmpty) 'tags': tags.join(','),
      if (date != null && date.isNotEmpty) 'date': date,
      if (userId != null && userId.isNotEmpty) 'user': userId,
    };

    final response = await _get(
      _apiUri('/images'),
      queryParameters: query,
      site: site,
      cancelToken: cancelToken,
    );
    return _parsePage(response.data, page, limit, ImagePostItem.fromJson);
  }

  /// 获取视频发现/列表页。
  Future<PageResult<VideoItem>> fetchVideos({
    int page = 0,
    int limit = 24,
    VideoSort sort = VideoSort.trending,
    ContentRating rating = ContentRating.all,
    List<String> tags = const <String>[],
    String? date,
    String? userId,
    String? excludeVideoId,
    bool subscribed = false,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit,
      'sort': sort.apiValue,
      if (subscribed) 'subscribed': 'true',
      if (rating.apiValue != null) 'rating': rating.apiValue,
      if (tags.isNotEmpty) 'tags': tags.join(','),
      if (date != null && date.isNotEmpty) 'date': date,
      if (userId != null && userId.isNotEmpty) 'user': userId,
      if (excludeVideoId != null && excludeVideoId.isNotEmpty)
        'exclude': excludeVideoId,
    };

    final response = await _get(
      _apiUri('/videos'),
      queryParameters: query,
      site: site,
      cancelToken: cancelToken,
    );
    return _parseVideoPage(
      response.data,
      fallbackPage: page,
      fallbackLimit: limit,
    );
  }

  /// 获取单个视频详情（含 `fileUrl`）。
  Future<VideoItem> fetchVideoDetail(
    String videoId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/video/$videoId'),
      site: site,
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw IwaraApiException('视频详情响应格式无效');
    }
    return VideoItem.fromJson(data);
  }

  /// 获取相关推荐视频。
  Future<PageResult<VideoItem>> fetchRelatedVideos(
    String videoId, {
    int page = 0,
    int limit = 12,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/video/$videoId/related'),
      queryParameters: <String, dynamic>{'page': page, 'limit': limit},
      site: site,
      cancelToken: cancelToken,
    );
    return _parseVideoPage(
      response.data,
      fallbackPage: page,
      fallbackLimit: limit,
    );
  }

  /// 获取视频评论列表（传 `parentId` 时拉取指定父评论下的回复）。
  Future<PageResult<CommentItem>> fetchVideoComments(
    String videoId, {
    String? parentId,
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final normalizedParent = parentId?.trim();
    final response = await _get(
      _apiUri('/video/$videoId/comments'),
      queryParameters: <String, dynamic>{
        'page': page,
        'limit': limit,
        if (normalizedParent != null && normalizedParent.isNotEmpty)
          'parent': normalizedParent,
      },
      site: site,
      cancelToken: cancelToken,
    );

    return _parseCommentPage(
      response.data,
      fallbackPage: page,
      fallbackLimit: limit,
    );
  }

  /// 组装 Iwara `/search` 查询串：自由文本必须在 `{...}` 过滤块之前。
  static String buildSearchQuery(
    String query, {
    List<String> tags = const <String>[],
    ContentRating rating = ContentRating.all,
    TimelineFilter? timeline,
  }) {
    final parts = <String>[];
    final trimmed = query.trim();
    if (trimmed.isNotEmpty) {
      parts.add(trimmed);
    }
    for (final rawTag in tags) {
      final sanitized = rawTag.trim().replaceAll(RegExp(r'[\s,\[\]\{\}]'), '');
      if (sanitized.isNotEmpty) {
        parts.add('{tags:[$sanitized]}');
      }
    }
    final ratingValue = rating.apiValue;
    if (ratingValue != null &&
        ratingValue.isNotEmpty &&
        !trimmed.contains('{rating')) {
      parts.add('{rating=$ratingValue}');
    }
    final dateBlock = timeline?.searchQueryBlock;
    if (dateBlock != null &&
        dateBlock.isNotEmpty &&
        !trimmed.contains('{date')) {
      parts.add(dateBlock);
    }
    return parts.join(' ');
  }

  /// 关键词搜索视频。
  Future<PageResult<VideoItem>> searchVideos({
    required String query,
    int page = 0,
    int limit = 24,
    SearchSort sort = SearchSort.relevance,
    List<String> tags = const <String>[],
    ContentRating rating = ContentRating.all,
    TimelineFilter? timeline,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final effectiveQuery = buildSearchQuery(
      query,
      tags: tags,
      rating: rating,
      timeline: timeline,
    );
    final response = await _get(
      _apiUri('/search'),
      queryParameters: <String, dynamic>{
        'type': 'videos',
        'query': effectiveQuery,
        'page': page,
        'limit': limit,
        'sort': sort.apiValue,
      },
      site: site,
      cancelToken: cancelToken,
    );
    return _parseVideoPage(
      response.data,
      fallbackPage: page,
      fallbackLimit: limit,
    );
  }

  /// 从上游 `/tags` 拉取实时标签补全建议。
  Future<PageResult<TagItem>> fetchTags({
    String filter = '',
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final response = await _get(
      _apiUri('/tags'),
      queryParameters: <String, dynamic>{
        if (filter.trim().isNotEmpty) 'filter': filter.trim(),
        'page': page,
        'limit': limit,
      },
      site: site,
      cancelToken: cancelToken,
    );

    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw IwaraApiException('标签接口响应格式无效');
    }
    final rawList = data['results'];
    final items = rawList is List
        ? rawList
              .whereType<Map<String, dynamic>>()
              .map(TagItem.fromJson)
              .where((t) => t.id.isNotEmpty)
              .toList()
        : const <TagItem>[];

    return PageResult<TagItem>(
      page: (data['page'] as num?)?.toInt() ?? page,
      limit: (data['limit'] as num?)?.toInt() ?? limit,
      count: (data['count'] as num?)?.toInt() ?? items.length,
      results: items,
    );
  }

  /// 计算 `X-Version` 请求头并请求 `fileUrl` 解析视频各档清晰度直链。
  Future<List<VideoSource>> fetchVideoSources(
    String fileUrl, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    final normalized = XVersionSigner.normalizeUrl(fileUrl);
    if (normalized.isEmpty) {
      return const <VideoSource>[];
    }

    final uri = Uri.parse(normalized);
    final xVersion = XVersionSigner.calculate(
      normalized,
      salt: _settings.xVersionSalt,
    );

    final response = await _get(
      uri,
      attachAuth: false,
      extraHeaders: <String, String>{'X-Version': xVersion},
      site: site,
      cancelToken: cancelToken,
    );

    final data = response.data;
    if (data is! List) {
      throw IwaraApiException('视频源解析失败：未返回清晰的媒体列表');
    }

    final parsed = data
        .whereType<Map<String, dynamic>>()
        .map(VideoSource.fromJson)
        .where((s) => s.preferredPlayUrl.isNotEmpty)
        .toList();

    return sortSourcesByQuality(parsed);
  }

  /// 保存用户在交互式 WebView 验证后获取的 Cookie 与 User-Agent。
  Future<void> saveExternalCookies(
    Uri uri,
    List<Cookie> cookies, {
    String? userAgent,
  }) async {
    if (userAgent != null && userAgent.trim().isNotEmpty) {
      await _settings.setUserAgent(userAgent);
    }

    final apiUri = Uri.parse(_settings.effectiveApiBaseUrl);
    if (cookies.isNotEmpty) {
      final targetUris = <Uri>[
        if (uri.host.isNotEmpty)
          Uri(
            scheme: uri.scheme,
            host: uri.host,
            port: uri.hasPort ? uri.port : null,
          ),
        if (apiUri.host.isNotEmpty)
          Uri(
            scheme: apiUri.scheme,
            host: apiUri.host,
            port: apiUri.hasPort ? apiUri.port : null,
          ),
        Uri.parse(_settings.site.baseUrl),
        Uri.parse(IwaraConstants.imageBaseUrl),
        Uri.parse(IwaraConstants.fileBaseUrl),
      ];

      final seenHosts = <String>{};
      for (final target in targetUris) {
        if (target.host.isEmpty || !seenHosts.add(target.host)) continue;
        final cloned = cookies.where((c) => c.name.trim().isNotEmpty).map((c) {
          final copy = Cookie(c.name.trim(), c.value);
          copy.path = '/';
          copy.httpOnly = c.httpOnly;
          copy.secure = c.secure;
          copy.expires = c.expires;
          copy.maxAge = c.maxAge;
          final rawDomain = c.domain?.trim();
          if (rawDomain != null && rawDomain.isNotEmpty) {
            final bare = rawDomain.startsWith('.')
                ? rawDomain.substring(1)
                : rawDomain;
            if (target.host == bare || target.host.endsWith('.$bare')) {
              copy.domain = rawDomain;
            }
          }
          return copy;
        }).toList();

        if (cloned.isNotEmpty) {
          await _cookieJar.saveFromResponse(target, cloned);
        }
      }
    }

    await refreshCachedCookieHeader(uri: apiUri);
  }

  Future<void> clearCookies() async {
    await _cookieJar.deleteAll();
    _cachedCookieHeader = '';
  }

  Future<void> refreshCachedCookieHeader({Uri? uri}) async {
    final target = uri ?? Uri.parse(_settings.effectiveApiBaseUrl);
    await _refreshCachedCookiesQuietly(target);
  }

  Future<void> _refreshCachedCookiesQuietly(Uri uri) async {
    try {
      final cookies = await _cookieJar.loadForRequest(uri);
      _cachedCookieHeader = cookies
          .map((c) => '${c.name}=${c.value}')
          .join('; ');
    } catch (_) {}
  }

  /// 生成用于播放器 / 下载器的完整请求头（含 Cookie / Referer / UA）。
  Future<Map<String, String>> buildMediaHeaders({
    IwaraSite? site,
    Uri? targetUri,
  }) async {
    final target = targetUri ?? Uri.parse(IwaraConstants.fileBaseUrl);
    String cookieHeader = _cachedCookieHeader;
    try {
      final cookies = await _cookieJar.loadForRequest(target);
      if (cookies.isNotEmpty) {
        cookieHeader = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      }
    } catch (_) {}

    final targetSite = site ?? _settings.site;
    return <String, String>{
      'Referer': targetSite.baseUrl,
      'Origin': targetSite.baseUrl,
      'User-Agent': _settings.userAgent,
      if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
    };
  }

  /// 同步版媒体请求头（供图片卡片组件直接传入 `CachedNetworkImage.httpHeaders`）。
  Map<String, String> cachedMediaHeaders({IwaraSite? site}) {
    final targetSite = site ?? _settings.site;
    return <String, String>{
      'Referer': targetSite.baseUrl,
      'Origin': targetSite.baseUrl,
      'User-Agent': _settings.userAgent,
      if (_cachedCookieHeader.isNotEmpty) 'Cookie': _cachedCookieHeader,
    };
  }

  PageResult<VideoItem> _parseVideoPage(
    dynamic data, {
    required int fallbackPage,
    required int fallbackLimit,
  }) {
    if (data is! Map<String, dynamic>) {
      throw IwaraApiException('视频列表响应格式无效');
    }
    final rawResults = data['results'];
    final items = rawResults is List
        ? rawResults
              .whereType<Map<String, dynamic>>()
              .map(VideoItem.fromJson)
              .where((v) => v.id.isNotEmpty)
              .toList()
        : const <VideoItem>[];

    return PageResult<VideoItem>(
      page: (data['page'] as num?)?.toInt() ?? fallbackPage,
      limit: (data['limit'] as num?)?.toInt() ?? fallbackLimit,
      count: (data['count'] as num?)?.toInt() ?? items.length,
      results: items,
    );
  }
}
