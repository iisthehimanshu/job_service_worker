import 'package:flutter_test/flutter_test.dart';
import 'package:job_service_worker/job_service_worker.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _access = 'job_service_worker.accessToken';
const _refresh = 'job_service_worker.refreshToken';

void main() {
  test('a refused refresh keeps the pair the other isolate just saved', () async {
    SharedPreferences.setMockInitialValues({_access: 'a1', _refresh: 'r1'});
    final store = await SharedAuthStore.open();
    // The other isolate refreshed with r1 first and saved its new pair.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_access, 'a2');
    await prefs.setString(_refresh, 'r2');

    await store.clearTokens();

    expect(store.accessToken, 'a2');
    expect(store.refreshToken, 'r2');
    expect(prefs.getString(_refresh), 'r2');
  });

  test('sign-out with nothing newer saved clears the tokens', () async {
    SharedPreferences.setMockInitialValues({_access: 'a1', _refresh: 'r1'});
    final store = await SharedAuthStore.open();

    await store.clearTokens();

    expect(store.accessToken, isNull);
    expect(store.refreshToken, isNull);
    expect((await SharedPreferences.getInstance()).getString(_refresh), isNull);
  });
}
