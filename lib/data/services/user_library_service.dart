import 'package:flutter/foundation.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/exceptions.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/app_database.dart';
import 'package:iwara_flow/data/models/user_library_models.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/auth_service.dart';

/// 本地个人片库服务：管理观看历史、收藏夹与关注的 UP 主。
class UserLibraryService extends ChangeNotifier {
  UserLibraryService(this._store);

  static const int maxHistoryCount = 200;

  final UserLibraryStore _store;
  final List<WatchHistoryEntry> _history = <WatchHistoryEntry>[];
  final List<FavoriteVideoEntry> _favorites = <FavoriteVideoEntry>[];
  final List<FollowedAuthorEntry> _follows = <FollowedAuthorEntry>[];
  bool _loaded = false;

  bool get isLoaded => _loaded;
  List<WatchHistoryEntry> get history =>
      List<WatchHistoryEntry>.unmodifiable(_history);
  List<FavoriteVideoEntry> get favorites =>
      List<FavoriteVideoEntry>.unmodifiable(_favorites);
  List<FollowedAuthorEntry> get followedAuthors =>
      List<FollowedAuthorEntry>.unmodifiable(_follows);

  Future<void> init() async {
    if (_loaded) return;
    final loaded = await Future.wait(<Future<dynamic>>[
      _store.loadWatchHistory(limit: maxHistoryCount),
      _store.loadFavorites(),
      _store.loadFollowedAuthors(),
    ]);
    _history
      ..clear()
      ..addAll(loaded[0] as List<WatchHistoryEntry>);
    _favorites
      ..clear()
      ..addAll(loaded[1] as List<FavoriteVideoEntry>);
    _follows
      ..clear()
      ..addAll(loaded[2] as List<FollowedAuthorEntry>);
    _loaded = true;
    notifyListeners();
  }

  Future<void> recordWatch(VideoItem video, IwaraSite site) async {
    if (video.id.trim().isEmpty) return;
    final entry = WatchHistoryEntry.fromVideo(video, site);
    _history.removeWhere((e) => e.videoId == entry.videoId);
    _history.insert(0, entry);
    if (_history.length > maxHistoryCount) {
      _history.removeRange(maxHistoryCount, _history.length);
    }
    notifyListeners();
    await _store.upsertWatchHistory(entry);
    await _store.trimWatchHistory(maxHistoryCount);
  }

  Future<void> removeHistory(String videoId) async {
    _history.removeWhere((e) => e.videoId == videoId);
    notifyListeners();
    await _store.deleteWatchHistory(videoId);
  }

  Future<void> clearHistory() async {
    if (_history.isEmpty) return;
    _history.clear();
    notifyListeners();
    await _store.clearWatchHistory();
  }

  bool isFavorite(String videoId) {
    return _favorites.any((e) => e.videoId == videoId);
  }

  Future<bool> toggleFavorite(VideoItem video, IwaraSite site) async {
    if (video.id.trim().isEmpty) return false;
    final existingIdx = _favorites.indexWhere((e) => e.videoId == video.id);
    if (existingIdx != -1) {
      _favorites.removeAt(existingIdx);
      notifyListeners();
      await _store.deleteFavorite(video.id);
      return false;
    }
    final entry = FavoriteVideoEntry.fromVideo(video, site);
    _favorites.insert(0, entry);
    notifyListeners();
    await _store.upsertFavorite(entry);
    return true;
  }

  bool isFollowing(String authorId) {
    if (authorId.trim().isEmpty) return false;
    return _follows.any((e) => e.authorId == authorId);
  }

  IwaraApiClient? _api;
  AuthService? _auth;
  int _remoteFollowRevision = 0;
  String? _lastFollowSyncError;
  int get remoteFollowRevision => _remoteFollowRevision;
  String? get lastFollowSyncError => _lastFollowSyncError;

  List<FollowedAuthorEntry> followedAuthorsForSite(IwaraSite site) =>
      _follows.where((e) => e.site == site).toList(growable: false);

  void bindRemoteSync({IwaraApiClient? apiClient, AuthService? authService}) {
    _api = apiClient;
    _auth = authService;
  }

  Future<void> mergeFollowedAuthors(
    List<IwaraUser> authors,
    IwaraSite site,
  ) async {
    final known = _follows.map((entry) => entry.authorId).toSet();
    final entries = [
      for (final author in authors)
        if (author.id.isNotEmpty && known.add(author.id))
          FollowedAuthorEntry.fromUser(author, site),
    ];
    if (entries.isEmpty) return;
    _follows.addAll(entries);
    _remoteFollowRevision++;
    notifyListeners();
    for (final entry in entries) {
      await _store.upsertFollowedAuthor(entry);
    }
  }

  /// 将双向同步结果应用到本地关注列表：移除云端已取关项、拉取新增项并刷新资料字段。
  Future<void> applySyncedFollowing({
    required List<IwaraUser> cloudAuthors,
    required Set<String> removeAuthorIds,
    required IwaraSite site,
  }) async {
    for (final id in removeAuthorIds) {
      final before = _follows.length;
      _follows.removeWhere((e) => e.authorId == id && e.site == site);
      if (_follows.length != before) {
        await _store.deleteFollowedAuthor(id);
      }
    }

    for (final author in cloudAuthors) {
      final id = author.id.trim();
      if (id.isEmpty) continue;
      final existingIdx = _follows.indexWhere((e) => e.authorId == id);
      if (existingIdx != -1) {
        final existing = _follows[existingIdx];
        final incomingName = author.name.trim();
        final incomingUsername = author.username.trim();
        final incomingAvatarId = author.avatar?.id.trim() ?? '';
        final incomingAvatarName = author.avatar?.name.trim() ?? '';
        final updated = FollowedAuthorEntry(
          authorId: existing.authorId,
          name: incomingName.isNotEmpty ? incomingName : existing.name,
          username: incomingUsername.isNotEmpty
              ? incomingUsername
              : existing.username,
          avatarId: incomingAvatarId.isNotEmpty
              ? incomingAvatarId
              : existing.avatarId,
          avatarName: incomingAvatarName.isNotEmpty
              ? incomingAvatarName
              : existing.avatarName,
          site: site,
          followedAt: existing.followedAt,
        );
        final changed = updated.name != existing.name ||
            updated.username != existing.username ||
            updated.avatarId != existing.avatarId ||
            updated.avatarName != existing.avatarName ||
            updated.site != existing.site;
        if (changed) {
          _follows[existingIdx] = updated;
          await _store.upsertFollowedAuthor(updated);
        }
      } else {
        final entry = FollowedAuthorEntry.fromUser(author, site);
        _follows.add(entry);
        await _store.upsertFollowedAuthor(entry);
      }
    }

    _remoteFollowRevision++;
    notifyListeners();
  }

  Future<void> _syncFollow(String id, IwaraSite site, bool follow) async {
    _lastFollowSyncError = null;
    if (_auth?.isLoggedIn != true || _api == null) return;
    try {
      if (follow) {
        await _api!.followUser(id, site: site);
      } else {
        await _api!.unfollowUser(id, site: site);
      }
      await _auth?.recordCloudFollowState(site, id, follow);
      _remoteFollowRevision++;
      notifyListeners();
    } on CloudflareChallengeException {
      _lastFollowSyncError = '云端关注同步失败（需人机验证），已暂存本地';
      notifyListeners();
    } on IwaraApiException catch (e) {
      if ((follow && e.statusCode == 409) || (!follow && e.statusCode == 404)) {
        await _auth?.recordCloudFollowState(site, id, follow);
        _remoteFollowRevision++;
        notifyListeners();
        return;
      }
      _lastFollowSyncError = '云端关注同步失败，已暂存本地：${e.message}';
      notifyListeners();
    } catch (_) {
      _lastFollowSyncError = '云端关注同步失败，已暂存本地（下次同步自动重试）';
      notifyListeners();
    }
  }

  Future<bool> toggleFollow(IwaraUser author, IwaraSite site) async {
    final key = author.id.trim().isNotEmpty
        ? author.id.trim()
        : author.username.trim();
    if (key.isEmpty) return false;
    final normalizedAuthor = IwaraUser(
      id: key,
      name: author.name,
      username: author.username,
      avatar: author.avatar,
      role: author.role,
      premium: author.premium,
    );
    final existingIdx = _follows.indexWhere((e) => e.authorId == key);
    if (existingIdx != -1) {
      _follows.removeAt(existingIdx);
      notifyListeners();
      await _store.deleteFollowedAuthor(key);
      await _syncFollow(key, site, false);
      return false;
    }
    final entry = FollowedAuthorEntry.fromUser(normalizedAuthor, site);
    _follows.insert(0, entry);
    notifyListeners();
    await _store.upsertFollowedAuthor(entry);
    await _syncFollow(key, site, true);
    return true;
  }
}
