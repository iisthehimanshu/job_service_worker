import 'package:flutter_test/flutter_test.dart';
import 'package:job_service_worker/src/worker_session.dart';

void main() {
  test('beacon fix: nb point in the engine tracker format, id = user id', () {
    final p = buildTrackingPayload(
      userId: 'u1',
      venueName: 'DEPwd',
      location: {
        'beaconLocation': {'x': 412, 'y': 87, 'floor': 2, 'latitude': 28.545123, 'longitude': 77.192456, 'bid': 'b'},
        'gpsLocation': {'latitude': 28.5451, 'longitude': 77.1924},
      },
    )!;
    expect(p['id'], 'u1');
    expect(p['buildingId'], 'DEPwd');
    expect(p['t'], isA<int>());
    expect(p['pts']['nb'], [412, 87, 28545123, 77192456, 2, 1]);
    expect(p['pts']['gp'], [null, null, 285451, 771924, 2, 2]);
  });

  test('GPS only: gp on floor 0, no nb', () {
    final p = buildTrackingPayload(
      userId: 'u1',
      venueName: 'DEPwd',
      location: {'beaconLocation': null, 'gpsLocation': {'latitude': 28.5, 'longitude': 77.25}},
    )!;
    expect(p['pts'].containsKey('nb'), isFalse);
    expect(p['pts']['gp'], [null, null, 285, 7725, 0, 2]);
  });

  test('a coordinate under 10 keeps its leading zero, as a string', () {
    final p = buildTrackingPayload(
      userId: 'u1',
      venueName: 'v',
      location: {'beaconLocation': null, 'gpsLocation': {'latitude': 8.5241, 'longitude': 76.9366}},
    )!;
    // The server puts the dot back after two digits: "085241" → 08.5241.
    expect(p['pts']['gp'], [null, null, '085241', 769366, 0, 2]);
  });

  test('no fix: nothing to send', () {
    expect(
      buildTrackingPayload(userId: 'u1', venueName: 'v', location: {'beaconLocation': null, 'gpsLocation': null}),
      isNull,
    );
  });
}
