import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/exceptions.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/data/models/auth_session.dart';
import 'package:iwara_flow/data/models/user_profile.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';

/// 单次云端关注双向同步统计结果。
class FollowingSyncResult {
  const FollowingSyncResult({
    required this.totalCount,
    this.pulledCount = 0,
    this.pushedFollowCount = 0,
    this.pushedUnfollowCount = 0,
    this.removedLocalCount = 0,
    this.failedPushCount = 0,
  });

  final int totalCount;
  final int pulledCount;
  final int pushedFollowCount;
  final int pushedUnfollowCount;
  final int removedLocalCount;
  final int failedPushCount;
}

class AuthService extends ChangeNotifier {
  AuthService({
    required IwaraApiClient apiClient,
    required SettingsStore settings,
    UserLibraryService? userLibrary,
  }) : _api = apiClient,
       _settings = settings,
       _library = userLibrary;
  final IwaraApiClient _api;
  final SettingsStore _settings;
  final UserLibraryService? _library;
  Future<String?>? _refreshInFlight;
  int _generation = 0;
  bool _disposed = false;
  IwaraUser? _user;
  IwaraUser? get currentUser => _user;
  UserProfile? _profile;
  UserProfile? get currentProfile => _profile;
  bool get isLoggedIn =>
      _user != null &&
      (_settings.authAccessToken.isNotEmpty ||
          _settings.authRefreshToken.isNotEmpty);
  bool _busy = false, _syncing = false;
  bool get isBusy => _busy;
  bool get isSyncingFollowing => _syncing;
  String? _error;
  String? get lastError => _error;
  FollowingSyncResult? _lastFollowingSyncResult;
  FollowingSyncResult? get lastFollowingSyncResult => _lastFollowingSyncResult;

  String formatFollowingSyncSummary() {
    final r = _lastFollowingSyncResult;
    if (r == null) return '已同步关注列表';
    final details = <String>[
      if (r.pulledCount > 0) '新增 ${r.pulledCount}',
      if (r.pushedFollowCount + r.pushedUnfollowCount > 0)
        '上传 ${r.pushedFollowCount + r.pushedUnfollowCount}',
      if (r.removedLocalCount > 0) '移除 ${r.removedLocalCount}',
      if (r.failedPushCount > 0) '待重试 ${r.failedPushCount}',
    ];
    if (details.isEmpty) {
      return '已同步 ${r.totalCount} 位创作者';
    }
    return '已同步 ${r.totalCount} 位创作者（${details.join(' · ')}）';
  }

  Future<void> recordCloudFollowState(
    IwaraSite site,
    String authorId,
    bool followed,
  ) async {
    final userId = _user?.id.trim() ?? '';
    final targetId = authorId.trim();
    if (userId.isEmpty || targetId.isEmpty) return;
    final current = _settings.syncedFollowingIds(site, userId);
    if (followed) {
      current.add(targetId);
    } else {
      current.remove(targetId);
    }
    await _settings.setSyncedFollowingIds(site, userId, current);
  }
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    _api.configureAuth(
      accessTokenProvider: () => _settings.authAccessToken,
      tokenRefresher: () => ensureValidAccessToken(forceRefresh: true),
    );
    if (_settings.authUserJson.isNotEmpty) {
      try {
        final user = IwaraUser.fromJson(
          jsonDecode(_settings.authUserJson) as Map<String, dynamic>,
        );
        if (user.id.isNotEmpty) _user = user;
      } catch (_) {
        _user = null;
      }
    }
    if (_settings.authProfileJson.isNotEmpty) {
      try {
        final profile = UserProfile.fromJson(
          jsonDecode(_settings.authProfileJson) as Map<String, dynamic>,
        );
        if (profile.user.id.isNotEmpty) _profile = profile;
      } catch (_) {
        _profile = null;
      }
    }
    _notify();
    try {
      final access = await ensureValidAccessToken();
      if (access != null && (_user == null || _profile == null)) {
        await refreshProfile();
      }
    } catch (_) {
      /* Keep the cached profile available offline. */
    }
  }

  Future<String?> ensureValidAccessToken({bool forceRefresh = false}) async {
    final access = _settings.authAccessToken;
    if (!forceRefresh && !isJwtExpired(access)) return access;
    if (_settings.authRefreshToken.isEmpty) {
      if (access.isNotEmpty) await logout();
      return null;
    }
    return _refreshInFlight ??= _refresh(
      _generation,
    ).whenComplete(() => _refreshInFlight = null);
  }

  Future<String?> _refresh(int generation) async {
    try {
      final token = await _api.refreshAccessToken(_settings.authRefreshToken);
      if (generation != _generation) return null;
      await _settings.setAuthAccessToken(token);
      return generation == _generation ? token : null;
    } on CloudflareChallengeException {
      rethrow;
    } on IwaraApiException catch (e) {
      if (e.statusCode != 401) rethrow;
      if (generation == _generation) await logout();
      return null;
    }
  }

  Future<bool> loginWithPassword({
    required String email,
    required String password,
  }) => _login(() async {
    final refresh = await _api.loginWithCredentials(
      email: email.trim(),
      password: password,
    );
    return (refresh, await _api.refreshAccessToken(refresh));
  });
  Future<bool> loginWithToken({
    required String token,
    bool isAccessToken = false,
  }) => _login(() async {
    final value = token.trim();
    if (value.isEmpty) throw IwaraApiException('未检测到登录令牌');
    if (!isAccessToken) {
      try {
        return (value, await _api.refreshAccessToken(value));
      } on CloudflareChallengeException {
        rethrow;
      } on IwaraApiException {
        /* Validate as a possible access token below. */
      }
    }
    return ('', value);
  });

  IwaraUser _mergeUserWithProfile(IwaraUser base, UserProfile? profile) {
    if (profile == null) return base;
    final pUser = profile.user;
    return base.copyWith(
      name: base.name.trim().isNotEmpty ? base.name : pUser.name,
      username: base.username.trim().isNotEmpty
          ? base.username
          : pUser.username,
      avatar: base.avatar ?? pUser.avatar,
      role: base.role.isNotEmpty ? base.role : pUser.role,
      premium: base.premium || pUser.premium,
      createdAt: base.createdAt ?? pUser.createdAt ?? profile.createdAt,
      seenAt: base.seenAt ?? pUser.seenAt ?? profile.seenAt,
    );
  }

  Future<UserProfile?> _loadProfileQuietly(
    IwaraUser user, {
    String? accessTokenOverride,
  }) async {
    final handle = user.username.trim();
    if (handle.isEmpty) return null;
    try {
      return await _api.fetchUserProfile(
        handle,
        accessTokenOverride: accessTokenOverride,
        site: _settings.site,
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> _login(Future<(String, String)> Function() exchange) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    final generation = ++_generation;
    _notify();
    try {
      final (refresh, access) = await exchange();
      final fetchedUser = await _api.fetchCurrentUser(
        accessTokenOverride: access,
      );
      if (generation != _generation) return false;
      final profile = await _loadProfileQuietly(
        fetchedUser,
        accessTokenOverride: access,
      );
      if (generation != _generation) return false;
      final user = _mergeUserWithProfile(fetchedUser, profile);
      await Future.wait([
        _settings.setAuthRefreshToken(refresh),
        _settings.setAuthAccessToken(access),
        _settings.setAuthUserJson(jsonEncode(user.toJson())),
        if (profile != null)
          _settings.setAuthProfileJson(
            jsonEncode(profile.copyWith(user: user).toJson()),
          ),
      ]);
      if (generation != _generation) return false;
      _user = user;
      _profile = profile?.copyWith(user: user);
      _notify();
      await syncCloudFollowing();
      return isLoggedIn;
    } on CloudflareChallengeException catch (e) {
      _error = e.message;
    } on IwaraApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '登录失败，请检查网络后重试';
    } finally {
      _busy = false;
      _notify();
    }
    return false;
  }

  Future<int> syncCloudFollowing({IwaraSite? site}) async {
    final user = _user;
    if (user == null || _syncing || _library == null) return 0;
    final generation = _generation;
    final targetSite = site ?? _settings.site;
    _syncing = true;
    _error = null;
    _notify();
    final cloudById = <String, IwaraUser>{};
    try {
      const pageLimit = 36;
      const maxPages = 200;
      for (var page = 0; page < maxPages; page++) {
        final result = await _api.fetchFollowing(
          user.id,
          page: page,
          limit: pageLimit,
          site: targetSite,
        );
        if (generation != _generation) return 0;
        var addedThisPage = 0;
        for (final author in result.results) {
          final id = author.id.trim();
          if (id.isEmpty) continue;
          if (!cloudById.containsKey(id)) {
            addedThisPage++;
          }
          cloudById[id] = author;
        }
        if (!result.hasMore || result.results.isEmpty || addedThisPage == 0) {
          break;
        }
      }

      if (generation != _generation) return 0;

      final localIds = _library
          .followedAuthorsForSite(targetSite)
          .map((e) => e.authorId.trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      final baselineIds = _settings.syncedFollowingIds(targetSite, user.id);
      final cloudIds = cloudById.keys.toSet();

      final toPushFollow = localIds
          .difference(baselineIds)
          .difference(cloudIds);
      final toPushUnfollow = baselineIds
          .difference(localIds)
          .intersection(cloudIds);
      final toRemoveLocal = baselineIds
          .intersection(localIds)
          .difference(cloudIds);

      final pushedFollowOk = <String>{};
      final pushedUnfollowOk = <String>{};
      var failedPushCount = 0;

      for (final id in toPushFollow) {
        if (generation != _generation) return 0;
        try {
          await _api.followUser(id, site: targetSite);
          pushedFollowOk.add(id);
        } on CloudflareChallengeException {
          rethrow;
        } on IwaraApiException catch (e) {
          if (e.statusCode == 409) {
            pushedFollowOk.add(id);
          } else {
            failedPushCount++;
          }
        } catch (_) {
          failedPushCount++;
        }
      }

      for (final id in toPushUnfollow) {
        if (generation != _generation) return 0;
        try {
          await _api.unfollowUser(id, site: targetSite);
          pushedUnfollowOk.add(id);
        } on CloudflareChallengeException {
          rethrow;
        } on IwaraApiException catch (e) {
          if (e.statusCode == 404) {
            pushedUnfollowOk.add(id);
          } else {
            failedPushCount++;
          }
        } catch (_) {
          failedPushCount++;
        }
      }

      if (generation != _generation) return 0;

      final effectiveCloudAuthors = <IwaraUser>[
        for (final entry in cloudById.entries)
          if (!toPushUnfollow.contains(entry.key)) entry.value,
      ];

      await _library.applySyncedFollowing(
        cloudAuthors: effectiveCloudAuthors,
        removeAuthorIds: toRemoveLocal,
        site: targetSite,
      );

      final nextBaseline = <String>{...cloudIds, ...pushedFollowOk}
        ..removeAll(pushedUnfollowOk);
      await _settings.setSyncedFollowingIds(targetSite, user.id, nextBaseline);

      final pulledCount = cloudIds
          .difference(localIds)
          .difference(toPushUnfollow)
          .length;
      final totalCount = _library.followedAuthorsForSite(targetSite).length;
      _lastFollowingSyncResult = FollowingSyncResult(
        totalCount: totalCount,
        pulledCount: pulledCount,
        pushedFollowCount: pushedFollowOk.length,
        pushedUnfollowCount: pushedUnfollowOk.length,
        removedLocalCount: toRemoveLocal.length,
        failedPushCount: failedPushCount,
      );
      if (failedPushCount > 0) {
        _error = '部分关注变更同步失败（待重试 $failedPushCount 项）';
      }
      return totalCount;
    } on CloudflareChallengeException catch (e) {
      _error = e.message;
    } on IwaraApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '同步关注失败，请稍后重试';
    } finally {
      _syncing = false;
      _notify();
    }
    return 0;
  }

  Future<void> refreshProfile() async {
    if (_busy) return;
    final generation = _generation;
    _busy = true;
    _error = null;
    _notify();
    try {
      final fetchedUser = await _api.fetchCurrentUser();
      if (generation != _generation) return;
      final profile = await _loadProfileQuietly(fetchedUser);
      if (generation != _generation) return;
      final user = _mergeUserWithProfile(fetchedUser, profile);
      _user = user;
      _profile = profile?.copyWith(user: user);
      await Future.wait([
        _settings.setAuthUserJson(jsonEncode(user.toJson())),
        if (_profile != null)
          _settings.setAuthProfileJson(jsonEncode(_profile!.toJson())),
      ]);
    } on CloudflareChallengeException catch (e) {
      _error = e.message;
    } on IwaraApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '刷新账号失败，请稍后重试';
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// 更新当前登录账号昵称与简介并刷新资料缓存。
  Future<bool> updateAccountProfile({String? name, String? body}) async {
    final current = _user;
    if (current == null || _busy) return false;
    final generation = _generation;
    _busy = true;
    _error = null;
    _notify();
    try {
      final updated = await _api.updateUserProfile(
        userId: current.id,
        name: name,
        body: body,
        site: _settings.site,
      );
      if (generation != _generation) return false;
      final mergedUser = (updated ?? current).copyWith(
        name: name?.trim().isNotEmpty == true ? name!.trim() : null,
      );
      final refreshedProfile = await _loadProfileQuietly(mergedUser);
      if (generation != _generation) return false;
      final finalUser = _mergeUserWithProfile(mergedUser, refreshedProfile);
      final finalProfile = (refreshedProfile ?? _profile)?.copyWith(
        user: finalUser,
        body: body?.trim(),
      );
      _user = finalUser;
      _profile = finalProfile;
      await Future.wait([
        _settings.setAuthUserJson(jsonEncode(finalUser.toJson())),
        if (finalProfile != null)
          _settings.setAuthProfileJson(jsonEncode(finalProfile.toJson())),
      ]);
      return true;
    } on CloudflareChallengeException catch (e) {
      _error = e.message;
      return false;
    } on IwaraApiException catch (e) {
      _error = e.message;
      return false;
    } catch (_) {
      _error = '更新账号资料失败，请稍后重试';
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> logout() async {
    _generation++;
    _user = null;
    _profile = null;
    _error = null;
    _lastFollowingSyncResult = null;
    await _settings.clearAuthData();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _api.configureAuth();
    super.dispose();
  }
}
