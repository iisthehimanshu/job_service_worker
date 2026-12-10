import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:job_service_worker/src/worker_session.dart';

void main() {
  const none = [ConnectivityResult.none];
  const wifi = [ConnectivityResult.wifi];
  const mobile = [ConnectivityResult.mobile];

  test('reconnects when a new network comes up, not on the first report or going offline', () {
    expect(shouldReconnectOnNetworkChange(null, wifi), isFalse);
    expect(shouldReconnectOnNetworkChange(wifi, none), isFalse);
    expect(shouldReconnectOnNetworkChange(none, wifi), isTrue);
    expect(shouldReconnectOnNetworkChange(wifi, mobile), isTrue);
    expect(shouldReconnectOnNetworkChange(wifi, wifi), isFalse);
  });
}
