import 'dart:async';

import 'package:data_repository/data_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SharedAuthStore implements AuthStore {
  SharedAuthStore._(this._prefs, this._access, this._refresh);

  static const _accessKey = 'job_service_worker.accessToken';
  static const _refreshKey = 'job_service_worker.refreshToken';

  final SharedPreferences _prefs;
  String? _access;
  String? _refresh;

  void Function(String? accessToken, String? refreshToken)? onSaved;

  static Future<SharedAuthStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return SharedAuthStore._(prefs, prefs.getString(_accessKey), prefs.getString(_refreshKey));
  }

  @override
  String? get accessToken => _access;

  @override
  String? get refreshToken => _refresh;

  @override
  Future<void> saveTokens({required String accessToken, String? refreshToken}) async {
    _access = accessToken;
    if (refreshToken != null) _refresh = refreshToken;
    await _prefs.setString(_accessKey, accessToken);
    if (refreshToken != null) await _prefs.setString(_refreshKey, refreshToken);
    onSaved?.call(_access, _refresh);
  }

  /// Called on sign-out and when a refresh is refused. The server deletes a
  /// refresh token once used, so when the app and the service refresh at the
  /// same moment one of them is refused: if the other already saved a new
  /// pair, that pair is kept instead of signing both out.
  @override
  Future<void> clearTokens() async {
    final mine = _refresh;
    await _prefs.reload();
    final saved = _prefs.getString(_refreshKey);
    if (saved != null && saved != mine) {
      _access = _prefs.getString(_accessKey);
      _refresh = saved;
      return;
    }
    _access = null;
    _refresh = null;
    await _prefs.remove(_accessKey);
    await _prefs.remove(_refreshKey);
    onSaved?.call(null, null);
  }

  Future<void> adopt(String? accessToken, String? refreshToken) async {
    _access = accessToken;
    _refresh = refreshToken;
    await _prefs.reload();
  }
}
